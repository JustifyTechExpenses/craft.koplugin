-- Craft's tasks: the lists, and what can be done with a task. Nothing here
-- deletes a task.
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local _ = require("craft_i18n")
local Editor = require("craft_editor")
local Render = require("craft_render")
local Store = require("craft_store")

local Tasks = {}

--- Craft's names for the lists, in the order they are offered.
Tasks.LISTS = { "active", "upcoming", "inbox", "logbook" }
Tasks.NAMES = {
    active = _("Today and overdue"),
    upcoming = _("Upcoming"),
    inbox = _("Inbox"),
    logbook = _("Completed"),
}
-- The lists counted on the first screen. The completed one is long and only
-- loaded when it is opened.
local OVERVIEW = { "active", "upcoming", "inbox" }
local COMPLETED_SHOWN = 200

local OPEN_BOX, DONE_BOX, DROPPED_BOX = "\226\152\144 ", "\226\152\145 ", "\226\152\146 "
local FOLDER, PLUS, REPEATS = "\226\150\184 ", "\239\188\139 ", "\226\134\187 "
local STALE = 300 -- seconds after which a list is asked for again when opened

local fetched = {} -- list to the time it was last loaded from Craft

local function cacheName(list)
    return "tasks-" .. list
end

--- The text of a task without its checkbox.
function Tasks.text(markdown)
    return (markdown:gsub("^%s*[-*+] %[[^%]]?%]%s*", ""))
end

--- A task as one line for a list or a dialog.
function Tasks.line(markdown)
    return Render.excerpt(Render.inline(Tasks.text(markdown)), 200)
end

