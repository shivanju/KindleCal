--[[--
KindleCal On-Demand Local HTTP Portal Server (`kc_server.lua`).
Event-driven non-blocking LuaSocket server integrated with KOReader's UIManager ZMQ loop.
Features:
  - Off by default; opened on demand on port 8090 with random 6-digit code auth
    and HttpOnly session cookie, auto-stopped on suspend/close.
  - Bidirectional instant push:
      * Web Portal -> Kindle: HTTP POST persists atomically to Kindle planner.json
        and immediately triggers Kindle UI repaint + broadcasts to other web clients.
      * Kindle UI -> Web Portal: non-blocking Server-Sent Events (`GET /api/stream`)
        pushes state updates instantaneously to all connected browsers.
--]]--

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local rapidjson = require("rapidjson")
local socket = require("socket")

local Server = {}
Server.__index = Server

local MAX_BODY_BYTES = 262144
local MAX_FAILED_ATTEMPTS = 5
local LOCKOUT_SECONDS = 60
local MAX_SSE_CLIENTS = 8
local SSE_PING_INTERVAL = 15

local STATUS_TEXT = {
    [200] = "OK",
    [400] = "Bad Request",
    [401] = "Unauthorized",
    [404] = "Not Found",
    [405] = "Method Not Allowed",
    [413] = "Payload Too Large",
    [429] = "Too Many Requests",
    [500] = "Internal Server Error",
}

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function readCommand(cmd)
    local h = io.popen(cmd .. " 2>/dev/null")
    if not h then
        return ""
    end
    local out = h:read("*a") or ""
    h:close()
    return trim(out)
end

local function detectLanIp()
    local out = readCommand("ip -4 addr show wlan0")
    local ip = out:match("inet%s+(%d+%.%d+%.%d+%.%d+)")
    if ip and ip ~= "127.0.0.1" then
        return ip
    end
    out = readCommand("ifconfig wlan0")
    ip = out:match("inet%s+addr:(%d+%.%d+%.%d+%.%d+)") or out:match("inet%s+(%d+%.%d+%.%d+%.%d+)")
    if ip and ip ~= "127.0.0.1" then
        return ip
    end
    return nil
end

local function randomBytes(n)
    local f = io.open("/dev/urandom", "rb")
    if f then
        local bytes = f:read(n)
        f:close()
        if bytes and #bytes == n then
            return bytes
        end
    end
    math.randomseed(os.time() + math.floor(socket.gettime() * 1000) % 100000)
    local out = {}
    for i = 1, n do
        out[i] = string.char(math.random(0, 255))
    end
    return table.concat(out)
end

local function generateAccessCode()
    local b = randomBytes(4)
    local n = ((b:byte(1) * 16777216) + (b:byte(2) * 65536) + (b:byte(3) * 256) + b:byte(4)) % 1000000
    return string.format("%06d", n)
end

local function generateToken()
    local b = randomBytes(16)
    local hex = {}
    for i = 1, #b do
        hex[i] = string.format("%02x", b:byte(i))
    end
    return table.concat(hex)
end

local function openFirewallPort(port)
    if not Device:isKindle() then
        return
    end
    local p = tostring(tonumber(port) or 8090)
    os.execute(string.format(
        "iptables -C INPUT -p tcp --dport %s -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null || "
        .. "iptables -A INPUT -p tcp --dport %s -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null",
        p, p
    ))
    os.execute(string.format(
        "iptables -C OUTPUT -p tcp --sport %s -m conntrack --ctstate ESTABLISHED -j ACCEPT 2>/dev/null || "
        .. "iptables -A OUTPUT -p tcp --sport %s -m conntrack --ctstate ESTABLISHED -j ACCEPT 2>/dev/null",
        p, p
    ))
end

