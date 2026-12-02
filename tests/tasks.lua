-- Tasks: what the lists show, and what is sent to Craft when one is changed.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local F = dofile(here .. "fake.lua")
F.i18n()
local shown, errors, copy, class = F.shown, F.errors, F.copy, F.class
for _, n in ipairs{ "craft_ink", "craft_penbridge", "craft_canvas" } do package.loaded[n] = {} end
local View = class()
View.setContent = function() end
package.loaded.craft_view = View

local today = os.date("%Y-%m-%d")
local function task(id, text, state, scheduled, extra)
    local t = { id = id, markdown = "- [" .. (state == "done" and "x" or " ") .. "] " .. text,
        taskInfo = { state = state, scheduleDate = scheduled }, location = { type = "inbox" } }
    for k, v in pairs(extra or {}) do t[k] = v end
    return t
end
local lists = {
    active = { task("a2", "water **plants**", "todo", today), task("a1", "old one", "todo", "2020-01-02", { ["repeat"] = { type = "fixed" } }) },
    upcoming = { task("u1", "later", "todo", "2099-05-06") },
    inbox = { task("i1", "first", "todo"), task("i2", "ticked", "done"),
        task("i3", "in a note", "todo", nil, { location = { type = "document", documentId = "DOC-1", title = "Nod" } }) },
    logbook = { task("l1", "older", "done", nil, { completedAt = "2026-01-01T10:00:00.000Z" }),
        task("l2", "newer", "done", nil, { completedAt = "2026-05-01T10:00:00.000Z" }), task("l3", "open", "todo") },
}
local log, answer, refuse = {}, nil, nil
local Api = dofile(F.plugin .. "api.lua")
Api.load = function() return setmetatable({ url = "https://sim", key = "k" }, Api) end
Api.request = function(_, method, path, body)
    log[#log + 1] = { method = method, path = path, body = body and package.loaded.json.decode(body) }
    local list = path:match("^/tasks%?scope=(%a+)")
    if list then
        if refuse then return nil, "refused", refuse end
        return { items = copy(lists[list]) }
    end
    if path == "/tasks" then
        if answer == "gone" then return nil, "nf", 404 end
        if answer == "lost" then return nil, "boom" end
        return { items = { { id = "x", taskInfo = { state = answer or "done" } } } }
    end
    if path == "/folders" then return { items = {} } end
    if path:match("^/blocks") then return { id = "DOC-1", content = {} } end
    return { items = {} }
end
package.loaded.craft_api = Api
local Craft = dofile(F.plugin .. "main.lua")
local Tasks = package.loaded.craft_tasks

local function check(name) assert(#errors == 0, name .. ": " .. table.concat(errors, "; ")); print("RESULT ok: " .. name) end
local function menu() for i = #shown, 1, -1 do if shown[i].item_table then return shown[i] end end end
local function dialog() for i = #shown, 1, -1 do if shown[i].buttons then return shown[i] end end end
local function editor() for i = #shown, 1, -1 do if shown[i].getInputText then return shown[i] end end end
local function message() for i = #shown, 1, -1 do if shown[i].text then return shown[i].text end end return "" end
local function tidy() for i = #shown, 1, -1 do if not shown[i].item_table then table.remove(shown, i) end end end
local function row(part) for _, it in ipairs(menu().item_table) do if it.text:find(part, 1, true) then return it end end local o = {} for _, it in ipairs(menu().item_table) do o[#o + 1] = it.text end error("no row " .. part .. " in " .. table.concat(o, " / ")) end
local function tap(part) menu():onMenuSelect(row(part)) end
local function labels() local o = {} for _, r in ipairs(dialog().buttons) do o[#o + 1] = r[1].text end return table.concat(o, "|") end
local function press(part) for _, r in ipairs(dialog().buttons) do if r[1].text:find(part, 1, true) then r[1].callback() return end end error("no button " .. part .. " in " .. labels()) end
local function enter(text) local e = editor(); assert(e, "no input box"); e.typed = text; e.buttons[1][2].callback() end
local function sent() local o = {} for _, r in ipairs(log) do if r.method ~= "GET" then o[#o + 1] = r end end return o end
local function ids() local o = {} for _, it in ipairs(menu().item_table) do if it.task then o[#o + 1] = it.task.id end end return table.concat(o, " ") end

assert(Tasks.text("- [ ] a [b]") == "a [b]" and Tasks.text("- [x] done") == "done" and Tasks.text("plain") == "plain")
check("checkbox taken off")
assert(Tasks.parseDate("2026-12-24") == "2026-12-24" and Tasks.parseDate("24.12.2026") == "2026-12-24")
assert(Tasks.parseDate(" 3.4.27") == "2027-04-03" and Tasks.parseDate("24.12.", "2026") == "2026-12-24")
assert(not Tasks.parseDate("31.4.2026") and not Tasks.parseDate("tomorrow") and not Tasks.parseDate("2026-13-01") and not Tasks.parseDate("1.1.123"))
check("typed dates")

local plugin = Craft:new{ ui = { menu = { registerToMainMenu = function() end } } }
plugin:onCraftBrowse(); tidy(); log = {}
tap("Tasks"); check("open tasks")
assert(#log == 3, #log); assert(row("Today and overdue").mandatory == "2" and row("Upcoming").mandatory == "1" and row("Inbox").mandatory == "2" and row("Completed").mandatory == "")
check("lists and their counts")
tap("Today and overdue"); assert(ids() == "a1 a2", ids()); assert(row("water plants").mandatory == "Today", row("water plants").mandatory)
assert(row("old one").mandatory == "\226\134\187 02 Jan 2020", row("old one").mandatory); check("by date, today and repeating marked")
menu().close_callback(); tap("Inbox"); assert(ids() == "i1 i3", ids()); check("inbox shows open tasks in Craft's order")
menu().close_callback(); tap("Completed"); assert(ids() == "l2 l1", ids()); check("completed, newest first")
menu().close_callback(); tap("Inbox")

log = {}; tap("first"); assert(labels() == "Tick off|Edit|Date\226\128\166|Cancel", labels()); press("Tick off")
local s = sent(); assert(#s == 1 and s[1].method == "PUT" and s[1].path == "/tasks")
local u = s[1].body.tasksToUpdate[1]; assert(u.id == "i1" and u.taskInfo.state == "done" and u.taskInfo.scheduleDate == nil and u.markdown == nil)
assert(message() == "Saved to Craft.", message()); check("tick off")
tidy(); answer = "todo"; menu():onMenuSelect(row("first")); press("Tick off"); assert(message():find("repeats"), message()); check("repeating task"); answer = nil
tidy(); answer = "gone"; tap("first"); press("Tick off"); assert(message():find("no longer in Craft"), message()); check("task gone")
tidy(); answer = "lost"; tap("first"); press("Tick off"); assert(message():find("boom") and message():find("Check in Craft"), message()); check("failed change"); answer = nil

tidy(); log = {}; tap("first"); press("Edit"); assert(editor().input == "first"); enter("first <b>\nmore")
u = sent()[1].body.tasksToUpdate[1]; assert(u.markdown == "first \\<b> more" and u.taskInfo == nil, u.markdown); assert(not editor()); check("edit text")
tidy(); log = {}; tap("first"); press("Edit"); lists.inbox[1].markdown = "- [ ] changed elsewhere"; enter("mine")
assert(#sent() == 0 and message():find("changed in Craft") and editor(), message()); check("text changed in Craft is not overwritten")
tidy(); tap("changed elsewhere"); press("Edit"); log = {}; enter("  "); assert(#sent() == 0 and message():find("no text")); check("empty text refused")
tidy(); tap("changed elsewhere"); press("Date"); assert(labels() == "Today|Tomorrow|Another date\226\128\166|Cancel", labels()); log = {}; press("Today")
assert(sent()[1].body.tasksToUpdate[1].taskInfo.scheduleDate == today); check("date: today")
tidy(); tap("changed elsewhere"); press("Date"); press("Another date"); log = {}; enter("31.2.2027"); assert(#sent() == 0 and message():find("not a date")); enter("24.12.2027")
assert(sent()[1].body.tasksToUpdate[1].taskInfo.scheduleDate == "2027-12-24"); check("another date")

tidy(); menu().close_callback(); tap("Today and overdue"); tap("old one"); press("Date"); assert(labels():find("Remove date")); log = {}; press("Remove date")
assert(sent()[1].body.tasksToUpdate[1].taskInfo.scheduleDate == "craftnull9d3e1f"); check("remove date")
tidy(); tap("New task"); assert(editor().title == "New task (Today)", editor().title); log = {}; enter("buy milk")
local made = sent()[1].body.tasks[1]; assert(sent()[1].method == "POST" and made.markdown == "buy milk" and made.location.type == "inbox" and made.taskInfo.scheduleDate == today); check("new task for today")
tidy(); menu().close_callback(); tap("New task"); log = {}; enter("someday")
assert(sent()[1].body.tasks[1].taskInfo.scheduleDate == "craftnull9d3e1f"); check("new task without a date")

local json, real, body = package.loaded.json, package.loaded.json.encode, nil
json.encode = function() return '{"scheduleDate":"craftnull9d3e1f"}' end
local keep = Api.request
Api.request = function(_, _, _, b) body = b return { items = { { id = "x" } } } end
Api.load():updateTask("x", { scheduled = false })
assert(body == '{"scheduleDate":null}', body); json.encode, Api.request = real, keep; check("removed date is sent as null")

tidy(); tap("Inbox"); log = {}; tap("in a note"); assert(labels():find("Open note"), labels()); press("Open note")
assert(plugin.view and plugin.view.doc.id == "DOC-1"); check("open the note of a task")
plugin:closeAll(); plugin:onCraftBrowse(); tidy()
package.loaded.craft_store.removeData("tasks-active"); refuse = 404; tap("Tasks"); assert(message():find("no access to tasks"), message()); check("connection without tasks")
F.cleanup()
print("RESULT ALL TASK TESTS PASSED")
