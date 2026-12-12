-- local-ui-main.lua
-- Main UI module for Aseprite Sprite Generator
-- Delegates Subdialogs to libs/subdialogs.lua and Canvas Rendering to libs/canvas-renderer.lua

local script_path = debug.getinfo(1, "S").source:sub(2)
local script_dir = script_path:match("(.*)[/\\]")

local function safe_dofile(filename)
    local full_path = script_dir .. "/" .. filename
    local success, result = pcall(dofile, full_path)
    if not success then
        app.alert("Error loading " .. filename .. ": " .. tostring(result))
        return nil
    end
    return result
end

-- Load modular services and libraries
local settings_store = safe_dofile("libs/settings-store.lua")
local api_service = safe_dofile("libs/api-service.lua")
local canvas_renderer = safe_dofile("libs/canvas-renderer.lua")
local subdialogs = safe_dofile("libs/subdialogs.lua")

if not settings_store or not api_service or not canvas_renderer or not subdialogs then
    app.alert("Failed to load required libraries. Please ensure all files are inside 'libs/' folder.")
    return
end

-- Local shortcuts to settings and API states
local current_settings = settings_store.current_settings
local plugin_config = api_service.config

local current_dialog = nil
local timers = {}
local loading_dots = 0

-- =====================================
-- Preset Data
-- =====================================
local preset_prompts = {
    "pixel art, single lone character, cyberpunk girl with neon glowing hair, solo, futuristic visor, detailed sprite",
    "pixel art, single character, brave knight in shining plate armor, standing, solo, fantasy RPG, 16-bit sprite",
    "pixel art, one single character, cute slime monster, solo, squishy, expressive eyes, flat colors",
    "pixel art, isometric landscape, tiny retro house, garden, fantasy world, vintage colors, game scene"
}

local dimension_presets = {
    { name = "Tiny (32x32)", width = 32, height = 32 },
    { name = "Small (64x64)", width = 64, height = 64 },
    { name = "Medium (128x128)", width = 128, height = 128 },
    { name = "Large (256x256)", width = 256, height = 256 }
}

local size_options = {}
local size_preset_by_name = {}
local size_preset_by_dims = {}
for i, p in ipairs(dimension_presets) do
    size_options[i] = p.name
    size_preset_by_name[p.name] = p
    size_preset_by_dims[p.width .. "x" .. p.height] = p.name
end

-- =====================================
-- Helper Formatters & UI Utilities
-- =====================================
local function format_time(seconds)
    if seconds < 60 then
        return string.format("%.1fs", seconds)
    end
    return string.format("%.1fm", seconds / 60)
end

local function format_seed(seed_val)
    if not seed_val or seed_val <= 0 then
        return "-1"
    end
    return string.format("%.0f", seed_val)
end

local function set_status_bar(msg)
    app.statusBar = tostring(msg or "")
    app.refresh()
end

local function stop_timer(name)
    local t = timers[name]
    if t then
        timers[name] = nil
        t:stop()
    end
end

local function stop_all_timers()
    stop_timer("startup")
    stop_timer("loading")
end

local function find_size_preset(w, h)
    return size_preset_by_dims[tostring(w) .. "x" .. tostring(h)] or "Small (64x64)"
end

local function sync_settings_from_dialog(dlg)
    current_settings.prompt = dlg.data.prompt
    current_settings.negative_prompt = dlg.data.negative_prompt
    current_settings.colors = math.floor(dlg.data.colors or 16)
    current_settings.remove_background = dlg.data.remove_bg
    current_settings.seed = tonumber(dlg.data.seed_val) or -1
end

local function apply_settings_to_dialog(dlg)
    if not dlg or current_dialog ~= dlg then return end
    dlg:modify{ id = "prompt", text = current_settings.prompt or "" }
    dlg:modify{ id = "negative_prompt", text = current_settings.negative_prompt or "" }
    dlg:modify{
        id = "size",
        option = find_size_preset(current_settings.pixel_width, current_settings.pixel_height)
    }
    dlg:modify{ id = "colors", text = tostring(current_settings.colors or 16) }
    dlg:modify{ id = "remove_bg", selected = current_settings.remove_background and true or false }
    dlg:modify{ id = "seed_val", text = format_seed(current_settings.seed) }
end

local function reset_generation_ui(dlg, status_text)
    stop_timer("loading")
    if not dlg or current_dialog ~= dlg then return end
    dlg:modify{ id = "generate", enabled = true, text = "Generate Image" }
    dlg:modify{ id = "cancel_btn", visible = false, enabled = false }
    if status_text then
        dlg:modify{ id = "server_status_label", text = "Status: " .. status_text }
    end
