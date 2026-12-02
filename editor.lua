-- Changing Craft documents. Nothing here deletes content.
--
-- Behaviour of the Craft API that this code relies on:
--   * an updated block must stay a single block (no empty lines inside it)
--   * a "<" that is not one of Craft's own tags has to be sent as "\<",
--     and is returned without the backslash
--   * a list style stays on a block until it is cleared with listStyle "none"
local Editor = {}

local CRAFT_TAGS = { highlight = true, callout = true, caption = true, page = true, pageTitle = true, content = true }

function Editor.escape(md)
    return (md:gsub("()<(/?)(%a*)", function(at, slash, name)
        if CRAFT_TAGS[name] or md:sub(at - 1, at - 1) == "\\" then return nil end
        return "\\<" .. slash .. name
    end))
end

function Editor.clean(text)
    return (text:gsub("\r", ""):gsub("^\n+", ""):gsub("%s+$", ""))
end

local function is_list(md)
    return md:match("^%s*[-*+]%s") ~= nil or md:match("^%s*%d+%.%s") ~= nil
end

--- All text paragraphs of a document, in reading order.
function Editor.paragraphs(root)
    local list = {}
    local function walk(block, depth)
        if type(block) ~= "table" or depth > 20 then return end
        if depth > 0 and block.type == "text" and type(block.id) == "string" and type(block.markdown) == "string" then
            list[#list + 1] = {
                id = block.id,
                markdown = block.markdown,
                listStyle = type(block.listStyle) == "string" and block.listStyle or nil,
            }
        end
        if type(block.content) == "table" then
            for __, child in ipairs(block.content) do walk(child, depth + 1) end
        end
    end
    walk(root, 0)
    return list
end

local function find(root, id)
    for __, p in ipairs(Editor.paragraphs(root)) do
        if p.id == id then return p end
    end
end

--- Changes one paragraph, unless it was changed in Craft in the meantime.
--- @return string status: "saved", "differs", "unchanged", "conflict", "invalid" or "failed"
--- @return string|nil detail
function Editor.update(api, doc_id, original, text)
    text = Editor.clean(text)
    if text == "" then return "invalid", "empty" end
    if text:match("\n%s*\n") then return "invalid", "blank" end
    if text == original.markdown then return "unchanged" end

    local root, err = api:document(doc_id)
    if not root then return "failed", err end
    local now = find(root, original.id)
    if not now or now.markdown ~= original.markdown then return "conflict" end

    local change = { id = original.id, markdown = Editor.escape(text) }
    if now.listStyle and not is_list(text) then change.listStyle = "none" end
    local ok, send_err = api:send("PUT", "/blocks", { blocks = { change } })

    -- Read back: this also covers a lost answer to a change that did arrive.
    local after = api:document(doc_id)
    local result = after and find(after, original.id)
    if result and result.markdown == text then return "saved" end
    if not ok then return "failed", send_err end
    if result then return "differs", result.markdown end
    return "saved"
end

--- Every block of a document, with the list of blocks it sits in.
local function blocks(root)
    local all, set = {}, {}
    local function walk(block, depth)
        if type(block) ~= "table" or depth > 20 or type(block.content) ~= "table" then return end
        for i, child in ipairs(block.content) do
            if type(child) == "table" and type(child.id) == "string" then
                all[#all + 1] = { block = child, siblings = block.content, index = i }
                set[child.id] = true
            end
            walk(child, depth + 1)
        end
    end
    walk(root, 0)
    return all, set
end

--- Sends something new to a document and finds out where it ended up.
--- @param after string|nil id of the block it should follow; nil for the end
--- @param send function() returning a truthy value, or nil and a message
--- @param matches function(block) whether a block could be what was sent
--- @return string status: "saved", "moved" (added, but not below `after`),
---   "gone" (`after` no longer exists) or "failed"
--- @return string|nil detail the new block's id, or an error message
local function insert(api, doc_id, after, send, matches)
    local root, err = api:document(doc_id)
    if not root then return "failed", err end
    local __, before = blocks(root)
    if after and not before[after] then return "gone" end
    local ok, send_err = send()
    -- Read back: the answer may be lost although the content arrived.
    local now = api:document(doc_id)
    if not now then
        if ok then return "saved" end
        return "failed", send_err
    end
    local all = blocks(now)
    local added
    for __, item in ipairs(all) do
        if not before[item.block.id] and (ok or matches(item.block)) then added = item.block.id break end
    end
    if not added then
        if ok then return "saved" end
        return "failed", send_err
    end
    if after then
        for __, item in ipairs(all) do
            if item.block.id == after then
                local follower = item.siblings[item.index + 1]
                if not follower or follower.id ~= added then return "moved", added end
            end
        end
    end
    return "saved", added
end

--- Adds text to the end of a document, or below the block `after`.
--- @return string status: "saved", "moved", "gone", "invalid" or "failed"
--- @return string|nil detail
function Editor.append(api, doc_id, text, after)
    text = Editor.clean(text)
    if text == "" then return "invalid", "empty" end
    local first = text:match("^[^\n]*")
    return insert(api, doc_id, after, function()
        return api:send("POST", "/blocks", {
            markdown = Editor.escape(text),
            position = after and { position = "after", siblingId = after } or { position = "end", pageId = doc_id },
        })
    end, function(block)
        return type(block.markdown) == "string" and block.markdown:sub(1, #first) == first
    end)
end

--- Adds a handwritten page, given as PNG data, to the end of a document or below
--- the block `after`.
--- @return string status: "saved", "moved", "gone" or "failed"
--- @return string|nil detail
function Editor.appendImage(api, doc_id, name, data, after)
    return insert(api, doc_id, after, function()
        return api:uploadImage(doc_id, name, data, after)
    end, function(block)
        return block.type == "image"
    end)
end

return Editor
