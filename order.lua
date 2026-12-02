-- The order notes are listed in. Pure Lua, so it can be tested on its own.
local Order = {}

Order.CHOICES = { "modified", "created", "title" }

-- Letters that would otherwise be sorted after "z".
local PLAIN = {
    ["\195\132"] = "a", ["\195\164"] = "a", -- Ä ä
    ["\195\150"] = "o", ["\195\182"] = "o", -- Ö ö
    ["\195\156"] = "u", ["\195\188"] = "u", -- Ü ü
    ["\195\159"] = "ss",                    -- ß
    ["\195\128"] = "a", ["\195\160"] = "a", ["\195\129"] = "a", ["\195\161"] = "a",
    ["\195\136"] = "e", ["\195\168"] = "e", ["\195\137"] = "e", ["\195\169"] = "e",
}

local function titleKey(title)
    return (title:gsub("\195[\128-\191]", PLAIN):lower())
end

--- @param how string one of Order.CHOICES
--- @return table a sorted copy; daily notes are always listed newest day first
function Order.sorted(list, how)
    local out = {}
    for i, doc in ipairs(list) do out[i] = doc end
    table.sort(out, function(a, b)
        if a.date and b.date and a.date ~= b.date then return a.date > b.date end
        if how ~= "title" then
            -- Craft's times all have the same form, so they compare as text.
            -- A note without one goes to the end.
            local x, y = a[how] or "", b[how] or ""
            if x ~= y then return x > y end
        end
        local x, y = titleKey(a.title), titleKey(b.title)
        if x ~= y then return x < y end
        return a.id < b.id
    end)
    return out
end

--- Craft's time, which is UTC, as a day on this device.
--- @param format string for os.date
function Order.day(iso, format)
    if type(iso) ~= "string" then return nil end
    local y, m, d, hour, min = iso:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+)")
    if not y then return nil end
    local guess = os.time{ year = y, month = m, day = d, hour = hour, min = min }
    local offset = os.difftime(guess, os.time(os.date("!*t", guess)))
    return os.date(format, guess + offset)
end

--- The current time in the form Craft uses.
function Order.now()
    return os.date("!%Y-%m-%dT%H:%M:%S.000Z")
end

return Order
