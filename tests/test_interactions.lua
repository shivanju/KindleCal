-- Automated UI gesture interaction tests running against KOReader's REAL
-- Event / InputContainer / WidgetContainer / Geom / GestureRange / Blitbuffer stack!

require("setupkoenv")

local W, H = 1696, 1272
local PW6_SCALE = math.min(W, H) / 600

local mock_screen = setmetatable({
    DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
    cur_rotation_mode = 1,
    dpi = 300,
    getWidth = function() return W end,
    getHeight = function() return H end,
    getSize = function() return require("ui/geometry"):new{ w = W, h = H } end,
    getDPI = function() return 300 end,
    getRotationMode = function(self) return self.cur_rotation_mode end,
    setRotationMode = function(self, m) self.cur_rotation_mode = m end,
    scaleBySize = function(_, px) return math.ceil(px * PW6_SCALE) end,
    isColorScreen = function() return false end,
}, { __index = function() return function() return false end end })

local fl_intensity = 10
local fl_is_on = true
local mock_powerd = {
    fl_min = 0,
    fl_max = 24,
    getCapacity = function() return 84 end,
    frontlightIntensity = function() return fl_is_on and fl_intensity or 0 end,
    setIntensity = function(_, lvl)
        fl_intensity = lvl
        fl_is_on = (lvl > 0)
    end,
    isFrontlightOn = function() return fl_is_on end,
    turnOnFrontlight = function() fl_is_on = true end,
    turnOffFrontlight = function() fl_is_on = false; fl_intensity = 0 end,
}

local mock_device = setmetatable({
    screen = mock_screen,
    isKindle = function() return true end,
    isTouchDevice = function() return true end,
    canSuspend = function() return true end,
    getPowerDevice = function() return mock_powerd end,
}, { __index = function() return function() return false end end })

package.loaded["device"] = mock_device
require("document/canvascontext"):init(mock_device)

local LuaSettings = require("luasettings")
G_defaults = LuaSettings:open("defaults.lua")
G_reader_settings = LuaSettings:open("/tmp/kc_int_settings.lua")

local shown_widgets = {}
local closed_widgets = {}
local dirty_calls = {}
package.loaded["ui/uimanager"] = {
    show = function(_, w)
        table.insert(shown_widgets, w)
        if w.onShow then w:onShow() end
    end,
    close = function(_, w)
        table.insert(closed_widgets, w)
        if w.onCloseWidget then w:onCloseWidget() end
    end,
    setDirty = function(_, w, mode, reg)
        table.insert(dirty_calls, { w = w, mode = mode, reg = reg })
    end,
    scheduleIn = function() end,
    unschedule = function() end,
    insertZMQ = function(_, o) return o end,
    removeZMQ = function() end,
    forceRePaint = function() end,
}
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/buttondialog"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/widget/inputdialog"] = {}
package.loaded["ui/widget/multiinputdialog"] = {}
package.loaded["ui/widget/qrwidget"] = {}

local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local Geom = require("ui/geometry")

local PLUGIN_DIR = "/mnt/us/koreader/plugins/kindlecal.koplugin"
local Store = assert(loadfile(PLUGIN_DIR .. "/kc_store.lua"))()
local App = assert(loadfile(PLUGIN_DIR .. "/kc_app.lua"))()

local TEST_STORE = "/tmp/kc_int_planner.json"
os.remove(TEST_STORE)
local store = Store.new(TEST_STORE)
local w1 = store:addTask("work", "Test Task Alpha")
local u1 = store:addTask("upcoming", "Backlog Item One")
local d = store:getData()
d.archive = {
    { id = 99, title = "Archived Item One", list = "work", archived_at = "14 Dec · 18:00" },
}
store:save()

local broadcasts = 0
local mock_server = {
    isRunning = function() return true end,
    getInfo = function() return { running = true, ip = "192.168.1.100", port = 8090, code = "123456", url = "http://192.168.1.100:8090" } end,
    broadcastState = function() broadcasts = broadcasts + 1 end,
    stop = function() end,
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
}

local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
local function paint(widget)
    widget:paintTo(bb, 0, 0)
end
local function tap(widget, x, y)
    return widget:handleEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 },
    }))
end
local function hold(widget, x, y)
    return widget:handleEvent(Event:new("Gesture", {
        ges = "hold",
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 },
    }))
end

-- 1. Paint main app -> verify tapping task row toggles done AND broadcasts SSE!
paint(app)
assert(w1.done == false)
-- First work row is around x=650, y=185
assert(tap(app, 650, 185), "Tap on Work task row must be handled")
assert(store:getData().work[1].done == true, "Work task must be toggled done")
assert(broadcasts == 1, "On-Kindle task toggle must trigger server:broadcastState()")