end

-- =====================================
-- Dialog Status Updater
-- =====================================
local function update_dialog_status(dlg)
    if not dlg or current_dialog ~= dlg then return end

    if api_service.is_generating then
        dlg:modify{ id = "generate", enabled = false }
        dlg:modify{ id = "cancel_btn", visible = true, enabled = true }

        if not timers.loading then
            local loading_timer
            loading_timer = Timer {
                interval = 0.25,
                ontick = function()
                    if current_dialog ~= dlg or not api_service.is_generating then
                        stop_timer("loading")
                        return
                    end
                    if api_service.request_start_time
                        and (os.time() - api_service.request_start_time) > plugin_config.request_timeout
                    then
                        api_service.cancel_generation()
                        reset_generation_ui(dlg, "Timeout")
                        app.alert("Request timed out. Please try again.")
                        set_status_bar("Timeout")
                        return
                    end
                    loading_dots = (loading_dots + 1) % 4
                    dlg:modify{ id = "server_status_label", text = "Status: Generating" .. string.rep(".", loading_dots) }
                end
            }
            timers.loading = loading_timer
            loading_timer:start()
        end
    else
        reset_generation_ui(dlg, api_service.server_status)

        if api_service.last_generation_time > 0 then
            dlg:modify{ id = "generation_time_label", text = "Time: " .. format_time(api_service.last_generation_time) }
        else
            dlg:modify{ id = "generation_time_label", text = "Time: --" }
        end
    end
end

-- =====================================
-- Dialog Section Builders
-- =====================================
local function build_server_section(dlg)
    dlg:separator{ text = "Server" }
    dlg:label{ id = "server_status_label", text = "Status: " .. api_service.server_status }
    dlg:label{ id = "generation_time_label", text = "Time: --" }
    dlg:button{
        text = "Refresh Status",
        onclick = function()
            api_service.fetch_models_and_loras(function()
                update_dialog_status(dlg)
            end)
        end
    }
end

local function build_prompt_section(dlg)
    dlg:separator{ text = "Prompt" }
    dlg:entry{
        id = "prompt",
        label = "Positive:",
        text = current_settings.prompt,
        onchange = function()
            current_settings.prompt = dlg.data.prompt
        end
    }
    dlg:entry{
        id = "negative_prompt",
        label = "Negative:",
        text = current_settings.negative_prompt,
        onchange = function()
            current_settings.negative_prompt = dlg.data.negative_prompt
        end
    }
    dlg:combobox{
        id = "preset",
        label = "Quick Preset:",
        options = preset_prompts,
        onchange = function()
            current_settings.prompt = dlg.data.preset
            dlg:modify{ id = "prompt", text = current_settings.prompt }
        end
    }
end

local function build_canvas_section(dlg)
    dlg:separator{ text = "Canvas" }
    dlg:combobox{
        id = "size",
        label = "Sprite Size:",
        options = size_options,
        option = find_size_preset(current_settings.pixel_width, current_settings.pixel_height),
        onchange = function()
            local preset = size_preset_by_name[dlg.data.size]
            if preset then
                current_settings.pixel_width = preset.width
                current_settings.pixel_height = preset.height
            end
        end
    }
    dlg:number{
        id = "colors",
        label = "Color Depth:",
        text = tostring(current_settings.colors),
        onchange = function()
            current_settings.colors = math.floor(dlg.data.colors or 16)
        end
    }
    dlg:check{
        id = "remove_bg",
        text = "Remove Background",
        selected = current_settings.remove_background,
        onclick = function()
            current_settings.remove_background = dlg.data.remove_bg
        end
    }
end

local function build_seed_section(dlg)
    dlg:separator{ text = "Seed" }
    dlg:entry{
        id = "seed_val",
        label = "Seed Value:",
        text = format_seed(current_settings.seed),
        onchange = function()
            local cleaned = dlg.data.seed_val:gsub("[^%d%-]", "")
            if dlg.data.seed_val ~= cleaned then
                dlg:modify{ id = "seed_val", text = cleaned }
            end
            current_settings.seed = tonumber(cleaned) or -1
        end
    }
    dlg:label{ id = "seed_result_label", text = "Last Seed: " .. format_seed(api_service.last_successful_seed) }
    dlg:button{
        text = "Reset (-1)",
        onclick = function()
            dlg:modify{ id = "seed_val", text = "-1" }
            current_settings.seed = -1
        end
    }
    dlg:button{
        text = "Reuse Last Seed",
        onclick = function()
            if api_service.last_successful_seed > 0 then
                dlg:modify{ id = "seed_val", text = format_seed(api_service.last_successful_seed) }
                current_settings.seed = api_service.last_successful_seed
            else
                app.alert("No previous seed found.")
            end
        end
    }
