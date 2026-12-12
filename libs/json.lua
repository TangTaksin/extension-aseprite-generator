-- Simple JSON library for Lua
-- Optimized O(N) string scanning, fast whitespace/number parsing, and UTF-8 \uXXXX decoding

local json = {}

local escape_map = {
    ["\\"] = "\\\\",
    ['"'] = '\\"',
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
    ["\b"] = "\\b",
    ["\f"] = "\\f"
}

local unescape_map = {
    ['"'] = '"',
    ["\\"] = "\\",
    ["/"] = "/",
    b = "\b",
    f = "\f",
    n = "\n",
    r = "\r",
    t = "\t"
}

-- Helper function to escape strings in a single pass
local function escape_string(str)
    return (string.gsub(str, '[\\"\n\r\t\b\f]', escape_map))
end

-- Convert Unicode codepoint to UTF-8 string
local function codepoint_to_utf8(cp)
    if utf8 and utf8.char then
        return utf8.char(cp)
    end
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 | (cp >> 6), 0x80 | (cp & 0x3F))
    elseif cp < 0x10000 then
        return string.char(0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F))
    else
        return string.char(
            0xF0 | (cp >> 18),
            0x80 | ((cp >> 12) & 0x3F),
            0x80 | ((cp >> 6) & 0x3F),
            0x80 | (cp & 0x3F)
        )
    end
end

