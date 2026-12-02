-- Shows one note, page by page. Tapping an element reports which one it was.
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local _ = require("craft_i18n")

local Screen = Device.screen
local SIZES = { 18, 20, 22, 25, 29 }
local HEADING_EXTRA = { 8, 5, 3, 1 }

local View = InputContainer:extend{
    doc = nil,
    entries = nil,    -- from Render.entries
    image_file = nil, -- function(url) returning a file on the device, or nil
    status = nil,     -- short text for the footer
    on_element = nil, -- function(entry)
    on_add = nil,
    on_ink = nil,
    on_reload = nil,
    on_pin = nil,     -- function() returning whether the note is pinned afterwards
    pinned = false,
    marked = nil,     -- id of an element to keep marked, such as a search match
    on_closed = nil,
    covers_fullscreen = true,
}

local function fontSize()
    return G_reader_settings:readSetting("craft_font_size") or 22
end

function View:init()
    local width, height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = width, h = height }
    self.titlebar = TitleBar:new{
        width = width,
        fullscreen = true,
        with_bottom_line = true,
        title = self.doc.title,
        close_callback = function() self:close() end,
        show_parent = self,
    }
    self:makeToolbar()
    self[1] = self.titlebar
    self[2] = self.toolbar
    self.margin = Screen:scaleBySize(22)
    self.gap = Screen:scaleBySize(10)
    self.step = Screen:scaleBySize(20) -- one level of indentation
    self.top = self.titlebar:getHeight() + self.gap
    self.footer_face = Font:getFace("xx_smallinfofont")
    local probe = TextWidget:new{ text = "Ag", face = self.footer_face }
    self.footer_h = probe:getSize().h + Screen:scaleBySize(8)
    probe:free()
    self.bar_top = height - self.toolbar:getSize().h
    self.room = self.bar_top - self.footer_h - self.top - self.gap
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.shown = {}
    self:layout()
    self:build(1)
end

function View:makeToolbar()
    local function button(text, fn)
        return { text = text, callback = function() fn() end }
    end
    self.toolbar = ButtonTable:new{
        width = self.dimen.w,
        show_parent = self,
        buttons = { {
            button("\226\151\128", function() self:turn(-1) end),
            button(_("Add text"), function() self.on_add() end),
            button(_("Handwrite"), function() self.on_ink() end),
            button(_("Reload"), function() self.on_reload() end),
            button(self.pinned and "\226\152\133" or "\226\152\134", function() self:togglePin() end),
            button("Aa", function() self:nextFontSize() end),
            button("\226\150\182", function() self:turn(1) end),
        } },
    }
end

function View:togglePin()
    self.pinned = self.on_pin()
    self:makeToolbar()
    self[2] = self.toolbar
    self:repaint()
end

function View:textBox(entry, extra)
    local x = self.margin + entry.indent * self.step
    local level = entry.level
    local args = {
        text = entry.text == "" and " " or entry.text,
        face = Font:getFace("cfont", fontSize() + (level and HEADING_EXTRA[level] or 0)),
        bold = level ~= nil,
        width = self.dimen.w - x - self.margin,
    }
    if entry.kind == "other" or entry.kind == "image" then args.fgcolor = Blitbuffer.COLOR_DARK_GRAY end
    for k, v in pairs(extra or {}) do args[k] = v end
    return TextBoxWidget:new(args), x
end

local function imageSize(file, max_w, max_h)
    local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, file)
    if not ok or not bb then return nil end
    local w, h = bb:getWidth(), bb:getHeight()
    bb:free()
    if w < 1 or h < 1 then return nil end
    local scale = math.min(1, max_w / w, max_h / h)
    return math.max(1, math.floor(w * scale)), math.max(1, math.floor(h * scale))
end

