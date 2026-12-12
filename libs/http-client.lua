-- http-client.lua
-- Async HTTP client using background curl + Timer polling
-- Non-blocking: Aseprite UI stays responsive during all requests
-- Supports active task handles with cancellation capabilities

local script_path = debug.getinfo(1, "S").source:sub(2)
local script_dir = script_path:match("(.*)[/\\]")

local ok, json = pcall(dofile, script_dir .. "/json.lua")
if not ok or not json then
    app.alert("Critical Error: http-client.lua could not load json.lua: " .. tostring(json))
    return nil
end

local http_client = {}

-- =====================================
-- Temp File & Shell Helpers
-- =====================================
local PATH_SEP = package.config:sub(1, 1)
local raw_temp_dir = os.getenv("TEMP") or os.getenv("TMP") or os.getenv("USERPROFILE") or "."
local TEMP_PREFIX = (raw_temp_dir:sub(-1) == PATH_SEP) and raw_temp_dir or (raw_temp_dir .. PATH_SEP)
local temp_counter = 0

local function create_temp_filename()
    temp_counter = temp_counter + 1
    return TEMP_PREFIX .. string.format("aseprite_sprite_%d_%d_%d.tmp", os.time(), math.random(1000, 9999), temp_counter)
end

local function write_file(filename, content)
    local file = io.open(filename, "wb")
    if file then
        file:write(content)
        file:close()
        return true
    end
    return false
end

local function read_file(filename)
    local file = io.open(filename, "rb")
    if file then
        local content = file:read("*a")
        file:close()
        return content
    end
    return nil
end

local function remove_file(filename)
    if filename then pcall(os.remove, filename) end
end

local function file_exists(filename)
    if app and app.fs and app.fs.isFile then
        return app.fs.isFile(filename)
    end
    local file = io.open(filename, "r")
    if file then
        file:close()
        return true
    end
    return false
end

local function launch_bat_async(bat_file, bat_content)
    if not write_file(bat_file, bat_content) then
        return false, nil
    end

    -- Launch via WScript.Shell.Run(..., 0, False) so child process is hidden & fully detached from parent pipes
    local vbs_file = bat_file .. ".vbs"
    local escaped_bat = bat_file:gsub('"', '""')
    local vbs_content = string.format(
        'CreateObject("WScript.Shell").Run "cmd /c call ""%s""", 0, False\r\n',
        escaped_bat
    )
    if write_file(vbs_file, vbs_content) then
        local ok = os.execute('wscript.exe //nologo "' .. vbs_file .. '"')
        if ok then
            return true, vbs_file
        end
        remove_file(vbs_file)
    end

    os.execute('start "" /b cmd /c call "' .. bat_file .. '"')
    return true, nil
end

-- =====================================
-- Async Curl Execution with Handle
-- =====================================

