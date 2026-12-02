local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local _ = dofile(dir .. "i18n.lua")

return {
    fullname = _("Craft notes"),
    description = _("Browse, read and edit Craft documents, with saved copies for offline reading."),
}