local function closeFirewallPort(port)
    if not Device:isKindle() then
        return
    end
    local p = tostring(tonumber(port) or 8090)
    os.execute(string.format(
        "while iptables -D INPUT -p tcp --dport %s -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null; do :; done",
        p
    ))
    os.execute(string.format(
        "while iptables -D OUTPUT -p tcp --sport %s -m conntrack --ctstate ESTABLISHED -j ACCEPT 2>/dev/null; do :; done",
        p
    ))
end

local function parseCookies(cookie_header)
    local cookies = {}
    if not cookie_header then
        return cookies
    end
    for pair in cookie_header:gmatch("[^;]+") do
        local k, v = pair:match("^%s*([^=]+)=(.-)%s*$")
        if k and v then
            cookies[k] = v
        end
    end
    return cookies
end

function Server.new(opts)
    local self = setmetatable({}, Server)
    self.store = assert(opts.store, "kc_server requires store")
    self.plugin_dir = assert(opts.plugin_dir, "kc_server requires plugin_dir")
    self.port = tonumber(opts.port) or 8090
    self.on_data_changed = opts.on_data_changed
    self.log = opts.logger
    self.server = nil
    self.zmq_handle = nil
    self.ip = nil
    self.access_code = nil
    self.sessions = {}
    self.sse_clients = {}
    self._last_sse_ping = 0
    self.failed_attempts = 0
    self.lockout_until = 0
    return self
end

function Server:_logInfo(...)
    if self.log and self.log.info then
        self.log.info(...)
    else
        logger.info("kindlecal:", ...)
    end
end

function Server:_logWarn(...)
    if self.log and self.log.warn then
        self.log.warn(...)
    else
        logger.warn("kindlecal:", ...)
    end
end

function Server:_logErr(...)
    if self.log and self.log.err then
        self.log.err(...)
    else
        logger.err("kindlecal:", ...)
    end
end

function Server:isRunning()
    return self.server ~= nil
end

function Server:getInfo()
    local url = self.ip and string.format("http://%s:%d", self.ip, self.port) or nil
    return {
        running = self:isRunning(),
        ip = self.ip,
        port = self.port,
        code = self.access_code,
        url = url,
    }
end

function Server:closeAllSseClients()
    for i = #self.sse_clients, 1, -1 do
        local c = self.sse_clients[i]
        pcall(function() c:close() end)
        table.remove(self.sse_clients, i)
    end
end

function Server:start()
    if self:isRunning() then
        return true, self:getInfo()
    end

    local ip = detectLanIp()
    if not ip then
        return false, "Wi-Fi is not connected (no LAN IP found)."
    end

    openFirewallPort(self.port)

    local srv, err = socket.bind("*", self.port)
    if not srv then
        closeFirewallPort(self.port)
        return false, "Failed to bind port " .. tostring(self.port) .. ": " .. tostring(err)
    end
    srv:settimeout(0)

    self.server = srv
    self.ip = ip
    self.access_code = generateAccessCode()
    self.sessions = {}
    self.sse_clients = {}
    self._last_sse_ping = os.time()
    self.failed_attempts = 0
    self.lockout_until = 0

    self.zmq_handle = UIManager:insertZMQ(self)
    self:_logInfo("web portal started on", ip .. ":" .. tostring(self.port))
    return true, self:getInfo()
end

function Server:stop()
    if self.zmq_handle then
        pcall(function() UIManager:removeZMQ(self.zmq_handle) end)
        self.zmq_handle = nil
    end
    self:closeAllSseClients()
    if self.server then
        pcall(function() self.server:close() end)
        self.server = nil
    end
    closeFirewallPort(self.port)
    self.ip = nil
    self.access_code = nil
    self.sessions = {}
    self.failed_attempts = 0
    self.lockout_until = 0
    self:_logInfo("web portal stopped")
end

function Server:buildStatePayload()
    return {
        revision = self.store:getRevision(),
        today_iso = os.date("%Y-%m-%d"),
        clock = os.date("%H:%M"),
        data = self.store:prepareForJson(),
    }
end