local function findTapBoxes(widget, out)
    out = out or {}
    if type(widget) ~= "table" then return out end
    if widget.on_tap and widget.dimen and widget.dimen.x then
        table.insert(out, widget)
    end
    for i = 1, #widget do
        findTapBoxes(widget[i], out)
    end
    return out
end

-- 1b. Tap Upcoming bottom button -> expands; tap SAME Upcoming button again -> collapses!
paint(app)
local function getBottomButtons()
    local boxes = findTapBoxes(app)
    local up_b, som_b
    for _, b in ipairs(boxes) do
        if b.dimen.y > 1180 and b.dimen.w > 400 then
            if not up_b or b.dimen.x < up_b.dimen.x then
                som_b = up_b or som_b
                up_b = b
            else
                som_b = b
            end
        end
    end
    return up_b, som_b
end

local function findPersonalHeaderY()
    local function walk(w, cur_y)
        if type(w) ~= "table" then return nil end
        if w.text == "PERSONAL" and w._last_y then return w._last_y end
        for i = 1, #w do
            local r = walk(w[i], cur_y)
            if r then return r end
        end
        return nil
    end
    -- Check actual TapBox of the first Personal '+' button as exact Y anchor for PERSONAL header
    local plus_boxes = {}
    for _, b in ipairs(findTapBoxes(app)) do
        if b.dimen.w == 42 and b.dimen.h == 42 and b.dimen.x > 1500 then
            table.insert(plus_boxes, b.dimen.y)
        end
    end
    table.sort(plus_boxes)
    return plus_boxes[2]
end

local pers_y_closed = findPersonalHeaderY()
assert(pers_y_closed and pers_y_closed > 200, "Must locate PERSONAL section header Y")

local up_b, som_b = getBottomButtons()
assert(up_b and som_b, "Must locate Upcoming and Someday bottom buttons")
assert(app.state.active_drawer == nil)
assert(tap(app, up_b.dimen.x + 50, up_b.dimen.y + 20), "Tap Upcoming button to expand")
assert(app.state.active_drawer == "upcoming", "Upcoming drawer must expand on tap")
paint(app)

local pers_y_open = findPersonalHeaderY()
assert(pers_y_open == pers_y_closed,
    string.format("PERSONAL header must not jump when drawer expands (closed=%s, open=%s)",
        tostring(pers_y_closed), tostring(pers_y_open)))

-- Tap Upcoming button AGAIN while open -> MUST collapse!
local up_b2, som_b2 = getBottomButtons()
assert(tap(app, up_b2.dimen.x + 50, up_b2.dimen.y + 20), "Tap Upcoming button again to collapse")
assert(app.state.active_drawer == nil, "Tapping Upcoming button while expanded MUST collapse it")
paint(app)

-- Tap Someday button -> expand -> tap Someday button again -> collapse!
local _, som_b3 = getBottomButtons()
assert(tap(app, som_b3.dimen.x + 50, som_b3.dimen.y + 20), "Tap Someday button to expand")
assert(app.state.active_drawer == "someday", "Someday drawer must expand on tap")
paint(app)
local _, som_b4 = getBottomButtons()
assert(tap(app, som_b4.dimen.x + 50, som_b4.dimen.y + 20), "Tap Someday button again to collapse")
assert(app.state.active_drawer == nil, "Tapping Someday button while expanded MUST collapse it")
paint(app)

-- 2. Open Upcoming drawer -> paint -> tap OUTSIDE drawer -> must collapse WITHOUT toggling task!
app.state.active_drawer = "upcoming"
app:buildUI()
paint(app)
assert(app._drawer_region and app._drawer_region.y > 400, "Drawer region must be tracked")
-- Tap on the Work task row (above drawer, outside _drawer_region)
assert(tap(app, 650, 185), "Tap outside drawer must be handled")
assert(app.state.active_drawer == nil, "Tapping outside drawer must collapse Upcoming drawer")
assert(store:getData().work[1].done == true, "Outside-drawer tap must NOT accidentally toggle underlying task")

