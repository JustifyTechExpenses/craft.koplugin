-- Delivers pen samples to the drawing page while it is open.
--
-- On the Kindle Scribe the pen and the touch panel report through different
-- devices, and KOReader's pen slot lies within the range the panel uses for
-- fingers, so a resting palm can disturb the pen. While the page is open the pen
-- gets a slot of its own.
--
-- The approach is adapted from stylusbridge.lua in pierspad/notebook.koplugin
-- (MIT licence).
local Device = require("device")
local logger = require("logger")

local EV_ABS = 3
local ABS_X, ABS_Y, ABS_PRESSURE = 0, 1, 24
local ABS_MT_SLOT, ABS_MT_LAST = 47, 61
local BTN_TOOL_PEN, BTN_TOOL_RUBBER, BTN_TOUCH = 320, 321, 330
local PEN_SLOT = 15

local Bridge = {}

--- Whether this KOReader can hand pen input to an add-on.
function Bridge.available()
    return Device.input.registerStylusCallback ~= nil
end

--- @param on_sample function(slot) returning true if the sample was used for drawing
function Bridge.start(on_sample)
    local input = Device.input
    local session = { active = true, panel_fds = {}, input = input }

    local function absolute(this, ev)
        if ev.type ~= EV_ABS then return false end
        local code = ev.code
        if ev.fd and code >= ABS_MT_SLOT and code <= ABS_MT_LAST then session.panel_fds[ev.fd] = true end
        if code == ABS_MT_SLOT then
            session.panel_slot = ev.value
        elseif code > ABS_MT_SLOT and code <= ABS_MT_LAST then
            this:setupSlotData(session.panel_slot)
        end
        if code ~= ABS_X and code ~= ABS_Y and code ~= ABS_PRESSURE then return false end
        -- Single-touch axes from the panel are not pen positions.
        if ev.fd and (session.panel_fds[ev.fd] or session.pen_fd and ev.fd ~= session.pen_fd) then return true end
        this:setupSlotData(this.pen_slot)
        if code ~= ABS_PRESSURE then this:setCurrentMtSlotChecked(code == ABS_X and "x" or "y", ev.value) end
        return true
    end

    local function key(this, ev)
        if ev.code == BTN_TOOL_PEN or ev.code == BTN_TOOL_RUBBER then
            if ev.fd then session.pen_fd = ev.fd end
        elseif ev.code == BTN_TOUCH then
            if ev.fd and (not session.pen_fd or ev.fd ~= session.pen_fd) then return true end
            this:setupSlotData(this.pen_slot)
            this:setCurrentMtSlot("id", ev.value == 1 and this.pen_slot or -1)
            return true
        end
        return false -- power button, sleep cover and the rest stay with KOReader
    end

    -- A fault must not reach KOReader's input loop, where it would end the program.
    local function wrap(original, handler)
        return function(this, ev)
            if session.active then
                local ok, used = pcall(handler, this, ev)
                if not ok then
                    session.active = false
                    logger.err("Craft pen:", used)
                elseif used then
                    return
                end
            end
            return original(this, ev)
        end
    end

    if input.wacom_protocol and input.pen_slot then
        session.pen_slot = input.pen_slot
        input.pen_slot = PEN_SLOT
        session.panel_slot = input.main_finger_slot or 0
        session.touch_original, session.key_original = input.handleTouchEv, input.handleKeyBoardEv
        session.touch = wrap(session.touch_original, absolute)
        session.key = wrap(session.key_original, key)
        input.handleTouchEv, input.handleKeyBoardEv = session.touch, session.key
    end

    session.previous = input.stylus_callback
    session.callback = function(__, slot)
        if not session.active or slot.slot ~= input.pen_slot then return false end
        local ok, used = pcall(on_sample, slot)
        if not ok then
            logger.err("Craft pen:", used)
            return false
        end
        return used and true or false
    end
    input:registerStylusCallback(session.callback)
    return session
end

function Bridge.stop(session)
    if not session or session.stopped then return end
    session.stopped, session.active = true, false
    local input = session.input
    if input.stylus_callback == session.callback then
        if session.previous then input:registerStylusCallback(session.previous)
        else input:unregisterStylusCallback() end
    end
    -- KOReader parks the handlers under another name while suspending.
    local function unhook(name, parked, ours, original)
        if input[parked] == ours then input[parked] = original end
        if input[name] == ours then input[name] = original end
    end
    if session.touch then unhook("handleTouchEv", "_abs_ev_handler", session.touch, session.touch_original) end
    if session.key then unhook("handleKeyBoardEv", "_key_ev_handler", session.key, session.key_original) end
    if session.pen_slot then
        input.pen_slot = session.pen_slot
        input.cur_slot = input.main_finger_slot or 0
    end
end

return Bridge
