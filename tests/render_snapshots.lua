-- Renders real KindleCal UI snapshots (1696x1272 8-bit grayscale) directly via
-- KOReader's actual Blitbuffer + Freetype Font + Widget engine on the Kindle,
-- using PW6's exact scaleBySize formula (1272 / 600 = 2.12x) without touching /dev/fb0 or /dev/input.

require("setupkoenv")

local W, H = 1696, 1272
local PW6_SCALE = math.min(W, H) / 600 -- Exact KOReader framebuffer.lua:416 formula!

local mock_screen = setmetatable({
    DEVICE_ROTATED_UPRIGHT = 0,
    DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_UPSIDE_DOWN = 2,
    DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
    cur_rotation_mode = 1,
    dpi = 300,
    getWidth = function() return W end,
    getHeight = function() return H end,
    getSize = function() return require("ui/geometry"):new{ w = W, h = H } end,
    getDPI = function() return 300 end,
    getDPIScale = function() return 300 / 160 end,
    scaleByDPI = function(_, px) return math.ceil(px * 300 / 160) end,
    getScreenMode = function() return "landscape" end,
    getRotationMode = function(self) return self.cur_rotation_mode end,
    setRotationMode = function(self, m) self.cur_rotation_mode = m end,
    scaleBySize = function(_, px) return math.ceil(px * PW6_SCALE) end,
    isColorScreen = function() return false end,
}, {
    __index = function() return function() return false end end,
})

local mock_device = setmetatable({
    screen = mock_screen,
    isKindle = function() return true end,
    isTouchDevice = function() return true end,
    canSuspend = function() return true end,
    getPowerDevice = function()
        return { getCapacity = function() return 84 end }
    end,
}, {
    __index = function() return function() return false end end,
})

package.loaded["device"] = mock_device
require("document/canvascontext"):init(mock_device)

local LuaSettings = require("luasettings")
G_defaults = LuaSettings:open("defaults.lua")
G_reader_settings = LuaSettings:open("/tmp/kc_snap_settings.lua")

-- Avoid initializing hardware Input/UIManager during headless snapshot rendering
package.loaded["ui/uimanager"] = {
    show = function() end,
    close = function() end,
    setDirty = function() end,
    scheduleIn = function() end,
    unschedule = function() end,
    insertZMQ = function(_, o) return o end,
    removeZMQ = function() end,
    forceRePaint = function() end,
    nextTick = function() end,
}
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/buttondialog"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/widget/qrwidget"] = {}
-- NOTE: Do NOT stub InputDialog or MultiInputDialog so we render KOReader's REAL dialog + VirtualKeyboard!

local Blitbuffer = require("ffi/blitbuffer")

local PLUGIN_DIR = "/mnt/us/koreader/plugins/kindlecal.koplugin"
local Store = assert(loadfile(PLUGIN_DIR .. "/kc_store.lua"))()
local App = assert(loadfile(PLUGIN_DIR .. "/kc_app.lua"))()

local OUT_DIR = "/tmp/kc_snaps"
os.execute("rm -rf " .. OUT_DIR .. " && mkdir -p " .. OUT_DIR)

local SNAP_STORE_PATH = "/tmp/kc_snap_planner.json"
os.remove(SNAP_STORE_PATH)
local store = Store.new(SNAP_STORE_PATH)

-- Seed exact Concept A (v7) sample data so snapshots compare 1:1 with the frozen mockup!
local w1 = store:addTask("work", "Finalize KindleCal UI layout")
store:toggleAnchor(w1.id)
local w2 = store:addTask("work", "Review Q4 API latency metrics")
store:toggleTask("work", w2.id)
store:addTask("work", "Draft sprint handoff notes")
store:addTask("work", "Reply to Priya on deploy schedule")

local p1 = store:addTask("personal", "30 min evening walk")
store:toggleTask("personal", p1.id)
store:addTask("personal", "Order coffee beans & filter papers")
store:addTask("personal", "Read 20 pages before bed")

store:addTask("upcoming", "Renew passport appointment")
store:addTask("upcoming", "Clean up MacBook downloads folder")
store:addTask("upcoming", "Compare term insurance quotes")
store:addTask("upcoming", "Service bicycle chain & brakes")
store:addTask("upcoming", "Plan Goa weekend itinerary")
store:addTask("upcoming", "Backup family photos to external SSD")

store:addTask("someday", "Build mechanical macro numpad")
store:addTask("someday", "Learn basic espresso latte art")
store:addTask("someday", "Read Designing Data-Intensive Applications")
store:addTask("someday", "Re-route under-desk power cables")
store:addTask("someday", "Try weekend pottery workshop")

store:addEvent("2026-12-14", "20:30", "Call with parents")
store:addEvent("2026-12-15", "11:00", "Architecture sync")
store:addEvent("2026-12-17", "16:00", "Dentist checkup")
store:addEvent("2026-12-19", "All day", "Ankit's housewarming")
store:addEvent("2026-12-21", "10:00", "Sprint planning")
store:addEvent("2026-12-24", "19:00", "Dinner with college friends")
store:addEvent("2026-12-27", "07:30", "Morning trail run")

