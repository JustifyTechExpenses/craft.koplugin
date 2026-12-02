-- The add-on's texts in KOReader's language. Translations are in l10n/, one
-- file per language; a text missing there is looked up in KOReader's own
-- catalogue and otherwise shown in English.
local gettext = require("gettext")

local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local function translations(code)
    if not code or not code:match("^[%a_]+$") then return nil end
    local ok, texts = pcall(dofile, dir .. "l10n/" .. code .. ".lua")
    if ok and type(texts) == "table" then return texts end
end

local language = G_reader_settings and G_reader_settings:readSetting("language") or gettext.current_lang
language = type(language) == "string" and language or "en"
-- "de_AT" uses its own file if there is one, otherwise the one for "de".
local own = translations(language) or translations(language:match("^%a+")) or {}

return function(text)
    return own[text] or gettext(text)
end
