local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, json_file = pcall(dofile, libs_dir .. "/json-file.lua")
if not ok or not json_file then
    app.alert("Critical Error: history-store.lua could not load json-file.lua: " .. tostring(json_file))
    return nil
end

local history_store = {}

local MAX_ENTRIES = 50
local history_dir = libs_dir .. "/../history"
local index_path = history_dir .. "/history.json"
local file_counter = 0

local function image_path(entry)
    return history_dir .. "/" .. entry.file
end

local function is_valid(entry)
    return type(entry) == "table"
        and type(entry.file) == "string"
        and entry.file:match("^[%w_]+%.png$") ~= nil
        and type(entry.settings) == "table"
end

function history_store.load()
    local decoded, content = json_file.read(index_path)
    if not decoded and content then
        os.remove(index_path .. ".bak")
        os.rename(index_path, index_path .. ".bak")
    end
    local entries = {}
    for _, entry in ipairs(decoded or {}) do
        if is_valid(entry) then
            entries[#entries + 1] = entry
        end
    end
    return entries
end

function history_store.add(image, settings, seed)
    return pcall(function()
        app.fs.makeDirectory(history_dir)
        file_counter = file_counter + 1
        local entry = {
            file = string.format("%d_%04d_%d.png", os.time(), math.random(0, 9999), file_counter),
            time = os.date("%Y-%m-%d %H:%M"),
            settings = {}
        }
        for key, value in pairs(settings) do
            entry.settings[key] = value
        end
        entry.settings.seed = seed

        image:saveAs(image_path(entry))
        local entries = history_store.load()
        table.insert(entries, 1, entry)
        local dropped = {}
        while #entries > MAX_ENTRIES do
            dropped[#dropped + 1] = table.remove(entries)
        end
        if not json_file.write(index_path, entries) then
            os.remove(image_path(entry))
            error("Could not write history.json")
        end
        for _, old in ipairs(dropped) do
            os.remove(image_path(old))
        end
    end)
end

function history_store.open_image(entry)
    local success, image = pcall(function() return Image{ fromFile = image_path(entry) } end)
    return success and image or nil
end

function history_store.clear()
    local entries = history_store.load()
    if not json_file.write_text(index_path, "[]") then
        return false
    end
    for _, entry in ipairs(entries) do
        os.remove(image_path(entry))
    end
    return true
end

return history_store