-- Helper function to encode value
local function encode_value(value)
    local value_type = type(value)

    if value_type == "nil" then
        return "null"
    elseif value_type == "boolean" then
        return value and "true" or "false"
    elseif value_type == "number" then
        return tostring(value)
    elseif value_type == "string" then
        return '"' .. escape_string(value) .. '"'
    elseif value_type == "table" then
        local is_array = true
        local max_index = 0
        local count = 0

        for k, _ in pairs(value) do
            count = count + 1
            if type(k) == "number" and k > 0 and k == math.floor(k) then
                if k > max_index then
                    max_index = k
                end
            else
                is_array = false
                break
            end
        end

        if is_array and count == max_index then
            local parts = {}
            for i = 1, max_index do
                parts[i] = encode_value(value[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local parts = {}
            local idx = 1
            for k, v in pairs(value) do
                local key = type(k) == "string" and k or tostring(k)
                parts[idx] = '"' .. escape_string(key) .. '":' .. encode_value(v)
                idx = idx + 1
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    else
        error("Cannot encode value of type " .. value_type)
    end
end

function json.encode(value)
    return encode_value(value)
end

-- Skip whitespace using single C-level pattern search
local function skip_whitespace(str, pos)
    local next_pos = string.find(str, "[^ \t\n\r]", pos)
    return next_pos or (#str + 1)
end

-- Parse string in O(N): zero-copy fast path when no escapes (e.g. large Base64 payloads)
local function parse_string(str, pos)
    if string.sub(str, pos, pos) ~= '"' then
        error("Expected '\"' at position " .. pos)
    end

    pos = pos + 1
    local found, _, ch = string.find(str, '(["\\])', pos)
    if not found then
        error("Unterminated string")
    end

    -- Fast path: closing quote found with no escape sequences
    if ch == '"' then
        return string.sub(str, pos, found - 1), found + 1
    end

    local parts = {}
    local idx = 1
    while true do
        if found > pos then
            parts[idx] = string.sub(str, pos, found - 1)
            idx = idx + 1
        end

        if ch == '"' then
            return table.concat(parts), found + 1
        end

        -- Handle backslash escape
        pos = found + 1
        if pos > #str then
            error("Unexpected end of string")
        end

        local esc = string.sub(str, pos, pos)
        local mapped = unescape_map[esc]
        if mapped then
            parts[idx] = mapped
            idx = idx + 1
            pos = pos + 1
        elseif esc == "u" then
            local hex = string.sub(str, pos + 1, pos + 4)
            local cp = tonumber(hex, 16)
            if #hex ~= 4 or not cp then
                error("Invalid unicode escape at position " .. pos)
            end
            pos = pos + 5
            -- Handle UTF-16 surrogate pair if present
            if cp >= 0xD800 and cp <= 0xDBFF and string.sub(str, pos, pos + 1) == "\\u" then
                local low_hex = string.sub(str, pos + 2, pos + 5)
                local low_cp = tonumber(low_hex, 16)
                if #low_hex == 4 and low_cp and low_cp >= 0xDC00 and low_cp <= 0xDFFF then
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (low_cp - 0xDC00)
                    pos = pos + 6
                end
            end
            parts[idx] = codepoint_to_utf8(cp)
            idx = idx + 1
        else
            parts[idx] = esc
            idx = idx + 1
            pos = pos + 1
        end

        found, _, ch = string.find(str, '(["\\])', pos)
        if not found then
            error("Unterminated string")
        end
    end
end

-- Parse number using single anchored pattern match
local function parse_number(str, pos)
    local _, end_pos = string.find(str, "^%-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    if not end_pos then
        error("Invalid number at position " .. pos)
    end
    local num = tonumber(string.sub(str, pos, end_pos))
    if not num then
        error("Invalid number at position " .. pos)
    end
    return num, end_pos + 1
end

local parse_value

local function parse_array(str, pos)
    if string.sub(str, pos, pos) ~= "[" then
        error("Expected '[' at position " .. pos)
    end

    pos = skip_whitespace(str, pos + 1)
    local result = {}

    if pos <= #str and string.sub(str, pos, pos) == "]" then
        return result, pos + 1
    end

    local idx = 1
    while true do
        local value
        value, pos = parse_value(str, pos)
        result[idx] = value
        idx = idx + 1

        pos = skip_whitespace(str, pos)
        if pos > #str then
            error("Unexpected end of array")
        end

        local char = string.sub(str, pos, pos)
        if char == "]" then
            return result, pos + 1
        elseif char == "," then
            pos = skip_whitespace(str, pos + 1)
        else
            error("Expected ',' or ']' at position " .. pos)
        end
    end
end

local function parse_object(str, pos)
    if string.sub(str, pos, pos) ~= "{" then
        error("Expected '{' at position " .. pos)
    end

    pos = skip_whitespace(str, pos + 1)
    local result = {}

    if pos <= #str and string.sub(str, pos, pos) == "}" then
        return result, pos + 1
    end

    while true do
        pos = skip_whitespace(str, pos)
        local key
        key, pos = parse_string(str, pos)

        pos = skip_whitespace(str, pos)
        if pos > #str or string.sub(str, pos, pos) ~= ":" then
            error("Expected ':' at position " .. pos)
        end

        local value
        value, pos = parse_value(str, skip_whitespace(str, pos + 1))
        result[key] = value

        pos = skip_whitespace(str, pos)
        if pos > #str then
            error("Unexpected end of object")
        end

        local char = string.sub(str, pos, pos)
        if char == "}" then
            return result, pos + 1
        elseif char == "," then
            pos = pos + 1
        else
            error("Expected ',' or '}' at position " .. pos)
        end
    end
end

parse_value = function(str, pos)
    pos = skip_whitespace(str, pos)
    if pos > #str then
        error("Unexpected end of input")
    end

    local char = string.sub(str, pos, pos)
    if char == '"' then
        return parse_string(str, pos)
    elseif char == "{" then
        return parse_object(str, pos)
    elseif char == "[" then
        return parse_array(str, pos)
    elseif char == "t" and string.sub(str, pos, pos + 3) == "true" then
        return true, pos + 4
    elseif char == "f" and string.sub(str, pos, pos + 4) == "false" then
        return false, pos + 5
    elseif char == "n" and string.sub(str, pos, pos + 3) == "null" then
        return nil, pos + 4
    elseif char == "-" or string.match(char, "%d") then
        return parse_number(str, pos)
    else
        error("Unexpected character '" .. char .. "' at position " .. pos)
    end
end

function json.decode(str)
    if type(str) ~= "string" then
        error("JSON decode expects a string")
    end

    local value, pos = parse_value(str, 1)
    pos = skip_whitespace(str, pos)

    if pos <= #str then
        error("Extra characters after JSON value")
    end

    return value
end

return json