-- 3. Open Upcoming drawer again -> tap INSIDE drawer on 'Collapse' or '-> Work' -> must work!
app.state.active_drawer = "upcoming"
app:buildUI()
paint(app)
local drawer_top_y = app._drawer_region.y
-- Tap '-> Work' button inside Upcoming drawer (right-middle of first drawer row)
assert(tap(app, 1230, drawer_top_y + 100), "Tap inside drawer on '-> Work' must be handled")
assert(#store:getData().upcoming == 0, "Upcoming item should have been promoted to Work")
assert(#store:getData().work == 2, "Work list should now have 2 tasks")
assert(broadcasts == 2, "Promote from drawer must broadcast SSE")

-- 4. OverflowPopover: tapping a row INSIDE popover fires action; tapping OUTSIDE dismisses!
local pop = app:buildOverflowPopover()
paint(pop)
-- Tap OUTSIDE popover (x=100, y=500)
closed_widgets = {}
assert(tap(pop, 100, 500), "Tap outside popover must be handled")
assert(#closed_widgets == 1 and closed_widgets[1] == pop, "Tap outside must close OverflowPopover")

-- Now open popover again and tap INSIDE on row 3 ('Calendar Side', y = card_y + 10 + 54*2 + 27)
local pop2 = app:buildOverflowPopover()
paint(pop2)
local cal_row_x = pop2.card_dimen.x + 120
local cal_row_y = pop2.card_dimen.y + 3 + 10 + (54 * 2) + 27
assert(store:getPref("calendar_side") == "left")
closed_widgets = {}
assert(tap(pop2, cal_row_x, cal_row_y), "Tap inside popover on Calendar Side must be handled")
assert(store:getPref("calendar_side") == "right", "Calendar Side row must flip preference to right")
assert(#closed_widgets == 1 and closed_widgets[1] == pop2, "Row tap must dismiss popover")

-- Now open popover again and test Task Font +/- and Brightness +/- steppers STAY OPEN!
local pop3 = app:buildOverflowPopover()
paint(pop3)
local pop3_boxes = findTapBoxes(pop3)
-- Stepper buttons have w==42, h==36 (order: font_dec, font_inc, bright_dec, bright_inc)
local step_btns = {}
for _, b in ipairs(pop3_boxes) do
    if b.dimen.w == 42 and b.dimen.h == 36 then
        table.insert(step_btns, b)
    end
end
assert(#step_btns == 4, "Expected 4 stepper buttons (Task Font -/+ and Brightness -/+), got " .. #step_btns)

closed_widgets = {}
assert(store:getPref("task_font_scale") == 100)
-- Tap Task Font '+'
assert(tap(pop3, step_btns[2].dimen.x + 15, step_btns[2].dimen.y + 15), "Tap Task Font +")
assert(store:getPref("task_font_scale") == 110, "Task Font + must increase scale to 110%")
assert(#closed_widgets == 0, "Task Font + must keep popover open for live adjustment")

-- Repaint updated popover and tap Brightness '+' (exact +1 uniform step: 10 -> 11 -> 12, hold +4 -> 16)
paint(pop3)
local step_btns2 = {}
for _, b in ipairs(findTapBoxes(pop3)) do
    if b.dimen.w == 42 and b.dimen.h == 36 then table.insert(step_btns2, b) end
end
assert(fl_intensity == 10, "Initial brightness must be 10/24")
assert(tap(pop3, step_btns2[4].dimen.x + 15, step_btns2[4].dimen.y + 15), "Tap Brightness +")
assert(fl_intensity == 11, "Brightness + must step uniformly by +1 (10 -> 11), got " .. tostring(fl_intensity))
assert(#closed_widgets == 0, "Brightness + must keep popover open for live adjustment")

paint(pop3)
local step_btns2b = {}
for _, b in ipairs(findTapBoxes(pop3)) do
    if b.dimen.w == 42 and b.dimen.h == 36 then table.insert(step_btns2b, b) end
end
assert(tap(pop3, step_btns2b[4].dimen.x + 15, step_btns2b[4].dimen.y + 15), "Tap Brightness + again")
assert(fl_intensity == 12, "Brightness + second tap must step uniformly to 12, got " .. tostring(fl_intensity))

paint(pop3)
local step_btns2c = {}
for _, b in ipairs(findTapBoxes(pop3)) do
    if b.dimen.w == 42 and b.dimen.h == 36 then table.insert(step_btns2c, b) end
end
assert(hold(pop3, step_btns2c[4].dimen.x + 15, step_btns2c[4].dimen.y + 15), "Hold Brightness + for fast +4 jump")
assert(fl_intensity == 16, "Brightness + hold must jump by +4 (12 -> 16), got " .. tostring(fl_intensity))

-- Reset font scale back to 100% via Task Font '-'
paint(pop3)
local step_btns3 = {}
for _, b in ipairs(findTapBoxes(pop3)) do
    if b.dimen.w == 42 and b.dimen.h == 36 then table.insert(step_btns3, b) end
end
assert(tap(pop3, step_btns3[1].dimen.x + 15, step_btns3[1].dimen.y + 15), "Tap Task Font -")
assert(store:getPref("task_font_scale") == 100, "Task Font - must restore scale to 100%")

-- 4b. Calendar Date Tap (temporary day filter), 'Today' restore, & Hold Date -> Add Event!
store:setPref("calendar_side", "left")
store:addEvent("2026-12-17", "16:00", "Dentist checkup")
app.state.cal_year = 2026
app.state.cal_month = 12
app.state.date_filter = nil
app:buildUI()
paint(app)

local function findCalendarDay(widget, label)
    if type(widget) ~= "table" then return nil end
    if widget.label == label and widget.dimen and widget.dimen.x and widget.on_hold then
        return widget
    end
    for i = 1, #widget do
        local r = findCalendarDay(widget[i], label)
        if r then return r end
    end
    return nil
end

local day17 = findCalendarDay(app, "17")
assert(day17, "Must find calendar day 17 widget")
assert(tap(app, day17.dimen.x + 20, day17.dimen.y + 15), "Tap calendar day 17")
assert(app.state.date_filter == "2026-12-17", "Tapping day 17 must set date_filter to 2026-12-17")

-- Repaint -> 'Today' button must now appear in calendar header; tapping it restores 2-week view!
paint(app)
local today_btn
for _, b in ipairs(findTapBoxes(app)) do
    if b.dimen.x < 450 and b.dimen.y < 180 and b.dimen.h == 36 and b.dimen.w > 50 then
        today_btn = b
        break
    end
end
assert(today_btn, "Today reset button must appear when date_filter is active")
assert(tap(app, today_btn.dimen.x + 20, today_btn.dimen.y + 15), "Tap Today button")
assert(app.state.date_filter == nil, "Tapping Today must clear date_filter and restore 2-week view")

-- Hold calendar day 19 -> directly calls openAddEventDialog("2026-12-19")!
paint(app)
local opened_event_date = nil
local orig_open_ev = app.openAddEventDialog
app.openAddEventDialog = function(_, iso) opened_event_date = iso end
local day19 = findCalendarDay(app, "19")
assert(day19, "Must find calendar day 19 widget")
assert(hold(app, day19.dimen.x + 20, day19.dimen.y + 15), "Hold calendar day 19")
assert(opened_event_date == "2026-12-19", "Holding day 19 must directly open Add Event for 2026-12-19, got " .. tostring(opened_event_date))
app.openAddEventDialog = orig_open_ev

-- 5. ArchiveModal: verify onShow/onCloseWidget queue 'ui' refresh, Restore inside works, tap outside closes!
dirty_calls = {}
local arch = app:buildArchiveModal()
paint(arch)
arch:onShow()
assert(#dirty_calls == 1 and type(dirty_calls[1].mode) == "function", "ArchiveModal:onShow must enqueue partial UI refresh")
local rtype, rreg = dirty_calls[1].mode()
assert(rtype == "ui" and rreg == arch.shadow_dimen, "ArchiveModal refresh must be fast 'ui' on modal rect")

-- Tap 'Restore' button inside ArchiveModal (discover actual painted rect)
local arch_boxes = findTapBoxes(arch)
assert(#arch_boxes >= 3, "Expected Close + Restore + Delete TapBoxes in ArchiveModal, got " .. #arch_boxes)
local close_box = arch_boxes[1]
local restore_box = arch_boxes[2]
assert(tap(arch, restore_box.dimen.x + 15, restore_box.dimen.y + 15),
    string.format("Tap on Restore button inside ArchiveModal must be handled (rect=%s,%s %sx%s)",
        tostring(restore_box.dimen.x), tostring(restore_box.dimen.y),
        tostring(restore_box.dimen.w), tostring(restore_box.dimen.h)))
assert(#store:getData().archive == 0, "Archive item must be restored out of archive")
assert(#store:getData().work == 3, "Restored item must appear in Work list")

-- Tap top-right '×' close button inside ArchiveModal
paint(arch)
local arch_boxes2 = findTapBoxes(arch)
local close_box2 = arch_boxes2[1]
closed_widgets = {}
dirty_calls = {}
assert(tap(arch, close_box2.dimen.x + 15, close_box2.dimen.y + 15), "Tap on top-right X close button inside ArchiveModal must be handled")
assert(#closed_widgets == 1 and closed_widgets[1] == arch, "X button must close ArchiveModal")
assert(#dirty_calls == 1, "ArchiveModal close must immediately enqueue UI refresh")

-- Tap OUTSIDE ArchiveModal (x=20, y=20)
local arch2 = app:buildArchiveModal()
paint(arch2)
closed_widgets = {}
dirty_calls = {}
assert(tap(arch2, 20, 20), "Tap outside ArchiveModal must be handled")
assert(#closed_widgets == 1 and closed_widgets[1] == arch2, "Tap outside must close ArchiveModal")
assert(#dirty_calls == 1, "ArchiveModal outside-tap close must immediately enqueue UI refresh")

bb:free()
os.remove(TEST_STORE)
os.remove("/tmp/kc_int_settings.lua")
print("ALL_INTERACTION_TESTS_PASSED")