function Server:formatSseStateFrame()
    local payload = self:buildStatePayload()
    local ok, encoded = pcall(rapidjson.encode, payload)
    if not ok then
        return nil
    end
    return string.format("event: state\nid: %d\ndata: %s\n\n", payload.revision, encoded)
end

local function writeAllNonBlocking(client, data)
    local total = #data
    local sent = 0
    local attempts = 0
    while sent < total and attempts < 8 do
        attempts = attempts + 1
        local n, err, last = client:send(data, sent + 1, total)
        if n then
            sent = n
        elseif last and last > sent then
            sent = last
            if err == "closed" then
                return false
            end
        else
            if err == "closed" then
                return false
            end
            -- Transient non-blocking timeout/wouldblock on slow link
            socket.sleep(0.005)
        end
    end
    return sent >= total
end

function Server:broadcastState()
    if not self:isRunning() or #self.sse_clients == 0 then
        return
    end
    local frame = self:formatSseStateFrame()
    if not frame then
        return
    end
    for i = #self.sse_clients, 1, -1 do
        local c = self.sse_clients[i]
        local ok = writeAllNonBlocking(c, frame)
        if not ok then
            pcall(function() c:close() end)
            table.remove(self.sse_clients, i)
        end
    end
end

function Server:pruneAndPingSseClients()
    if #self.sse_clients == 0 then
        return
    end
    -- Detect client-side FIN/disconnect non-blockingly
    local readable = socket.select(self.sse_clients, nil, 0)
    if readable and #readable > 0 then
        local dead = {}
        for _, c in ipairs(readable) do
            local _, err = c:receive(1)
            if err == "closed" then
                dead[c] = true
            end
        end
        for i = #self.sse_clients, 1, -1 do
            local c = self.sse_clients[i]
            if dead[c] then
                pcall(function() c:close() end)
                table.remove(self.sse_clients, i)
            end
        end
    end

    local now = os.time()
    if now - self._last_sse_ping >= SSE_PING_INTERVAL and #self.sse_clients > 0 then
        self._last_sse_ping = now
        for i = #self.sse_clients, 1, -1 do
            local c = self.sse_clients[i]
            local ok = writeAllNonBlocking(c, ": ping\n\n")
            if not ok then
                pcall(function() c:close() end)
                table.remove(self.sse_clients, i)
            end
        end
    end
end

-- Called by KOReader's UIManager ZMQ loop (must remain strictly non-blocking)
function Server:waitEvent()
    if not self.server then
        return
    end

    self:pruneAndPingSseClients()

    local handled = 0
    while handled < 8 do
        local client = self.server:accept()
        if not client then
            break
        end
        handled = handled + 1

        client:settimeout(0.25, "t")
        local keep_open = false
        local ok, result = xpcall(function()
            return self:handleClient(client)
        end, function(err)
            return debug.traceback(tostring(err), 2)
        end)
        if not ok then
            self:_logErr("HTTP handler error:\n" .. tostring(result))
        elseif result == true then
            keep_open = true
        end
        if not keep_open then
            pcall(function() client:close() end)
        end
    end
end

