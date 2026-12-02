-- Which requests are sent again after a temporary error, and which never are.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local F = dofile(here .. "fake.lua")
F.i18n()
local answers, sent, slept = {}, {}, {}
package.loaded["socket.http"] = { request = function(r)
  sent[#sent + 1] = r.method
  local a = table.remove(answers, 1) or 502
  if a == "throw" then error("broken") end
  r.sink("body")
  return 1, a
end }
package.loaded.json = { decode = function() return { ok = true } end, encode = function() return "{}" end }
package.loaded.ltn12 = { source = { string = function(s) return s end } }
package.loaded.socket = { skip = function(_, _, c) return c end, sleep = function(s) slept[#slept + 1] = s end }
package.loaded.socketutil = { set_timeout = function() end, reset_timeout = function() end, table_sink = function(t) return function(c) t[#t + 1] = c end end }
local Api = dofile(F.plugin .. "api.lua")
local api = setmetatable({ url = "https://x", key = "k" }, Api)
local function run(name, list, call, requests, success, message)
  answers, sent, slept = list, {}, {}
  local data, err = call()
  assert(#sent == requests, name .. ": requests " .. #sent)
  assert((data ~= nil) == success, name .. ": " .. tostring(err))
  if message then assert(err:find(message, 1, true), name .. ": " .. err) end
  assert(#slept == requests - 1, name .. ": pauses " .. #slept)
  print("RESULT ok: " .. name)
end
local function get() return api:get("/folders") end
run("first answer fine", { 200 }, get, 1, true)
run("one 502, then fine", { 502, 200 }, get, 2, true)
run("503 and 504, then fine", { 503, 504, 200 }, get, 3, true)
run("gives up after three", { 502, 502, 502, 200 }, get, 3, false, "temporarily unavailable (502)")
run("404 is not repeated", { 404, 200 }, get, 1, false, "404")
run("429 is not repeated", { 429, 200 }, get, 1, false, "Too many requests")
run("refused key is not repeated", { 401, 200 }, get, 1, false, "refused")
run("adding is never repeated", { 502, 200 }, function() return api:send("POST", "/blocks", {}) end, 1, false)
run("changing is never repeated", { 502, 200 }, function() return api:send("PUT", "/blocks", {}) end, 1, false)
run("upload is never repeated", { 502, 200 }, function() return api:uploadImage("d", "n.png", "data") end, 1, false)
run("creating is never repeated", { 502, 200 }, function() return api:createDocument("t") end, 1, false)
run("network fault", { "throw" }, get, 1, false, "Network error")
F.cleanup()
print("RESULT ALL RETRY TESTS PASSED")
