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

local settings_store = safe_dofile("libs/settings-store.lua")
local api_service = safe_dofile("libs/api-service.lua")
local canvas_renderer = safe_dofile("libs/canvas-renderer.lua")
local subdialogs = safe_dofile("libs/subdialogs.lua")
local history_store = safe_dofile("libs/history-store.lua")
local prompt_helper = safe_dofile("libs/prompt-helper.lua")

if not (settings_store and api_service and canvas_renderer and subdialogs and history_store and prompt_helper) then
    app.alert("Failed to load required libraries. Please ensure all files are inside 'libs/' folder.")
    return
end

local current_settings = settings_store.current_settings
local with_option = subdialogs.with_option

local LOADING_BAR_CYCLE = 36
local SIZE_OPTIONS = { "32x32", "64x64", "128x128", "256x256" }
local COUNT_OPTIONS = { "1", "2", "4", "8" }
local COLOR_OPTIONS = { "8", "16", "32", "64", "128", "256" }
local OFFLINE_MESSAGE = "The server is not running. Double-click 'Start Server.bat', then press Generate again."
local OFFLINE_WITH_BUTTON = "The server is not running. Click Start Server, then press Generate again."
local CONNECT_INTERVAL = 2
local START_TIMEOUT = 180

local current_dialog = nil
local timers = {}
local loading_state = { phase = 0, started_at = 0 }
local syncing_ui = false
local batch = nil

local function shorten(text, max_len)
    text = tostring(text or ""):gsub("[\r\n]+", " ")
    if #text <= max_len then
        return text
    end
    return text:sub(1, max_len - 3) .. "..."
end

local function display_name(name, max_len)
    local clean = api_service.clean_name(name)
    return shorten(clean:match("([^/]+)$") or clean, max_len)
end

local function model_summary()
    return display_name(current_settings.model_name, 32)
end

local function lora_summary()
    local name = current_settings.lora_model
    if not name or name == "" or name == "None" then
        return "None"
    end
    if api_service.lora_fit(name, current_settings.model_name) == "mismatch" then
        return string.format("! %s (for %s)", display_name(name, 18), api_service.lora_family(name))
    end
    return string.format("%s (%.2f)", display_name(name, 24), current_settings.lora_strength)
end

local function format_seed(seed)
    if not seed or seed < 0 then
        return "-1"
    end
    return string.format("%.0f", seed)
end

local function size_text()
    return string.format("%.0fx%.0f", current_settings.pixel_width, current_settings.pixel_height)
end

local function colors_text()
    return string.format("%.0f", current_settings.colors or 16)
end

local function count_text()
    return string.format("%.0f", current_settings.image_count or 1)
end

local function is_open(dlg)
    return dlg ~= nil and current_dialog == dlg
end

local function set_status(dlg, text)
    if is_open(dlg) then
        dlg:modify{ id = "status", text = shorten(text, 44) }
    end
    app.statusBar = tostring(text)
end

local function set_status_if_idle(dlg, text)
    if not api_service.is_generating then
        set_status(dlg, text)
    end
end

local function update_ui(callback)
    local was_syncing = syncing_ui
    syncing_ui = true
    local ok, err = pcall(callback)
    syncing_ui = was_syncing
    if not ok then
        error(err, 0)
    end
end

local function update_summary(dlg)
    if not is_open(dlg) then return end
    dlg:modify{ id = "model_summary", text = model_summary() }
    dlg:modify{ id = "lora_summary", text = lora_summary() }
end

local function apply_settings_to_dialog(dlg)
    if not is_open(dlg) then return end
    update_ui(function()
        dlg:modify{
            id = "profile",
            options = settings_store.get_profile_names(),
            option = settings_store.current_profile
        }
        dlg:modify{ id = "prompt", text = current_settings.prompt or "" }
        dlg:modify{ id = "negative_prompt", text = current_settings.negative_prompt or "" }
        dlg:modify{ id = "size", options = with_option(SIZE_OPTIONS, size_text()), option = size_text() }
        dlg:modify{ id = "colors", options = with_option(COLOR_OPTIONS, colors_text()), option = colors_text(), enabled = not current_settings.use_sprite_palette }
        dlg:modify{ id = "use_sprite_palette", selected = current_settings.use_sprite_palette and true or false }
        dlg:modify{ id = "image_count", options = with_option(COUNT_OPTIONS, count_text()), option = count_text() }
        dlg:modify{ id = "remove_bg", selected = current_settings.remove_background and true or false }
        dlg:modify{ id = "remove_stray_pixels", selected = current_settings.remove_stray_pixels and true or false }
        dlg:modify{ id = "seed", text = format_seed(current_settings.seed) }
        dlg:modify{ id = "lock_seed", selected = format_seed(current_settings.seed) ~= "-1" }
        update_summary(dlg)
    end)
