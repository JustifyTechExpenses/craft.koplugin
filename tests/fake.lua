-- Stand-ins for everything of KOReader that the add-on touches. With these the
-- tests start no device code, open no window and send nothing over the network.
local F = {}
local noop = function() end

F.here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
F.plugin = F.here .. "../"
F.tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "") .. "/craft-koplugin-test"
os.execute("rm -rf '" .. F.tmp .. "' && mkdir -p '" .. F.tmp .. "/data'")

local function class()
    local c = {}
    c.__index = c
    c.new = function(self, o)
        o = setmetatable(o or {}, self)
        if o.init then o:init() end
        return o
    end
    c.extend = function(self, o)
        setmetatable(o, self)
        o.__index = o
        return o
    end
    return c
end
F.class = class

local function copy(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = copy(x) end
    return o
end
F.copy = copy

-- widgets: what is on screen is a list
F.shown = {}
local Menu = class()
Menu.switchItemTable = function(self, _, items, n) self.item_table = items; self.shown_page = n end
Menu.new = function(self, o) return setmetatable(o, self) end
local InputDialog = class()
InputDialog.getInputText = function(self) return self.typed end
InputDialog.onShowKeyboard = noop
package.loaded["ui/widget/menu"] = Menu
package.loaded["ui/widget/inputdialog"] = InputDialog
for _, n in ipairs{ "buttondialog", "confirmbox", "imageviewer", "infomessage" } do
    package.loaded["ui/widget/" .. n] = class()
end
package.loaded["ui/widget/container/widgetcontainer"] = class()
package.loaded.dispatcher = { registerAction = noop }
package.loaded.device = { screen = {}, input = {} }
F.UIManager = {
    show = function(_, w) F.shown[#F.shown + 1] = w end,
    close = function(_, w)
        for i = #F.shown, 1, -1 do
            if F.shown[i] == w then table.remove(F.shown, i) end
        end
    end,
    nextTick = function(_, f) f() end,
    forceRePaint = noop,
}
package.loaded["ui/uimanager"] = F.UIManager
F.net = { up = true }
package.loaded["ui/network/manager"] = {
    isConnected = function() return F.net.up end,
    runWhenOnline = function(_, f) f() end,
}
F.errors = {}
package.loaded.logger = { err = function(...)
    local t = { ... }
    for i = 1, #t do t[i] = tostring(t[i]) end
    F.errors[#F.errors + 1] = table.concat(t, " ")
end }

-- language and settings
F.gettext = setmetatable({ current_lang = "en" }, { __call = function(_, s) return s end })
package.loaded.gettext = F.gettext
F.settings = {}
G_reader_settings = {
    readSetting = function(_, k) return F.settings[k] end,
    saveSetting = function(_, k, v) F.settings[k] = v end,
}

-- storage
package.loaded.datastorage = {
    getDataDir = function() return F.tmp .. "/data" end,
    getSettingsDir = function() return F.tmp end,
}
local vault = {}
package.loaded.json = {
    encode = function(v) vault[#vault + 1] = copy(v) return "#" .. #vault end,
    decode = function(s) return copy(vault[tonumber(s:sub(2))]) end,
}
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(p)
        local f = io.open(p)
        if not f then return nil end
        local ok = f:read(0)
        f:close()
        return ok and "file" or "directory"
    end,
    mkdir = function(p) os.execute("mkdir -p '" .. p .. "'") end,
}
package.loaded["ffi/sha2"] = { md5 = function(s) return (s:gsub("%W", "")) end }

-- the network libraries the client is built on
package.loaded["socket.http"] = {}
package.loaded.ltn12 = { source = { string = function(s) return s end } }
package.loaded.socket = { sleep = noop }
package.loaded.socketutil = {}

function F.i18n()
    package.loaded.craft_i18n = dofile(F.plugin .. "i18n.lua")
    return package.loaded.craft_i18n
end

function F.cleanup() os.execute("rm -rf '" .. F.tmp .. "'") end

return F