function Server:sendResponse(client, status, content_type, body, extra_headers)
    body = body or ""
    local reason = STATUS_TEXT[status] or "OK"
    local headers = {
        string.format("HTTP/1.1 %d %s", status, reason),
        "Content-Type: " .. (content_type or "text/plain; charset=utf-8"),
        "Content-Length: " .. tostring(#body),
        "Cache-Control: no-store",
        "Connection: close",
    }
    if extra_headers then
        for _, h in ipairs(extra_headers) do
            table.insert(headers, h)
        end
    end
    local raw = table.concat(headers, "\r\n") .. "\r\n\r\n" .. body
    client:send(raw)
end

function Server:sendJson(client, status, tbl, extra_headers)
    local ok, encoded = pcall(rapidjson.encode, tbl)
    if not ok then
        self:sendResponse(client, 500, "application/json; charset=utf-8", '{"error":"JSON encode failure"}')
        return
    end
    self:sendResponse(client, status, "application/json; charset=utf-8", encoded, extra_headers)
end

function Server:isAuthorized(headers)
    local cookies = parseCookies(headers["cookie"])
    local token = cookies["kc_session"]
    return token ~= nil and self.sessions[token] == true, token
end

function Server:notifyChanged()
    self:broadcastState()
    if type(self.on_data_changed) == "function" then
        self.on_data_changed()
    end
end

function Server:handleClient(client)
    local req_line = client:receive("*l")
    if not req_line then
        return false
    end
    local method, raw_path = req_line:match("^(%u+)%s+([^%s]+)%s+HTTP/")
    if not method or not raw_path then
        self:sendJson(client, 400, { error = "Malformed request line" })
        return false
    end

    local path = raw_path:match("^([^?]+)") or raw_path
    local headers = {}
    while true do
        local line = client:receive("*l")
        if not line or line == "" then
            break
        end
        local k, v = line:match("^([^:]+):%s*(.*)$")
        if k and v then
            headers[k:lower()] = v
        end
    end

    local content_len = tonumber(headers["content-length"]) or 0
    if content_len < 0 or content_len > MAX_BODY_BYTES then
        self:sendJson(client, 413, { error = "Payload too large" })
        return false
    end

    local body = ""
    if content_len > 0 then
        client:settimeout(1.0, "t")
        local chunk, recv_err = client:receive(content_len)
        if not chunk then
            self:sendJson(client, 400, { error = "Incomplete request body: " .. tostring(recv_err) })
            return false
        end
        body = chunk
    end

    return self:routeRequest(client, method, path, headers, body) == true
end

local function parseJsonBody(body)
    if not body or trim(body) == "" then
        return {}
    end
    local ok, decoded = pcall(rapidjson.decode, body)
    if ok and type(decoded) == "table" then
        return decoded
    end
    return nil
end

function Server:routeRequest(client, method, path, headers, body)
    if method == "GET" and (path == "/" or path == "/index.html") then
        local html_path = self.plugin_dir .. "/web/index.html"
        local f = io.open(html_path, "r")
        if not f then
            self:sendResponse(client, 500, "text/plain; charset=utf-8", "Missing web/index.html")
            return false
        end
        local html = f:read("*a")
        f:close()
        self:sendResponse(client, 200, "text/html; charset=utf-8", html)
        return false
    end

    if path == "/api/auth" then
        if method ~= "POST" then
            self:sendJson(client, 405, { error = "Method not allowed" })
            return false
        end
        local now = os.time()
        if now < self.lockout_until then
            local wait_s = self.lockout_until - now
            self:sendJson(client, 429, { error = string.format("Too many attempts. Try again in %ds.", wait_s) })
            return false
        end
        local payload = parseJsonBody(body)
        if not payload then
            self:sendJson(client, 400, { error = "Invalid JSON" })
            return false
        end
        local submitted = trim(tostring(payload.code or ""))
        if submitted ~= "" and submitted == self.access_code then
            self.failed_attempts = 0
            self.lockout_until = 0
            local token = generateToken()
            self.sessions[token] = true
            self:sendJson(client, 200, { ok = true }, {
                string.format("Set-Cookie: kc_session=%s; HttpOnly; SameSite=Strict; Path=/", token),
            })
        else
            self.failed_attempts = self.failed_attempts + 1
            if self.failed_attempts >= MAX_FAILED_ATTEMPTS then
                self.lockout_until = now + LOCKOUT_SECONDS
                self.failed_attempts = 0
                self:_logWarn("portal auth locked for", LOCKOUT_SECONDS, "seconds after repeated invalid codes")
                self:sendJson(client, 429, { error = string.format("Too many invalid codes. Locked for %ds.", LOCKOUT_SECONDS) })
            else
                self:sendJson(client, 401, { error = "Invalid access code" })
            end
        end
        return false
    end

    if path == "/api/logout" and method == "POST" then
        local _, token = self:isAuthorized(headers)
        if token then
            self.sessions[token] = nil
        end
        self:sendJson(client, 200, { ok = true }, {
            "Set-Cookie: kc_session=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0",
        })
        return false
    end

    -- All other /api/* endpoints require valid cookie auth
    if path:sub(1, 5) == "/api/" then
        local authed = self:isAuthorized(headers)
        if not authed then
            self:sendJson(client, 401, { error = "Unauthorized" })
            return false
        end
    else
        self:sendJson(client, 404, { error = "Not found" })
        return false
    end

    -- Non-blocking SSE live push stream (Kindle -> Web Portal & cross-tab sync)
    if method == "GET" and path == "/api/stream" then
        local initial_frame = self:formatSseStateFrame() or ""
        local sse_head = table.concat({
            "HTTP/1.1 200 OK",
            "Content-Type: text/event-stream; charset=utf-8",
            "Cache-Control: no-cache, no-store",
            "Connection: keep-alive",
            "X-Accel-Buffering: no",
        }, "\r\n") .. "\r\n\r\nretry: 3000\n\n" .. initial_frame

        client:settimeout(0)
        if not writeAllNonBlocking(client, sse_head) then
            return false
        end

        while #self.sse_clients >= MAX_SSE_CLIENTS do
            local oldest = table.remove(self.sse_clients, 1)
            pcall(function() oldest:close() end)
        end
        table.insert(self.sse_clients, client)
        return true -- keep socket open!
    end

    if method == "GET" and path == "/api/state" then
        self:sendJson(client, 200, self:buildStatePayload())
        return false
    end

    if method == "GET" and path == "/api/backup" then
        local fname = string.format("kindlecal-backup-%s.json", os.date("%Y-%m-%d"))
        self:sendResponse(client, 200, "application/json; charset=utf-8", self.store:exportJson(true), {
            string.format('Content-Disposition: attachment; filename="%s"', fname),
        })
        return false
    end

    if method ~= "POST" then
        self:sendJson(client, 405, { error = "Method not allowed" })
        return false
    end

    local payload = parseJsonBody(body)
    if not payload then
        self:sendJson(client, 400, { error = "Invalid JSON body" })
        return false
    end

    if path == "/api/tasks" then
        local item, err = self.store:addTask(payload.list, payload.title)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/toggle" then
        local item, err = self.store:toggleTask(payload.list, payload.id)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/edit" then
        local item, err = self.store:editTask(payload.list, payload.id, payload.title)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/anchor" then
        local item, err = self.store:toggleAnchor(payload.id)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/move" then
        local item, err = self.store:moveTask(payload.from, payload.id, payload.to)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/delete" then
        local ok, err = self.store:deleteTask(payload.list, payload.id)
        if not ok then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/tasks/archive-done" then
        local count, err = self.store:archiveDone(payload.list)
        if err then
            self:sendJson(client, 400, { error = err })
            return false
        end
        if count > 0 then
            self:notifyChanged()
        end
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), archived = count, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/archive/restore" then
        local item, err = self.store:restoreArchive(payload.id)
        if not item then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), item = item, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/archive/delete" then
        local ok, err = self.store:deleteArchive(payload.id)
        if not ok then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/events" then
        local ev, err = self.store:addEvent(payload.date, payload.time, payload.title)
        if not ev then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), event = ev, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/events/edit" then
        local ev, err = self.store:editEvent(payload.id, payload.date, payload.time, payload.title)
        if not ev then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), event = ev, data = self.store:prepareForJson() })
        return false
    end

    if path == "/api/events/delete" then
        local ok, err = self.store:deleteEvent(payload.id)
        if not ok then
            self:sendJson(client, 400, { error = err })
            return false
        end
        self:notifyChanged()
        self:sendJson(client, 200, { ok = true, revision = self.store:getRevision(), data = self.store:prepareForJson() })
        return false
    end

    self:sendJson(client, 404, { error = "Unknown API endpoint" })
    return false
end

return Server
