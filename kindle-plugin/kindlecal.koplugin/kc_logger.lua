--[[--
KindleCal Rolling Crash & Diagnostic Logger (`kc_logger.lua`).
Writes timestamped daily logs to `<full_data_dir>/settings/kindlecal/logs/kindlecal-YYYY-MM-DD.log`,
forwards to KOReader's native logger (`crash.log`), captures full Lua stack traces via `xpcall`,
and automatically prunes log files older than 7 days so storage never grows unbounded.
--]]--

local lfs = require("libs/libkoreader-lfs")
local ok_ko_logger, ko_logger = pcall(require, "logger")

local KCLogger = {}

local RETENTION_DAYS = 7
local _log_dir = nil
local _last_prune_day = nil

local function ensureDir(dir)
    if not dir or dir == "" then
        return false
    end
    local is_abs = (dir:sub(1, 1) == "/")
    local cur = is_abs and "" or "."
    for part in dir:gmatch("[^/]+") do
        if part ~= "." then
            if cur == "" then
                cur = "/" .. part
            elseif cur == "." then
                cur = part
            else
                cur = cur .. "/" .. part
            end
            if lfs.attributes(cur, "mode") ~= "directory" then
                lfs.mkdir(cur)
            end
        end
    end
    return lfs.attributes(dir, "mode") == "directory"
end

local function resolveDefaultLogDir()
    local ok_ds, DataStorage = pcall(require, "datastorage")
    if ok_ds and DataStorage then
        if DataStorage.getFullDataDir then
            local full_dir = DataStorage:getFullDataDir()
            if type(full_dir) == "string" and full_dir ~= "" then
                return full_dir:gsub("/+$", "") .. "/settings/kindlecal/logs"
            end
        end
        if DataStorage.getSettingsDir then
            local sdir = DataStorage:getSettingsDir()
            if type(sdir) == "string" and sdir ~= "" then
                return sdir:gsub("/+$", "") .. "/kindlecal/logs"
            end
        end
    end
    return "/mnt/us/koreader/settings/kindlecal/logs"
end

local function dayEpoch(y, m, d)
    return os.time({ year = y, month = m, day = d, hour = 12, min = 0, sec = 0 })
end

function KCLogger.init(custom_dir)
    _log_dir = custom_dir or resolveDefaultLogDir()
    _last_prune_day = nil
    ensureDir(_log_dir)
    KCLogger.pruneOldLogs()
    return _log_dir
end

function KCLogger.getLogDir()
    if not _log_dir then
        KCLogger.init()
    end
    return _log_dir
end

function KCLogger.getLogPathForDate(date_iso)
    return KCLogger.getLogDir() .. "/kindlecal-" .. date_iso .. ".log"
end

function KCLogger.pruneOldLogs(reference_iso)
    local dir = KCLogger.getLogDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        return 0
    end
    local ref_iso = reference_iso or os.date("%Y-%m-%d")
    local ry, rm, rd = ref_iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not ry then
        return 0
    end
    local ref_ts = dayEpoch(tonumber(ry), tonumber(rm), tonumber(rd))
    local removed = 0

    for entry in lfs.dir(dir) do
        local fy, fm, fd = entry:match("^kindlecal%-(%d%d%d%d)%-(%d%d)%-(%d%d)%.log$")
        if fy then
            local file_ts = dayEpoch(tonumber(fy), tonumber(fm), tonumber(fd))
            local age_days = math.floor((ref_ts - file_ts) / 86400 + 0.5)
            -- Keep today (age 0) through 6 days ago (7 days total); prune >= 7 days old
            if age_days >= RETENTION_DAYS then
                if os.remove(dir .. "/" .. entry) then
                    removed = removed + 1
                end
            end
        end
    end
    _last_prune_day = ref_iso
    return removed
end

local function formatArgs(...)
    local n = select("#", ...)
    if n == 0 then
        return ""
    end
    local parts = {}
    for i = 1, n do
        parts[i] = tostring(select(i, ...))
    end
    return table.concat(parts, " ")
end

local function writeLine(level, ...)
    local msg = formatArgs(...)
    local today = os.date("%Y-%m-%d")
    local stamp = os.date("%Y-%m-%d %H:%M:%S")
    local line = string.format("[%s] [%s] %s\n", stamp, level, msg)

    if ok_ko_logger and ko_logger then
        if level == "ERROR" and ko_logger.err then
            ko_logger.err("kindlecal:", msg)
        elseif level == "WARN" and ko_logger.warn then
            ko_logger.warn("kindlecal:", msg)
        elseif ko_logger.info then
            ko_logger.info("kindlecal:", msg)
        end
    end

    local dir = KCLogger.getLogDir()
    if _last_prune_day ~= today then
        pcall(KCLogger.pruneOldLogs, today)
    end
    ensureDir(dir)

    local path = dir .. "/kindlecal-" .. today .. ".log"
    local f = io.open(path, "a")
    if f then
        f:write(line)
        f:flush()
        f:close()
    end
end

function KCLogger.info(...)
    writeLine("INFO", ...)
end

function KCLogger.warn(...)
    writeLine("WARN", ...)
end

function KCLogger.err(...)
    writeLine("ERROR", ...)
end

-- Executes fn under xpcall, logging full stack trace on any runtime error.
function KCLogger.pcall(context, fn, ...)
    local args = { ... }
    local n_args = select("#", ...)
    local ok, r1, r2, r3 = xpcall(function()
        return fn(unpack(args, 1, n_args))
    end, function(err)
        return debug.traceback(tostring(err), 2)
    end)
    if not ok then
        KCLogger.err(string.format("Uncaught error in %s:\n%s", tostring(context), tostring(r1)))
        return false, r1
    end
    return true, r1, r2, r3
end

return KCLogger
