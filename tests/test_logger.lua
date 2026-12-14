-- Unit tests for kc_logger.lua (7-day rolling retention + xpcall stack traces)
require("setupkoenv")
local lfs = require("libs/libkoreader-lfs")
local KCLogger = assert(loadfile("/mnt/us/koreader/plugins/kindlecal.koplugin/kc_logger.lua"))()

local TEST_DIR = "/tmp/kc_logger_test"
os.execute("rm -rf " .. TEST_DIR)

KCLogger.init(TEST_DIR)

-- Seed fake historical logs around reference date 2026-12-14
local function touchLog(iso, content)
    local f = assert(io.open(TEST_DIR .. "/kindlecal-" .. iso .. ".log", "w"))
    f:write(content or "test\n")
    f:close()
end

touchLog("2026-12-14", "day 0 (keep)\n")
touchLog("2026-12-08", "day 6 (keep - 7th day)\n")
touchLog("2026-12-07", "day 7 (prune)\n")
touchLog("2026-12-01", "day 13 (prune)\n")
touchLog("2026-11-20", "old (prune)\n")

local removed = KCLogger.pruneOldLogs("2026-12-14")
assert(removed == 3, "Expected 3 logs older than 7 days pruned, got " .. tostring(removed))
assert(lfs.attributes(TEST_DIR .. "/kindlecal-2026-12-14.log", "mode") == "file", "Today's log must be kept")
assert(lfs.attributes(TEST_DIR .. "/kindlecal-2026-12-08.log", "mode") == "file", "6-day-old log (7th day) must be kept")
assert(lfs.attributes(TEST_DIR .. "/kindlecal-2026-12-07.log", "mode") == nil, "7-day-old log must be pruned")
assert(lfs.attributes(TEST_DIR .. "/kindlecal-2026-12-01.log", "mode") == nil, "13-day-old log must be pruned")
assert(lfs.attributes(TEST_DIR .. "/kindlecal-2026-11-20.log", "mode") == nil, "Old log must be pruned")

-- Test info/warn/err & xpcall crash capture
KCLogger.info("Startup test", 123)
KCLogger.warn("Sample warning")
local ok, tb = KCLogger.pcall("sample_callback", function()
    error("boom_test_error")
end)
assert(ok == false, "KCLogger.pcall must return false on error")
assert(tostring(tb):find("boom_test_error", 1, true), "Must return traceback")

local today_path = KCLogger.getLogPathForDate(os.date("%Y-%m-%d"))
local f = assert(io.open(today_path, "r"), "Today's log file must exist")
local txt = f:read("*a")
f:close()
assert(txt:find("%[INFO%] Startup test 123"), "Must contain INFO entry")
assert(txt:find("%[WARN%] Sample warning"), "Must contain WARN entry")
assert(txt:find("%[ERROR%] Uncaught error in sample_callback:"), "Must contain ERROR header")
assert(txt:find("boom_test_error", 1, true), "Must contain error message")
assert(txt:find("stack traceback:", 1, true), "Must contain full Lua stack traceback")

os.execute("rm -rf " .. TEST_DIR)
print("ALL_LOGGER_TESTS_PASSED")
