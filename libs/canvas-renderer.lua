local libs_dir = debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]")
local ok, base64 = pcall(dofile, libs_dir .. "/base64.lua")
if not ok or not base64 then
    app.alert("Critical Error: canvas-renderer.lua could not load base64.lua: " .. tostring(base64))
    return nil
end

local canvas_renderer = {}

local function is_sprite_open(sprite)
    for _, open_sprite in ipairs(app.sprites) do
        if open_sprite == sprite then
            return true
        end
    end
    return false
end

local function place_in_active_sprite(image, output_method, label, batch)
    if not app.activeSprite then
        app.command.NewFile({
            width = image.width,
            height = image.height,
            colorMode = ColorMode.RGB
        })
    end

    if not app.activeSprite or app.activeSprite.colorMode ~= ColorMode.RGB then
        app.alert("Error: Active sprite must be in RGB color mode.")
        return false
    end

    local placed = false
    app.transaction("Place Sprite Image", function()
        local layer = app.activeSprite:newLayer()
        layer.name = "Sprite Gen " .. os.date("%H:%M:%S") .. (label and (" " .. label) or "")
        app.activeLayer = layer
        local frame = (output_method == "New Frame") and app.activeSprite:newEmptyFrame() or app.activeFrame
        local cel = app.activeSprite:newCel(layer, frame)
        if not cel then
            return
        end

        local success, err = pcall(function()
            cel.image = image
        end)
        if success then
            placed = true
            if output_method ~= "New Frame" and batch.layer then
                pcall(function() batch.layer.isVisible = false end)
            end
            batch.sprite = app.activeSprite
            batch.layer = layer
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

function canvas_renderer.decode_image(image_data, fallback_w, fallback_h)
    if not image_data or not image_data.base64 then
        app.alert("Error: Empty image payload from server.")
        return nil
    end
    local success, image = pcall(function()
        local decoded = Image(image_data.width or fallback_w, image_data.height or fallback_h, ColorMode.RGB)
        decoded.bytes = base64.decode(image_data.base64)
        return decoded
    end)
    if not success then
        app.alert("Error: Failed to decode image data from server.")
        return nil
    end
    return image
end

function canvas_renderer.place_image(image, output_method, label, batch)
    batch = batch or {}
    local previous = app.activeSprite
    if batch.sprite and batch.sprite ~= previous then
        if not is_sprite_open(batch.sprite) then
            app.alert("The sprite that receives the images was closed.")
            return false
        end
        app.activeSprite = batch.sprite
    end
    local placed = place_in_active_sprite(image, output_method, label, batch)
    if previous and app.activeSprite ~= previous then
        app.activeSprite = previous
    end
    return placed
end

function canvas_renderer.read_palette()
    local sprite = app.activeSprite
    if not sprite then
        return nil, "Open a sprite first, or turn off 'Use sprite palette'."
    end
    local palette, colors, seen = sprite.palettes[1], {}, {}
    for i = 0, #palette - 1 do
        local color = palette:getColor(i)
        local key = color.red * 65536 + color.green * 256 + color.blue
        if color.alpha > 0 and not seen[key] then
            seen[key] = true
            colors[#colors + 1] = { color.red, color.green, color.blue }
        end
    end
    if #colors == 0 then
        return nil, "The sprite palette is empty."
    elseif #colors > 256 then
        return nil, "The sprite palette has more than 256 colors."
    end
    return colors
end

return canvas_renderer
