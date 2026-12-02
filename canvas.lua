-- A blank page for handwriting. Strokes are kept on the device until Craft has
-- accepted the page.
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local json = require("json")
local time = require("ui/time")
local _ = require("craft_i18n")
local Bridge = require("craft_penbridge")
local Ink = require("craft_ink")
local Store = require("craft_store")

local Screen = Device.screen
local ERASER_RADIUS = 24
local GESTURES = { "tap", "double_tap", "two_finger_tap", "hold", "hold_release", "hold_pan", "pan",
    "pan_release", "swipe", "multiswipe", "pinch", "spread", "rotate", "two_finger_swipe", "two_finger_pan" }

local Canvas = InputContainer:extend{
    doc = nil,
    after = nil,   -- { id, excerpt } of the element the page should follow; nil for the end
    on_send = nil, -- function(canvas)
    covers_fullscreen = true,
}

-- Pen positions arrive before KOReader applies the screen rotation.
local function toScreen(x, y)
    local mode = Screen.getTouchRotation and Screen:getTouchRotation()
    if mode == nil then return x, y end
    if mode == Screen.DEVICE_ROTATED_CLOCKWISE then
        return Screen:getWidth() - y, x
    elseif mode == Screen.DEVICE_ROTATED_UPSIDE_DOWN then
        return Screen:getWidth() - x, Screen:getHeight() - y
    elseif mode == Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE then
        return y, Screen:getHeight() - x
    end
    return x, y
end

function Canvas:draftKey()
    return self.after and ("ink-" .. self.after.id) or "ink"
end

function Canvas:init()
    local width, height = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = width, h = height }
    local function button(text, fn)
        return { text = text, callback = function()
            -- A palm that lands on the toolbar while writing is not a command.
            local now = time.now()
            local pen_tap = self.pen_tap and time.to_ms(now - self.pen_tap) < 1000
            if self.drawing or (not pen_tap and self.pen_used and time.to_ms(now - self.pen_used) < 700) then return end
            fn()
        end }
    end
    self.toolbar = ButtonTable:new{
        width = width,
        show_parent = self,
        buttons = { {
            button(_("Close"), function() self:close() end),
            button(_("Undo"), function() self:undo() end),
            button(_("Clear"), function() self:askClear() end),
            button(_("Send to Craft"), function() self:askSend() end),
        } },
    }
    self[1] = self.toolbar
    self.top = self.toolbar:getSize().h + Screen:scaleBySize(30)
    local heading = self.doc.title
    if self.after then heading = heading .. "  \194\183  " .. _("below") .. ": " .. self.after.excerpt end
    self.title = TextWidget:new{ text = heading, face = Font:getFace("smallinfofont"), max_width = width - 40 }
    self.page = Blitbuffer.new(width, height - self.top, Blitbuffer.TYPE_BB8)
    self.strokes = self:loadStrokes()
    Ink.redraw(self.page, self.strokes)
    self.ges_events = {}
    for __, name in ipairs(GESTURES) do
        self.ges_events["Swallow_" .. name] = {
            GestureRange:new{ ges = name, range = self.dimen }, event = "Swallow",
        }
    end
    self.pen = Bridge.start(function(slot) return self:onPen(slot) end)
end

function Canvas:onSwallow() return true end

function Canvas:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    self.toolbar:paintTo(bb, x, y)
    local bar = self.toolbar:getSize().h
    self.title:paintTo(bb, x + 20, y + bar + 4)
    bb:paintRect(x, y + self.top - 2, self.dimen.w, 2, Blitbuffer.COLOR_BLACK)
    bb:blitFrom(self.page, x, y + self.top, 0, 0, self.page:getWidth(), self.page:getHeight())
end

function Canvas:loadStrokes()
    local saved = Store.loadDraft(self.doc.id, self:draftKey())
    if saved then
        local ok, strokes = pcall(json.decode, saved)
        if ok and type(strokes) == "table" then return strokes end
    end
    return {}
end

function Canvas:persist()
    if #self.strokes == 0 then Store.removeDraft(self.doc.id, self:draftKey())
    else Store.saveDraft(self.doc.id, self:draftKey(), json.encode(self.strokes)) end
end

function Canvas:persistSoon()
    if not self.persist_task then
        self.persist_task = function() if not self.closed then self:persist() end end
    end
    UIManager:unschedule(self.persist_task)
    UIManager:scheduleIn(2, self.persist_task)
end

