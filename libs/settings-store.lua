-- settings-store.lua
-- Manages saving, loading, normalization, and CRUD for user settings profiles

local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, json = pcall(dofile, libs_dir .. "/json.lua")
if not ok or not json then
    app.alert("Critical Error: settings-store.lua could not load json.lua: " .. tostring(json))
    return nil
end

local settings_store = {}

settings_store.profiles_file_path = libs_dir .. "/../sprite_profiles.json"
settings_store.saved_profiles = {}

local DEFAULT_SETTINGS = {
    prompt = "shirosu00, chibi, 1girl, solo, Reze, short dark purple hair, braided side bangs, green eyes, school uniform, playful smile, looking at viewer, super deformed, oversized head, tiny body, pixel art, 16-bit sprite, bomb pin, simple blue background, <lora:shirosu0011:1>, score_8_up, score_7_up, score_anime",
    negative_prompt = "score_6, score_5, score_4, score_3, score_2, score_1, realistic, 3d, blurry, lowres, bad anatomy, extra limbs, extra fingers, text, watermark, duplicate",
    pixel_width = 64,
    pixel_height = 64,
    steps = 25,
    guidance_scale = 7.5,
    colors = 16,
    seed = -1,
    remove_background = false,
    remove_background_threshold = 0.5,
    pixel_snapping = false,
    pixel_size_override = 0.0,
    model_name = "[SDXL] stabilityai/stable-diffusion-xl-base-1.0",
    lora_model = "None",
    lora_strength = 0.8,
    output_method = "New Frame",
    generation_quality = "High (1024x1024)"
}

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

local function read_text_file(path)
    local file = io.open(path, "r")
    if not file then
        return nil
    end
    local content = file:read("*a")
    file:close()
    return content
end

-- Backfill missing fields from DEFAULT_SETTINGS and drop obsolete keys (e.g. use_dithering)
function settings_store.normalize_settings(profile)
    local normalized = deepcopy(DEFAULT_SETTINGS)
    if type(profile) == "table" then
        for k, v in pairs(profile) do
            if k ~= "use_dithering" then
                normalized[k] = deepcopy(v)
            end
        end
    end
    return normalized
end

settings_store.current_settings = deepcopy(DEFAULT_SETTINGS)

function settings_store.load_profiles_from_disk()
    local read_ok, content = pcall(read_text_file, settings_store.profiles_file_path)
    if read_ok and content and content ~= "" then
        local success, decoded = pcall(json.decode, content)
        if success and type(decoded) == "table" then
            local normalized_profiles = {}
            for name, prof in pairs(decoded) do
                normalized_profiles[name] = settings_store.normalize_settings(prof)
            end
            if not normalized_profiles["Default"] then
                normalized_profiles["Default"] = deepcopy(DEFAULT_SETTINGS)
            end
            settings_store.saved_profiles = normalized_profiles
            return
        end
    end

    settings_store.saved_profiles = {
        ["Default"] = deepcopy(DEFAULT_SETTINGS)
    }
end

function settings_store.save_profiles_to_disk()
    -- Encode before opening with "w" so encoding failures never truncate sprite_profiles.json
    local ok, encoded = pcall(json.encode, settings_store.saved_profiles)
    if not ok or type(encoded) ~= "string" then
        alert_error("Error encoding profiles: " .. tostring(encoded))
        return false
    end

    local file = io.open(settings_store.profiles_file_path, "w")
    if not file then
        alert_error("Error: Could not write profiles file.")
        return false
    end

    file:write(encoded)
    file:close()
    return true
end

function settings_store.load_profile(name)
    local prof = settings_store.saved_profiles[name]
    if not prof then
        return nil
    end
    -- Mutate current_settings in-place so existing UI/subdialog table references never go stale
    local normalized = settings_store.normalize_settings(prof)
    local current = settings_store.current_settings
    for k in pairs(current) do
        current[k] = nil
    end
    for k, v in pairs(normalized) do
        current[k] = v
    end
    return current
end

function settings_store.save_profile(name, settings)
    if not name or name == "" then
        return false
    end
    settings_store.saved_profiles[name] = settings_store.normalize_settings(settings)
    return settings_store.save_profiles_to_disk()
end

function settings_store.delete_profile(name)
    if name == "Default" then
        return false, "The Default profile cannot be deleted."
    end
    if not settings_store.saved_profiles[name] then
        return false, "Profile not found."
    end
    settings_store.saved_profiles[name] = nil
    if not settings_store.save_profiles_to_disk() then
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
