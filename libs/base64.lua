local base64 = {}

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local b64_byte_inverse = {}
for i = 1, #b64chars do
    local ch = b64chars:sub(i, i)
    b64_byte_inverse[string.byte(ch)] = i - 1
end

function base64.decode(data)
    if not data or data == "" then
        return ""
    end

    if app and app.base64Decode then
        local success, result = pcall(app.base64Decode, data)
        if success and result then
            return result
        end
    end

    data = data:gsub("[ \t\r\n]+", "")
    local padding = 0
    if data:sub(-2) == "==" then
        padding = 2
        data = data:sub(1, -3)
    elseif data:sub(-1) == "=" then
        padding = 1
        data = data:sub(1, -2)
    end

    local out = {}
    local k = 1
    local len = #data
    local i = 1

    while i <= len do
        local c1, c2, c3, c4 = string.byte(data, i, i + 3)
        local n1 = c1 and (b64_byte_inverse[c1] or 0) or 0
        local n2 = c2 and (b64_byte_inverse[c2] or 0) or 0
        local n3 = c3 and (b64_byte_inverse[c3] or 0) or 0
        local n4 = c4 and (b64_byte_inverse[c4] or 0) or 0

        local bitmap = (n1 << 18) + (n2 << 12) + (n3 << 6) + n4

        out[k] = string.char((bitmap >> 16) & 255)
        k = k + 1
        if i + 2 <= len or padding < 2 then
            out[k] = string.char((bitmap >> 8) & 255)
            k = k + 1
        end
        if i + 3 <= len or padding < 1 then
            out[k] = string.char(bitmap & 255)
            k = k + 1
        end

        i = i + 4
    end

    return table.concat(out)
end

return base64
