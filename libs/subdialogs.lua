local subdialogs = {}

local dialogs = {}

local function close_dialog(key)
    local dlg = dialogs[key]
    if dlg then
        dialogs[key] = nil
        dlg:close()
    end
end

local function open_dialog(key, title)
    close_dialog(key)
    local dlg
    dlg = Dialog{
        title = title,
        onclose = function()
            if dialogs[key] == dlg then
                dialogs[key] = nil
            end
        end
    }
    dialogs[key] = dlg
    return dlg
end

subdialogs.close = close_dialog

function subdialogs.close_all()
    for key, dlg in pairs(dialogs) do
        dialogs[key] = nil
        dlg:close()
    end
end

function subdialogs.with_option(options, value)
    if value == nil or value == "" then
        return options
    end
    local result = {}
    for i, opt in ipairs(options) do
        if opt == value then
            return options
        end
        result[i] = opt
    end
    result[#result + 1] = value
    return result
end

local function build_choices(names, selected, label_of)
    local choices = { labels = {}, names = {}, selected = nil }
    for i, name in ipairs(names) do
        local label = label_of(name)
        if choices.names[label] then
            label = name
        end
        choices.labels[i] = label
        choices.names[label] = name
        if name == selected then
            choices.selected = label
        end
    end
    return choices
end

local function family_label(api_service, name, family)
    if not family then
        return name
    end
    return api_service.clean_name(name) .. " (" .. family .. ")"
end

local function model_choices(api_service, settings)
    local selected = api_service.match_option(api_service.available_models, settings.model_name)
    return build_choices(subdialogs.with_option(api_service.available_models, selected), selected, function(name)
        return family_label(api_service, name, api_service.model_families[name])
    end)
end

local FIT_ORDER = { match = 1, maybe = 2, mismatch = 3 }

local function lora_choices(api_service, settings)
    local selected = api_service.match_option(api_service.available_loras, settings.lora_model or "None")
    local entries = {}
    for i, name in ipairs(subdialogs.with_option(api_service.available_loras, selected)) do
        local fit = api_service.lora_fit(name, settings.model_name)
        entries[i] = { name = name, fit = fit, index = i, order = name == "None" and 0 or FIT_ORDER[fit] }
    end
    table.sort(entries, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.index < b.index
    end)

    local names, fits = {}, {}
    for i, entry in ipairs(entries) do
        names[i] = entry.name
        fits[entry.name] = entry.fit
    end
    return build_choices(names, selected, function(name)
        local label = family_label(api_service, name, api_service.lora_families[name])
        return fits[name] == "mismatch" and ("! " .. label) or label
    end)
end

local function to_percent(value)
    return math.floor(value * 100 + 0.5)
end

function subdialogs.open_settings_dialog(ctx)
    local settings = ctx.current_settings
    local api_service = ctx.api_service
    local dlg = open_dialog("settings", "Settings")
    local syncing = false

    local models = model_choices(api_service, settings)
    local loras = lora_choices(api_service, settings)

    local function refresh_choices()
        models = model_choices(api_service, settings)
        loras = lora_choices(api_service, settings)
        syncing = true
        pcall(function()
            dlg:modify{ id = "model_name", options = models.labels, option = models.selected }
            dlg:modify{ id = "lora", options = loras.labels, option = loras.selected }
        end)
        syncing = false
    end

    dlg:separator{ text = "Model" }
    dlg:combobox{
        id = "model_name",
        label = "Checkpoint:",
        options = models.labels,
        option = models.selected,
        onchange = function()
            if syncing then return end
            settings.model_name = models.names[dlg.data.model_name] or settings.model_name
            refresh_choices()
            ctx.on_change()
        end
    }
    dlg:combobox{
        id = "lora",
        label = "LoRA:",
        options = loras.labels,
        option = loras.selected,
        onchange = function()
            if syncing then return end
            settings.lora_model = loras.names[dlg.data.lora] or settings.lora_model
            ctx.on_change()
        end
    }
    dlg:slider{
        id = "lora_strength",
        label = "LoRA Strength %:",
        min = 0,
        max = 200,
        value = to_percent(settings.lora_strength),
        onchange = function()
            settings.lora_strength = dlg.data.lora_strength / 100
            ctx.on_change()
        end
    }
    dlg:label{ text = "LoRAs marked ! were made for another model type" }
    dlg:button{
        text = "Refresh Lists",
        onclick = function()
            ctx.on_status("Refreshing model lists...")
            api_service.fetch_models_and_loras(function()
                ctx.on_status(api_service.is_online and "Model lists refreshed" or "Server is not running")
                if dialogs.settings ~= dlg then return end
                refresh_choices()
                ctx.on_change()
            end)
        end
    }

    dlg:separator{ text = "Generation" }
    dlg:combobox{
        id = "quality",
        label = "Quality:",
        options = subdialogs.with_option(api_service.quality_options, settings.generation_quality),
        option = settings.generation_quality,
        onchange = function() settings.generation_quality = dlg.data.quality end
    }
    dlg:slider{
        id = "steps",
        label = "Steps:",
        min = 1,
        max = 100,
        value = math.floor(settings.steps),
        onchange = function() settings.steps = dlg.data.steps end
    }
    dlg:number{
        id = "cfg",
        label = "CFG Scale:",
        text = string.format("%.1f", settings.guidance_scale),
        decimals = 1,
        onchange = function() settings.guidance_scale = tonumber(dlg.data.cfg) or settings.guidance_scale end
    }

    dlg:check{
        id = "fast_cfg",
        text = "Faster (small quality change)",
        selected = settings.fast_cfg and true or false,
        onclick = function() settings.fast_cfg = dlg.data.fast_cfg end
    }

    dlg:separator{ text = "Output" }
    dlg:combobox{
        id = "output_method",
        label = "Place In:",
        options = { "New Frame", "New Layer" },
        option = settings.output_method or "New Frame",
        onchange = function() settings.output_method = dlg.data.output_method end
    }
    dlg:slider{
        id = "bg_threshold",
        label = "BG Threshold %:",
        min = 10,
        max = 90,
        value = to_percent(settings.remove_background_threshold),
        onchange = function() settings.remove_background_threshold = dlg.data.bg_threshold / 100 end
    }

    dlg:separator{}
    dlg:button{ text = "Close", onclick = function() close_dialog("settings") end }
    dlg:show{ wait = false }
end

function subdialogs.open_save_profile_dialog(default_name, on_save)
    local dlg = Dialog("Save Profile As")
    dlg:entry{ id = "name", label = "Name:", text = default_name, focus = true }
    dlg:button{
        text = "Save",
        onclick = function()
            local name = (dlg.data.name or ""):match("^%s*(.-)%s*$")
            if name == "" then
                app.alert("Profile name cannot be empty.")
            elseif on_save(name) then
                dlg:close()
            end
        end
    }
    dlg:button{ text = "Cancel" }
    dlg:show()
end

function subdialogs.confirm(title, message, action_text)
    local confirmed = false
    local dlg = Dialog(title)
    dlg:label{ text = message }
    dlg:button{
        text = action_text,
        onclick = function()
            confirmed = true
            dlg:close()
        end
    }
    dlg:button{ text = "Cancel", focus = true }
    dlg:show()
    return confirmed
end

function subdialogs.open_prompt_helper_dialog(ctx)
    local dlg = open_dialog("prompt_helper", "Prompt Helper")
    local helper = ctx.prompt_helper
    local subjects = helper.subject_names()

    dlg:combobox{ id = "subject", label = "Type:", options = subjects, option = subjects[1] }
    dlg:entry{ id = "description", label = "Describe:", text = "", focus = true }
    dlg:label{ text = "Example: female knight, red cape, silver armor" }
    dlg:newrow()
    dlg:label{ text = "Quality tags follow the selected model." }
    dlg:separator{}
    dlg:button{
        text = "Replace Prompt",
        onclick = function()
            local description = dlg.data.description or ""
            if description:match("^[%s,]*$") then
                app.alert("Describe what to draw first.")
                return
            end
            ctx.on_apply(helper.build(dlg.data.subject, description, ctx.model_family()))
            ctx.on_status("Prompt replaced")
        end
    }
    dlg:button{
        text = "Add Quality Tags",
        onclick = function()
            if not helper.has_quality_tags(ctx.model_family()) then
                app.alert("There are no special quality tags for this model type.")
                return
            end
            local settings = ctx.current_settings
            ctx.on_apply(helper.add_quality_tags(settings.prompt, settings.negative_prompt, ctx.model_family()))
            ctx.on_status("Quality tags added")
        end
    }
    dlg:button{ text = "Close", onclick = function() close_dialog("prompt_helper") end }
    dlg:show{ wait = false }
end

local PREVIEW_SIZE = 128

local function paint_preview(gc, image)
    gc.color = Color{ r = 48, g = 50, b = 58, a = 255 }
    gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
    if not image then return end
    local scale = math.min(gc.width / image.width, gc.height / image.height)
    local w, h = math.floor(image.width * scale), math.floor(image.height * scale)
    gc:drawImage(
        image,
        Rectangle(0, 0, image.width, image.height),
        Rectangle((gc.width - w) // 2, (gc.height - h) // 2, w, h)
    )
end

function subdialogs.open_history_dialog(ctx)
    local store = ctx.history_store
    local entries = store.load()
    if #entries == 0 then
        app.alert("No images yet. Finished images are kept here.")
        return
    end

    local dlg = open_dialog("history", "History")
    local index = 1
    local image = store.open_image(entries[1])

    local function texts()
        local settings = entries[index].settings
        return {
            position = string.format("%d of %d", index, #entries),
            time = tostring(entries[index].time or ""),
            seed = ctx.format_seed(settings.seed),
            prompt = ctx.shorten(settings.prompt, 40),
            model = ctx.display_name(settings.model_name, 32),
            lora = ctx.display_name(settings.lora_model or "None", 32)
        }
    end

    local function show(new_index)
        index = new_index
        image = store.open_image(entries[index])
        for id, text in pairs(texts()) do
            dlg:modify{ id = id, text = text }
        end
        dlg:modify{ id = "newer", enabled = index > 1 }
        dlg:modify{ id = "older", enabled = index < #entries }
        dlg:modify{ id = "place", enabled = image ~= nil }
        if ctx.has_canvas(dlg) then
            dlg:repaint()
        end
    end

    if ctx.has_canvas(dlg) then
        dlg:canvas{
            id = "preview",
            width = PREVIEW_SIZE,
            height = PREVIEW_SIZE,
            onpaint = function(ev) paint_preview(ev.context, image) end
        }
    end
    local initial = texts()
    dlg:button{ id = "newer", text = "< Newer", enabled = false, onclick = function() show(index - 1) end }
    dlg:button{ id = "older", text = "Older >", enabled = #entries > 1, onclick = function() show(index + 1) end }
    dlg:label{ id = "position", label = "Image:", text = initial.position }
    dlg:label{ id = "time", label = "Made:", text = initial.time }
    dlg:label{ id = "seed", label = "Seed:", text = initial.seed }
    dlg:label{ id = "prompt", label = "Prompt:", text = initial.prompt }
    dlg:label{ id = "model", label = "Model:", text = initial.model }
    dlg:label{ id = "lora", label = "LoRA:", text = initial.lora }
    dlg:separator{}
    dlg:button{ text = "Use Settings", onclick = function() ctx.on_use(entries[index]) end }
    dlg:button{
        id = "place",
        text = "Place Image",
        enabled = image ~= nil,
        onclick = function() ctx.on_place(entries[index], image) end
    }
    dlg:newrow()
    dlg:button{
        text = "Clear All...",
        onclick = function()
            if not subdialogs.confirm("Clear History", "Delete all saved images?", "Delete") then return end
            if store.clear() then
                close_dialog("history")
                ctx.on_status("History cleared")
            else
                app.alert("Could not clear the history.")
            end
        end
    }
    dlg:button{ text = "Close", onclick = function() close_dialog("history") end }
    dlg:show{ wait = false }
end

return subdialogs
