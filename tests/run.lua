-- Runs all tests. Use any LuaJIT, for example the one that comes with KOReader:
--   cd /path/to/koreader && ./luajit /path/to/craft.koplugin/tests/run.lua
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local interpreter = arg[-1] or "luajit"
local failed = 0
for _, name in ipairs{ "i18n", "retry", "sort", "search", "tasks" } do
    local status = os.execute("'" .. interpreter .. "' '" .. here .. name .. ".lua'")
    if status ~= 0 and status ~= true then failed = failed + 1 end
end
print(failed == 0 and "All tests passed." or (failed .. " test file(s) failed."))
os.exit(failed == 0 and 0 or 1)
