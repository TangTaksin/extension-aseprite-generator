local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, json = pcall(dofile, libs_dir .. "/json.lua")
if not ok or not json then
    app.alert("Critical Error: json-file.lua could not load json.lua: " .. tostring(json))
    return nil
end

local json_file = {}

function json_file.write_text(path, content)
    local file = io.open(path, "w")
    if not file then
        return false
    end
    local written = file:write(content)
    file:close()
    return written ~= nil
end

function json_file.read(path)
    local file = io.open(path, "r")
    if not file then
        return nil, nil
    end
    local content = file:read("*a")
    file:close()
    if not content or content == "" then
        return nil, nil
    end
    local success, decoded = pcall(json.decode, content)
    if success and type(decoded) == "table" then
        return decoded, content
    end
    return nil, content
end

function json_file.write(path, value)
    local success, encoded = pcall(json.encode, value)
    if not success or type(encoded) ~= "string" then
        return false
    end
    return json_file.write_text(path, encoded)
end

return json_file