end

local function set_seed(dlg, seed)
    current_settings.seed = seed
    update_ui(function()
        dlg:modify{ id = "seed", text = format_seed(seed) }
        dlg:modify{ id = "lock_seed", selected = format_seed(seed) ~= "-1" }
    end)
end

local function has_canvas_api(dlg)
    return app.apiVersion ~= nil and app.apiVersion >= 22 and dlg and dlg.canvas ~= nil
end

local function loading_bar_ratio(phase)
    local half = LOADING_BAR_CYCLE / 2
    local step = phase % LOADING_BAR_CYCLE
    local t = (step <= half) and (step / half) or ((LOADING_BAR_CYCLE - step) / half)
    return t * t * (3 - 2 * t)
end

local function paint_loading_bar(ev)
    local gc = ev.context
    local w, h = gc.width, gc.height
    if w <= 0 or h <= 0 then return end

    gc.color = Color{ r = 48, g = 50, b = 58, a = 255 }
    gc:fillRect(Rectangle(0, 0, w, h))

    local bar_w = math.min(w, math.max(12, math.floor(w * 0.25)))
    local bar_x = math.floor(loading_bar_ratio(loading_state.phase) * math.max(0, w - bar_w))
    gc.color = Color{ r = 136, g = 166, b = 196, a = 255 }
    gc:fillRect(Rectangle(bar_x, 0, bar_w, h))
end

local function render_loading_bar(dlg)
    if has_canvas_api(dlg) then
        if dlg.repaint then
            pcall(function() dlg:repaint() end)
        end
        return
    end

    local slots, bar_len = 14, 4
    local offset = math.floor(loading_bar_ratio(loading_state.phase) * (slots - bar_len) + 0.5)
    dlg:modify{
        id = "loading_bar",
        text = string.rep("-", offset) .. string.rep("=", bar_len) .. string.rep("-", slots - bar_len - offset)
    }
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
    stop_timer("connection")
end

local function update_start_button(dlg, starting)
    if is_open(dlg) then
        dlg:modify{
            id = "start_server",
            visible = not api_service.is_online and settings_store.launcher_path ~= nil,
            enabled = not starting
        }
    end
end

local function on_server_checked(dlg)
    if not is_open(dlg) then return end
    if api_service.is_online then
        settings_store.launcher_path = api_service.launcher_path or settings_store.launcher_path
        settings_store.apply_server_defaults(api_service.default_model, api_service.default_lora)
    end
    update_summary(dlg)
    update_start_button(dlg)
    if api_service.is_generating then return end
    if not api_service.is_online then
        set_status(dlg, "Server is not running")
    elseif #api_service.available_models == 0 then
        set_status(dlg, "No model in the models folder")
    elseif api_service.is_loading_model then
        set_status(dlg, "Loading model...")
    else
        set_status(dlg, "Ready")
    end
end

local function watch_server(dlg, give_up_at)
    if timers.connection then return end
    local t
    t = Timer {
        interval = CONNECT_INTERVAL,
        ontick = function()
            stop_timer("connection")
            if not is_open(dlg) then return end
            api_service.fetch_models_and_loras(function()
                if not is_open(dlg) then return end
                local waiting_for_start = not api_service.is_online and give_up_at and os.time() < give_up_at
                if waiting_for_start then
                    watch_server(dlg, give_up_at)
                    return
                end
                on_server_checked(dlg)
                if api_service.is_online and api_service.is_loading_model then
                    watch_server(dlg)
                end
            end)
        end
    }
    timers.connection = t
    t:start()
