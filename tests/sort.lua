-- The order of the lists, driven through the add-on's own screens.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local F = dofile(here .. "fake.lua")
F.i18n()
local noop = function() end
local shown, net, errors, copy, class, UIM = F.shown, F.net, F.errors, F.copy, F.class, F.UIManager
for _, n in ipairs{ "craft_ink", "craft_penbridge", "craft_canvas", "craft_view" } do package.loaded[n] = {} end

local function d(id, title, made, edited) return { id = id, title = title, createdAt = made .. "T10:00:00.000Z", lastModifiedAt = edited .. "T10:00:00.000Z" } end
local mode, log = "all", {}
local data = {
  F1 = { d("1", "banana", "2026-01-01", "2026-03-01"), d("2", "\195\132pfel", "2026-02-01", "2026-05-01"), d("3", "Zebra", "2026-03-01", "2026-04-01"), d("4", "apple", "2026-04-01", "2026-02-01") },
  daily = { { id = "m", title = "Monday", dailyNoteDate = "2026-11-30", lastModifiedAt = "2026-12-02T10:00:00.000Z" }, { id = "t", title = "Tuesday", dailyNoteDate = "2026-12-01", lastModifiedAt = "2026-01-01T10:00:00.000Z" } },
}
local Api = dofile(F.plugin .. "api.lua")
Api.load = function() return setmetatable({ url = "https://sim/" .. mode, key = "k" }, Api) end
Api.request = function(_, method, path, body)
  log[#log + 1] = method .. " " .. path
  if path == "/folders" then if mode ~= "all" then return nil, "nf", 404 end return { items = { { id = "F1", name = "Projects", documentCount = 4, folders = {} } } } end
  if method == "POST" and path == "/documents" then return { items = { { id = "new", title = "x" } } } end
  if path:match("^/blocks") then return { id = "x", content = {} } end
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
local function menu() for i = #shown, 1, -1 do if shown[i].item_table then return shown[i] end end end
local function notes() local o = {} for _, it in ipairs(menu().item_table) do if it.doc then o[#o + 1] = it.doc.id end end return table.concat(o, " ") end
local function item(id) for _, it in ipairs(menu().item_table) do if it.doc and it.doc.id == id then return it end end end
local function dialog() for i = #shown, 1, -1 do if shown[i].buttons then return shown[i] end end end
local function labels() local o = {} for _, r in ipairs(dialog().buttons) do o[#o + 1] = r[1].text end return table.concat(o, "|") end
local function press(part) for _, r in ipairs(dialog().buttons) do if r[1].text:find(part, 1, true) then r[1].callback() return end end error("no button " .. part .. " in " .. labels()) end
local function open(name) for _, it in ipairs(menu().item_table) do if it.folder and it.folder.name == name then menu():onMenuSelect(it) return end end error("no folder " .. name) end

assert(Order.day("2026-05-01T10:00:00.000Z", "%d.%m.%y") == "01.05.26" and Order.day(nil, "%d") == nil); check("date shown as day")
assert(Order.sorted({ { id = "a", title = "a" }, { id = "b", title = "b", modified = "2026" } }, "modified")[1].id == "b"); check("notes without a date go last")
local plugin = Craft:new{ ui = { menu = { registerToMainMenu = noop } } }
plugin:onCraftBrowse(); check("browse")
log = {}; open("Projects"); check("open folder")
assert(#log == 1 and log[1] == "GET /documents?folderId=F1&fetchMetadata=true", table.concat(log, " "))
assert(notes() == "2 3 1 4", "last edited: " .. notes()); check("newest edit first by default")
assert(item("2").mandatory == "01 May 2026", item("2").mandatory); check("edit date beside the note")
menu().onLeftButtonTap(); assert(labels():find("Sort by: Last edited"), labels()); press("Sort by"); assert(labels() == "\226\156\147 Last edited|Date created|Title|Cancel", labels()); press("Title"); check("selector")
assert(notes() == "2 4 1 3", "title: " .. notes()); assert(item("2").mandatory == "" and menu().shown_page == 1); check("by title, umlauts in place")
menu().onLeftButtonTap(); press("Sort by"); press("Date created"); assert(notes() == "4 3 2 1", "created: " .. notes()); assert(item("4").mandatory == "01 Apr 2026"); check("by date created")
menu().onLeftButtonTap(); press("Sort by"); press("Last edited")
Store.togglePin(item("4").doc); Store.togglePin(item("1").doc); plugin:redraw(); assert(notes() == "1 4 2 3", "pins: " .. notes()); check("pinned first, in the same order")
menu().close_callback(); assert(notes() == "1 4", notes()); check("pinned at the top level, same order")
log = {}; open("Projects"); assert(#log == 0, table.concat(log, " ")); check("fresh list not asked for again")
menu().close_callback(); ahead = 400; data.F1[4].lastModifiedAt = "2026-06-01T10:00:00.000Z"; log = {}; open("Projects")
assert(#log == 1, table.concat(log, " ")); assert(notes() == "4 1 2 3", notes()); check("older list asked for again")
menu().close_callback(); assert(notes() == "4 1", notes()); check("pinned notes learn the new date")
ahead = 900; net.up = false; log = {}; open("Projects"); assert(#log == 0 and notes() == "4 1 2 3"); check("offline uses the stored list"); net.up = true
local after = plugin:reloaded(Api.load(), { id = "3", title = "Zebra" }, nil, "Saved", 1); plugin:redraw(); assert(notes() == "4 1 3 2", notes()); check("note edited on the Kindle moves up")
for _, it in ipairs(menu().item_table) do if it.action == "new" then menu():onMenuSelect(it) end end
local e; for i = #shown, 1, -1 do if shown[i].getInputText then e = shown[i] break end end
e.typed = "fresh"; local opened; plugin.openDocument = function(_, doc) opened = doc end; e.buttons[1][2].callback(); plugin.openDocument = nil; check("create note")
assert(opened and notes() == "4 1 new 3 2", notes()); assert(item("new").mandatory == os.date("%d %b %Y"), item("new").mandatory); check("new note listed first")
menu().close_callback()
for _, it in ipairs(menu().item_table) do if it.folder and it.folder.id == "daily_notes" then menu():onMenuSelect(it) end end
assert(notes() == "t m", notes()); menu().onLeftButtonTap(); assert(not labels():find("Sort by"), labels()); press("Cancel"); check("daily notes stay in day order")
mode = "selected"; plugin:onCraftBrowse(); assert(notes() == "4 1 2 3", notes()); check("list without folders is sorted too")
F.cleanup()
print("RESULT ALL SORT TESTS PASSED")
