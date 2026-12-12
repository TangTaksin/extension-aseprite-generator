-- libs/subdialogs.lua
-- Manages auxiliary pop-up dialogs: Advanced Settings, Model Selection, and Sprite Profiles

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

function subdialogs.close_all()
    for key, dlg in pairs(dialogs) do
        dialogs[key] = nil
        if dlg then
            dlg:close()
        end
    end
end

local function sync_model_and_lora(current_settings, api_service)
    local selected_model, model_updated = api_service.match_option(
        api_service.available_models, current_settings.model_name
    )
    if model_updated then
        current_settings.model_name = selected_model
    end

    local selected_lora, lora_updated = api_service.match_option(
        api_service.available_loras, current_settings.lora_model
    )
    if lora_updated then
        current_settings.lora_model = selected_lora
    end

    return selected_model, selected_lora
end

local function format_strength(val)
    return string.format("Value: %.2f", val or 0.8)
end

-- =====================================
-- Advanced Settings Dialog
-- =====================================
function subdialogs.open_advanced_dialog(ctx)
    local current_settings = ctx.current_settings
    local adv = open_dialog("advanced", "Advanced Pixel Settings")

    adv:separator{ text = "Diffusion Parameters" }
    adv:number{
        id = "cfg",
        label = "CFG Scale:",
        text = string.format("%.1f", current_settings.guidance_scale or 7.5),
        decimals = 1,
        onchange = function()
            current_settings.guidance_scale = tonumber(adv.data.cfg) or 7.5
        end
    }
    adv:slider{
        id = "steps",
        label = "Steps:",
        min = 1,
        max = 100,
        value = current_settings.steps or 25,
        onchange = function()
            current_settings.steps = adv.data.steps
        end
    }
    adv:separator{ text = "Background Removal" }
    adv:slider{
        id = "bg_threshold",
        label = "BG Remove Threshold:",
        min = 10,
        max = 90,
        value = math.floor((current_settings.remove_background_threshold or 0.5) * 100),
        onchange = function()
            current_settings.remove_background_threshold = adv.data.bg_threshold / 100
        end
    }
    adv:separator{ text = "Pixel Snapping" }
    adv:check{
        id = "pixel_snapping",
        text = "Enable Pixel Snapping (Align grid)",
        selected = current_settings.pixel_snapping and true or false,
        onclick = function()
            current_settings.pixel_snapping = adv.data.pixel_snapping
            adv:modify{ id = "pixel_size_val", enabled = adv.data.pixel_snapping }
        end
    }
    adv:number{
        id = "pixel_size_val",
        label = "Pixel Size Override (0 for Auto):",
        text = string.format("%.1f", current_settings.pixel_size_override or 0.0),
        decimals = 1,
        enabled = current_settings.pixel_snapping and true or false,
        onchange = function()
            current_settings.pixel_size_override = tonumber(adv.data.pixel_size_val) or 0.0
        end
    }
    adv:separator{ text = "Canvas Output" }
    adv:combobox{
        id = "out",
        label = "Target:",
        options = { "New Frame", "New Layer" },
        option = current_settings.output_method or "New Frame",
        onchange = function()
            current_settings.output_method = adv.data.out
        end
    }
    adv:separator{}
    adv:button{
        text = "Close",
        onclick = function()
            close_dialog("advanced")
        end
    }
    adv:show{ wait = false }
end

