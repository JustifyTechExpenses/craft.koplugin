-- Client for the Craft API. The key is only ever placed in the
-- Authorization header; it is never logged or included in error messages.
local http = require("socket.http")
local json = require("json")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local _ = require("craft_i18n")

local Api = {}
Api.__index = Api

--- Reads CRAFT_API_URL and CRAFT_API_KEY from a plain text file.
function Api.load(path)
    local f = io.open(path, "r")
    if not f then return nil, _("Connection file not found:") .. "\n" .. path end
    local conf = {}
    for line in f:lines() do
        local k, v = line:match("^%s*([%u_]+)%s*=%s*(.-)%s*$")
        if k then conf[k] = v:gsub("^[\"']", ""):gsub("[\"']$", "") end
    end
    f:close()
    local url, key = conf.CRAFT_API_URL, conf.CRAFT_API_KEY
    if not url or not url:match("^https://") then
        return nil, _("CRAFT_API_URL is missing or does not start with https://")
    end
    if not key or key == "" then return nil, _("CRAFT_API_KEY is empty.") end
    return setmetatable({ url = url:gsub("/+$", ""), key = key }, Api)
end

-- Answers that Craft's front end gives when the server behind it hiccups. A
-- request that only reads is simply sent again; anything that changes Craft is
-- not, because it may have arrived and would then be there twice.
local TEMPORARY = { [502] = true, [503] = true, [504] = true }
local PAUSES = { 1.5, 4 } -- seconds before the second and third try

local function describe(code)
    if TEMPORARY[code] then
        return string.format(_("Craft is temporarily unavailable (%d). Try again in a minute."), code)
    elseif code == 401 or code == 403 then
        return string.format(_("Craft refused the connection (%d). Check the API key."), code)
    elseif code == 404 then
        return _("Not found in Craft (404).")
    elseif code == 429 then
        return _("Too many requests. Wait a minute and try again.")
    elseif type(code) == "number" then
        return string.format(_("Craft returned error %d."), code)
    end
    return _("Network error:") .. " " .. tostring(code)
end

--- @return table|nil the decoded answer
--- @return string|nil error
--- @return number|string|nil the status code of a failed request
function Api:request(method, path, body, content_type)
    local data, err, code
    for attempt = 1, #PAUSES + 1 do
        data, err, code = self:attempt(method, path, body, content_type)
        if data or method ~= "GET" or not TEMPORARY[code] or not PAUSES[attempt] then break end
        socket.sleep(PAUSES[attempt])
    end
    return data, err, code
end

