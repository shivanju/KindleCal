-- Unit tests for kc_store.lua (designed to run under KOReader's LuaJIT on Kindle)

require("setupkoenv")
local rapidjson = require("rapidjson")
local Store = dofile("/mnt/us/koreader/plugins/kindlecal.koplugin/kc_store.lua")

local TEST_PATH = "/tmp/kc_test_planner.json"
os.remove(TEST_PATH)
os.remove(TEST_PATH .. ".tmp")

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("ASSERTION FAILED (%s): expected %s, got %s", msg, tostring(expected), tostring(actual)))
    end
end

local store = Store.new(TEST_PATH)

-- 1. Empty initialization & empty-array JSON encoding
local json_empty = store:exportJson(false)
assert(json_empty:find('"work":%[%s*%]'), "Empty work list must encode as JSON []")
assert(json_empty:find('"archive":%[%s*%]'), "Empty archive list must encode as JSON []")

-- 2. Add, toggle, edit, anchor tasks
local w1 = assert(store:addTask("work", "Finish KindleCal Phase 1"))
local w2 = assert(store:addTask("work", "Review PR"))
local p1 = assert(store:addTask("personal", "Evening walk"))
local u1 = assert(store:addTask("upcoming", "Renew passport"))
local s1 = assert(store:addTask("someday", "Build macro numpad"))

assert_eq(#store:getData().work, 2, "work count")
assert_eq(#store:getData().personal, 1, "personal count")
assert_eq(#store:getData().upcoming, 1, "upcoming count")
assert_eq(#store:getData().someday, 1, "someday count")

store:toggleAnchor(w1.id)
assert_eq(store:getData().work[1].anchor, true, "w1 anchored")

store:toggleTask("work", w2.id)
assert_eq(store:getData().work[2].done, true, "w2 toggled done")

store:toggleTask("work", w2.id)
assert_eq(store:getData().work[2].done, false, "w2 toggled undone")

store:toggleTask("work", w2.id)
store:editTask("personal", p1.id, "Evening 30m walk")
assert_eq(store:getData().personal[1].title, "Evening 30m walk", "p1 edited")

-- 3. Move across lists (Someday -> Upcoming -> Work, Work -> Upcoming)
store:moveTask("someday", s1.id, "upcoming")
assert_eq(#store:getData().someday, 0, "someday empty after move")
assert_eq(#store:getData().upcoming, 2, "upcoming has 2 after move")

store:moveTask("upcoming", u1.id, "personal")
assert_eq(#store:getData().personal, 2, "personal has 2 after promote")
assert_eq(store:getData().personal[2].done, false, "promoted task unchecked")

store:moveTask("personal", u1.id, "upcoming")
assert_eq(#store:getData().personal, 1, "personal back to 1 after demote")

-- 4. Archive done & restore
local archived_n = store:archiveDone("work")
assert_eq(archived_n, 1, "archived 1 completed work task")
assert_eq(#store:getData().work, 1, "work has 1 open task left")
assert_eq(#store:getData().archive, 1, "archive has 1 task")
assert_eq(store:getData().archive[1].list, "work", "archived list metadata preserved")

local restored, target_list = store:restoreArchive(w2.id)
assert(restored, "restoreArchive succeeded")
assert_eq(target_list, "work", "restored to work")
assert_eq(restored.done, false, "restored task is unchecked")
assert_eq(#store:getData().work, 2, "work restored to 2")
assert_eq(#store:getData().archive, 0, "archive empty after restore")

-- Re-archive and delete permanently
store:toggleTask("work", w2.id)
store:archiveDone("all")
assert_eq(#store:getData().archive, 1, "archive has 1 again")
store:deleteArchive(w2.id)
assert_eq(#store:getData().archive, 0, "archive deleted permanently")

-- 5. Events & 2-week window + date set
local e1 = assert(store:addEvent("2026-12-14", "20:30", "Call parents"))
local e2 = assert(store:addEvent("2026-12-14", "", "Anniversary"))
local e3 = assert(store:addEvent("2026-12-28", "10:00", "Edge 14-day event"))
local e4 = assert(store:addEvent("2026-12-29", "10:00", "Outside 14-day window"))
assert(e1 and e2 and e3 and e4)

local two_weeks = store:getNextTwoWeeksEvents("2026-12-14")
assert_eq(#two_weeks, 3, "next 2 weeks includes Today..Today+14 inclusive")
assert_eq(two_weeks[1].title, "Anniversary", "All day sorted first on same day")
assert_eq(two_weeks[2].title, "Call parents", "20:30 sorted second")

local dec14_only = store:getEventsForDate("2026-12-14")
assert_eq(#dec14_only, 2, "getEventsForDate returns exact day events")
assert_eq(dec14_only[1].title, "Anniversary", "getEventsForDate sorts All day first")
assert_eq(#store:getEventsForDate("2026-12-16"), 0, "empty day returns 0 events")

local dates = store:getEventDatesSet()
assert_eq(dates["2026-12-14"], true, "date set has Dec 14")
assert_eq(dates["2026-12-29"], true, "date set includes future events for calendar dots")

store:editEvent(e1.id, "2026-12-15", "21:00", "Call parents rescheduled")
assert_eq(store:getNextTwoWeeksEvents("2026-12-14")[2].date, "2026-12-15", "event edited")
store:deleteEvent(e4.id)

-- 6. Preferences & reload from disk
store:setPref("landscape_mode", 3)
store:setPref("calendar_side", "right")
store:setPref("task_font_scale", 120)

local reloaded = Store.new(TEST_PATH)
assert_eq(reloaded:getPref("landscape_mode"), 3, "persisted landscape_mode")
assert_eq(reloaded:getPref("calendar_side"), "right", "persisted calendar_side")
assert_eq(reloaded:getPref("task_font_scale"), 120, "persisted task_font_scale")
assert_eq(#reloaded:getData().work, 1, "persisted work count")
assert_eq(#reloaded:getData().events, 3, "persisted events count")

-- Validate raw JSON decodes cleanly
local raw_f = assert(io.open(TEST_PATH, "r"))
local raw_txt = raw_f:read("*a")
raw_f:close()
local parsed = rapidjson.decode(raw_txt)
assert_eq(parsed.schema_version, 1, "schema_version=1")

-- 7. Test nested parent directory creation & default path resolution & transactional rollback
os.execute("rm -rf /tmp/kc_nested_test")
local nested_store = Store.new("/tmp/kc_nested_test/sub/planner.json")
assert(nested_store:addTask("work", "Nested dir write"), "Nested dir creation must succeed")
assert_eq(#nested_store:getData().work, 1, "nested task written")

-- Default path resolution check (must be absolute under /mnt/us/koreader/settings/kindlecal/)
local def_store = Store.new()
assert(def_store:getPath():sub(1, 1) == "/", "Default store path must be absolute, got: " .. tostring(def_store:getPath()))
assert(def_store:getPath():find("/settings/kindlecal/planner.json", 1, true), "Default path should end with /settings/kindlecal/planner.json")

-- Rollback test: writing to read-only rootfs path must fail AND leave RAM untouched
local bad_store = Store.new("/kc_cannot_write_rootfs/planner.json")
local bad_item, bad_err = bad_store:addTask("work", "Should roll back")
assert(bad_item == nil and bad_err ~= nil, "Write to read-only path must fail")
assert_eq(#bad_store:getData().work, 0, "Failed write must roll back RAM state cleanly")
assert(store:getRevision() > 1, "Revision must increment on saves")

-- Clean up
os.remove(TEST_PATH)
os.execute("rm -rf /tmp/kc_nested_test")
print("ALL_STORE_TESTS_PASSED")