local d = store:getData()
d.archive = {
    { id = 61, title = "Set up dedicated SSH key for PW6", list = "work", archived_at = "14 Dec · 17:25" },
    { id = 62, title = "Verify freeze-on-sleep with SimpleUI guard", list = "work", archived_at = "14 Dec · 18:15" },
    { id = 63, title = "Pick up prescription refills", list = "personal", archived_at = "13 Dec · 21:10" },
    { id = 64, title = "Pay broadband & electricity bills", list = "personal", archived_at = "12 Dec · 20:40" },
    { id = 65, title = "Submit quarterly travel expense report", list = "work", archived_at = "11 Dec · 18:55" },
}
store:save()

local mock_portal_running = false
local mock_server = {
    isRunning = function() return mock_portal_running end,
    getInfo = function()
        if mock_portal_running then
            return {
                running = true,
                ip = "192.168.1.100",
                port = 8090,
                code = "482910",
                url = "http://192.168.1.100:8090",
            }
        end
        return { running = false, port = 8090 }
    end,
    broadcastState = function() end,
    stop = function() mock_portal_running = false end,
}

local app = App:new{
    headless = true,
    screen_w = W,
    screen_h = H,
    plugin_dir = PLUGIN_DIR,
    custom_store = store,
    custom_server = mock_server,
    mock_today_iso = "2026-12-14",
    mock_date_display = "Monday, 14 Dec 2026",
    mock_clock_display = "19:52",
    mock_battery_pct = 84,
    mock_brightness_level = 10,
    mock_brightness_max = 24,
    preserved_state = {
        cal_year = 2026,
        cal_month = 12,
        date_filter = nil,
        active_drawer = nil,
        work_page = 1,
        personal_page = 1,
        events_page = 1,
        drawer_page = 1,
        is_suspended = false,
        landscape_mode = 1,
        auto_reload = false,
    },
}

local function renderToPng(filename, overlay_widget)
    local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    app:paintTo(bb, 0, 0)
    if overlay_widget then
        overlay_widget:paintTo(bb, 0, 0)
    end
    local path = OUT_DIR .. "/" .. filename
    bb:writePNG(path)
    local lfs = require("libs/libkoreader-lfs")
    local sz = lfs.attributes(path, "size")
    assert(sz and sz > 0, "Failed to write PNG: " .. path)
    bb:free()
    print("RENDERED: " .. path .. " (" .. tostring(sz) .. " bytes)")
end

-- 1. Main view (Portal OFF, Calendar Left)
app:buildUI()
renderToPng("01_main.png")

-- 2. Portal ON + Anchored Top-Right Popover Menu Open
mock_portal_running = true
app._menu_open = true
app:buildUI()
local pop = app:buildOverflowPopover()
renderToPng("02_portal_and_popover.png", pop)
app._menu_open = false

-- 3. Upcoming Drawer Open (Portal OFF)
mock_portal_running = false
app.state.active_drawer = "upcoming"
app:buildUI()
renderToPng("03_drawer_upcoming.png")

-- 4. Archive Modal Open
app.state.active_drawer = nil
app:buildUI()
local arch = app:buildArchiveModal()
renderToPng("04_archive_modal.png", arch)

-- 5. Calendar Side Right + Suspended (Clock Hidden)
store:setPref("calendar_side", "right")
app.state.is_suspended = true
app:buildUI()
renderToPng("05_cal_right_suspended.png")

-- 6. Task Panel Font Scaled to 120% (Calendar panel stays identical!)
store:setPref("calendar_side", "left")
store:setPref("task_font_scale", 120)
app.state.is_suspended = false
app:buildUI()
renderToPng("06_task_font_120.png")

-- 7. Calendar Date Filter Active (Thu 17 Dec selected -> bottom rail filtered + 'Today' button visible!)
store:setPref("task_font_scale", 100)
app.state.date_filter = "2026-12-17"
app:buildUI()
renderToPng("07_cal_date_filtered.png")

-- 8. REAL KOReader MultiInputDialog + REAL Landscape VirtualKeyboard (assert ZERO occlusion!)
app.state.date_filter = nil
app:buildUI()
local ev_dlg = app:buildEventDialog({ date_iso = "2026-12-17" })
local kb = ev_dlg._input_widget.keyboard
local kb_dim = ev_dlg._input_widget:getKeyboardDimen()
local dlg_sz = ev_dlg.dialog_frame:getSize()
local avail_above_kb = H - kb_dim.h
print(string.format("EVENT_DIALOG_METRICS: dlg_h=%d kb_h=%d avail_above_kb=%d clearance=%d",
    dlg_sz.h, kb_dim.h, avail_above_kb, avail_above_kb - dlg_sz.h))
assert(dlg_sz.h <= avail_above_kb - 20,
    string.format("Event dialog (%dpx) MUST fit cleanly above landscape keyboard (avail %dpx)!", dlg_sz.h, avail_above_kb))

local bb_ev = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
bb_ev:fill(Blitbuffer.COLOR_WHITE)
app:paintTo(bb_ev, 0, 0)
ev_dlg:paintTo(bb_ev, 0, 0)
if kb then
    kb:paintTo(bb_ev, kb_dim.x or 0, kb_dim.y or (H - kb_dim.h))
end
local ev_path = OUT_DIR .. "/08_add_event_with_keyboard.png"
bb_ev:writePNG(ev_path)
bb_ev:free()
print("RENDERED: " .. ev_path)

os.remove(SNAP_STORE_PATH)
os.remove("/tmp/kc_snap_settings.lua")
print("ALL_SNAPSHOTS_RENDERED")