end

local function start_server(dlg)
    if not api_service.launch_server(settings_store.launcher_path) then
        settings_store.launcher_path = nil
        update_start_button(dlg)
        app.alert(OFFLINE_MESSAGE)
        return
    end
    update_start_button(dlg, true)
    set_status(dlg, "Starting server...")
    watch_server(dlg, os.time() + START_TIMEOUT)
end

local function progress_text()
    if batch and batch.total > 1 then
        return string.format("Generating %d of %d...", batch.done + 1, batch.total)
    end
    return "Generating..."
end

local function set_idle(dlg, status_text)
    stop_timer("loading")
    if is_open(dlg) then
        dlg:modify{ id = "loading_bar", visible = false }
        dlg:modify{ id = "generate", enabled = true }
        dlg:modify{ id = "cancel", enabled = false }
    end
    set_status(dlg, status_text)
end

local function finish_batch(dlg, status_text, alert_text)
    local finished = batch
    batch = nil
    if finished.done > 0 and finished.done < finished.total then
        status_text = string.format("%s (%d of %d done)", status_text, finished.done, finished.total)
    end
    set_idle(dlg, status_text)
    if alert_text then
        app.alert(alert_text)
    end
    if #finished.warnings > 0 then
        app.alert("Image created, but:\n" .. table.concat(finished.warnings, "\n"))
    end
end

local function tick_loading(dlg)
    if not is_open(dlg) or not api_service.is_generating then
        stop_timer("loading")
        return
    end
    if api_service.is_timed_out() then
        api_service.cancel_generation()
        finish_batch(dlg, "Timed out", "Request timed out. Please try again.")
        return
    end

    loading_state.phase = loading_state.phase + 1
    local elapsed = math.max(0, os.clock() - loading_state.started_at)
    dlg:modify{ id = "status", text = string.format("%s %.0fs", progress_text(), elapsed) }
    render_loading_bar(dlg)
end

local function set_generating(dlg)
    if not is_open(dlg) then return end
    dlg:modify{ id = "generate", enabled = false }
    dlg:modify{ id = "cancel", enabled = true }
    dlg:modify{ id = "loading_bar", visible = true }

    if timers.loading then return end
    loading_state.phase = 0
    loading_state.started_at = os.clock()
    set_status(dlg, progress_text())
    render_loading_bar(dlg)

    local t = Timer { interval = 0.08, ontick = function() tick_loading(dlg) end }
    timers.loading = t
    t:start()
end

local start_next_image

