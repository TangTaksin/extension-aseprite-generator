-- libs/canvas-renderer.lua
-- Manages Aseprite Canvas, Layers, Cels, and Pixel Drawing
-- Encapsulates atomic transactions, frame/layer creation, and Base64 byte transfer

local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, default_base64 = pcall(dofile, libs_dir .. "/base64.lua")
if not ok or not default_base64 then
    app.alert("Critical Error: canvas-renderer.lua could not load base64.lua: " .. tostring(default_base64))
    return nil
end

local canvas_renderer = {}

function canvas_renderer.place_image(image_data, output_method, target_w, target_h, base64_lib)
    if not image_data or not image_data.base64 then
        app.alert("Error: Empty image payload from server.")
        return false
    end

    -- Decode before touching Aseprite layers/frames so decoding errors leave canvas untouched
    local decoder = base64_lib or default_base64
    local decode_success, pixel_data = pcall(decoder.decode, image_data.base64)
    if not decode_success or not pixel_data then
        app.alert("Error: Failed to decode image data from server.")
        return false
    end

    local image_mode = ColorMode.RGB

    -- Create new sprite file if no sprite is currently open
    if not app.activeSprite then
        app.command.NewFile({
            width = target_w,
            height = target_h,
            colorMode = image_mode
        })
    end

    if not app.activeSprite or app.activeSprite.colorMode ~= image_mode then
        app.alert("Error: Active sprite must be in RGB color mode.")
        return false
    end

    local placed = false
    app.transaction("Place Sprite Image", function()
        local layer = app.activeSprite:newLayer({
            name = "Sprite Gen " .. os.date("%H:%M:%S"),
            colorMode = image_mode
        })
        app.activeLayer = layer
        local frame = (output_method == "New Frame") and app.activeSprite:newEmptyFrame() or app.activeFrame
        local cel = app.activeSprite:newCel(layer, frame)
        if not cel then
            return
        end

        local success, err = pcall(function()
            local im = Image(target_w, target_h, image_mode)
            im.bytes = pixel_data
            cel.image = im
        end)
        if success then
            placed = true
        else
            print("Error placing image: " .. tostring(err))
        end
    end)

    if not placed then
        app.alert("Error: Could not place sprite image on canvas.")
        return false
    end

    app.refresh()
    return true
end

return canvas_renderer
