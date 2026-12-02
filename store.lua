-- Saved copies of Craft documents on the device.
local DataStorage = require("datastorage")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5
local _ = require("craft_i18n")

local Store = {}
Store.root = DataStorage:getDataDir() .. "/craft"
Store.config = DataStorage:getSettingsDir() .. "/craft-connection.txt"

local function ensure(dir)
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    return dir
end

local function write(path, data)
    local f = io.open(path .. ".part", "wb")
    if not f then return false end
    local ok = f:write(data)
    ok = f:close() and ok
    return ok and os.rename(path .. ".part", path) and true or false
end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function notePath(doc)
    return Store.root .. "/" .. doc.id .. "/note.json"
end

function Store.saved(doc)
    return lfs.attributes(notePath(doc), "mode") == "file"
end

--- Small tables such as note lists. Names are limited to safe characters.
function Store.saveData(name, data)
    ensure(Store.root)
    local ok, text = pcall(json.encode, data)
    return ok and write(Store.root .. "/" .. name:gsub("[^%w%-_]", "") .. ".json", text) or false
end

function Store.loadData(name)
    local text = read(Store.root .. "/" .. name:gsub("[^%w%-_]", "") .. ".json")
    if not text then return nil end
    local ok, data = pcall(json.decode, text)
    if ok and type(data) == "table" then return data end
end

function Store.removeData(name)
    os.remove(Store.root .. "/" .. name:gsub("[^%w%-_]", "") .. ".json")
end

function Store.saveList(list)
    return Store.saveData("documents", list)
end

function Store.loadList()
    return Store.loadData("documents")
end

--- Notes pinned to the top of the list. Kept on the Kindle only: Craft's API
--- does not say which notes are starred.
function Store.pins()
    return Store.loadData("pins") or {}
end

function Store.pinned(doc)
    for i, p in ipairs(Store.pins()) do
        if p.id == doc.id then return i end
    end
end

--- @return boolean whether the note is pinned afterwards
function Store.togglePin(doc)
    local pins, at = Store.pins(), Store.pinned(doc)
    if at then table.remove(pins, at)
    else pins[#pins + 1] = { id = doc.id, title = doc.title, modified = doc.modified, created = doc.created } end
    Store.saveData("pins", pins)
    return not at
end

--- Brings titles and times of pinned notes up to date from a freshly loaded list.
function Store.refreshPins(docs)
    local pins, by_id, changed = Store.pins(), {}, false
    for __, doc in ipairs(docs) do by_id[doc.id] = doc end
    for __, p in ipairs(pins) do
        local doc = by_id[p.id]
        if doc then
            p.title, p.modified, p.created, changed = doc.title, doc.modified, doc.created, true
        end
    end
    if changed then Store.saveData("pins", pins) end
end

--- Records that a note was just changed from the Kindle, in the named lists and
--- in the pinned notes.
function Store.touch(id, names, time)
    local function mark(name)
        local docs = Store.loadData(name)
        for __, doc in ipairs(docs or {}) do
            if doc.id == id then
                doc.modified = time
                Store.saveData(name, docs)
                return
            end
        end
    end
    mark("pins")
    for __, name in ipairs(names) do mark(name) end
end

local function draftPath(doc_id, key)
    return Store.root .. "/drafts/" .. doc_id .. "_" .. key:gsub("[^%w%-]", "") .. ".txt"
end

--- Unsaved typing is kept on the device until Craft has accepted it.
function Store.saveDraft(doc_id, key, text)
    ensure(Store.root)
    ensure(Store.root .. "/drafts")
    return write(draftPath(doc_id, key), text)
end

function Store.loadDraft(doc_id, key)
    return read(draftPath(doc_id, key))
end

function Store.removeDraft(doc_id, key)
    os.remove(draftPath(doc_id, key))
end

local EXTENSIONS = { ".png", ".jpg", ".gif", ".svg" }

--- The downloaded file for an image address, if it is on the device.
function Store.imageFile(doc, url)
    local base = Store.root .. "/" .. doc.id .. "/img-" .. md5(url)
    for __, ext in ipairs(EXTENSIONS) do
        if lfs.attributes(base .. ext, "mode") == "file" then return base .. ext end
    end
end

local function download(api, doc, url)
    if Store.imageFile(doc, url) then return true end
    local base = Store.root .. "/" .. doc.id .. "/img-" .. md5(url)
    local tmp = base .. ".tmp"
    if not api.download(url, tmp) then return false end
    local head = (read(tmp) or ""):sub(1, 256)
    local ext = head:match("^\137PNG") and ".png"
        or head:match("^\255\216") and ".jpg"
        or head:match("^GIF8") and ".gif"
        or head:match("<svg") and ".svg"
    if ext and os.rename(tmp, base .. ext) then return true end
    os.remove(tmp)
    return false
end

--- Fetches one document and keeps it, with its images, on the device.
--- @return table|nil note { root, fetched }
--- @return string|nil error
--- @return number|nil images that could not be downloaded
function Store.fetch(api, doc)
    local root, err = api:document(doc.id)
    if not root then return nil, err end
    ensure(Store.root)
    ensure(Store.root .. "/" .. doc.id)
    local missing = 0
    local function images(block, depth)
        if type(block) ~= "table" or depth > 20 then return end
        if block.type == "image" and type(block.url) == "string" and not download(api, doc, block.url) then
            missing = missing + 1
        end
        if type(block.content) == "table" then
            for __, child in ipairs(block.content) do images(child, depth + 1) end
        end
    end
    images(root, 0)
    local note = { root = root, fetched = os.time() }
    local ok, text = pcall(json.encode, note)
    if not ok or not write(notePath(doc), text) then return nil, _("Could not save the note on the Kindle.") end
    return note, nil, missing
end

--- The copy of a note kept on the device, or nil.
function Store.load(doc)
    local text = read(notePath(doc))
    if not text then return nil end
    local ok, note = pcall(json.decode, text)
    if ok and type(note) == "table" and type(note.root) == "table" then return note end
end

return Store
