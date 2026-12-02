-- Searching, driven through the add-on's own screens.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local F = dofile(here .. "fake.lua")
F.i18n()
local noop = function() end
local shown, net, errors, copy, class, UIM = F.shown, F.net, F.errors, F.copy, F.class, F.UIManager
for _, n in ipairs{ "craft_ink", "craft_penbridge", "craft_canvas" } do package.loaded[n] = {} end
local View = class()
View.setContent = function(self, entries, status, anchor) self.entries, self.anchor = entries, anchor end
package.loaded.craft_view = View

local function d(id, title, made, edited) return { id = id, title = title, createdAt = made .. "T10:00:00.000Z", lastModifiedAt = edited .. "T10:00:00.000Z" } end
local mode, log = "all", {}
local hits, fail = {}, false
local data = {
  F1 = { d("1", "banana", "2026-01-01", "2026-03-01"), d("2", "\195\132pfel", "2026-02-01", "2026-05-01"), d("3", "Zebra", "2026-03-01", "2026-04-01"), d("4", "apple", "2026-04-01", "2026-02-01") },
  daily = { { id = "m", title = "Monday", dailyNoteDate = "2026-11-30", lastModifiedAt = "2026-12-02T10:00:00.000Z" }, { id = "t", title = "Tuesday", dailyNoteDate = "2026-12-01", lastModifiedAt = "2026-01-01T10:00:00.000Z" } },
}
local Api = dofile(F.plugin .. "api.lua")
Api.load = function() return setmetatable({ url = "https://sim/" .. mode, key = "k" }, Api) end
Api.request = function(_, method, path, body)
  log[#log + 1] = method .. " " .. path
  if path:match("^/documents/search") then if fail then return nil, "boom" end return { items = copy(hits) } end
  if path == "/folders" then if mode ~= "all" then return nil, "nf", 404 end return { items = { { id = "F1", name = "Projects", documentCount = 4, folders = {} } } } end
  if method == "POST" and path == "/documents" then return { items = { { id = "new", title = "x" } } } end
  if path:match("^/blocks") then return { id = "2", content = { { id = "a", type = "text", markdown = "one" }, { id = "p", type = "page", markdown = "sub", content = { { id = "b", type = "text", markdown = "two" } } } } } end
  assert(path:find("fetchMetadata=true", 1, true), "no dates asked for: " .. path)
  if path:find("folderId=F1", 1, true) then return { items = copy(data.F1) } end
  if path:find("daily_notes", 1, true) then return { items = copy(data.daily) } end
  return { items = copy(data.F1) }
end
package.loaded.craft_api = Api
local Craft = dofile(F.plugin .. "main.lua")
local Store, Order = package.loaded.craft_store, package.loaded.craft_order
local real_time, ahead = os.time, 0
os.time = function(t) if t then return real_time(t) end return real_time() + ahead end

local function check(name) assert(#errors == 0, name .. ": " .. table.concat(errors, "; ")); print("RESULT ok: " .. name) end
local function menus() local o = {} for _, w in ipairs(shown) do if w.item_table then o[#o + 1] = w end end return o end
local function menu() local m = menus() return m[#m] end
local function editor() for i = #shown, 1, -1 do if shown[i].getInputText then return shown[i] end end end
local function message() for i = #shown, 1, -1 do if shown[i].text then return shown[i].text end end return "" end
local function tidy() for i = #shown, 1, -1 do if shown[i].text then table.remove(shown, i) end end end
local function row(part) for _, it in ipairs(menu().item_table) do if it.text:find(part, 1, true) then return it end end local o = {} for _, it in ipairs(menu().item_table) do o[#o + 1] = it.text end error("no row " .. part .. " in " .. table.concat(o, " / ")) end
local function ask(text) local e = editor(); assert(e, "no search box"); e.typed = text; e.buttons[1][2].callback() end
local Render = package.loaded.craft_render

local long = ("word "):rep(30) .. "the **M\195\188ller** family <highlight color=\"x\">trip</highlight>\nnext line"
local snip = Render.snippet(long)
assert(snip:find("\226\128\166", 1, true) == 1 and snip:find("M\195\188ller family trip next line", 1, true) and not snip:find("*", 1, true) and #snip < 120, snip)
assert(Render.snippet("## A **hit** here") == "A hit here", Render.snippet("## A **hit** here"))
assert(Render.snippet("- [ ] cut **hit") == "[ ] cut hit" or Render.snippet("- [ ] cut **hit"):find("cut hit", 1, true))
check("result lines")

local plugin = Craft:new{ ui = { menu = { registerToMainMenu = noop } } }
plugin:onCraftBrowse(); Store.togglePin({ id = "3", title = "Zebra" }); plugin:redraw()
local t = menu().item_table
assert(t[1].doc.id == "3" and t[2].action == "search" and t[3].action == "new", t[2].text); check("search row below the pinned notes")
hits = { { documentId = "2", blockIds = { "gone", "b" }, markdown = "has **two** in it" }, { documentId = "9", blockIds = { "z" }, markdown = "deleted" }, { documentId = "1", blockIds = { "a" }, markdown = "another **two**" } }
menu():onMenuSelect(row("Search")); log = {}; ask("  \195\188ber (a)&b "); check("search")
assert(log[1] == "GET /documents/search?include=%C3%BCber%20%28a%29%26b", log[1]); check("search words are encoded")
assert(log[2] == "GET /documents?fetchMetadata=true" and #log == 2, table.concat(log, " | "))
assert(#menus() == 2 and #menu().item_table == 2 and not editor(), "results " .. #menu().item_table)
assert(menu().item_table[1].text == "\195\132pfel  \226\128\148  has two in it", menu().item_table[1].text); assert(menu().title:find("Found: \195\188ber", 1, true) and menu().multilines_show_more_text); check("results with titles, deleted notes left out")
local opened_view; local show = UIM.show
menu():onMenuSelect(menu().item_table[1]); check("open a result")
for i = #shown, 1, -1 do if shown[i].doc and shown[i].entries then opened_view = shown[i] break end end
assert(opened_view and opened_view.doc.id == "2" and opened_view.marked == "b" and opened_view.anchor == "b", tostring(opened_view and opened_view.marked)); check("opens at the match and marks it")
plugin.view.marked = nil; UIM.close(UIM, plugin.view); plugin.view = nil; tidy()
menu():onMenuHold(menu().item_table[1]); for i = #shown, 1, -1 do if shown[i].buttons and not shown[i].getInputText then shown[i].buttons[1][1].callback() break end end
assert(Store.pinned({ id = "2" })); assert(#menu().item_table == 2); check("pin from the results"); tidy()
hits[2] = nil; menu().onLeftButtonTap(); assert(editor() and editor().input == "\195\188ber (a)&b"); log = {}; ask("two"); check("new search from the results")
assert(#log == 1 and #menus() == 2, #log .. " " .. #menus()); check("titles not asked for again, old results replaced")
menu().close_callback(); assert(#menus() == 1)
hits = {}; menu():onMenuSelect(row("Search")); ask("zzz"); assert(message():find("Nothing found") and editor() and #menus() == 1, message()); check("nothing found keeps the box open"); tidy(); editor().buttons[1][1].callback()
fail = true; menu():onMenuSelect(row("Search")); ask("zzz"); assert(message() == "boom" and editor()); check("failed search"); tidy(); editor().buttons[1][1].callback(); fail = false
menu():onMenuSelect(row("Search")); ask("   "); assert(message():find("enter something")); check("empty search refused"); tidy(); editor().buttons[1][1].callback()
for _, it in ipairs(menu().item_table) do if it.folder and it.folder.id == "F1" then menu():onMenuSelect(it) break end end
hits = { { documentId = "4", blockIds = {}, markdown = "x" } }
menu():onMenuSelect(row("Search in this folder")); assert(editor().title == "Search in Projects", editor().title); log = {}; ask("x"); assert(log[1] == "GET /documents/search?include=x&folderIds=F1", log[1]); check("search in a folder")
menu():onMenuSelect(menu().item_table[1]); assert(plugin.view.doc.id == "4" and not plugin.view.marked); check("result without a matching element")
plugin:closeAll(); assert(#menus() == 0); check("close everything")
plugin:onCraftBrowse(); for _, it in ipairs(menu().item_table) do if it.folder and it.folder.id == "daily_notes" then menu():onMenuSelect(it) break end end
menu():onMenuSelect(row("Search in this folder")); log = {}; ask("x"); assert(log[1] == "GET /documents/search?include=x&location=daily_notes", log[1]); check("search in daily notes")
tidy(); package.loaded.craft_penbridge.available = function() return false end
plugin:addHandwriting({ id = "1", title = "banana" }); assert(message():find("pen support"), message()); check("handwriting refused without pen support")
F.cleanup()
print("RESULT ALL SEARCH TESTS PASSED")