local function add_warnings(warnings)
    if type(warnings) ~= "table" then return end
    for _, warning in ipairs(warnings) do
        if not batch.seen_warnings[warning] then
            batch.seen_warnings[warning] = true
            batch.warnings[#batch.warnings + 1] = warning
        end
    end
end

local function check_text(checks, edges)
    local parts = { string.format("%d colors", checks.colors or 0) }
    if (checks.transparent_percent or 0) > 0 then
        parts[#parts + 1] = string.format("%d%% clear", checks.transparent_percent)
    end
    if #edges > 0 then
        parts[#parts + 1] = "edge: " .. (#edges > 2 and #edges .. " sides" or table.concat(edges, "+"))
    end
    if (checks.removed_pixels or 0) > 0 then
        parts[#parts + 1] = string.format("%d fixed", checks.removed_pixels)
    end
    return table.concat(parts, ", ")
end

local function show_checks(dlg, checks)
    if type(checks) ~= "table" then return end
    local edges = type(checks.touches_edges) == "table" and checks.touches_edges or {}
    if #edges > 0 then
        batch.touching = batch.touching + 1
    end
    if not is_open(dlg) then return end
    local text
    if batch.total > 1 then
        text = string.format("%d of %d touch the edge", batch.touching, batch.done)
    else
        text = check_text(checks, edges)
    end
    dlg:modify{ id = "checks", text = shorten(text, 44) }
end

local function on_generated(dlg, res, err)
    if err then
        update_start_button(dlg)
        finish_batch(dlg, "Error: " .. tostring(err), "Error: " .. tostring(err))
        return
    end
    if res and res.cancelled then
        finish_batch(dlg, "Cancelled")
        return
    end
    if not res or not res.success then
        local message = tostring(res and res.error or "Unknown error")
        finish_batch(dlg, "Failed: " .. message, "Generation failed: " .. message)
        return
    end

    if res.seed then
        api_service.last_successful_seed = res.seed
    end
    local settings = batch.settings
    local label = res.seed and ("seed " .. format_seed(res.seed)) or nil
    local image = canvas_renderer.decode_image(res.image, settings.pixel_width, settings.pixel_height)
    if not image or not canvas_renderer.place_image(image, settings.output_method, label, batch.target) then
        finish_batch(dlg, "Could not place the image")
        return
    end
    batch.done = batch.done + 1
    add_warnings(res.warnings)
    show_checks(dlg, res.checks)
    if not history_store.add(image, settings, res.seed or -1) then
        add_warnings({ "The image could not be saved in History." })
    end

    if batch.done < batch.total and is_open(dlg) then
        start_next_image(dlg)
        return
    end

    if batch.total > 1 then
        finish_batch(dlg, string.format("Done: %d images in %.0fs", batch.done, os.clock() - batch.started_at))
    else
        finish_batch(dlg, string.format("Done in %.1fs, seed %s", api_service.last_generation_time, format_seed(res.seed)))
    end
end

function start_next_image(dlg)
    local settings = batch.settings
    if batch.first_seed >= 0 then
        settings.seed = batch.first_seed + batch.done
    end
    api_service.generate_image(settings, batch.palette, function(res, err)
        on_generated(dlg, res, err)
    end)
    if api_service.is_generating then
        set_generating(dlg)
    end
end

local function start_generation(dlg, palette)
    local settings = settings_store.normalize_settings(current_settings)
    batch = {
        settings = settings,
        palette = palette,
        total = settings.image_count or 1,
        done = 0,
        touching = 0,
        first_seed = settings.seed or -1,
        started_at = os.clock(),
        warnings = {},
        seen_warnings = {},
        target = {}
    }
    start_next_image(dlg)
end

local function handle_generate(dlg)
    if api_service.is_generating then return end
    current_settings.prompt = dlg.data.prompt
    current_settings.negative_prompt = dlg.data.negative_prompt

    if not current_settings.prompt or current_settings.prompt:match("^%s*$") then
        app.alert("Prompt cannot be empty.")
        return
    end
    local palette, palette_error
    if current_settings.use_sprite_palette then
        palette, palette_error = canvas_renderer.read_palette()
        if not palette then
            app.alert(palette_error)
            return
        end
    end
    settings_store.save_last_settings()

    if api_service.is_online then
        start_generation(dlg, palette)
        return
    end

    dlg:modify{ id = "generate", enabled = false }
    set_status(dlg, "Connecting to server...")
    api_service.fetch_models_and_loras(function()
        if not is_open(dlg) then return end
        on_server_checked(dlg)
        if api_service.is_online then
            start_generation(dlg, palette)
        else
            set_idle(dlg, "Server is not running")
            app.alert(settings_store.launcher_path and OFFLINE_WITH_BUTTON or OFFLINE_MESSAGE)
        end
    end)
end

local function handle_cancel(dlg)
    if api_service.is_generating then
        api_service.cancel_generation()
        finish_batch(dlg, "Cancelled")
    end
end

local function load_profile(dlg, name)
    if not settings_store.load_profile(name) then return end
    subdialogs.close_all()
    apply_settings_to_dialog(dlg)
    set_status(dlg, "Loaded profile: " .. name)
end

local function save_profile(dlg, name)
    if settings_store.save_profile(name, current_settings) then
        apply_settings_to_dialog(dlg)
        set_status(dlg, "Saved profile: " .. name)
        return true
    end
    return false
end

local function delete_profile(dlg)
    local name = settings_store.current_profile
    if name == "Default" then
        app.alert("The Default profile cannot be deleted.")
        return
    end
    if not subdialogs.confirm("Delete Profile", "Delete '" .. shorten(name, 30) .. "'?", "Delete") then
        return
    end
    local ok, err = settings_store.delete_profile(name)
    if not ok then
        app.alert(err or "Could not delete profile.")
        return
    end
    load_profile(dlg, "Default")
    set_status(dlg, "Deleted profile: " .. name)
end

local function open_prompt_helper(dlg)
    subdialogs.open_prompt_helper_dialog({
        prompt_helper = prompt_helper,
        current_settings = current_settings,
        model_family = function() return api_service.model_family(current_settings.model_name) end,
        on_status = function(text) set_status_if_idle(dlg, text) end,
        on_apply = function(prompt, negative)
            current_settings.prompt = prompt
            current_settings.negative_prompt = negative
            apply_settings_to_dialog(dlg)
        end
    })
end

local function open_history(dlg)
    local function show_status(text) set_status_if_idle(dlg, text) end
    subdialogs.open_history_dialog({
        history_store = history_store,
        shorten = shorten,
        display_name = display_name,
        format_seed = format_seed,
        has_canvas = has_canvas_api,
        on_status = show_status,
        on_use = function(entry)
            settings_store.use_settings(entry.settings)
            current_settings.image_count = 1
            subdialogs.close("settings")
            apply_settings_to_dialog(dlg)
            show_status("Settings restored from history")
        end,
        on_place = function(entry, image)
            local label = "seed " .. format_seed(entry.settings.seed)
            if canvas_renderer.place_image(image, current_settings.output_method, label) then
                show_status("Image placed from history")
            end
        end
    })
end

local function build_profile_section(dlg)
    dlg:combobox{
        id = "profile",
        label = "Profile:",
        options = settings_store.get_profile_names(),
        option = settings_store.current_profile,
        onchange = function()
            if not syncing_ui then
                load_profile(dlg, dlg.data.profile)
            end
        end
    }
    dlg:button{
        text = "Save",
        onclick = function() save_profile(dlg, settings_store.current_profile) end
    }
    dlg:button{
        text = "Save As...",
        onclick = function()
            subdialogs.open_save_profile_dialog(settings_store.current_profile, function(name)
                return save_profile(dlg, name)
            end)
        end
    }
    dlg:button{ text = "Delete", onclick = function() delete_profile(dlg) end }
end

local function build_prompt_section(dlg)
    dlg:separator{ text = "Prompt" }
    dlg:entry{
        id = "prompt",
        label = "Prompt:",
        text = current_settings.prompt,
        onchange = function()
            if not syncing_ui then current_settings.prompt = dlg.data.prompt end
        end
    }
    dlg:entry{
        id = "negative_prompt",
        label = "Negative:",
        text = current_settings.negative_prompt,
        onchange = function()
            if not syncing_ui then current_settings.negative_prompt = dlg.data.negative_prompt end
        end
    }
    dlg:button{ text = "Prompt Helper...", onclick = function() open_prompt_helper(dlg) end }
end

local function build_sprite_section(dlg)
    dlg:separator{ text = "Sprite" }
    dlg:combobox{
        id = "size",
        label = "Size:",
        options = with_option(SIZE_OPTIONS, size_text()),
        option = size_text(),
        onchange = function()
            if syncing_ui then return end
            local w, h = tostring(dlg.data.size):match("^(%d+)x(%d+)$")
            if w then
                current_settings.pixel_width = tonumber(w)
                current_settings.pixel_height = tonumber(h)
            end
        end
    }
    dlg:combobox{
        id = "colors",
        label = "Colors:",
        options = with_option(COLOR_OPTIONS, colors_text()),
        option = colors_text(),
        enabled = not current_settings.use_sprite_palette,
        onchange = function()
            if not syncing_ui then
                current_settings.colors = tonumber(dlg.data.colors) or current_settings.colors
            end
        end
    }
    dlg:check{
        id = "use_sprite_palette",
        text = "Use sprite palette",
        selected = current_settings.use_sprite_palette and true or false,
        onclick = function()
            current_settings.use_sprite_palette = dlg.data.use_sprite_palette
            dlg:modify{ id = "colors", enabled = not dlg.data.use_sprite_palette }
        end
    }
    dlg:combobox{
        id = "image_count",
        label = "Images:",
        options = with_option(COUNT_OPTIONS, count_text()),
        option = count_text(),
        onchange = function()
            if not syncing_ui then
                current_settings.image_count = tonumber(dlg.data.image_count) or 1
            end
        end
    }
    dlg:check{
        id = "remove_bg",
        text = "Remove background",
        selected = current_settings.remove_background and true or false,
        onclick = function() current_settings.remove_background = dlg.data.remove_bg end
    }
    dlg:check{
        id = "remove_stray_pixels",
        text = "Remove stray pixels",
        selected = current_settings.remove_stray_pixels and true or false,
        onclick = function() current_settings.remove_stray_pixels = dlg.data.remove_stray_pixels end
    }
    dlg:entry{
        id = "seed",
        label = "Seed:",
        text = format_seed(current_settings.seed),
        onchange = function()
            if syncing_ui then return end
            local digits = tostring(dlg.data.seed):match("^%s*(%d+)%s*$")
            current_settings.seed = digits and tonumber(digits:sub(1, 15)) or -1
            update_ui(function()
                dlg:modify{ id = "lock_seed", selected = current_settings.seed >= 0 }
            end)
        end
    }
    dlg:check{
        id = "lock_seed",
        text = "Lock seed (reuse last image's seed)",
        selected = format_seed(current_settings.seed) ~= "-1",
        onclick = function()
            if not dlg.data.lock_seed then
                set_seed(dlg, -1)
            elseif api_service.last_successful_seed >= 0 then
                set_seed(dlg, api_service.last_successful_seed)
            else
                set_seed(dlg, -1)
                set_status(dlg, "Generate once first, or type a seed")
            end
        end
    }
end

local function build_model_section(dlg)
    dlg:separator{ text = "Model" }
    dlg:label{ id = "model_summary", label = "Model:", text = model_summary() }
    dlg:label{ id = "lora_summary", label = "LoRA:", text = lora_summary() }
    dlg:button{
        text = "Settings...",
        onclick = function()
            subdialogs.open_settings_dialog({
                current_settings = current_settings,
                api_service = api_service,
                on_change = function() update_summary(dlg) end,
                on_status = function(text) set_status_if_idle(dlg, text) end
            })
        end
    }
    dlg:button{ text = "History...", onclick = function() open_history(dlg) end }
end

local function build_action_section(dlg)
    dlg:separator{}
    dlg:label{ id = "status", text = "Connecting to server..." }
    dlg:label{ id = "checks", label = "Check:", text = "-" }
    if has_canvas_api(dlg) then
        dlg:canvas{ id = "loading_bar", width = 180, height = 4, visible = false, onpaint = paint_loading_bar }
    else
        dlg:label{ id = "loading_bar", text = "", visible = false }
    end
    dlg:newrow()
    dlg:button{ id = "start_server", text = "Start Server", visible = false, onclick = function() start_server(dlg) end }
    dlg:newrow()
    dlg:button{ id = "generate", text = "Generate", focus = true, onclick = function() handle_generate(dlg) end }
    dlg:button{ id = "cancel", text = "Cancel", enabled = false, onclick = function() handle_cancel(dlg) end }
end

local function create_main_dialog()
    local dlg
    dlg = Dialog{
        title = api_service.config.name,
        onclose = function()
            stop_all_timers()
            subdialogs.close_all()
            settings_store.save_last_settings()
            if current_dialog == dlg then
                current_dialog = nil
            end
        end
    }
    current_dialog = dlg

    build_profile_section(dlg)
    build_prompt_section(dlg)
    build_sprite_section(dlg)
    build_model_section(dlg)
    build_action_section(dlg)

    dlg:show{ wait = false }
end

local function start_initial_server_sync()
    local dlg = current_dialog
    timers.startup = Timer {
        interval = 0.05,
        ontick = function()
            stop_timer("startup")
            if not is_open(dlg) then return end
            api_service.fetch_models_and_loras(function()
                on_server_checked(dlg)
                if api_service.is_loading_model then
                    watch_server(dlg)
                end
            end)
        end
    }
    timers.startup:start()
end

settings_store.load_profiles_from_disk()
settings_store.load_last_settings()
create_main_dialog()
start_initial_server_sync()