--- Distributes the elements over pages. Long text continues on the next page.
function View:layout()
    local pages, page, y = {}, {}, 0
    local function turn()
        pages[#pages + 1] = page
        page, y = {}, 0
    end
    local function place(slice)
        if y > 0 and y + slice.h > self.room then turn() end
        slice.y = y
        page[#page + 1] = slice
        y = y + slice.h + self.gap
    end
    for __, entry in ipairs(self.entries) do
        local file = entry.kind == "image" and entry.url and self.image_file(entry.url)
        local x = self.margin + entry.indent * self.step
        local w, h
        if file then w, h = imageSize(file, self.dimen.w - x - self.margin, self.room) end
        if w then
            place{ entry = entry, file = file, x = x, w = w, h = h }
        elseif entry.kind == "line" then
            place{ entry = entry, rule = true, x = x, h = self.gap * 2 }
        else
            local box = self:textBox(entry)
            local total, lh = box:getAllLineCount(), box:getLineHeight()
            box:free()
            local first = 1
            while first <= total do
                local fits = math.floor((self.room - y) / lh)
                local left = total - first + 1
                local count
                if left <= fits then
                    count = left
                elseif fits >= 4 and left - fits >= 2 then
                    count = fits
                elseif y == 0 then
                    count = math.max(1, fits)
                end
                if count then
                    place{ entry = entry, x = x, h = count * lh, first = first }
                    first = first + count
                    if first <= total then turn() end
                else
                    turn()
                end
            end
        end
    end
    if #page > 0 or #pages == 0 then turn() end
    self.pages = pages
end

function View:freeShown()
    for __, s in ipairs(self.shown) do
        if s.widget then s.widget:free() end
    end
    self.shown = {}
    if self.footer then self.footer:free(); self.footer = nil end
end

function View:build(number)
    self:freeShown()
    self.page = math.max(1, math.min(number, #self.pages))
    for __, slice in ipairs(self.pages[self.page]) do
        local widget
        if slice.file then
            widget = ImageWidget:new{ file = slice.file, width = slice.w, height = slice.h, scale_factor = 0 }
        elseif not slice.rule then
            widget = self:textBox(slice.entry, { height = slice.h, virtual_line_num = slice.first })
        end
        self.shown[#self.shown + 1] = { slice = slice, widget = widget, y = self.top + slice.y }
    end
    local note
    if #self.entries == 0 then
        note = _("This note is empty. Use \"Add text\" or \"Handwrite\".")
    else
        note = string.format("%d / %d", self.page, #self.pages) .. "   \194\183   " .. _("Tap an element to change it or add below it")
    end
    if self.status then note = note .. "   \194\183   " .. self.status end
    self.footer = TextWidget:new{ text = note, face = self.footer_face, max_width = self.dimen.w - 2 * self.margin }
end

function View:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    self.titlebar:paintTo(bb, x, y)
    for __, s in ipairs(self.shown) do
        local slice = s.slice
        if s.widget then
            s.widget:paintTo(bb, x + slice.x, y + s.y)
        else
            bb:paintRect(x + slice.x, y + s.y + math.floor(slice.h / 2), self.dimen.w - slice.x - self.margin, 2, Blitbuffer.COLOR_DARK_GRAY)
        end
        if self.selected == slice.entry or (self.marked and slice.entry.id == self.marked) then
            bb:paintRect(x + math.floor(self.margin / 3), y + s.y, math.floor(self.margin / 3), slice.h, Blitbuffer.COLOR_BLACK)
        end
    end
    self.footer:paintTo(bb, x + self.margin, y + self.bar_top - self.footer_h)
    bb:paintRect(x, y + self.bar_top - 2, self.dimen.w, 2, Blitbuffer.COLOR_BLACK)
    self.toolbar:paintTo(bb, x, y + self.bar_top)
end

function View:repaint(mode)
    UIManager:setDirty(self, mode or "ui")
end

function View:onShow()
    self:repaint()
    return true
end

--- The element at a height on the screen, if any.
function View:elementAt(y)
    local half = math.ceil(self.gap / 2)
    for __, s in ipairs(self.shown) do
        if y >= s.y - half and y < s.y + s.slice.h + half then return s.slice.entry end
    end
end

function View:onTap(_arg, ges)
    local entry = self:elementAt(ges.pos.y)
    if entry and entry.id then self.on_element(entry) end
    return true
end

View.onHold = View.onTap

function View:onSwipe(_arg, ges)
    if ges.direction == "west" or ges.direction == "north" then self:turn(1)
    elseif ges.direction == "east" or ges.direction == "south" then self:turn(-1) end
    return true
end

function View:turn(by)
    local to = math.max(1, math.min(self.page + by, #self.pages))
    if to == self.page then return end
    self:build(to)
    self:repaint()
end

--- Marks an element while a question about it is open. nil removes the mark.
function View:select(entry)
    self.selected = entry
    self:repaint()
end

--- The first element on the current page, used to return to the same place.
function View:anchor()
    local first = self.shown[1]
    return first and first.slice.entry.id
end

function View:pageOf(id)
    for number, page in ipairs(self.pages) do
        for __, slice in ipairs(page) do
            if slice.entry.id == id then return number end
        end
    end
end

function View:setContent(entries, status, anchor)
    local page = self.page
    self.entries, self.status, self.selected = entries, status, nil
    self:layout()
    self:build(anchor and self:pageOf(anchor) or page)
    self:repaint()
end

function View:nextFontSize()
    local anchor, now = self:anchor(), fontSize()
    local chosen = SIZES[1]
    for __, size in ipairs(SIZES) do
        if size > now then chosen = size break end
    end
    G_reader_settings:saveSetting("craft_font_size", chosen)
    self:setContent(self.entries, self.status, anchor)
end

function View:close()
    UIManager:close(self, "ui")
end

function View:onCloseWidget()
    if self.closed then return end
    self.closed = true
    self:freeShown()
    if self.on_closed then self.on_closed(self) end
end

return View
