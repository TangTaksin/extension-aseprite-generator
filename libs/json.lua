local json = {}

local MAX_DEPTH = 200

local SHORT_ESCAPES = {
    ['"'] = [[\"]], ["\\"] = [[\\]],
    ["\b"] = [[\b]], ["\f"] = [[\f]], ["\n"] = [[\n]], ["\r"] = [[\r]], ["\t"] = [[\t]]
}

local function quote(text)
    return '"' .. text:gsub('[%c"\\]', function(char)
        return SHORT_ESCAPES[char] or string.format([[\u%04x]], char:byte())
    end) .. '"'
end

local function number_to_json(number)
    if number ~= number or number == math.huge or number == -math.huge then
        error("JSON cannot store " .. tostring(number), 0)
    end
    if math.type(number) == "integer" then
        return tostring(number)
    end
    local short = string.format("%.14g", number)
    return tonumber(short) == number and short or string.format("%.17g", number)
end

local to_json

local function table_to_json(tbl, depth)
    if depth > MAX_DEPTH then
        error("JSON data is nested too deeply", 0)
    end
    local out, key_count = {}, 0
    for _ in pairs(tbl) do
        key_count = key_count + 1
    end
    if key_count == #tbl then
        for i = 1, key_count do
            out[i] = to_json(tbl[i], depth)
        end
        return "[" .. table.concat(out, ",") .. "]"
    end
    for key, value in pairs(tbl) do
        out[#out + 1] = quote(tostring(key)) .. ":" .. to_json(value, depth)
    end
    return "{" .. table.concat(out, ",") .. "}"
end

function to_json(value, depth)
    local kind = type(value)
    if kind == "string" then return quote(value) end
    if kind == "number" then return number_to_json(value) end
    if kind == "table" then return table_to_json(value, depth + 1) end
    if kind == "boolean" or kind == "nil" then return value == nil and "null" or tostring(value) end
    error("JSON cannot store a " .. kind, 0)
end

function json.encode(value)
    return to_json(value, 0)
end

local ESCAPED = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
local LITERALS = { ["true"] = true, ["false"] = false }

local function fail(what, at)
    error(string.format("Invalid JSON: %s at character %d", what, at), 0)
end

local function next_token(text, at)
    at = text:find("[^ \t\r\n]", at) or #text + 1
    return at, text:sub(at, at)
end

local function read_unicode_escape(text, at)
    local hex = text:match("^%x%x%x%x", at)
    if not hex then fail("bad \\u escape", at) end
    local code = tonumber(hex, 16)
    at = at + 4
    if code >= 0xD800 and code < 0xDC00 then
        local low = text:match("^\\u([dD][c-fC-F]%x%x)", at)
        if low then
            return utf8.char(0x10000 + (code - 0xD800) * 0x400 + tonumber(low, 16) - 0xDC00), at + 6
        end
    end
    if code >= 0xD800 and code < 0xE000 then
        code = 0xFFFD
    end
    return utf8.char(code), at
end

local function read_string(text, at)
    local stop = text:find('["\\]', at)
    if stop and text:byte(stop) == 34 then
        return text:sub(at, stop - 1), stop + 1
    end
    local pieces = {}
    while stop do
        pieces[#pieces + 1] = text:sub(at, stop - 1)
        if text:byte(stop) == 34 then
            return table.concat(pieces), stop + 1
        end
        local code = text:sub(stop + 1, stop + 1)
        if code == "u" then
            pieces[#pieces + 1], at = read_unicode_escape(text, stop + 2)
        elseif ESCAPED[code] then
            pieces[#pieces + 1], at = ESCAPED[code], stop + 2
        else
            fail("unknown escape", stop)
        end
        stop = text:find('["\\]', at)
    end
    fail("text without a closing quote", at)
end

local function read_number(text, at)
    local token = text:match("^-?%d[%d.eE+-]*", at)
    local digits = token and token:match("^-?(%d+)")
    local rest = digits and token:sub(#token:match("^-?%d+") + 1)
    local valid = digits and (digits == "0" or digits:sub(1, 1) ~= "0")
        and (rest == "" or rest:match("^%.%d+$") or rest:match("^[eE][+-]?%d+$") or rest:match("^%.%d+[eE][+-]?%d+$"))
    if not valid then fail("bad number", at) end
    return tonumber(token), at + #token
end

local read_value

local function read_items(text, at, closer, read_item)
    local char
    at, char = next_token(text, at)
    if char == closer then return at + 1 end
    while true do
        at, char = next_token(text, read_item(at))
        if char == closer then return at + 1 end
        if char ~= "," then fail("expected ',' or '" .. closer .. "'", at) end
        at = at + 1
    end
end

local function read_list(text, at, depth)
    local list, count = {}, 0
    at = read_items(text, at, "]", function(item_at)
        count = count + 1
        local value, after = read_value(text, item_at, depth)
        list[count] = value
        return after
    end)
    return list, at
end

local function read_object(text, at, depth)
    local object = {}
    at = read_items(text, at, "}", function(item_at)
        local key, char
        item_at, char = next_token(text, item_at)
        if char ~= '"' then fail("expected a name in quotes", item_at) end
        key, item_at = read_string(text, item_at + 1)
        item_at, char = next_token(text, item_at)
        if char ~= ":" then fail("expected ':'", item_at) end
        local value, after = read_value(text, item_at + 1, depth)
        object[key] = value
        return after
    end)
    return object, at
end

function read_value(text, at, depth)
    local char
    at, char = next_token(text, at)
    if char == '"' then return read_string(text, at + 1) end
    if char == "{" or char == "[" then
        if depth >= MAX_DEPTH then fail("nested too deeply", at) end
        return (char == "{" and read_object or read_list)(text, at + 1, depth + 1)
    end
    local word = text:match("^%a+", at)
    if word == "null" then return nil, at + 4 end
    if LITERALS[word] ~= nil then return LITERALS[word], at + #word end
    if char == "" then fail("unexpected end", at) end
    return read_number(text, at)
end

function json.decode(text)
    if type(text) ~= "string" then
        error("json.decode expects a string", 0)
    end
    local value, at = read_value(text, 1, 0)
    local char
    at, char = next_token(text, at)
    if char ~= "" then fail("unexpected text after the data", at) end
    return value
end

return json
