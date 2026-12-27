local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, json_file = pcall(dofile, libs_dir .. "/json-file.lua")
if not ok or not json_file then
    app.alert("Critical Error: settings-store.lua could not load json-file.lua: " .. tostring(json_file))
    return nil
end

local settings_store = {}

settings_store.profiles_file_path = libs_dir .. "/../sprite_profiles.json"
settings_store.last_settings_path = libs_dir .. "/../last_settings.json"
settings_store.saved_profiles = {}
settings_store.current_profile = "Default"
settings_store.launcher_path = nil

local profiles_write_blocked = false

local default_is_builtin = true

local DEFAULT_SETTINGS = {
    prompt = "brave knight in shining plate armor, red cape, solo, full body, standing, looking at viewer, simple background, white background, pixel art, 16-bit sprite, sharp pixels, score_9, score_8_up, score_7_up",
    negative_prompt = "realistic, 3d, blurry, lowres, text, watermark, bad anatomy, extra limbs, malformed face, duplicate, cropped, score_4, score_3, score_2, score_1",
    pixel_width = 64,
    pixel_height = 64,
    steps = 20,
    guidance_scale = 7,
    colors = 32,
    seed = -1,
    image_count = 1,
    use_sprite_palette = false,
    remove_stray_pixels = false,
    remove_background = false,
    remove_background_threshold = 0.5,
    fast_cfg = true,
    model_name = "[SDXL] ponyDiffusionV6XL_v6StartWithThisOne.safetensors",
    lora_model = "None",
    lora_strength = 1.0,
    output_method = "New Frame",
    generation_quality = "High (1024x1024)"
}

local applied_defaults = { model_name = DEFAULT_SETTINGS.model_name, lora_model = DEFAULT_SETTINGS.lora_model }

local OBSOLETE_SETTINGS = { use_dithering = true, pixel_snapping = true, pixel_size_override = true, palette = true }

local function deepcopy(orig)
    if type(orig) ~= "table" then
        return orig
    end
    local copy = {}
    for orig_key, orig_value in pairs(orig) do
        copy[deepcopy(orig_key)] = deepcopy(orig_value)
    end
    return copy
end

local function alert_error(msg)
    if app and app.alert then
        app.alert(msg)
    end
end

function settings_store.normalize_settings(profile)
    local normalized = deepcopy(DEFAULT_SETTINGS)
    if type(profile) == "table" then
        for k, v in pairs(profile) do
            if not OBSOLETE_SETTINGS[k] then
                normalized[k] = deepcopy(v)
            end
        end
    end
    return normalized
end

settings_store.current_settings = deepcopy(DEFAULT_SETTINGS)

function settings_store.load_profiles_from_disk()
    local decoded, content = json_file.read(settings_store.profiles_file_path)
    profiles_write_blocked = false

    if not decoded and content then
        local backup_path = settings_store.profiles_file_path .. "." .. os.time() .. ".bak"
        if json_file.write_text(backup_path, content) then
            alert_error("sprite_profiles.json is damaged. A copy was saved as:\n" .. backup_path)
        else
            profiles_write_blocked = true
            alert_error("sprite_profiles.json is damaged and could not be backed up. Profiles will not be saved.")
        end
    end

    local profiles = {}
    for name, prof in pairs(decoded or {}) do
        profiles[name] = settings_store.normalize_settings(prof)
    end
    default_is_builtin = profiles["Default"] == nil
    if default_is_builtin then
        profiles["Default"] = deepcopy(DEFAULT_SETTINGS)
    end
    settings_store.saved_profiles = profiles
end

function settings_store.save_profiles_to_disk()
    if profiles_write_blocked then
        alert_error("Profiles were not saved: sprite_profiles.json is damaged and has no backup.")
        return false
    end
    local to_save = {}
    for name, profile in pairs(settings_store.saved_profiles) do
        if name ~= "Default" or not default_is_builtin then
            to_save[name] = profile
        end
    end
    if not json_file.write(settings_store.profiles_file_path, to_save) then
        alert_error("Error: Could not write profiles file.")
        return false
    end
    return true
end

local function replace_current_settings(settings)
    local current = settings_store.current_settings
    for k in pairs(current) do
        current[k] = nil
    end
    for k, v in pairs(settings_store.normalize_settings(settings)) do
        current[k] = v
    end
    return current
end

settings_store.use_settings = replace_current_settings

function settings_store.load_last_settings()
    local last = json_file.read(settings_store.last_settings_path)
    if not last or type(last.settings) ~= "table" then
        settings_store.load_profile("Default")
        return false
    end
    settings_store.current_profile = settings_store.saved_profiles[last.profile] and last.profile or "Default"
    replace_current_settings(last.settings)
    settings_store.launcher_path = type(last.launcher) == "string" and last.launcher or nil
    if type(last.defaults) == "table" then
        applied_defaults = last.defaults
    end
    return true
end

function settings_store.apply_server_defaults(model_name, lora_model)
    if not default_is_builtin or not model_name then
        return
    end
    local recommended = { model_name = model_name, lora_model = lora_model or "None" }
    local current = settings_store.current_settings
    local untouched = settings_store.current_profile == "Default"
        and current.model_name == applied_defaults.model_name
        and current.lora_model == applied_defaults.lora_model
    for key, value in pairs(recommended) do
        settings_store.saved_profiles["Default"][key] = value
        if untouched then
            current[key] = value
        end
    end
    applied_defaults = recommended
end

function settings_store.save_last_settings()
    return json_file.write(settings_store.last_settings_path, {
        profile = settings_store.current_profile,
        settings = settings_store.current_settings,
        launcher = settings_store.launcher_path,
        defaults = applied_defaults
    })
end

function settings_store.load_profile(name)
    local prof = settings_store.saved_profiles[name]
    if not prof then
        return nil
    end
    settings_store.current_profile = name
    return replace_current_settings(prof)
end

function settings_store.save_profile(name, settings)
    if not name or name == "" then
        return false
    end
    local previous, was_builtin = settings_store.saved_profiles[name], default_is_builtin
    settings_store.saved_profiles[name] = settings_store.normalize_settings(settings)
    default_is_builtin = default_is_builtin and name ~= "Default"
    if not settings_store.save_profiles_to_disk() then
        settings_store.saved_profiles[name] = previous
        default_is_builtin = was_builtin
        return false
    end
    settings_store.current_profile = name
    return true
end

function settings_store.delete_profile(name)
    if name == "Default" then
        return false, "The Default profile cannot be deleted."
    end
    local previous = settings_store.saved_profiles[name]
    if not previous then
        return false, "Profile not found."
    end
    settings_store.saved_profiles[name] = nil
    if not settings_store.save_profiles_to_disk() then
        settings_store.saved_profiles[name] = previous
        return false, "Failed to save profiles."
    end
    return true, nil
end

function settings_store.get_profile_names()
    local names = {}
    local idx = 1
    for k, _ in pairs(settings_store.saved_profiles) do
        names[idx] = k
        idx = idx + 1
    end
    table.sort(names)
    return names
end

return settings_store
