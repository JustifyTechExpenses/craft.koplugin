-- Turns a Craft block tree into a flat list of elements for the note view. Pure
-- Lua, no KOReader dependencies, so it can be tested on its own.
local Render = {}

local _ = package.loaded.craft_i18n or function(text) return text end

-- Markers understood by KOReader's TextBoxWidget for bold parts of a text.
local PTF_HEADER, BOLD_ON, BOLD_OFF = "\239\191\177", "\239\191\178", "\239\191\179"

local BULLET, OPEN_TASK, DONE_TASK, QUOTE = "\226\128\162 ", "\226\152\144 ", "\226\152\145 ", "\226\148\130 "

local function str(v) return type(v) == "string" and v or nil end

-- Craft wraps some text in its own tags. Keep the text, drop the tag.
local CRAFT_TAGS = { "highlight", "callout", "caption", "page", "pageTitle", "content" }

local function inline(text)
    text = text:gsub("[\1\2]", "")
    for __, tag in ipairs(CRAFT_TAGS) do
        text = text:gsub("</?" .. tag .. "%f[^%w][^<>]*>", "")
    end
    local kept = {}
    local function keep(s)
        kept[#kept + 1] = s
        return "\1" .. #kept .. "\2"
    end
    text = text:gsub("\\(%p)", keep)
    text = text:gsub("`([^`]+)`", keep)
    text = text:gsub("!?%[([^%]]*)%]%(([^%)%s]+)%)", function(label, url)
        return keep(label == "" and url or label)
    end)
    text = text:gsub("%*%*(.-)%*%*", BOLD_ON .. "%1" .. BOLD_OFF)
    text = text:gsub("~~(.-)~~", "%1")
    text = text:gsub("%*([^%*%s][^%*]-)%*", "%1")
    -- A kept part may itself hold an earlier one, such as an escape in a link label.
    local function restore(s)
        return (s:gsub("\1(%d+)\2", function(n) return restore(kept[tonumber(n)] or "") end))
    end
    return restore(text)
end
Render.inline = inline

local HEADINGS = { h1 = 1, h2 = 2, h3 = 3, h4 = 4, title = 1, subtitle = 2, heading = 3, strong = 4 }

--- @return string text to show, number|nil heading level, boolean true for a divider
local function display(md, textStyle)
    local out, code, level = {}, false, nil
    for line in (md .. "\n"):gmatch("([^\n]*)\n") do
        if line:match("^%s*```") then
            code = not code
        elseif code then
            out[#out + 1] = line
        elseif line:match("^%s*|.*|%s*$") then
            if not line:match("^[%s|:%-]+$") then
                out[#out + 1] = inline((line:match("^%s*|%s*(.-)%s*|%s*$"):gsub("%s*|%s*", "  |  ")))
            end
        else
            local hashes, rest = line:match("^(#+)%s+(.*)$")
            local mark, task = line:match("^%s*[-*+] %[([ xX])%]%s*(.*)$")
            local bullet = line:match("^%s*[-*+]%s+(.*)$")
            local quote = line:match("^%s*>%s?(.*)$")
            if hashes then
                level = level or math.min(#hashes, 4)
                out[#out + 1] = inline(rest)
            elseif mark then
                out[#out + 1] = (mark == " " and OPEN_TASK or DONE_TASK) .. inline(task)
            elseif line:match("^%s*[%-%*_][%-%*_][%-%*_]+%s*$") then
                if md:match("^%s*[%-%*_]+%s*$") then return "", nil, true end
            elseif bullet then
                out[#out + 1] = BULLET .. inline(bullet)
            elseif quote then
                out[#out + 1] = QUOTE .. inline(quote)
            else
                out[#out + 1] = inline(line)
            end
        end
    end
    local text = table.concat(out, "\n"):gsub("%s+$", "")
    level = level or HEADINGS[textStyle or ""]
    if text:find(BOLD_ON, 1, true) then text = PTF_HEADER .. text end
    return text, level
end

--- The start of a text, at most `limit` bytes and never half a character.
function Render.cut(text, limit)
    if #text <= limit then return text end
    return text:sub(1, limit):gsub("[\192-\255][\128-\191]*$", "") .. "\226\128\166"
end

--- The text of an element without any styling, shortened, for dialog titles.
function Render.excerpt(text, limit)
    text = text:gsub(PTF_HEADER, ""):gsub(BOLD_ON, ""):gsub(BOLD_OFF, ""):gsub("%s+", " ")
    return Render.cut(text, limit or 80)
end

--- One line from a search result, starting shortly before the first match, which
--- Craft marks with "**".
function Render.snippet(md, limit)
    md = md:gsub("%s+", " ")
    local at = md:find("**", 1, true)
    local lead = ""
    if at and at > 40 then
        -- Start at a word, never in the middle of a character.
        local from = md:find(" ", at - 30, true)
        if from and from < at then
            md, lead = md:sub(from + 1), "\226\128\166"
        end
    end
    local text = inline(md):gsub(BOLD_ON, ""):gsub(BOLD_OFF, "")
    text = text:gsub("%*%*", ""):gsub("^[#>%-%s]+", "")
    return lead .. Render.excerpt(text, limit or 110)
end

--- Markdown of a task with its box ticked or cleared, or nil if it is not a task.
function Render.toggleTask(md)
    local head, mark, tail = md:match("^(%s*[-*+] %[)([ xX])(%].*)$")
    if not head then return nil end
    return head .. (mark == " " and "x" or " ") .. tail, mark == " "
end

local function walk(block, list, depth, nest)
    if type(block) ~= "table" or depth > 20 then return end
    local kind = str(block.type) or ""
    local md = str(block.markdown)
    local id = str(block.id)
    local indent = math.min((tonumber(block.indentationLevel) or 0) + nest, 8)
    local function add(entry)
        entry.id, entry.indent = id, indent
        list[#list + 1] = entry
    end
    local inner = nest
    if kind == "image" then
        add{ kind = "image", url = str(block.url), text = "[" .. _("Image not saved on the Kindle") .. "]" }
    elseif kind == "line" then
        add{ kind = "line", text = "" }
    elseif kind == "page" then
        local text = md and display(md) or ""
        add{ kind = "text", text = text, level = 2, subpage = true }
        inner = nest + 1
    elseif kind == "code" and str(block.rawCode) then
        add{ kind = "text", text = block.rawCode }
    elseif kind == "file" or kind == "url" or kind == "richUrl" then
        local label = str(block.fileName) or str(block.title) or md or str(block.url) or kind
        add{ kind = "other", text = "[" .. (kind == "file" and _("File") or _("Link")) .. ": " .. inline(label) .. "]" }
    elseif md then
        local text, level, divider = display(md, str(block.textStyle))
        if divider then
            add{ kind = "line", text = "" }
        else
            add{
                kind = "text", text = text, level = level,
                -- Only text blocks can be edited; this is what Editor.update needs.
                paragraph = kind == "text" and id and { id = id, markdown = md, listStyle = str(block.listStyle) } or nil,
            }
        end
    elseif type(block.content) ~= "table" then
        add{ kind = "other", text = "[" .. _("Not shown on Kindle") .. ": " .. kind .. "]" }
    end
    if type(block.content) == "table" then
        for __, child in ipairs(block.content) do walk(child, list, depth + 1, inner) end
    end
end

--- @param root table the root block returned by GET /blocks
--- @return table list of { id, kind = "text"|"image"|"line"|"other", text, indent,
---   level, url, paragraph, subpage }
function Render.entries(root)
    local list = {}
    for __, child in ipairs(type(root.content) == "table" and root.content or {}) do
        walk(child, list, 1, 0)
    end
    return list
end

return Render