-- =====================================
-- Model Selection Dialog
-- =====================================
function subdialogs.open_model_dialog(ctx)
    local current_settings = ctx.current_settings
    local api_service = ctx.api_service
    local mdl = open_dialog("model", "Model Settings")

    local selected_model, selected_lora = sync_model_and_lora(current_settings, api_service)

    mdl:separator{ text = "Model" }
    mdl:combobox{
        id = "model_name",
        label = "Checkpoint:",
        options = api_service.available_models,
        option = selected_model,
        onchange = function()
            current_settings.model_name = mdl.data.model_name
            api_service.server_status = "Ready -- " .. current_settings.model_name
            if ctx.update_status then
                ctx.update_status()
            end
        end
    }
    mdl:combobox{
        id = "quality",
        label = "Render Quality:",
        options = api_service.quality_options,
        option = current_settings.generation_quality,
        onchange = function()
            current_settings.generation_quality = mdl.data.quality
        end
    }
    mdl:separator{ text = "LoRA" }
    mdl:combobox{
        id = "lora",
        label = "LoRA Model:",
        options = api_service.available_loras,
        option = selected_lora,
        onchange = function()
            current_settings.lora_model = mdl.data.lora
        end
    }
    mdl:slider{
        id = "lora_str",
        label = "Strength:",
        min = 0,
        max = 200,
        value = math.floor((current_settings.lora_strength or 0.8) * 100),
        onchange = function()
            current_settings.lora_strength = mdl.data.lora_str / 100
            mdl:modify{ id = "str_val", text = format_strength(current_settings.lora_strength) }
        end
    }
    mdl:label{ id = "str_val", text = format_strength(current_settings.lora_strength) }
    mdl:separator{}
    mdl:button{
        id = "refresh_btn",
        text = "Refresh Lists",
        onclick = function()
            api_service.fetch_models_and_loras(function()
                if dialogs.model == mdl then
                    local new_model, new_lora = sync_model_and_lora(current_settings, api_service)
                    mdl:modify{ id = "model_name", options = api_service.available_models, option = new_model }
                    mdl:modify{ id = "lora", options = api_service.available_loras, option = new_lora }
                    if ctx.update_status then
                        ctx.update_status()
                    end
                    app.alert("Models and LoRAs lists refreshed from server!")
                end
            end)
        end
    }
    mdl:button{
        text = "Close",
        onclick = function()
            close_dialog("model")
        end
    }
    mdl:show{ wait = false }
end

local function open_save_profile_dialog(default_name, settings_store, on_saved)
    local save_dlg = Dialog("Save Profile")
    save_dlg:entry{ id = "p_name", label = "Name:", text = default_name }
    save_dlg:button{
        text = "Save",
        onclick = function()
            local new_name = (save_dlg.data.p_name or ""):match("^%s*(.-)%s*$")
            if new_name == "" then
                app.alert("Profile name cannot be empty.")
                return
            end
            if settings_store.save_profile(new_name, settings_store.current_settings) then
                app.alert("Saved: " .. new_name)
                save_dlg:close()
                if on_saved then
                    on_saved(new_name)
                end
            end
        end
    }
    save_dlg:button{ text = "Cancel" }
    save_dlg:show()
end

-- =====================================
-- Profiles Management Dialog
-- =====================================
function subdialogs.open_profiles_dialog(ctx)
    local settings_store = ctx.settings_store
    local names = settings_store.get_profile_names()
    local selected_profile = names[1] or "Default"
    local p_dlg = open_dialog("profiles", "Manage Profiles")

    local function refresh_profile_list(preferred_name)
        names = settings_store.get_profile_names()
        if preferred_name and settings_store.saved_profiles[preferred_name] then
            selected_profile = preferred_name
        else
            selected_profile = names[1] or "Default"
        end
        p_dlg:modify{ id = "profile_select", options = names, option = selected_profile }
    end

    p_dlg:separator{ text = "Load Profile" }
    p_dlg:combobox{
        id = "profile_select",
        label = "Profile:",
        options = names,
        option = selected_profile,
        onchange = function()
            selected_profile = p_dlg.data.profile_select
        end
    }
    p_dlg:button{
        text = "Load Selected",
        onclick = function()
            local loaded = settings_store.load_profile(selected_profile)
            if loaded then
                app.alert("Loaded: " .. selected_profile)
                close_dialog("profiles")
                if ctx.on_profile_loaded then
                    ctx.on_profile_loaded(loaded)
                end
            end
        end
    }
    p_dlg:separator{ text = "Save / Delete" }
    p_dlg:button{
        text = "Save Current As...",
        onclick = function()
            open_save_profile_dialog(selected_profile, settings_store, refresh_profile_list)
        end
    }
    p_dlg:button{
        text = "Delete Selected",
        onclick = function()
            local ok, err = settings_store.delete_profile(selected_profile)
            if not ok then
                app.alert(err or "Could not delete profile.")
                return
            end
            app.alert("Deleted: " .. selected_profile)
            refresh_profile_list(nil)
        end
    }
    p_dlg:separator{}
    p_dlg:button{
        text = "Close",
        onclick = function()
            close_dialog("profiles")
        end
    }
    p_dlg:show{ wait = false }
end

return subdialogs
