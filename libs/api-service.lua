local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, http_client = pcall(dofile, libs_dir .. "/http-client.lua")
if not ok or not http_client then
    app.alert("Critical Error: api-service.lua could not load http-client.lua: " .. tostring(http_client))
    return nil
end

local api_service = {}

api_service.is_online = false
api_service.is_loading_model = false
api_service.default_model = nil
api_service.default_lora = nil
api_service.launcher_path = nil
api_service.available_models = {}
api_service.available_loras = {"None"}
api_service.model_families = {}
api_service.lora_families = {}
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
    name = "Aseprite Sprite Generator",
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

function api_service.clean_name(name)
    return (api_service.strip_arch_tag(name):gsub("%.safetensors$", ""):gsub("%.ckpt$", ""))
end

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

local FAMILY_GROUPS = { NoobAI = "Illustrious" }

function api_service.model_family(name)
    return api_service.model_families[(api_service.match_option(api_service.available_models, name))]
end

function api_service.lora_family(name)
    return api_service.lora_families[(api_service.match_option(api_service.available_loras, name))]
end

function api_service.lora_fit(lora_name, model_name)
    local lora, model = api_service.lora_family(lora_name), api_service.model_family(model_name)
    if not lora or not model then
        return "maybe"
    end
    lora, model = FAMILY_GROUPS[lora] or lora, FAMILY_GROUPS[model] or model
    if lora == model then
        return "match"
    end
    if lora == "SD1.5" or model == "SD1.5" then
        return "mismatch"
    end
    return (lora == "SDXL" or model == "SDXL") and "maybe" or "mismatch"
end

local fetch_callbacks = nil

local function flush_fetch_callbacks()
    local queued = fetch_callbacks
    fetch_callbacks = nil
    if queued then
        for _, cb in ipairs(queued) do
            pcall(cb)
        end
    end
end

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

    http_client.get(plugin_config.server_url .. "/bootstrap", function(res)
        api_service.is_online = type(res) == "table" and res.models ~= nil and res.loras ~= nil
        if api_service.is_online then
            api_service.available_models = res.models
            api_service.available_loras = res.loras
            api_service.model_families = res.model_families or {}
            api_service.lora_families = res.lora_families or {}
            api_service.default_model = res.default_model
            api_service.default_lora = res.default_lora
            api_service.launcher_path = res.launcher
            api_service.is_loading_model = res.loading == true
        end
        flush_fetch_callbacks()
    end)
end

api_service.launch_server = http_client.launch_server

function api_service.cancel_generation()
    if not api_service.is_generating and not api_service.active_task then
        return
    end

    api_service.generation_cancelled = true
    api_service.is_generating = false

    if api_service.active_task and api_service.active_task.cancel then
        pcall(function() api_service.active_task:cancel() end)
    end
    api_service.active_task = nil

    pcall(function()
        http_client.fire_and_forget_post(plugin_config.server_url .. "/cancel", {})
    end)

    api_service.request_start_time = nil
end

local function build_generate_payload(settings, palette)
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
        palette = palette,
        lora_model = settings.lora_model,
        lora_strength = settings.lora_strength,
        remove_stray_pixels = settings.remove_stray_pixels,
        remove_background = settings.remove_background,
        remove_background_threshold = settings.remove_background_threshold,
        fast_cfg = settings.fast_cfg,
        seed = settings.seed ~= -1 and settings.seed or nil,
        model_name = settings.model_name
    }
end

function api_service.is_timed_out()
    return api_service.request_start_time ~= nil
        and (os.time() - api_service.request_start_time) > plugin_config.request_timeout
end

function api_service.generate_image(settings, palette, callback)
    if api_service.is_generating then
        return
    end
    api_service.is_generating = true
    api_service.generation_cancelled = false
    api_service.request_start_time = os.time()
    local start_time = os.clock()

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

    local request_data = build_generate_payload(settings, palette)
    local task = http_client.post(plugin_config.server_url .. "/generate", request_data, function(response, err)
        if api_service.generation_cancelled then
            finish_request(nil, "Generation cancelled by user", false)
            return
        end
        if api_service.is_timed_out() then
            finish_request(nil, "Request timed out (" .. plugin_config.request_timeout .. "s)", false)
            return
        end
        if err then
            api_service.is_online = false
        end
        finish_request(response, err, true)
    end)
    if api_service.is_generating then
        api_service.active_task = task
    end
end

return api_service
