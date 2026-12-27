local prompt_helper = {}

local STYLE = "pixel art, 16-bit sprite, sharp pixels"
local PLAIN_BACKGROUND = "simple background, white background"
local COMMON_NEGATIVE = "realistic, 3d, blurry, lowres, text, watermark"
local CHARACTER_NEGATIVE = "bad anatomy, extra limbs, malformed face, duplicate"

local SUBJECTS = {
    {
        name = "Character, full body",
        prompt = "solo, full body, standing, looking at viewer, " .. PLAIN_BACKGROUND,
        negative = CHARACTER_NEGATIVE .. ", cropped"
    },
    {
        name = "Character, half body",
        prompt = "solo, upper body, looking at viewer, " .. PLAIN_BACKGROUND,
        negative = CHARACTER_NEGATIVE .. ", full body"
    },
    {
        name = "Monster",
        prompt = "monster, creature, solo, full body, no humans, " .. PLAIN_BACKGROUND,
        negative = "extra limbs, duplicate, cropped"
    },
    {
        name = "Item",
        prompt = "no humans, object focus, still life, item icon, centered, " .. PLAIN_BACKGROUND,
        negative = "1girl, 1boy, person, character, creature, animal, face, eyes, hands, multiple objects, cropped"
    },
    {
        name = "Scene",
        prompt = "scenery, game background, wide shot, no humans",
        negative = "person, character, border"
    }
}

local BOORU_QUALITY = { prompt = "masterpiece, best quality", negative = "worst quality, low quality" }

local QUALITY = {
    Pony = { prompt = "score_9, score_8_up, score_7_up", negative = "score_4, score_3, score_2, score_1" },
    Illustrious = BOORU_QUALITY,
    NoobAI = BOORU_QUALITY
}

local function each_tag(text)
    return tostring(text or ""):gmatch("[^,\r\n]+")
end

local function trim(text)
    return text:match("^%s*(.-)%s*$")
end

function prompt_helper.add_missing_tags(text, tags)
    local seen = {}
    for tag in each_tag(text) do
        seen[trim(tag):lower()] = true
    end
    local result = trim(tostring(text or "")):gsub("[,%s]+$", "")
    for tag in each_tag(tags) do
        tag = trim(tag)
        if not seen[tag:lower()] then
            seen[tag:lower()] = true
            result = result == "" and tag or (result .. ", " .. tag)
        end
    end
    return result
end

function prompt_helper.subject_names()
    local names = {}
    for i, subject in ipairs(SUBJECTS) do
        names[i] = subject.name
    end
    return names
end

function prompt_helper.has_quality_tags(family)
    return QUALITY[family] ~= nil
end

function prompt_helper.add_quality_tags(prompt, negative, family)
    local quality = QUALITY[family]
    if not quality then
        return prompt, negative
    end
    return prompt_helper.add_missing_tags(prompt, quality.prompt),
        prompt_helper.add_missing_tags(negative, quality.negative)
end

function prompt_helper.build(subject_name, description, family)
    for _, subject in ipairs(SUBJECTS) do
        if subject.name == subject_name then
            local prompt = prompt_helper.add_missing_tags(description, subject.prompt .. ", " .. STYLE)
            local negative = prompt_helper.add_missing_tags(COMMON_NEGATIVE, subject.negative)
            return prompt_helper.add_quality_tags(prompt, negative, family)
        end
    end
    return nil
end

return prompt_helper
