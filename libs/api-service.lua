-- api-service.lua
-- Manages communications with the Flask backend server
-- Supports Deep TaskSession with bidirectional cancellation across the seam

local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, http_client = pcall(dofile, libs_dir .. "/http-client.lua")
if not ok or not http_client then
    app.alert("Critical Error: api-service.lua could not load http-client.lua: " .. tostring(http_client))
    return nil
end

local VERSION = "1.0.5"
local DEFAULT_MODEL_ID = "stabilityai/stable-diffusion-xl-base-1.0"

local api_service = {}

api_service.DEFAULT_MODEL_ID = DEFAULT_MODEL_ID
api_service.server_status = "Unknown"
api_service.default_model = nil
api_service.available_models = {
    "[SDXL] " .. DEFAULT_MODEL_ID,
    "[SD1.5] runwayml/stable-diffusion-v1-5"
}
api_service.available_loras = {"None"}
api_service.last_successful_seed = -1
api_service.is_generating = false
api_service.generation_cancelled = false
api_service.request_start_time = nil
api_service.last_generation_time = 0
api_service.active_task = nil

local QUALITY_OPTIONS = {
    "Fast (512x512)",
    "High (1024x1024)",
    "Ultra (1536x1536)"
}

local QUALITY_PRESETS = {
    ["Fast (512x512)"] = { width = 512, height = 512 },
    ["High (1024x1024)"] = { width = 1024, height = 1024 },
    ["Ultra (1536x1536)"] = { width = 1536, height = 1536 }
}

local plugin_config = {
    server_url = "http://127.0.0.1:5000",
    name = "Aseprite Sprite Generator v" .. VERSION,
    version = VERSION,
    request_timeout = 300
}

api_service.config = plugin_config
api_service.quality_options = QUALITY_OPTIONS

function api_service.strip_arch_tag(name)
    if type(name) ~= "string" then
        return ""
    end
    return (name:gsub("^%[SDXL%] ", ""):gsub("^%[SD1%.5%] ", ""))
end

-- Tag-tolerant option matcher for [SDXL] / [SD1.5] prefixed entries
function api_service.match_option(options, target)
    if not target or not options then
        return target, false
    end
    for _, opt in ipairs(options) do
        if opt == target then
            return opt, false
        end
    end
    local clean_target = api_service.strip_arch_tag(target)
    for _, opt in ipairs(options) do
        if api_service.strip_arch_tag(opt) == clean_target
            or (clean_target ~= "" and opt:find(clean_target, 1, true))
            or target:find(opt, 1, true)
        then
            return opt, true
        end
    end
    return target, false
end

local fetch_callbacks = nil

local function apply_health_response(health_res)
    if health_res then
        api_service.server_status = "Online" ..
            (health_res.current_model and (" -- " .. health_res.current_model) or "")
        if health_res.default_model then
            api_service.default_model = health_res.default_model
        end
    else
        api_service.server_status = "Offline"
    end
end

local function flush_fetch_callbacks()
    local queued = fetch_callbacks
    fetch_callbacks = nil
    if queued then
        for _, cb in ipairs(queued) do
            pcall(cb)
        end
    end
end

local function fetch_legacy_endpoints()
    local pending = 3
    local function on_one_done()
        pending = pending - 1
        if pending == 0 then
            flush_fetch_callbacks()
        end
    end

    http_client.get(plugin_config.server_url .. "/models", function(res)
        if res and res.models then
            api_service.available_models = res.models
        end
        on_one_done()
    end)

    http_client.get(plugin_config.server_url .. "/loras", function(res)
        if res and res.loras then
            api_service.available_loras = res.loras
        end
        on_one_done()
    end)

    http_client.get(plugin_config.server_url .. "/health", function(health_res)
        apply_health_response(health_res)
        on_one_done()
    end)
end

-- Fetch status, models, and LoRAs in a single /bootstrap request (coalescing overlapping calls)
function api_service.fetch_models_and_loras(callback)
    if fetch_callbacks ~= nil then
        if callback then
            fetch_callbacks[#fetch_callbacks + 1] = callback
        end
        return
    end

    fetch_callbacks = {}
    if callback then
        fetch_callbacks[1] = callback
    end

    api_service.server_status = "Connecting..."
    app.statusBar = "Connecting to server..."
    app.refresh()

    http_client.get(plugin_config.server_url .. "/bootstrap", function(res)
        if res and res.models and res.loras then
            api_service.available_models = res.models
            api_service.available_loras = res.loras
            apply_health_response(res)
            flush_fetch_callbacks()
        elseif res == nil then
            api_service.server_status = "Offline"
            flush_fetch_callbacks()
        else
            -- Graceful fallback for older backends without /bootstrap
            fetch_legacy_endpoints()
        end
    end)
end

function api_service.cancel_generation()
    if not api_service.is_generating and not api_service.active_task then
        return
    end

    api_service.generation_cancelled = true
    api_service.is_generating = false

    -- 1. Cancel local async timer and delete temp batch files
    if api_service.active_task and api_service.active_task.cancel then
        pcall(function() api_service.active_task:cancel() end)
    end
    api_service.active_task = nil

    -- 2. Propagate cancel signal across the seam to Python backend (frees GPU & releases lock)
    pcall(function()
        http_client.fire_and_forget_post(plugin_config.server_url .. "/cancel", {})
    end)

    api_service.request_start_time = nil
end

local function build_generate_payload(settings)
    local preset = QUALITY_PRESETS[settings.generation_quality] or QUALITY_PRESETS["High (1024x1024)"]
    return {
        prompt = settings.prompt,
        negative_prompt = settings.negative_prompt,
        width = preset.width,
        height = preset.height,
        pixel_width = settings.pixel_width,
        pixel_height = settings.pixel_height,
        steps = settings.steps,
        guidance_scale = settings.guidance_scale,
        colors = settings.colors,
        lora_model = settings.lora_model,
        lora_strength = settings.lora_strength,
        remove_background = settings.remove_background,
        remove_background_threshold = settings.remove_background_threshold,
        pixel_snapping = settings.pixel_snapping,
        pixel_size = settings.pixel_size_override,
        seed = settings.seed ~= -1 and settings.seed or nil,
        model_name = settings.model_name
    }
end

function api_service.generate_image(settings, callback)
    if api_service.is_generating then
        return
    end
    api_service.is_generating = true
    api_service.generation_cancelled = false
    api_service.request_start_time = os.time()
    local start_time = os.clock()

    local function check_timeout()
        return api_service.request_start_time
            and (os.time() - api_service.request_start_time) > plugin_config.request_timeout
    end

    local function finish_request(res, err, record_time)
        api_service.active_task = nil
        api_service.is_generating = false
        api_service.request_start_time = nil
        if record_time then
            api_service.last_generation_time = os.clock() - start_time
        end
        if callback then
            callback(res, err)
        end
    end

    local request_data = build_generate_payload(settings)
    api_service.active_task = http_client.post(plugin_config.server_url .. "/generate", request_data, function(response, err)
        if api_service.generation_cancelled then
            finish_request(nil, "Generation cancelled by user", false)
            return
        end
        if check_timeout() then
            finish_request(nil, "Request timed out (" .. plugin_config.request_timeout .. "s)", false)
            return
        end
        finish_request(response, err, true)
    end)
end

return api_service