local function exec_curl_async(curl_cmd, output_file, callback, extra_cleanup, poll_interval, max_wait)
    poll_interval = poll_interval or 0.5
    max_wait = max_wait or 660

    local done_file = output_file .. ".done"
    local bat_file = output_file .. ".bat"
    local vbs_file = nil

    local handle = {
        cancelled = false,
        completed = false,
        timer = nil
    }

    local function cleanup()
        remove_file(output_file)
        remove_file(done_file)
        remove_file(bat_file)
        remove_file(vbs_file)
        if extra_cleanup then
            for _, f in ipairs(extra_cleanup) do remove_file(f) end
        end
    end

    local function finish(result, err)
        if handle.completed or handle.cancelled then
            cleanup()
            return
        end
        handle.completed = true
        handle.timer = nil
        cleanup()
        if callback then
            callback(result, err)
        end
    end

    function handle:cancel()
        if self.cancelled or self.completed then return end
        self.cancelled = true
        if self.timer then
            self.timer:stop()
            self.timer = nil
        end
        cleanup()
    end

    -- Write a batch script: run curl, then create a sentinel file
    local bat_content = string.format(
        '@%s\r\n@echo.>"%s"\r\n',
        curl_cmd, done_file
    )

    local launched, launched_vbs = launch_bat_async(bat_file, bat_content)
    vbs_file = launched_vbs
    if not launched then
        finish(nil, "Cannot create batch script")
        return handle
    end

    -- Poll for sentinel file (stop timer during each tick to prevent re-entrancy on modal Security prompts)
    local poll_start = os.time()
    local poll_timer
    poll_timer = Timer {
        interval = poll_interval,
        ontick = function()
            poll_timer:stop()

            if handle.cancelled then
                cleanup()
                return
            end

            -- Safety timeout: give up if curl never finishes
            if (os.time() - poll_start) > max_wait then
                finish(nil, "Request timed out")
                return
            end

            local check_ok, is_done = pcall(file_exists, done_file)
            if not check_ok then
                finish(nil, "File access denied")
                return
            end

            -- Sentinel not yet created — resume polling
            if not is_done then
                if not handle.cancelled then
                    poll_timer:start()
                end
                return
            end

            -- Curl finished — read result before finish() removes temp files
            local read_ok, content = pcall(read_file, output_file)
            if not read_ok then
                finish(nil, "File read access denied")
                return
            end

            if content and content ~= "" then
                local success, parsed = pcall(json.decode, content)
                if success then
                    finish(parsed, nil)
                else
                    finish(nil, "Failed to parse JSON: " .. tostring(parsed))
                end
            else
                finish(nil, "Empty or no response from server")
            end
        end
    }

    handle.timer = poll_timer
    poll_timer:start()
    return handle
end

-- =====================================
-- Public API
-- =====================================
local CURL_BASE = "curl.exe -s -k"
local CURL_JSON_POST = '-X POST -H "Content-Type: application/json"'

-- HTTP GET (async, non-blocking)
function http_client.get(url, callback)
    local temp_file = create_temp_filename()
    local curl_cmd = string.format(
        '%s --connect-timeout 2 --max-time 6 "%s" > "%s" 2>nul',
        CURL_BASE, url, temp_file
    )
    return exec_curl_async(curl_cmd, temp_file, callback, nil, 0.1, 10)
end

-- HTTP POST (async, non-blocking) with cancelable handle
function http_client.post(url, data, callback)
    local temp_file = create_temp_filename()
    local json_data = json.encode(data or {})
    local data_file = create_temp_filename()

    if not write_file(data_file, json_data) then
        if callback then callback(nil, "Cannot create request data file") end
        return nil
    end

    local curl_cmd = string.format(
        '%s --connect-timeout 10 --max-time 600 %s -d @"%s" "%s" > "%s" 2>nul',
        CURL_BASE, CURL_JSON_POST, data_file, url, temp_file
    )
    return exec_curl_async(curl_cmd, temp_file, callback, {data_file}, 0.5, 660)
end

-- Fire-and-forget POST via self-cleaning batch script (safe with %TEMP% spaces)
function http_client.fire_and_forget_post(url, data)
    local json_data = json.encode(data or {})
    local data_file = create_temp_filename()
    if not write_file(data_file, json_data) then
        return
    end
    local bat_file = data_file .. ".bat"
    local vbs_file = bat_file .. ".vbs"
    local bat_content = string.format(
        '@%s --connect-timeout 3 --max-time 5 %s -d @"%s" "%s" >nul 2>&1\r\n@del /f /q "%s" >nul 2>&1\r\n@del /f /q "%s" >nul 2>&1\r\n@del /f /q "%%~f0" >nul 2>&1\r\n',
        CURL_BASE, CURL_JSON_POST, data_file, url, data_file, vbs_file
    )
    local launched = launch_bat_async(bat_file, bat_content)
    if not launched then
        remove_file(data_file)
    end
end

return http_client
