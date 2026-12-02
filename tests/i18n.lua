-- Every text of the add-on has a translation in every language file, with the
-- same placeholders, and the right file is picked.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local F = dofile(here .. "fake.lua")

local function check(name) print("RESULT ok: " .. name) end
local function read(path)
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
end
local function list(command)
    local out = {}
    local p = assert(io.popen(command))
    for line in p:lines() do out[#out + 1] = line end
    p:close()
    return out
end

local used, count = {}, 0
for _, path in ipairs(list("ls '" .. F.plugin .. "'*.lua")) do
    assert(loadfile(path))
    local text = read(path)
    local from = 1
    while true do
        local _, open = text:find('[^%w_]_%("', from)
        if not open then break end
        local at = open + 1
        while text:sub(at, at) ~= '"' do at = at + (text:sub(at, at) == "\\" and 2 or 1) end
        local key = assert(loadstring("return " .. text:sub(open, at)))()
        if not used[key] then used[key], count = true, count + 1 end
        from = at + 1
    end
end
assert(count > 100, "only " .. count .. " texts found")
check("all files compile, " .. count .. " texts")

-- these two are formats for os.date, which each language may arrange freely
local DATES = { ["%d %b %Y"] = true, ["%Y-%m-%d %H:%M"] = true }
local function placeholders(s)
    local out = {}
    for p in s:gmatch("%%%a") do out[#out + 1] = p end
    return table.concat(out)
end
local languages = list("ls '" .. F.plugin .. "l10n'")
for _, file in ipairs(languages) do
    local texts = dofile(F.plugin .. "l10n/" .. file)
    local missing, unused = {}, {}
    for key in pairs(used) do
        if not texts[key] then missing[#missing + 1] = key end
    end
    for key, value in pairs(texts) do
        if not used[key] then unused[#unused + 1] = key end
        if not DATES[key] then
            assert(placeholders(key) == placeholders(value), file .. ": placeholders differ: " .. key)
        end
    end
    assert(#missing == 0, file .. " misses: " .. table.concat(missing, " | "))
    assert(#unused == 0, file .. " has texts nothing uses: " .. table.concat(unused, " | "))
    check(file .. " is complete")
end

local function search(setting, system)
    F.settings.language, F.gettext.current_lang = setting, system or "en"
    return F.i18n()("Search all notes")
end
local german = "Alle Notizen durchsuchen"
assert(search("de") == german)
assert(search("de_AT") == german)
assert(search(nil, "de") == german)
assert(search("en") == "Search all notes")
assert(search("xx") == "Search all notes")
assert(search("../de") == "Search all notes")
check("language is chosen from KOReader's setting")
F.cleanup()
print("RESULT ALL LANGUAGE TESTS PASSED")
