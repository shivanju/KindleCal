-- Integration test for kc_server.lua + kc_store.lua + bidirectional SSE push
-- Designed to run under KOReader's LuaJIT on the Kindle without touching /dev/fb0 or /dev/input.

require("setupkoenv")
local socket = require("socket")
local rapidjson = require("rapidjson")

-- Lightweight stubs so we never touch /dev/fb0, /dev/input, or live iptables
package.loaded["device"] = {
    isKindle = function() return false end,
}
package.loaded["ui/uimanager"] = {
    insertZMQ = function(_, obj) return obj end,
    removeZMQ = function() end,
}

local PLUGIN_DIR = "/mnt/us/koreader/plugins/kindlecal.koplugin"
local Store = assert(loadfile(PLUGIN_DIR .. "/kc_store.lua"))()
local Server = assert(loadfile(PLUGIN_DIR .. "/kc_server.lua"))()

local TEST_STORE_PATH = "/tmp/kc_sse_test_dir/planner.json"
os.execute("rm -rf /tmp/kc_sse_test_dir")

local store = Store.new(TEST_STORE_PATH)
local kindle_notified = 0
local srv = Server.new{
    store = store,
    plugin_dir = PLUGIN_DIR,
    port = 18090,
    on_data_changed = function()
        kindle_notified = kindle_notified + 1
    end,
}

local ok, info = srv:start()
assert(ok, "Server start failed: " .. tostring(info))
assert(info.code and #info.code == 6, "Expected 6-digit access code")

local function httpRequest(method, path, headers, body)
    local c = assert(socket.connect("127.0.0.1", 18090))
    c:settimeout(1.0)
    local hdrs = headers or {}
    local lines = { string.format("%s %s HTTP/1.1", method, path), "Host: 127.0.0.1:18090" }
    if body then
        table.insert(lines, "Content-Type: application/json")
        table.insert(lines, "Content-Length: " .. tostring(#body))
    end
    for k, v in pairs(hdrs) do
        table.insert(lines, k .. ": " .. v)
    end
    c:send(table.concat(lines, "\r\n") .. "\r\n\r\n" .. (body or ""))
    srv:waitEvent()
    local raw = c:receive("*a")
    c:close()
    assert(raw and #raw > 0, "Empty HTTP response for " .. path)
    local status = tonumber(raw:match("^HTTP/1%.1 (%d+)"))
    local hdr_part, resp_body = raw:match("^(.-)\r\n\r\n(.*)$")
    return status, hdr_part or "", resp_body or ""
end

-- 1. Unauthenticated /api/state must return 401
local st = httpRequest("GET", "/api/state")
assert(st == 401, "Expected 401 without cookie, got " .. tostring(st))

-- 2. Authenticate with 6-digit code
local st_auth, hdr_auth = httpRequest("POST", "/api/auth", nil, rapidjson.encode({ code = info.code }))
assert(st_auth == 200, "Expected 200 on valid auth, got " .. tostring(st_auth))
local cookie = hdr_auth:match("Set%-Cookie:%s*(kc_session=[^;\r\n]+)")
assert(cookie, "Expected Set-Cookie header")

-- 3. Open persistent SSE client stream (/api/stream)
local sse = assert(socket.connect("127.0.0.1", 18090))
sse:settimeout(0.5)
sse:send("GET /api/stream HTTP/1.1\r\nHost: 127.0.0.1:18090\r\nCookie: " .. cookie .. "\r\n\r\n")
srv:waitEvent()

local function readSseAvailable(sock)
    local chunks = {}
    sock:settimeout(0.15)
    while true do
        local line = sock:receive("*l")
        if not line then
            break
        end
        table.insert(chunks, line)
    end
    return table.concat(chunks, "\n")
end

local init_sse = readSseAvailable(sse)
assert(init_sse:find("text/event%-stream"), "Expected SSE content-type header, got:\n" .. init_sse)
assert(init_sse:find("event: state"), "Expected initial SSE state event")
assert(#srv.sse_clients == 1, "Expected 1 active SSE client")

-- 4. Portal HTTP POST mutation -> disk save + Kindle callback + SSE broadcast
local st_add, _, body_add = httpRequest("POST", "/api/tasks", { Cookie = cookie },
    rapidjson.encode({ list = "work", title = "Verify SSE two-way sync" }))
assert(st_add == 200, "Expected 200 on /api/tasks, got " .. tostring(st_add) .. " " .. body_add)
assert(kindle_notified == 1, "Portal mutation must trigger Kindle on_data_changed callback")
local added = rapidjson.decode(body_add)
assert(added.ok == true and added.item and added.item.id, "Expected added item")

local sse_after_portal = readSseAvailable(sse)
assert(sse_after_portal:find("Verify SSE two%-way sync"), "SSE stream must receive portal mutation broadcast")

-- 5. On-Kindle mutation -> immediate SSE push to Web Portal!
local toggled = assert(store:toggleTask("work", added.item.id))
assert(toggled.done == true, "Task must toggle done")
srv:broadcastState()

local sse_after_kindle = readSseAvailable(sse)
assert(sse_after_kindle:find("event: state"), "SSE stream must receive Kindle mutation push")
assert(sse_after_kindle:find('"done":true'), "SSE push must contain done:true from Kindle toggle")

-- 6. Verify disk file persisted cleanly
local f = assert(io.open(TEST_STORE_PATH, "r"), "planner.json must exist on disk")
local disk_json = rapidjson.decode(f:read("*a"))
f:close()
assert(#disk_json.work == 1 and disk_json.work[1].done == true, "Disk planner.json must match latest state")

sse:close()
srv:stop()
assert(#srv.sse_clients == 0, "Stop must close all SSE clients")
os.execute("rm -rf /tmp/kc_sse_test_dir")
print("ALL_SERVER_SSE_TESTS_PASSED")