end

local function build_settings_section(dlg)
    dlg:separator{ text = "Settings" }
    dlg:button{
        text = "Model",
        onclick = function()
            subdialogs.open_model_dialog({
                current_settings = current_settings,
                api_service = api_service,
                update_status = function() update_dialog_status(current_dialog) end
            })
        end
    }
    dlg:button{
        text = "Advanced",
        onclick = function()
            subdialogs.open_advanced_dialog({
                current_settings = current_settings
            })
        end
    }
    dlg:button{
        text = "Profiles",
        onclick = function()
            sync_settings_from_dialog(dlg)
            subdialogs.open_profiles_dialog({
                settings_store = settings_store,
                on_profile_loaded = function()
                    subdialogs.close_all()
                    apply_settings_to_dialog(current_dialog)
                    update_dialog_status(current_dialog)
                end
            })
        end
    }
end

local function handle_generate(dlg)
    sync_settings_from_dialog(dlg)
    dlg:modify{ id = "seed_val", text = format_seed(current_settings.seed) }

    if not current_settings.prompt or current_settings.prompt:match("^%s*$") then
        app.alert("Prompt cannot be empty.")
        return
    end

    set_status_bar("Generating...")
    update_dialog_status(dlg)
    api_service.generate_image(current_settings, function(res, err)
        update_dialog_status(dlg)
        if err then
            app.alert("Error: " .. tostring(err))
            set_status_bar("Error: " .. tostring(err))
        elseif res and res.success then
            if res.seed then
                api_service.last_successful_seed = res.seed
                if current_dialog == dlg then
                    dlg:modify{ id = "seed_result_label", text = "Last Seed: " .. format_seed(res.seed) }
                end
            end
            canvas_renderer.place_image(
                res.image,
                current_settings.output_method,
                current_settings.pixel_width,
                current_settings.pixel_height
            )
            set_status_bar("Done")
        elseif res and res.cancelled then
            set_status_bar("Cancelled")
        else
            app.alert("Generation failed: " .. (res and res.error or "Unknown error"))
            set_status_bar("Failed")
        end
    end)
end

local function handle_cancel(dlg)
    if api_service.is_generating then
        api_service.cancel_generation()
        reset_generation_ui(dlg, "Cancelled")
        app.alert("Generation cancelled")
        set_status_bar("Cancelled")
    end
end

local function build_action_section(dlg)
    dlg:separator{}
    dlg:button{
        id = "generate",
        text = "Generate Image",
        focus = true,
        onclick = function() handle_generate(dlg) end
    }

    dlg:button{
        id = "cancel_btn",
        text = "Cancel",
        visible = false,
        enabled = false,
        onclick = function() handle_cancel(dlg) end
    }
end

-- =====================================
-- Main Dialog Implementation
-- =====================================
local function create_main_dialog()
    subdialogs.close_all()
    if current_dialog then
        local old_dlg = current_dialog
        current_dialog = nil
        old_dlg:close()
    end
    stop_all_timers()

    local dlg
    dlg = Dialog{
        title = plugin_config.name,
        onclose = function()
            stop_all_timers()
            subdialogs.close_all()
            if current_dialog == dlg then
                current_dialog = nil
            end
        end
    }
    current_dialog = dlg

    build_server_section(dlg)
    build_prompt_section(dlg)
    build_canvas_section(dlg)
    build_seed_section(dlg)
    build_settings_section(dlg)
    build_action_section(dlg)

    dlg:show{ wait = false }
    update_dialog_status(dlg)
end

-- =====================================
-- Entry Point
-- =====================================
-- Defer initial server check until after Aseprite paints the dialog on screen
local function start_initial_server_sync()
    local startup_timer
    startup_timer = Timer {
        interval = 0.05,
        ontick = function()
            stop_timer("startup")
            if not current_dialog then return end
            api_service.fetch_models_and_loras(function()
                update_dialog_status(current_dialog)
                local clean_current = api_service.strip_arch_tag(current_settings.model_name)
                if api_service.default_model and clean_current == api_service.DEFAULT_MODEL_ID then
                    current_settings.model_name = api_service.match_option(
                        api_service.available_models, api_service.default_model
                    )
                    api_service.server_status = "Ready -- " .. current_settings.model_name
                    update_dialog_status(current_dialog)
                end
            end)
        end
    }
    timers.startup = startup_timer
    startup_timer:start()
end

settings_store.load_profiles_from_disk()
create_main_dialog()
start_initial_server_sync()
