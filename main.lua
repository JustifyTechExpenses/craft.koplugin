--[[--
Browse, read and edit Craft documents, including adding handwritten pages and
creating notes. It never deletes anything in Craft.

@module koplugin.craft
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

-- Load sibling files under unique names, so they cannot collide with other plugins.
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local function sibling(name, as)
    if not package.loaded[as] then package.loaded[as] = dofile(plugin_dir .. name .. ".lua") end
    return package.loaded[as]
end
local _ = sibling("i18n", "craft_i18n")
local Render = sibling("render", "craft_render")
local Api = sibling("api", "craft_api")
local Store = sibling("store", "craft_store")
local Editor = sibling("editor", "craft_editor")
sibling("ink", "craft_ink")
local Bridge = sibling("penbridge", "craft_penbridge")
local Canvas = sibling("canvas", "craft_canvas")
local View = sibling("view", "craft_view")
local Order = sibling("order", "craft_order")
local Tasks = sibling("tasks", "craft_tasks")

local Craft = WidgetContainer:extend{
    name = "craft",
    is_doc_only = false,
}

function Craft:init()
    Dispatcher:registerAction("craft_browse", {
        category = "none", event = "CraftBrowse", title = _("Craft notes"), general = true,
    })
    self.ui.menu:registerToMainMenu(self)
end

function Craft:addToMainMenu(menu_items)
    menu_items.craft = {
        text = _("Craft notes"),
        sorting_hint = "tools",
        callback = function() self:onCraftBrowse() end,
    }
end

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

local function guard(fn)
    local ok, err = pcall(fn)
    if not ok then
        logger.err("Craft:", err)
        notify(_("Craft notes ran into an error. Details are in crash.log."))
    end
end

-- Shows a message, lets the screen refresh, then runs the blocking work.
local function busy(text, work)
    local message = InfoMessage:new{ text = text }
    UIManager:show(message)
    UIManager:forceRePaint()
    UIManager:nextTick(function()
        local after
        guard(function() after = work() end)
        UIManager:close(message)
        if after then guard(after) end
    end)
end

local function online(work)
    NetworkMgr:runWhenOnline(function() guard(work) end)
end

-- A level of the browser: the top, or one folder.
local ROOT = {}
local DAILY = { id = "daily_notes", name = _("Daily notes"), folders = {} }
local STAR, FOLDER, PLUS, BOX = "\226\152\133 ", "\226\150\184 ", "\239\188\139 ", "\226\152\144 "

local PLACE_NAMES = { unsorted = _("Unsorted"), templates = _("Templates"), daily_notes = _("Daily notes") }

local function folderName(f)
    return PLACE_NAMES[f.id] or f.name
end

local function cacheName(level)
    return level.folder and ("folder-" .. level.folder.id)
end

local function cached(level)
    if level.folder then return Store.loadData(cacheName(level)) end
    return Store.loadList()
end

local function findFolder(tree, id)
    for __, f in ipairs(tree or {}) do
        if f.id == id then return f end
        local deeper = findFolder(f.folders, id)
        if deeper then return deeper end
    end
end

local SORT_NAMES = { modified = _("Last edited"), created = _("Date created"), title = _("Title") }
local STALE = 300 -- seconds after which a list is asked for again when opened
local last_search = ""
local fetched = {} -- list name to the time it was last loaded from Craft

local function sortOrder()
    local how = G_reader_settings:readSetting("craft_sort")
    return SORT_NAMES[how] and how or "modified"
end

function Craft:onCraftBrowse()
    guard(function() self:browse() end)
    return true
end

function Craft:browse()
    self:closeAll()
    -- Lists from another connection would be misleading.
    local api = Api.load(Store.config)
    if api and api.url then
        local source = Store.loadData("source")
        if source and source.url ~= api.url then
            Store.removeData("folders")
            Store.removeData("documents")
            for __, list in ipairs(Tasks.LISTS) do Store.removeData("tasks-" .. list) end
        end
        Store.saveData("source", { url = api.url })
    end
    self:openLevel(ROOT)
end

--- Rows for the results of a search.
local function resultItems(level)
    local items = {}
    for __, r in ipairs(level.results) do
        items[#items + 1] = {
            text = r.doc.title .. "  \226\128\148  " .. r.snippet,
            doc = r.doc,
            blocks = r.blocks,
        }
    end
    return items
end

function Craft:items(level)
    if level.results then return resultItems(level) end
    if level.tasks then return self:taskItems(level) end
    local items = {}
    local how = sortOrder()
    local function note(doc, starred)
        -- Beside each note: the date it is sorted by, and whether it is saved.
        local info = {}
        if how ~= "title" and not doc.date then info[#info + 1] = Order.day(doc[how], _("%d %b %Y")) end
        if Store.saved(doc) then info[#info + 1] = _("saved") end
        items[#items + 1] = {
            text = (starred and STAR or "") .. doc.title,
            mandatory = table.concat(info, "  \194\183  "),
            doc = doc,
        }
    end
    local function folder(f)
        items[#items + 1] = { text = FOLDER .. folderName(f), mandatory = f.count and tostring(f.count) or "", folder = f }
    end
    local tree = not level.folder and Store.loadData("folders")
    if not level.folder then
        for __, doc in ipairs(Order.sorted(Store.pins(), how)) do note(doc, true) end
    end
    local place = level.folder and level.folder.id
    items[#items + 1] = {
        text = level.folder and _("Search in this folder\226\128\166") or _("Search\226\128\166"),
        action = "search",
    }
    if place ~= DAILY.id then
        local text = _("New note")
        if tree then text = text .. " (" .. _("in Unsorted") .. ")" end
        items[#items + 1] = { text = PLUS .. text, action = "new" }
    end
    if not level.folder then
        items[#items + 1] = { text = BOX .. _("Tasks"), list = "hub" }
    end
    if tree then
        for __, f in ipairs(tree) do
            if f.id ~= "templates" or (f.count or 0) > 0 then folder(f) end
        end
        if not findFolder(tree, DAILY.id) then folder(DAILY) end
        return items
    end
    if level.folder then
        for __, f in ipairs(level.folder.folders or {}) do folder(f) end
    end
    local docs = cached(level)
    if not docs then
        items[#items + 1] = { text = _("Not loaded yet. Tap to load from Craft."), action = "refresh" }
        return items
    end
    docs = Order.sorted(docs, how)
    if level.folder then
        for __, doc in ipairs(docs) do if Store.pinned(doc) then note(doc, true) end end
    end
    for __, doc in ipairs(docs) do
        if not Store.pinned(doc) then note(doc) end
    end
    return items
end

local function levelTitle(level)
    if level.query then return _("Found") .. ": " .. level.query end
    if level.tasks == "hub" then return _("Tasks") end
    if level.tasks then return Tasks.NAMES[level.tasks] end
    return level.folder and folderName(level.folder) or _("Craft notes")
end

function Craft:openLevel(level)
    local plugin = self
    local entry = { level = level }
    entry.menu = Menu:new{
        -- A name of its own: ZenOS takes an unnamed full-screen list for one of
        -- its library views and shortens it to make room for a bar it never
        -- draws here. The strip left over kept showing whatever was there
        -- before, such as the buttons of a note just closed.
        name = "craft_notes",
        title = levelTitle(level),
        multilines_show_more_text = level.results ~= nil or (level.tasks and level.tasks ~= "hub") or false,
        item_table = self:items(level),
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            guard(function()
                if level.results then plugin:askSearch(level.within)
                elseif level.tasks then plugin:taskListActions(level)
                else plugin:listActions(level) end
            end)
        end,
        onMenuSelect = function(__, item)
            guard(function()
                if item.task then plugin:taskActions(level, item.task)
                elseif item.list then plugin:openLevel({ tasks = item.list })
                elseif item.action == "newtask" then plugin:newTask(level)
                elseif item.action == "refresh" and level.tasks then plugin:refreshTasks(level)
                elseif item.action == "refresh" then plugin:refresh(level)
                elseif item.action == "new" then plugin:newNote(level)
                elseif item.action == "search" then plugin:askSearch(level.folder)
                elseif item.folder then plugin:openLevel({ folder = item.folder })
                elseif item.doc then plugin:openDocument(item.doc, nil, item.blocks) end
            end)
            return true
        end,
        onMenuHold = function(__, item)
            if item.doc then guard(function() plugin:pinActions(item.doc) end) end
            return true
        end,
        close_callback = function() plugin:closeLevel(entry) end,
    }
    self.levels = self.levels or {}
    self.levels[#self.levels + 1] = entry
    UIManager:show(entry.menu)
    if level.results then return end
    if level.tasks then return self:tasksOpened(level) end
    local has_notes = level.folder or not Store.loadData("folders")
    if not level.folder and not Store.loadData("folders") and not Store.loadList() then
        self:refresh(level)
    elseif level.folder and not cached(level) then
        self:refresh(level, true)
    elseif has_notes and NetworkMgr:isConnected() then
        -- "Last edited" is only as good as the list, so do not keep an old one.
        local when = fetched[cacheName(level) or "documents"]
        if not when or os.time() - when > STALE then self:refresh(level, true) end
    end
end

function Craft:closeLevel(entry)
    for i = #(self.levels or {}), 1, -1 do
        if self.levels[i] == entry then table.remove(self.levels, i) end
    end
    UIManager:close(entry.menu)
end

function Craft:closeAll()
    if self.view then UIManager:close(self.view) end
    self.view = nil
    while self.levels and #self.levels > 0 do self:closeLevel(self.levels[#self.levels]) end
end

--- @param to_start boolean|nil show the first page instead of staying
function Craft:redraw(to_start)
    for __, entry in ipairs(self.levels or {}) do
        entry.menu:switchItemTable(nil, self:items(entry.level), to_start and 1 or -1)
    end
end

--- A dialog of choices. `choices` is a list of { text, function }.
local function choose(title, choices, closed)
    local dialog
    local buttons = {}
    local function button(text, fn)
        buttons[#buttons + 1] = { { text = text, callback = function()
            UIManager:close(dialog)
            if closed then closed() end
            if fn then guard(fn) end
        end } }
    end
    for __, c in ipairs(choices) do button(c[1], c[2]) end
    button(_("Cancel"))
    dialog = ButtonDialog:new{ title = title, title_align = "center", buttons = buttons, tap_close_callback = closed }
    UIManager:show(dialog)
end

function Craft:chooseOrder()
    local choices = {}
    for __, how in ipairs(Order.CHOICES) do
        local mark = how == sortOrder() and "\226\156\147 " or ""
        choices[#choices + 1] = { mark .. SORT_NAMES[how], function()
            G_reader_settings:saveSetting("craft_sort", how)
            self:redraw(true)
        end }
    end
    choose(_("Sort notes by"), choices)
end

--- Craft's results name notes only by id. This finds their titles, asking for
--- the list of all notes when the stored one is old or does not have them all.
local function titles(api, results)
    local function index(docs)
        local by_id = {}
        for __, doc in ipairs(docs or {}) do by_id[doc.id] = doc end
        return by_id
    end
    local by_id = index(Store.loadData("titles"))
    local recent = fetched.titles and os.time() - fetched.titles <= STALE
    for __, r in ipairs(results) do
        if not by_id[r.doc_id] then recent = false break end
    end
    if recent then return by_id end
    local docs, err = api:documents()
    if not docs then return nil, err end
    Store.saveData("titles", docs)
    Store.refreshPins(docs)
    fetched.titles = os.time()
    return index(docs)
end

--- @param within table|nil the folder to search; nil for all notes
function Craft:askSearch(within)
    local dialog
    local function search()
        local text = dialog:getInputText():gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
        if text == "" then return notify(_("Please enter something to look for."), 2) end
        last_search = text
        local api = self:api()
        if not api then return end
        online(function()
            busy(_("Searching in Craft\226\128\166"), function()
                local results, err = api:search(text, within)
                if not results then return function() notify(err) end end
                local found = {}
                if #results > 0 then
                    local by_id, titles_err = titles(api, results)
                    if not by_id then return function() notify(titles_err) end end
                    for __, r in ipairs(results) do
                        -- Notes that are not in the list, such as deleted ones, are left out.
                        local doc = by_id[r.doc_id]
                        if doc then
                            found[#found + 1] = { doc = doc, blocks = r.blocks, snippet = Render.snippet(r.markdown) }
                        end
                    end
                end
                return function()
                    if #found == 0 then return notify(_("Nothing found for") .. " \"" .. text .. "\".", 3) end
                    UIManager:close(dialog)
                    -- A new search takes the place of the previous results.
                    local top = self.levels and self.levels[#self.levels]
                    if top and top.level.results then self:closeLevel(top) end
                    self:openLevel({ results = found, query = text, within = within })
                end
            end)
        end)
    end
    dialog = InputDialog:new{
        title = within and (_("Search in") .. " " .. folderName(within)) or _("Search all notes"),
        input = last_search,
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function() guard(search) end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Craft:listActions(level)
    local choices = { { level.folder and _("Search in this folder") or _("Search"), function() self:askSearch(level.folder) end } }
    if not (level.folder and level.folder.id == DAILY.id) then
        choices[#choices + 1] = { _("New note"), function() self:newNote(level) end }
        choices[#choices + 1] = { _("Sort by") .. ": " .. SORT_NAMES[sortOrder()], function() self:chooseOrder() end }
    end
    choices[#choices + 1] = { _("Update from Craft"), function() self:refresh(level) end }
    local save = not level.folder and Store.loadData("folders") and _("Save pinned notes for offline reading")
        or _("Save these notes for offline reading")
    choices[#choices + 1] = { save, function() self:saveAll(level) end }
    choose(level.folder and folderName(level.folder) or _("Craft notes"), choices)
end

function Craft:togglePin(doc)
    local pinned = Store.togglePin(doc)
    self:redraw()
    notify(pinned and _("Pinned to the top of your notes.") or _("No longer pinned."), 2)
    return pinned
end

function Craft:pinActions(doc)
    choose(doc.title, {
        { Store.pinned(doc) and _("Unpin") or _("Pin to the top"), function() self:togglePin(doc) end },
        { _("Open"), function() self:openDocument(doc) end },
    })
end

function Craft:api()
    local api, err = Api.load(Store.config)
    if not api then notify(err) end
    return api
end

--- @param notes_only boolean|nil for a folder, ask for its notes but not for the
---   folder tree
function Craft:refresh(level, notes_only)
    local api = self:api()
    if not api then return end
    local function loaded(name, docs)
        Store.saveData(name, docs)
        Store.refreshPins(docs)
        fetched[name] = os.time()
    end
    online(function()
        busy(_("Asking Craft for your notes\226\128\166"), function()
            if notes_only and level.folder then
                local docs, docs_err = api:folderDocuments(level.folder)
                if not docs then return function() notify(docs_err) end end
                loaded(cacheName(level), docs)
                return function() self:redraw() end
            end
            local tree, err, code = api:folders()
            -- A connection for selected notes only has no folders.
            if not tree and code ~= 404 then return function() notify(err) end end
            if level.folder then
                local folder = level.folder.id == DAILY.id and DAILY or findFolder(tree, level.folder.id)
                if not folder then return function() notify(_("This folder is no longer in Craft.")) end end
                local docs, docs_err = api:folderDocuments(folder)
                if not docs then return function() notify(docs_err) end end
                level.folder = folder
                loaded(cacheName(level), docs)
            end
            if tree then
                Store.saveData("folders", tree)
            else
                Store.removeData("folders")
                local docs, docs_err = api:documents()
                if not docs then return function() notify(docs_err) end end
                loaded("documents", docs)
            end
            return function() self:redraw() end
        end)
    end)
end

function Craft:newNote(level)
    local dialog
    local function create()
        local title = dialog:getInputText():gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
        if title == "" then return notify(_("Please enter a title."), 2) end
        local api = self:api()
        if not api then return end
        online(function()
            busy(_("Creating the note in Craft\226\128\166"), function()
                local doc, err, code = api:createDocument(title, level.folder and level.folder.id)
                if not doc then
                    return function()
                        if code == 404 or code == 403 then
                            notify(_("This Craft connection cannot create notes. In Craft, make an \"All Documents\" connection with read and write access, and put its address and key into the connection file on the Kindle."))
                        else
                            notify(err .. "\n" .. _("Check in Craft before trying again."))
                        end
                    end
                end
                doc.modified = Order.now()
                doc.created = doc.modified
                -- Add it to the lists on the Kindle without asking for them again.
                local name = cacheName(level)
                if not name then name = Store.loadData("folders") and "folder-unsorted" or "documents" end
                local docs = Store.loadData(name)
                if docs then
                    table.insert(docs, 1, doc)
                    Store.saveData(name, docs)
                end
                return function()
                    UIManager:close(dialog)
                    self:redraw()
                    self:openDocument(doc)
                end
            end)
        end)
    end
    dialog = InputDialog:new{
        title = _("Title of the new note"),
        input = "",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Create"), is_enter_default = true, callback = function() guard(create) end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

--- Shows a note, or updates the view if it already shows this one.
--- @param anchor string|nil id of an element that should be on the page
--- @param status string|nil
--- @param matches table|nil ids of elements a search found; the first one that
---   is shown is marked and brought into view
function Craft:showNote(doc, note, anchor, status, matches)
    local entries = Render.entries(note.root)
    local marked
    if matches then
        local there = {}
        for __, entry in ipairs(entries) do
            if entry.id then there[entry.id] = true end
        end
        for __, id in ipairs(matches) do
            if there[id] then marked, anchor = id, id break end
        end
    end
    if self.view and not self.view.closed and self.view.doc.id == doc.id then
        self.view.marked = marked or self.view.marked
        self.view:setContent(entries, status, anchor)
        return
    end
    if self.view then UIManager:close(self.view) end
    local plugin = self
    self.view = View:new{
        doc = doc,
        entries = entries,
        marked = marked,
        status = status,
        pinned = Store.pinned(doc) ~= nil,
        image_file = function(url) return Store.imageFile(doc, url) end,
        on_element = function(entry) guard(function() plugin:elementActions(doc, entry) end) end,
        on_add = function() guard(function() plugin:addText(doc) end) end,
        on_ink = function() guard(function() plugin:addHandwriting(doc) end) end,
        on_reload = function() guard(function() plugin:openDocument(doc, plugin.view and plugin.view:anchor()) end) end,
        on_pin = function() return plugin:togglePin(doc) end,
        on_closed = function(view)
            if plugin.view == view then plugin.view = nil end
            guard(function() plugin:redraw() end)
        end,
    }
    if anchor then self.view:setContent(entries, status, anchor) end
    UIManager:show(self.view)
end

function Craft:openDocument(doc, anchor, matches)
    local saved = Store.load(doc)
    local function showSaved()
        self:showNote(doc, saved, anchor, _("copy from") .. " " .. os.date(_("%Y-%m-%d %H:%M"), saved.fetched), matches)
    end
    local function fetch()
        local api = self:api()
        if not api then
            if saved then showSaved() end
            return
        end
        busy(_("Loading note from Craft\226\128\166"), function()
            local note, err, missing = Store.fetch(api, doc)
            return function()
                if note then
                    self:showNote(doc, note, anchor, nil, matches)
                    if missing > 0 then notify(_("Some images could not be downloaded."), 3) end
                elseif saved then
                    showSaved()
                    notify(err .. "\n" .. _("Showing the saved copy."), 4)
                else
                    notify(err)
                end
            end
        end)
    end
    if NetworkMgr:isConnected() then fetch()
    elseif saved then
        showSaved()
        notify(_("Offline. Showing the saved copy."), 3)
    else
        online(fetch)
    end
end

--- What can be done with the element that was tapped.
function Craft:elementActions(doc, entry)
    local view = self.view
    local choices = {}
    local function choice(text, fn) choices[#choices + 1] = { text, fn } end
    local p = entry.paragraph
    if p then
        choice(_("Edit"), function() self:editParagraph(doc, p) end)
        local toggled, done = Render.toggleTask(p.markdown)
        if toggled then
            choice(done and _("Tick off") or _("Untick"), function() self:saveTask(doc, p, toggled) end)
        end
    end
    local file = entry.kind == "image" and entry.url and Store.imageFile(doc, entry.url)
    if file then
        choice(_("View picture"), function()
            UIManager:show(ImageViewer:new{ file = file, fullscreen = true, with_title_bar = false })
        end)
    end
    choice(_("Add text below"), function() self:addText(doc, entry) end)
    choice(_("Handwrite below"), function() self:addHandwriting(doc, entry) end)
    local title = entry.kind == "image" and _("Picture") or entry.kind == "line" and _("Divider")
        or Render.excerpt(entry.text)
    view:select(entry)
    choose(title, choices, function() if not view.closed then view:select(nil) end end)
end

--- Offers text left over from an earlier attempt before opening the editor.
local function withDraft(doc, key, current, open)
    local draft = Store.loadDraft(doc.id, key)
    if not draft or draft == current then return open(current) end
    UIManager:show(ConfirmBox:new{
        text = _("There is unsaved text from earlier:") .. "\n\n" .. Render.cut(draft, 300),
        ok_text = _("Use it"),
        ok_callback = function() guard(function() open(draft) end) end,
        cancel_text = _("Discard it"),
        cancel_callback = function()
            Store.removeDraft(doc.id, key)
            guard(function() open(current) end)
        end,
        dismissable = false,
    })
end

--- Fetches the note again after a change and shows the place that changed.
--- @return function to run on the screen
function Craft:reloaded(api, doc, anchor, message, timeout)
    local names = { "documents" }
    for __, entry in ipairs(self.levels or {}) do
        names[#names + 1] = cacheName(entry.level)
    end
    Store.touch(doc.id, names, Order.now())
    local note = Store.fetch(api, doc)
    return function()
        if note then self:showNote(doc, note, anchor) end
        if not note then
            notify(message .. "\n" .. _("The note could not be loaded again. Use Reload."))
        else
            notify(message, timeout)
        end
    end
end

--- @param spec table { key, title, text, original, anchor, save(api, text),
---   at_end(api, text) } where save and at_end return an Editor status and detail
function Craft:editorDialog(doc, spec)
    local dialog
    local function keep()
        local value = dialog:getInputText()
        if value ~= spec.original then Store.saveDraft(doc.id, spec.key, value) end
        return value
    end
    local function submit(save)
        local value = keep()
        local api = self:api()
        if not api then return end
        online(function()
            busy(_("Saving to Craft\226\128\166"), function()
                local status, detail = save(api, value)
                if status == "saved" or status == "differs" or status == "moved" then
                    Store.removeDraft(doc.id, spec.key)
                    local message, timeout, anchor = _("Saved to Craft."), 2, spec.anchor
                    if status == "differs" then
                        message, timeout = _("Saved, but Craft stored it slightly differently:") .. "\n\n" .. Render.cut(detail, 300), nil
                    else
                        anchor = detail or anchor
                    end
                    if status == "moved" then
                        message, timeout = _("Saved to Craft, but not directly below the element you chose."), nil
                    end
                    local after = self:reloaded(api, doc, anchor, message, timeout)
                    return function()
                        UIManager:close(dialog)
                        after()
                    end
                end
                return function()
                    if status == "unchanged" then
                        notify(_("Nothing was changed."), 2)
                    elseif status == "invalid" and detail == "blank" then
                        notify(_("A paragraph cannot contain an empty line. Use \"Add text below\" for new paragraphs."))
                    elseif status == "invalid" then
                        notify(_("There is no text to save. Deleting is not supported."))
                    elseif status == "conflict" then
                        UIManager:close(dialog)
                        self:openDocument(doc, spec.anchor) -- show the current text
                        notify(_("This text was changed in Craft in the meantime, so nothing was overwritten. Your version is kept and offered when you edit it again."))
                    elseif status == "gone" then
                        UIManager:show(ConfirmBox:new{
                            text = _("The element this was meant to follow is no longer in the note. Add the text at the end instead?"),
                            ok_text = _("Add at the end"),
                            ok_callback = function() guard(function() submit(spec.at_end) end) end,
                        })
                    else
                        notify(tostring(detail) .. "\n" .. _("Your text is kept. Check the note in Craft before trying again."))
                    end
                end
            end)
        end)
    end
    dialog = InputDialog:new{
        title = spec.title,
        input = spec.text,
        allow_newline = true,
        text_height = Device.screen:scaleBySize(160),
        buttons = { {
            { text = _("Close"), id = "close", callback = function()
                keep()
                UIManager:close(dialog)
            end },
            { text = _("Save to Craft"), callback = function() guard(function() submit(spec.save) end) end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Craft:editParagraph(doc, p)
    withDraft(doc, p.id, p.markdown, function(text)
        self:editorDialog(doc, {
            key = p.id, title = _("Edit"), text = text, original = p.markdown, anchor = p.id,
            save = function(api, value) return Editor.update(api, doc.id, p, value) end,
        })
    end)
end

function Craft:saveTask(doc, p, markdown)
    local api = self:api()
    if not api then return end
    online(function()
        busy(_("Saving to Craft\226\128\166"), function()
            local status, detail = Editor.update(api, doc.id, p, markdown)
            if status == "saved" or status == "differs" then
                return self:reloaded(api, doc, p.id, _("Saved to Craft."), 2)
            end
            return function()
                if status == "conflict" then
                    self:openDocument(doc, p.id)
                    notify(_("This task was changed in Craft in the meantime, so nothing was overwritten."))
                else
                    notify(tostring(detail))
                end
            end
        end)
    end)
end

--- @param entry table|nil the element the text should follow; nil for the end
function Craft:addText(doc, entry)
    local key = entry and ("new-" .. entry.id) or "new"
    withDraft(doc, key, "", function(text)
        self:editorDialog(doc, {
            key = key,
            title = entry and _("Add text below") or (_("Add text to") .. " " .. doc.title),
            text = text,
            original = "",
            anchor = entry and entry.id,
            save = function(api, value) return Editor.append(api, doc.id, value, entry and entry.id) end,
            at_end = function(api, value) return Editor.append(api, doc.id, value) end,
        })
    end)
end

function Craft:addHandwriting(doc, entry)
    if not Bridge.available() then
        return notify(_("Handwriting needs a KOReader version with pen support."))
    end
    local after
    if entry then
        local excerpt = entry.kind == "image" and _("Picture") or entry.kind == "line" and _("Divider")
            or Render.excerpt(entry.text, 50)
        after = { id = entry.id, excerpt = excerpt }
    end
    UIManager:show(Canvas:new{
        doc = doc,
        after = after,
        on_send = function(canvas) guard(function() self:sendHandwriting(doc, canvas) end) end,
    }, "full")
end

function Craft:sendHandwriting(doc, canvas, at_end)
    local api = self:api()
    if not api then return end
    local after = not at_end and canvas.after and canvas.after.id or nil
    online(function()
        busy(_("Sending to Craft\226\128\166"), function()
            local file = Store.root .. "/drafts/" .. doc.id .. ".png"
            canvas:persist() -- also makes sure the folder exists
            local data
            if canvas:export(file) then
                local handle = io.open(file, "rb")
                data = handle and handle:read("*a")
                if handle then handle:close() end
            end
            if not data then return function() notify(_("The page could not be saved as an image.")) end end
            local status, detail = Editor.appendImage(api, doc.id, "handwriting-" .. os.date("%Y%m%d-%H%M%S") .. ".png", data, after)
            os.remove(file)
            if status == "gone" then
                return function()
                    UIManager:show(ConfirmBox:new{
                        text = _("The element this page was meant to follow is no longer in the note. Add the page at the end instead?"),
                        ok_text = _("Add at the end"),
                        ok_callback = function() guard(function() self:sendHandwriting(doc, canvas, true) end) end,
                    })
                end
            elseif status ~= "saved" and status ~= "moved" then
                return function()
                    notify(tostring(detail) .. "\n" .. _("Your page is kept. Check the note in Craft before sending again."))
                end
            end
            local message, timeout = _("Handwriting added to Craft."), 2
            if status == "moved" then
                message, timeout = _("Handwriting added to Craft, but not directly below the element you chose."), nil
            end
            local reload = self:reloaded(api, doc, detail or after, message, timeout)
            return function()
                canvas:discard()
                reload()
            end
        end)
    end)
end

function Craft:saveNotes(api, docs)
    busy(_("Saving notes. This can take a while\226\128\166"), function()
        local done, failed = 0, 0
        for __, doc in ipairs(docs) do
            if Store.fetch(api, doc) then done = done + 1 else failed = failed + 1 end
            if failed >= 3 then break end
            if #docs > 40 then require("socket").sleep(0.7) end -- stay under Craft's request limit
        end
        return function()
            self:redraw()
            notify(string.format(_("Saved %d of %d notes."), done, #docs))
        end
    end)
end

--- At the top of a folder tree only the pinned notes are saved: all notes of a
--- whole space would keep KOReader busy for a very long time.
function Craft:saveAll(level)
    local pinned_only = not level.folder and Store.loadData("folders") ~= nil
    if pinned_only and #Store.pins() == 0 then
        return notify(_("Pin notes first, or open a folder and save its notes from there."))
    end
    local api = self:api()
    if not api then return end
    online(function()
        busy(_("Asking Craft for your notes\226\128\166"), function()
            local docs, err
            if level.folder then
                docs, err = api:folderDocuments(level.folder)
                if docs then Store.saveData(cacheName(level), docs) end
            elseif pinned_only then
                docs = Store.pins()
            else
                docs, err = api:documents()
                if docs then Store.saveList(docs) end
            end
            if not docs then return function() notify(err) end end
            return function()
                if #docs <= 25 then return self:saveNotes(api, docs) end
                UIManager:show(ConfirmBox:new{
                    text = string.format(_("Save %d notes? This takes at least %d minutes, and KOReader cannot be used meanwhile."),
                        #docs, math.ceil(#docs / 60)),
                    ok_text = _("Save"),
                    ok_callback = function() guard(function() self:saveNotes(api, docs) end) end,
                })
            end
        end)
    end)
end

Tasks.install(Craft, { notify = notify, guard = guard, busy = busy, online = online, choose = choose })

return Craft