function Api:attempt(method, path, body, content_type)
    local chunks = {}
    local headers = {
        ["Authorization"] = "Bearer " .. self.key,
        ["Accept"] = "application/json",
    }
    if body then
        headers["Content-Type"] = content_type or "application/json"
        headers["Content-Length"] = tostring(#body)
    end
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = self.url .. path,
            method = method,
            headers = headers,
            source = body and ltn12.source.string(body) or nil,
            sink = socketutil.table_sink(chunks),
            redirect = false, -- never forward the key to another address
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, _("Network error.") end
    if code ~= 200 then return nil, describe(code), code end
    local decoded_ok, data = pcall(json.decode, table.concat(chunks))
    if not decoded_ok or type(data) ~= "table" then return nil, _("Craft sent an unreadable answer.") end
    return data
end

function Api:get(path)
    return self:request("GET", path)
end

function Api:send(method, path, data)
    return self:request(method, path, json.encode(data))
end

local function readList(data, daily)
    local list = {}
    for __, d in ipairs(type(data.items) == "table" and data.items or {}) do
        if type(d.id) == "string" and d.id:match("^[%w%-_]+$") and d.isDeleted ~= true then
            list[#list + 1] = {
                id = d.id,
                title = type(d.title) == "string" and d.title ~= "" and d.title or _("Untitled"),
                date = daily and type(d.dailyNoteDate) == "string" and d.dailyNoteDate or nil,
                modified = type(d.lastModifiedAt) == "string" and d.lastModifiedAt or nil,
                created = type(d.createdAt) == "string" and d.createdAt or nil,
            }
        end
    end
    return list
end

--- Folders and places that are not folders. "trash" is left out.
local PLACES = { unsorted = true, templates = true, daily_notes = true }

--- @param query string|nil such as "?folderId=..."
function Api:documents(query)
    local path = "/documents" .. (query and (query .. "&") or "?") .. "fetchMetadata=true"
    local data, err, code = self:get(path)
    if not data then return nil, err, code end
    return readList(data, query == "?location=daily_notes")
end

local function readFolders(items, depth)
    local list = {}
    for __, f in ipairs(type(items) == "table" and items or {}) do
        if type(f.id) == "string" and f.id:match("^[%w%-_]+$") and f.id ~= "trash" and depth < 12 then
            list[#list + 1] = {
                id = f.id,
                name = type(f.name) == "string" and f.name ~= "" and f.name or _("Untitled"),
                count = tonumber(f.documentCount),
                folders = readFolders(f.folders, depth + 1),
            }
        end
    end
    return list
end

--- The folder tree. Only connections covering all documents offer it; others
--- answer with code 404.
function Api:folders()
    local data, err, code = self:get("/folders")
    if not data then return nil, err, code end
    return readFolders(data.items, 0)
end

--- The notes directly in a folder; those of its subfolders are not included.
--- (Craft's API reference says they would be, but they are not.)
function Api:folderDocuments(folder)
    if PLACES[folder.id] then return self:documents("?location=" .. folder.id) end
    return self:documents("?folderId=" .. folder.id)
end

local function encode(text)
    return (text:gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

--- Searches the text of the notes. Several words are looked for as one phrase.
--- @param folder table|nil restrict the search to a folder and its subfolders
--- @return table|nil list of { doc_id, blocks, markdown }, most relevant first
function Api:search(text, folder)
    local query = "?include=" .. encode(text)
    if folder then
        query = query .. (PLACES[folder.id] and "&location=" or "&folderIds=") .. folder.id
    end
    local data, err, code = self:get("/documents/search" .. query)
    if not data then return nil, err, code end
    local list = {}
    for __, m in ipairs(type(data.items) == "table" and data.items or {}) do
        if type(m.documentId) == "string" and m.documentId:match("^[%w%-_]+$") then
            local blocks = {}
            for __, id in ipairs(type(m.blockIds) == "table" and m.blockIds or {}) do
                if type(id) == "string" then blocks[#blocks + 1] = id end
            end
            list[#list + 1] = {
                doc_id = m.documentId,
                blocks = blocks,
                markdown = type(m.markdown) == "string" and m.markdown or "",
            }
        end
    end
    return list
end

--- @param folder_id string|nil a folder, "unsorted" or "templates"; nil for the default
--- @return table|nil the new note { id, title }
function Api:createDocument(title, folder_id)
    local request = { documents = { { title = title } } }
    if folder_id == "unsorted" or folder_id == "templates" then
        request.destination = { destination = folder_id }
    elseif folder_id then
        request.destination = { folderId = folder_id }
    end
    local data, err, code = self:send("POST", "/documents", request)
    if not data then return nil, err, code end
    local made = type(data.items) == "table" and data.items[1]
    if type(made) ~= "table" or type(made.id) ~= "string" or not made.id:match("^[%w%-_]+$") then
        return nil, _("Craft did not say which note it created.")
    end
    return { id = made.id, title = title }
end

function Api:document(id)
    return self:get("/blocks?id=" .. id)
end

local function str(v)
    return type(v) == "string" and v ~= "" and v or nil
end

local function readTask(t)
    if type(t) ~= "table" or not str(t.id) then return nil end
    local info = type(t.taskInfo) == "table" and t.taskInfo or {}
    local at = type(t.location) == "table" and t.location or {}
    local place = { type = str(at.type) }
    if place.type == "document" then
        if type(at.documentId) == "string" and at.documentId:match("^[%w%-_]+$") then
            place.doc_id, place.title = at.documentId, str(at.title) or _("Untitled")
        else
            place.type = nil
        end
    elseif place.type == "dailyNote" then
        place.date = str(at.date)
        if not place.date then place.type = nil end
    end
    return {
        id = t.id,
        markdown = type(t.markdown) == "string" and t.markdown or "",
        state = str(info.state) or "todo",
        scheduled = str(info.scheduleDate),
        deadline = str(info.deadlineDate),
        finished = str(t.completedAt) or str(t.canceledAt),
        repeats = type(t["repeat"]) == "table" or nil,
        place = place,
    }
end

--- @param list string "active", "upcoming", "inbox" or "logbook"
--- @return table|nil list of { id, markdown, state, scheduled, deadline, finished, repeats, place }
function Api:tasks(list)
    local data, err, code = self:get("/tasks?scope=" .. list)
    if not data then return nil, err, code end
    local out = {}
    for __, t in ipairs(type(data.items) == "table" and data.items or {}) do
        out[#out + 1] = readTask(t)
    end
    return out
end

-- A date that is to be removed, or not to be set by Craft itself, has to be sent
-- as JSON null. The encoder cannot be given that, so a marker is replaced.
local NULL = "craftnull9d3e1f"

local function sendTasks(api, method, data)
    local body = json.encode(data):gsub('"' .. NULL .. '"', "null")
    local answer, err, code = api:request(method, "/tasks", body)
    if not answer then return nil, err, code end
    local first = type(answer.items) == "table" and readTask(answer.items[1])
    if not first then return nil, _("Craft sent an unreadable answer.") end
    return first
end

--- Adds a task to the inbox.
--- @param date string|nil YYYY-MM-DD
function Api:addTask(markdown, date)
    return sendTasks(self, "POST", { tasks = { {
        markdown = markdown,
        taskInfo = { scheduleDate = date or NULL },
        location = { type = "inbox" },
    } } })
end

--- @param change table any of markdown, state ("todo" or "done") and scheduled
---   (YYYY-MM-DD, or false to remove the date)
function Api:updateTask(id, change)
    local info
    if change.state or change.scheduled ~= nil then
        local date = change.scheduled
        if date == false then date = NULL end
        info = { state = change.state, scheduleDate = date }
    end
    return sendTasks(self, "PUT", { tasksToUpdate = { { id = id, markdown = change.markdown, taskInfo = info } } })
end

--- Adds an image to the end of a document, or below the block `after`.
function Api:uploadImage(doc_id, name, data, after)
    local where = after and ("position=after&siblingId=" .. after) or ("position=end&pageId=" .. doc_id)
    return self:request("POST", "/upload?" .. where .. "&fileName=" .. name, data, "image/png")
end

--- Downloads a file such as an image. No key is sent.
function Api.download(url, path)
    if not url:match("^https://") then return false end
    local part = path .. ".part"
    local handle = io.open(part, "wb")
    if not handle then return false end
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{ url = url, sink = socketutil.file_sink(handle) })
    end)
    socketutil:reset_timeout()
    pcall(handle.close, handle)
    if ok and code == 200 then return os.rename(part, path) and true or false end
    os.remove(part)
    return false
end

return Api
