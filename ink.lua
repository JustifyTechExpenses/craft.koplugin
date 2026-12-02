-- Strokes and how they are drawn. A stroke is a flat list: { x1, y1, x2, y2, ... }.
local Blitbuffer = require("ffi/blitbuffer")

local Ink = {}
Ink.WIDTH = 6

local function dot(bb, x, y, width, color)
    local r = width / 2
    for dy = -math.floor(r), math.floor(r) do
        local half = math.floor(math.sqrt(r * r - dy * dy) + 0.5)
        bb:paintRect(x - half, y + dy, 2 * half + 1, 1, color)
    end
end

--- Draws a line and returns the rectangle it touched.
function Ink.segment(bb, x0, y0, x1, y1, width)
    width = width or Ink.WIDTH
    local steps = math.max(1, math.ceil(math.max(math.abs(x1 - x0), math.abs(y1 - y0)) / 2))
    for i = 0, steps do
        dot(bb, math.floor(x0 + (x1 - x0) * i / steps + 0.5), math.floor(y0 + (y1 - y0) * i / steps + 0.5),
            width, Blitbuffer.COLOR_BLACK)
    end
    local pad = math.ceil(width / 2) + 1
    return math.min(x0, x1) - pad, math.min(y0, y1) - pad,
        math.abs(x1 - x0) + 2 * pad, math.abs(y1 - y0) + 2 * pad
end

function Ink.stroke(bb, s)
    if #s == 2 then return Ink.segment(bb, s[1], s[2], s[1], s[2]) end
    for i = 3, #s - 1, 2 do Ink.segment(bb, s[i - 2], s[i - 1], s[i], s[i + 1]) end
end

function Ink.redraw(bb, strokes)
    bb:fill(Blitbuffer.COLOR_WHITE)
    for __, s in ipairs(strokes) do Ink.stroke(bb, s) end
end

local function distance2(px, py, x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    local len = dx * dx + dy * dy
    local t = len == 0 and 0 or math.max(0, math.min(1, ((px - x0) * dx + (py - y0) * dy) / len))
    local ex, ey = px - (x0 + t * dx), py - (y0 + t * dy)
    return ex * ex + ey * ey
end

--- Does the stroke pass within radius of the point?
function Ink.hits(s, x, y, radius)
    if #s == 2 then return distance2(x, y, s[1], s[2], s[1], s[2]) <= radius * radius end
    for i = 3, #s - 1, 2 do
        if distance2(x, y, s[i - 2], s[i - 1], s[i], s[i + 1]) <= radius * radius then return true end
    end
    return false
end

--- Top and bottom of the area that has ink, with a margin. Nil if there is none.
function Ink.extent(strokes, height, margin)
    local top, bottom
    for __, s in ipairs(strokes) do
        for i = 2, #s, 2 do
            if not top or s[i] < top then top = s[i] end
            if not bottom or s[i] > bottom then bottom = s[i] end
        end
    end
    if not top then return nil end
    return math.max(0, top - margin), math.min(height, bottom + margin + 1)
end

return Ink