--- What a list shows, in its order: open tasks by date or as Craft sends them,
--- completed ones newest first.
function Tasks.arrange(tasks, list)
    local out, place = {}, {}
    for __, t in ipairs(tasks) do
        if (t.state == "todo") == (list ~= "logbook") then
            out[#out + 1] = t
            place[t] = #out
        end
    end
    if list == "inbox" then return out end
    table.sort(out, function(a, b)
        if list == "logbook" then
            local x, y = a.finished or "", b.finished or ""
            if x ~= y then return x > y end
        else
            local x, y = a.scheduled or a.deadline or "9", b.scheduled or b.deadline or "9"
            if x ~= y then return x < y end
        end
        return place[a] < place[b]
    end)
    if list == "logbook" then
        for i = #out, COMPLETED_SHOWN + 1, -1 do out[i] = nil end
    end
    return out
end

--- Reads a date typed by hand: 2026-12-24, 24.12.2026, 24.12.26 or 24.12.
--- @return string|nil the date as YYYY-MM-DD
function Tasks.parseDate(text, this_year)
    text = text:gsub("%s", "")
    local y, m, d = text:match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
    if not y then
        d, m, y = text:match("^(%d%d?)%.(%d%d?)%.(%d*)$")
        if not d then return nil end
        if y == "" then y = this_year or os.date("%Y")
        elseif #y == 2 then y = "20" .. y
        elseif #y ~= 4 then return nil end
    end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    -- A day that does not exist, such as 31 April, comes back as another one.
    local real = os.date("*t", os.time{ year = y, month = m, day = d, hour = 12 })
    if real.year ~= y or real.month ~= m or real.day ~= d then return nil end
    return string.format("%04d-%02d-%02d", y, m, d)
end

--- Today, or a number of days from today, as YYYY-MM-DD.
function Tasks.day(ahead)
    local now = os.date("*t")
    return os.date("%Y-%m-%d", os.time{ year = now.year, month = now.month, day = now.day + (ahead or 0), hour = 12 })
end

local function showDate(iso)
    if iso == Tasks.day() then return _("Today") end
    local y, m, d = iso:match("^(%d+)-(%d+)-(%d+)")
    if not y then return iso end
    return os.date(_("%d %b %Y"), os.time{ year = y, month = m, day = d, hour = 12 })
end

local function row(task)
    local box = task.state == "done" and DONE_BOX or task.state == "canceled" and DROPPED_BOX or OPEN_BOX
    local info = ""
    if task.scheduled then info = showDate(task.scheduled)
    elseif task.deadline then info = _("due") .. " " .. showDate(task.deadline) end
    if task.repeats then info = REPEATS .. info end
    return { text = box .. Tasks.line(task.markdown), mandatory = info, task = task }
end

--- Adds the task screens to the plugin.
--- @param ui table the helpers of the main file: notify, guard, busy, online, choose
function Tasks.install(Craft, ui)
    local notify, guard, busy, online, choose = ui.notify, ui.guard, ui.busy, ui.online, ui.choose

    function Craft:taskItems(level)
        local items = {}
        if level.tasks ~= "logbook" then
            items[#items + 1] = { text = PLUS .. _("New task"), action = "newtask" }
        end
        if level.tasks == "hub" then
            for __, list in ipairs(Tasks.LISTS) do
                local saved = list ~= "logbook" and Store.loadData(cacheName(list))
                items[#items + 1] = { text = FOLDER .. Tasks.NAMES[list], mandatory = saved and tostring(#saved) or "", list = list }
            end
            return items
        end
        local saved = Store.loadData(cacheName(level.tasks))
        if not saved then
            items[#items + 1] = { text = _("Not loaded yet. Tap to load from Craft."), action = "refresh" }
        elseif #saved == 0 then
            items[#items + 1] = { text = _("No tasks here.") }
        end
        for __, task in ipairs(saved or {}) do items[#items + 1] = row(task) end
        return items
    end

    -- Runs on the screen-blocking side: loads lists and keeps them.
    -- @return boolean|nil, string|nil error
    local function load(api, lists)
        for __, list in ipairs(lists) do
            local tasks, err, code = api:tasks(list)
            if not tasks then
                if code == 404 then return nil, _("This Craft connection has no access to tasks.") end
                return nil, err
            end
            Store.saveData(cacheName(list), Tasks.arrange(tasks, list))
            fetched[list] = os.time()
        end
        return true
    end

    local function listsOf(level)
        return level.tasks == "hub" and OVERVIEW or { level.tasks }
    end

    function Craft:refreshTasks(level)
        local api = self:api()
        if not api then return end
        online(function()
            busy(_("Asking Craft for your tasks\226\128\166"), function()
                local ok, err = load(api, listsOf(level))
                return function()
                    self:redraw()
                    if not ok then notify(err) end
                end
            end)
        end)
    end

    --- Loads what a task screen needs when it is opened.
    function Craft:tasksOpened(level)
        local missing, old = false, false
        for __, list in ipairs(listsOf(level)) do
            if not Store.loadData(cacheName(list)) then missing = true
            elseif not fetched[list] or os.time() - fetched[list] > STALE then old = true end
        end
        if missing or (old and NetworkMgr:isConnected()) then self:refreshTasks(level) end
    end

    --- After a change: every list is out of date, and those on screen are loaded
    --- again. Runs on the screen-blocking side.
    local function reload(plugin, api)
        fetched = {}
        local wanted, seen = {}, {}
        for __, entry in ipairs(plugin.levels or {}) do
            if entry.level.tasks then
                for __, list in ipairs(listsOf(entry.level)) do
                    if not seen[list] then
                        seen[list] = true
                        wanted[#wanted + 1] = list
                    end
                end
            end
        end
        return load(api, wanted)
    end

    local function connected(plugin, text, work)
        local api = plugin:api()
        if not api then return end
        online(function()
            busy(text, function() return work(api) end)
        end)
    end

    --- @param list string the list the task was tapped in
    --- @param change table see Api:updateTask
    --- @param done function|nil to run after success, before the message
    function Craft:changeTask(list, task, change, done)
        connected(self, _("Saving to Craft\226\128\166"), function(api)
            -- Do not write over a text that someone changed meanwhile.
            if change.markdown then
                local now, err = api:tasks(list)
                if not now then return function() notify(err) end end
                local current
                for __, t in ipairs(now) do
                    if t.id == task.id then current = t break end
                end
                if not current or current.markdown ~= task.markdown then
                    reload(self, api)
                    return function()
                        self:redraw()
                        notify(_("This task was changed in Craft in the meantime, so nothing was overwritten."))
                    end
                end
            end
            local result, err, code = api:updateTask(task.id, change)
            local loaded = reload(self, api)
            return function()
                self:redraw()
                if not result then
                    if code == 404 then return notify(_("This task is no longer in Craft.")) end
                    return notify(err .. "\n" .. _("Check in Craft before trying again."))
                end
                if done then done() end
                local message = _("Saved to Craft.")
                if change.state == "done" and result.state == "todo" then
                    message = _("Done. This task repeats and has moved to its next date.")
                end
                if not loaded then message = message .. "\n" .. _("The list could not be loaded again.") end
                notify(message, 2)
            end
        end)
    end

    local function ask(title, input, button, accept)
        local dialog
        local function close() UIManager:close(dialog) end
        dialog = InputDialog:new{
            title = title,
            input = input,
            buttons = { {
                { text = _("Cancel"), id = "close", callback = close },
                { text = button, is_enter_default = true, callback = function()
                    guard(function() accept(dialog:getInputText(), close) end)
                end },
            } },
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    local function oneLine(text)
        return (text:gsub("%c+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
    end

    function Craft:editTask(list, task)
        local before = Tasks.text(task.markdown)
        ask(_("Edit"), before, _("Save to Craft"), function(value, close)
            value = oneLine(value)
            if value == "" then return notify(_("There is no text to save. Deleting is not supported.")) end
            if value == oneLine(before) then return notify(_("Nothing was changed."), 2) end
            self:changeTask(list, task, { markdown = Editor.escape(value) }, close)
        end)
    end

    --- A new task goes to the inbox. Made from the list of today or of coming
    --- tasks, it gets today's or tomorrow's date, so that it appears there.
    function Craft:newTask(level)
        local date, label = nil, nil
        if level.tasks == "active" then date, label = Tasks.day(), _("Today")
        elseif level.tasks == "upcoming" then date, label = Tasks.day(1), _("Tomorrow") end
        ask(_("New task") .. (label and (" (" .. label .. ")") or ""), "", _("Create"), function(value, close)
            value = oneLine(value)
            if value == "" then return notify(_("Please enter a title."), 2) end
            connected(self, _("Saving to Craft\226\128\166"), function(api)
                local made, err = api:addTask(Editor.escape(value), date)
                if not made then
                    return function() notify(err .. "\n" .. _("Check in Craft before trying again.")) end
                end
                local loaded = reload(self, api)
                return function()
                    close()
                    self:redraw()
                    notify(loaded and _("Saved to Craft.") or _("The list could not be loaded again."), 2)
                end
            end)
        end)
    end

    function Craft:taskDate(list, task)
        local function set(date) self:changeTask(list, task, { scheduled = date or false }) end
        local choices = {
            { _("Today"), function() set(Tasks.day()) end },
            { _("Tomorrow"), function() set(Tasks.day(1)) end },
            { _("Another date\226\128\166"), function()
                ask(_("Date, for example 24.12. or 2026-12-24"), "", _("Save to Craft"), function(value, close)
                    local date = Tasks.parseDate(value)
                    if not date then return notify(_("This is not a date."), 2) end
                    close()
                    set(date)
                end)
            end },
        }
        if task.scheduled then choices[#choices + 1] = { _("Remove date"), function() set(nil) end } end
        choose(Tasks.line(task.markdown), choices)
    end

    function Craft:openTaskNote(task)
        local place = task.place
        if place.type == "document" then
            return self:openDocument({ id = place.doc_id, title = place.title }, nil, { task.id })
        end
        local function find(docs)
            for __, doc in ipairs(docs or {}) do
                if doc.date == place.date then return doc end
            end
        end
        local known = find(Store.loadData("folder-daily_notes"))
        if known then return self:openDocument(known, nil, { task.id }) end
        connected(self, _("Loading note from Craft\226\128\166"), function(api)
            local docs, err = api:documents("?location=daily_notes")
            local doc = find(docs)
            return function()
                if doc then return self:openDocument(doc, nil, { task.id }) end
                notify(err or _("The daily note was not found."))
            end
        end)
    end

    function Craft:taskActions(level, task)
        local list = level.tasks
        local choices = {
            task.state == "todo"
                and { _("Tick off"), function() self:changeTask(list, task, { state = "done" }) end }
                or { _("Untick"), function() self:changeTask(list, task, { state = "todo" }) end },
            { _("Edit"), function() self:editTask(list, task) end },
            { _("Date\226\128\166"), function() self:taskDate(list, task) end },
        }
        local place = task.place
        if place.type == "document" or place.type == "dailyNote" then
            choices[#choices + 1] = { _("Open note"), function() self:openTaskNote(task) end }
        end
        local title = Tasks.line(task.markdown)
        if place.type == "document" then title = title .. "\n\n" .. place.title
        elseif place.type == "dailyNote" then title = title .. "\n\n" .. _("Daily notes") .. ": " .. showDate(place.date) end
        choose(title, choices)
    end

    function Craft:taskListActions(level)
        local choices = {}
        if level.tasks ~= "logbook" then
            choices[#choices + 1] = { _("New task"), function() self:newTask(level) end }
        end
        choices[#choices + 1] = { _("Update from Craft"), function() self:refreshTasks(level) end }
        choose(level.tasks == "hub" and _("Tasks") or Tasks.NAMES[level.tasks], choices)
    end
end

return Tasks
