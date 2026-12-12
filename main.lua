-- main.lua
-- Extension entry point for Aseprite Sprite Generator
-- Registers the "Aseprite Sprite Generator" command under File > Scripts

local script_path = debug.getinfo(1, "S").source:sub(2)
local script_dir = script_path:match("(.*)[/\\]")

-- Load and display the main Sprite Generator dialog
local function run_sprite_generator()
    local success, result = pcall(dofile, script_dir .. "/local-ui-main.lua")
    if not success then
        app.alert("Error loading Aseprite Sprite Generator: " .. tostring(result))
    end
end

-- Register menu command on extension load
function init(plugin)
    plugin:newCommand{
        id = "AsepriteSpriteGenerator",
        title = "Aseprite Sprite Generator",
        group = "file_scripts",
        onclick = run_sprite_generator
    }
end

-- Extension cleanup hook
function exit(plugin)
end