-- Shows part of the page at once, without repainting the whole screen.
function Canvas:flush(x, y, w, h)
    local pw, ph = self.page:getWidth(), self.page:getHeight()
    local x0, y0 = math.max(0, math.floor(x)), math.max(0, math.floor(y))
    local x1, y1 = math.min(pw, math.ceil(x + w)), math.min(ph, math.ceil(y + h))
    if x1 <= x0 or y1 <= y0 then return end
    Screen.bb:blitFrom(self.page, x0, y0 + self.top, x0, y0, x1 - x0, y1 - y0)
    Screen:refreshFast(x0, y0 + self.top, x1 - x0, y1 - y0)
end

function Canvas:repaint(mode)
    UIManager:setDirty(self, mode or "ui")
end

function Canvas:erase(x, y)
    local removed = false
    for i = #self.strokes, 1, -1 do
        if Ink.hits(self.strokes[i], x, y, ERASER_RADIUS) then
            table.remove(self.strokes, i)
            removed = true
        end
    end
    if removed then
        Ink.redraw(self.page, self.strokes)
        self:repaint()
    end
end

--- One pen sample. Returns true if it belongs to the page, false to let KOReader
--- treat it as a tap (toolbar and dialogs).
function Canvas:onPen(slot)
    local down = slot.id ~= nil and slot.id ~= -1
    if not down then
        local was_drawing = self.drawing
        if was_drawing then
            self.drawing, self.stroke, self.pen_used = false, nil, time.now()
            self:persistSoon()
            -- Writing counts as activity, so the Kindle does not doze off mid-page.
            pcall(function() UIManager.event_hook:execute("InputEvent") end)
        end
        local passing = self.passing
        self.passing = false
        if was_drawing then return true end
        -- Hovering is ignored; the end of a tap has to reach the button.
        return not passing and slot.id == nil
    end
    if self.passing then return false end
    if not slot.x or not slot.y then return true end
    local x, y = toScreen(slot.x, slot.y)
    if not self.drawing then
        if UIManager:getTopmostVisibleWidget() ~= self or y < self.top then
            self.passing = true
            self.pen_tap = time.now()
            return false
        end
        self.drawing = true
    end
    self.pen_used = time.now()
    local px, py = math.floor(x), math.floor(math.max(0, y - self.top))
    if slot.tool == Device.input.TOOL_TYPE_ERASER then
        self.stroke = nil
        self:erase(px, py)
        return true
    end
    local s = self.stroke
    if not s then
        s = { px, py }
        self.stroke = s
        self.strokes[#self.strokes + 1] = s
        self:flush(Ink.segment(self.page, px, py, px, py))
    elseif s[#s - 1] ~= px or s[#s] ~= py then
        local lx, ly = s[#s - 1], s[#s]
        s[#s + 1], s[#s + 2] = px, py
        self:flush(Ink.segment(self.page, lx, ly, px, py))
    end
    return true
end

function Canvas:undo()
    if #self.strokes == 0 then return end
    table.remove(self.strokes)
    Ink.redraw(self.page, self.strokes)
    self:persist()
    self:repaint()
end

function Canvas:askClear()
    if #self.strokes == 0 then return end
    UIManager:show(ConfirmBox:new{
        text = _("Erase the whole page?"),
        ok_text = _("Erase"),
        ok_callback = function()
            self.strokes = {}
            Ink.redraw(self.page, self.strokes)
            self:persist()
            self:repaint()
        end,
    })
end

function Canvas:askSend()
    if #self.strokes == 0 then return end
    self:persist()
    UIManager:show(ConfirmBox:new{
        text = self.after and (_("Add this page below this element?") .. "\n\n" .. self.after.excerpt)
            or (_("Add this page to the end of the note?") .. "\n\n" .. self.doc.title),
        ok_text = _("Send"),
        ok_callback = function() self.on_send(self) end,
    })
end

--- Writes the part of the page that has ink as a PNG file.
function Canvas:export(path)
    local top, bottom = Ink.extent(self.strokes, self.page:getHeight(), 40)
    if not top then return false end
    local image = Blitbuffer.new(self.page:getWidth(), bottom - top, Blitbuffer.TYPE_BB8)
    image:blitFrom(self.page, 0, 0, 0, top, self.page:getWidth(), bottom - top)
    local ok = pcall(image.writePNG, image, path)
    image:free()
    return ok
end

--- Removes the stored strokes once Craft has the page.
function Canvas:discard()
    self.strokes = {}
    Store.removeDraft(self.doc.id, self:draftKey())
    self:close()
end

function Canvas:close()
    UIManager:close(self, "full")
end

function Canvas:onCloseWidget()
    if self.closed then return end
    if self.persist_task then UIManager:unschedule(self.persist_task) end
    self:persist()
    self.closed = true
    Bridge.stop(self.pen)
    self.page:free()
    self.title:free()
end

return Canvas
