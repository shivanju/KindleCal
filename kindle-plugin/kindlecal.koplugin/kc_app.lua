--[[--
KindleCal Phase 1 Desk Planner UI (`kc_app.lua`) — Faithful Concept A (v7).
Full-bleed 1696x1272 (4:3) landscape layout matching the frozen Concept A mockup:
  - Compact header: NotoSerif Bold date, optional active Portal address/code pill,
    BOLD live clock (hidden cleanly before deep sleep), custom battery icon + %,
    Portal toggle pill WITH crisp vector globe icon (frameless OFF / black pill ON),
    and frameless '...' button opening an anchored top-right compact popover with icons.
  - Reversible full-bleed 30% / 70% split (Calendar Side: Left/Right in '...' popover).
  - 30% static temporal rail: Monday-start mini calendar with wide '<' '>' chevron buttons
    + Planned Next 2 Weeks with solid black Today pill and crisp '+' vector button.
  - 70% living task canvas: Work & Personal lists with crisp '+' vector buttons,
    in-place strike/unstrike, full '-> Upcoming' labels, crisp 'x' vector delete icons,
    conditional 'Archive done', and identical collapsed Upcoming / Someday drawers
    that collapse automatically when tapping anywhere outside the drawer.
  - Fast, bounded, paginated Completed Archive modal with explicit partial UI refreshes.
  - Instant bidirectional push to connected Web Portal clients on every on-Kindle edit.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LineWidget = require("ui/widget/linewidget")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local QRWidget = require("ui/widget/qrwidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Screen = Device.screen

local MONTH_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local DAY_SHORT = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

-- Grayscale palette tuned for 300-DPI Carta 1300 (matches Concept A v7 contrast hierarchy)
local C_INK      = Blitbuffer.COLOR_BLACK
local C_WHITE    = Blitbuffer.COLOR_WHITE
local C_MUTED    = Blitbuffer.COLOR_GRAY_4
local C_FAINT    = Blitbuffer.COLOR_GRAY_7
local C_RULE     = Blitbuffer.COLOR_GRAY_D
local C_BORDER_M = Blitbuffer.COLOR_GRAY_B
local C_RAIL_BG  = Blitbuffer.Color8(0xF2)
local C_BAR_BG   = Blitbuffer.Color8(0xEF)
local C_DRAW_BG  = Blitbuffer.Color8(0xEA)
local C_SHADOW   = Blitbuffer.Color8(0xC8)

-- ============================================================
-- Crisp Vector Drawing Primitives (300 DPI Blitbuffer)
-- ============================================================

local function drawThickLine(bb, x0, y0, x1, y1, thick, color)
    local dx = x1 - x0
    local dy = y1 - y0
    local steps = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dy)) * 1.5))
    local half = math.floor(thick / 2)
    for i = 0, steps do
        local px = math.floor(x0 + dx * i / steps + 0.5)
        local py = math.floor(y0 + dy * i / steps + 0.5)
        bb:paintRect(px - half, py - half, thick, thick, color)
    end
end

local function drawFilledCircle(bb, cx, cy, r, color)
    local r2 = r * r
    local ri = math.ceil(r)
    for dy = -ri, ri do
        local rem = r2 - dy * dy
        if rem >= 0 then
            local dx = math.floor(math.sqrt(rem) + 0.5)
            bb:paintRect(math.floor(cx - dx + 0.5), math.floor(cy + dy + 0.5), dx * 2 + 1, 1, color)
        end
    end
end

local function drawArcOutline(bb, cx, cy, rx, ry, a0, a1, thick, color)
    local steps = math.max(24, math.ceil(math.max(rx, ry) * math.abs(a1 - a0) * 1.6))
    local half = math.floor(thick / 2)
    for i = 0, steps do
        local ang = a0 + (a1 - a0) * i / steps
        local px = math.floor(cx + rx * math.cos(ang) + 0.5)
        local py = math.floor(cy + ry * math.sin(ang) + 0.5)
        bb:paintRect(px - half, py - half, thick, thick, color)
    end
end

-- Maps 24x24 Lucide-style SVG icons from Concept A (v7) to razor-sharp Blitbuffer geometry
local VectorIcon = Widget:extend{
    name = "plus",
    size = 24,
    fgcolor = C_INK,
    stroke = nil,
}

function VectorIcon:getSize()
    return Geom:new{ w = self.size, h = self.size }
end

function VectorIcon:paintTo(bb, x, y)
    local s = self.size
    local k = s / 24.0
    local st = self.stroke or math.max(2, math.floor(k * 2.2 + 0.5))
    local c = self.fgcolor or C_INK
    local function px(v) return x + v * k end
    local function py(v) return y + v * k end
    local name = self.name

    if name == "plus" then
        local st_p = self.stroke or math.max(3, math.floor(k * 2.8 + 0.5))
        drawThickLine(bb, px(12), py(4), px(12), py(20), st_p, c)
        drawThickLine(bb, px(4), py(12), px(20), py(12), st_p, c)

    elseif name == "minus" then
        local st_m = self.stroke or math.max(3, math.floor(k * 2.8 + 0.5))
        drawThickLine(bb, px(5), py(12), px(19), py(12), st_m, c)

    elseif name == "font" then
        -- Crisp 'A' typography icon for Task Font size
        drawThickLine(bb, px(12), py(4.5), px(5.5), py(19.5), st, c)
        drawThickLine(bb, px(12), py(4.5), px(18.5), py(19.5), st, c)
        drawThickLine(bb, px(7.8), py(14.5), px(16.2), py(14.5), st, c)

    elseif name == "sun" then
        -- Sun icon (circle + 8 rays) for screen brightness
        drawArcOutline(bb, px(12), py(12), 4.5 * k, 4.5 * k, 0, math.pi * 2, st, c)
        for i = 0, 7 do
            local ang = i * math.pi / 4
            local cs, sn = math.cos(ang), math.sin(ang)
            drawThickLine(bb, px(12 + 7.2 * cs), py(12 + 7.2 * sn),
                px(12 + 9.8 * cs), py(12 + 9.8 * sn), st, c)
        end

    elseif name == "close" then
        local st_x = self.stroke or math.max(3, math.floor(k * 2.5 + 0.5))
        drawThickLine(bb, px(5), py(5), px(19), py(19), st_x, c)
        drawThickLine(bb, px(19), py(5), px(5), py(19), st_x, c)

    elseif name == "chevron_left" then
        local st_c = self.stroke or math.max(2, math.floor(k * 2.3 + 0.5))
        drawThickLine(bb, px(15), py(6), px(9), py(12), st_c, c)
        drawThickLine(bb, px(9), py(12), px(15), py(18), st_c, c)

    elseif name == "chevron_right" then
        local st_c = self.stroke or math.max(2, math.floor(k * 2.3 + 0.5))
        drawThickLine(bb, px(9), py(6), px(15), py(12), st_c, c)
        drawThickLine(bb, px(15), py(12), px(9), py(18), st_c, c)

    elseif name == "more" then
        local r = math.max(2.5, k * 2.2)
        drawFilledCircle(bb, px(5), py(12), r, c)
        drawFilledCircle(bb, px(12), py(12), r, c)
        drawFilledCircle(bb, px(19), py(12), r, c)

    elseif name == "portal" then
        -- Globe icon matching Concept A (v7) SVG exactly
        drawArcOutline(bb, px(12), py(12), 9 * k, 9 * k, 0, math.pi * 2, st, c)
        drawArcOutline(bb, px(12), py(12), 4.2 * k, 9 * k, 0, math.pi * 2, st, c)
        drawThickLine(bb, px(3.6), py(9), px(20.4), py(9), st, c)
        drawThickLine(bb, px(3.6), py(15), px(20.4), py(15), st, c)

    elseif name == "refresh" then
        -- Two opposing circular arcs + arrowheads
        drawArcOutline(bb, px(12), py(12), 8.5 * k, 8.5 * k, -math.pi * 0.85, -math.pi * 0.08, st, c)
        drawThickLine(bb, px(3.5), py(4), px(3.5), py(8.5), st, c)
        drawThickLine(bb, px(3.5), py(8.5), px(8.2), py(8.5), st, c)
        drawArcOutline(bb, px(12), py(12), 8.5 * k, 8.5 * k, math.pi * 0.15, math.pi * 0.92, st, c)
        drawThickLine(bb, px(20.5), py(20), px(20.5), py(15.5), st, c)
        drawThickLine(bb, px(20.5), py(15.5), px(15.8), py(15.5), st, c)

    elseif name == "rotate" then
        -- Open circular arrow for Rotate 180°
        drawArcOutline(bb, px(12), py(12), 8.5 * k, 8.5 * k, -math.pi * 0.72, math.pi * 1.0, st, c)
        drawThickLine(bb, px(3.5), py(4), px(3.5), py(9), st, c)
        drawThickLine(bb, px(3.5), py(9), px(8.5), py(9), st, c)

    elseif name == "flip" then
        -- Sidebar split icon for Calendar Side
        local rx = math.floor(px(3) + 0.5)
        local ry = math.floor(py(4) + 0.5)
        local rw = math.floor(18 * k + 0.5)
        local rh = math.floor(16 * k + 0.5)
        bb:paintBorder(rx, ry, rw, rh, st, c, math.max(2, math.floor(2 * k)), false)
        drawThickLine(bb, px(9.5), py(4.5), px(9.5), py(19.5), st, c)

    elseif name == "archive" then
        -- Archive box icon (lid + body + handle)
        bb:paintBorder(math.floor(px(3) + 0.5), math.floor(py(4) + 0.5),
            math.floor(18 * k + 0.5), math.floor(4.5 * k + 0.5), st, c, math.max(1, math.floor(1.5 * k)), false)
        bb:paintBorder(math.floor(px(5) + 0.5), math.floor(py(8.5) + 0.5),
            math.floor(14 * k + 0.5), math.floor(11.5 * k + 0.5), st, c, math.max(1, math.floor(1.5 * k)), false)
        drawThickLine(bb, px(9.5), py(13), px(14.5), py(13), st, c)

    elseif name == "tri_right" then
        local st_t = math.max(2, math.floor(k * 1.8))
        for i = 0, math.floor(10 * k) do
            local span = math.floor((10 * k - i) * 0.65)
            if span >= 0 then
                bb:paintRect(math.floor(px(8) + i), math.floor(py(12) - span), 1, span * 2 + 1, c)
            end
        end
        local _ = st_t

    elseif name == "tri_down" then
        for i = 0, math.floor(10 * k) do
            local span = math.floor((10 * k - i) * 0.65)
            if span >= 0 then
                bb:paintRect(math.floor(px(12) - span), math.floor(py(8) + i), span * 2 + 1, 1, c)
            end
        end
    end
end

local BatteryIconWidget = Widget:extend{
    pct = 100,
    w = 36,
    h = 20,
}

function BatteryIconWidget:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function BatteryIconWidget:paintTo(bb, x, y)
    local bw = self.w - 5
    local bh = self.h
    bb:paintBorder(x, y, bw, bh, 2, C_MUTED, 3, false)
    local nub_h = math.max(6, math.floor(bh * 0.42))
    local nub_y = y + math.floor((bh - nub_h) / 2)
    bb:paintRect(x + bw, nub_y, 4, nub_h, C_MUTED)
    local inner_w = math.max(0, bw - 8)
    local pct = math.max(0, math.min(100, tonumber(self.pct) or 0))
    local fill_w = math.max(pct > 0 and 2 or 0, math.floor(inner_w * pct / 100 + 0.5))
    if fill_w > 0 then
        bb:paintRect(x + 4, y + 4, fill_w, bh - 8, C_INK)
    end
end

local CheckBoxWidget = Widget:extend{
    checked = false,
    size = 28,
}

function CheckBoxWidget:getSize()
    return Geom:new{ w = self.size, h = self.size }
end

function CheckBoxWidget:paintTo(bb, x, y)
    local s = self.size
    if self.checked then
        bb:paintRoundedRect(x, y, s, s, C_INK, 5)
        drawThickLine(bb, x + s * 0.23, y + s * 0.53, x + s * 0.42, y + s * 0.72, 3, C_WHITE)
        drawThickLine(bb, x + s * 0.42, y + s * 0.72, x + s * 0.78, y + s * 0.29, 3, C_WHITE)
    else
        bb:paintRoundedRect(x, y, s, s, C_WHITE, 5)
        bb:paintBorder(x, y, s, s, 3, C_INK, 5, false)
    end
end

local StrikeTextWidget = Widget:extend{
    text = "",
    face = nil,
    max_width = 400,
    strike = false,
    fgcolor = C_INK,
}

function StrikeTextWidget:init()
    self._inner = TextWidget:new{
        text = self.text,
        face = self.face,
        fgcolor = self.fgcolor,
        max_width = self.max_width,
    }
end

function StrikeTextWidget:getSize()
    return self._inner:getSize()
end

function StrikeTextWidget:paintTo(bb, x, y)
    self._inner:paintTo(bb, x, y)
    if self.strike then
        local sz = self._inner:getSize()
        local line_y = y + math.floor(sz.h * 0.54)
        bb:paintRect(x, line_y, sz.w, 2, C_MUTED)
    end
end

function StrikeTextWidget:free(full)
    if self._inner and self._inner.free then
        self._inner:free(full)
    end
end

-- Tappable styled container (supports independent bg/border/radius, instant tap without flash_ui lag)
local TapBox = InputContainer:extend{
    w = nil,
    h = nil,
    bg = nil,
    border_color = C_INK,
    bordersize = 0,
    radius = 0,
    pad_h = 0,
    pad_v = 0,
    align = "center", -- "center" | "left"
    on_tap = nil,
    on_hold = nil,
    child = nil,
}

function TapBox:init()
    local content = self.child or self[1]
    local csz = content and content:getSize() or Geom:new{ w = 0, h = 0 }
    local bs = self.bordersize or 0
    local tw = self.w or (csz.w + (self.pad_h * 2) + (bs * 2))
    local th = self.h or (csz.h + (self.pad_v * 2) + (bs * 2))
    self._content = content
    self._csz = csz
    self.dimen = Geom:new{ w = tw, h = th }

    self.ges_events = {}
    if self.on_tap then
        self.ges_events.TapBoxTap = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        }
    end
    if self.on_hold then
        self.ges_events.TapBoxHold = {
            GestureRange:new{
                ges = "hold",
                range = function() return self.dimen end,
            },
        }
    end
end

function TapBox:getSize()
    return self.dimen
end

function TapBox:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    local w, h = self.dimen.w, self.dimen.h
    local r = self.radius or 0
    local bs = self.bordersize or 0

    if self.bg then
        if r > 0 then
            bb:paintRoundedRect(x, y, w, h, self.bg, r)
        else
            bb:paintRect(x, y, w, h, self.bg)
        end
    end
    if bs > 0 then
        bb:paintBorder(x, y, w, h, bs, self.border_color or C_INK, r, false)
    end
    if self._content then
        local csz = self._csz
        local cx
        if self.align == "left" then
            cx = x + bs + self.pad_h
        else
            cx = x + math.floor((w - csz.w) / 2)
        end
        local cy = y + math.floor((h - csz.h) / 2)
        self._content:paintTo(bb, cx, cy)
    end
end

local _active_klog = nil

local function safeInvoke(context, fn)
    if not fn then
        return
    end
    if _active_klog and _active_klog.pcall then
        _active_klog.pcall(context, fn)
    else
        local ok, err = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
        if not ok then
            logger.err("kindlecal: error in " .. tostring(context) .. ":\n" .. tostring(err))
        end
    end
end

function TapBox:onTapBoxTap()
    if self.on_tap then
        safeInvoke("TapBox:on_tap", self.on_tap)
    end
    return true
end

function TapBox:onTapBoxHold()
    if self.on_hold then
        safeInvoke("TapBox:on_hold", self.on_hold)
    end
    return true
end

function TapBox:free(full)
    if self._content and self._content.free then
        self._content:free(full)
    end
end

-- Records its painted screen rectangle into a callback (used for tap-outside-drawer collapse)
local RegionTracker = WidgetContainer:extend{
    on_rect = nil,
}

function RegionTracker:paintTo(bb, x, y)
    local sz = self:getSize()
    if self.on_rect then
        self.on_rect(Geom:new{ x = x, y = y, w = sz.w, h = sz.h })
    end
    WidgetContainer.paintTo(self, bb, x, y)
end

local CalendarDayWidget = InputContainer:extend{
    label = "",
    w = 65,
    h = 42,
    is_today = false,
    is_selected = false,
    has_event = false,
    face = nil,
    face_bold = nil,
    on_tap = nil,
    on_hold = nil,
}

function CalendarDayWidget:init()
    self.dimen = Geom:new{ w = self.w, h = self.h }
    self.ges_events = {}
    if self.on_tap then
        self.ges_events.TapDay = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        }
    end
    if self.on_hold then
        self.ges_events.HoldDay = {
            GestureRange:new{
                ges = "hold",
                range = function() return self.dimen end,
            },
        }
    end
    self._txt = TextWidget:new{
        text = self.label,
        face = (self.is_today or self.is_selected) and (self.face_bold or self.face) or self.face,
        fgcolor = self.is_today and C_WHITE or C_INK,
    }
end

function CalendarDayWidget:onTapDay()
    if self.on_tap then
        safeInvoke("CalendarDayWidget:on_tap", self.on_tap)
    end
    return true
end

function CalendarDayWidget:onHoldDay()
    if self.on_hold then
        safeInvoke("CalendarDayWidget:on_hold", self.on_hold)
    end
    return true
end

function CalendarDayWidget:getSize()
    return self.dimen
end

function CalendarDayWidget:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    local pill_w = math.min(self.w - 8, 52)
    local pill_h = math.min(self.h - 4, 38)
    local px = x + math.floor((self.w - pill_w) / 2)
    local py = y + math.floor((self.h - pill_h) / 2)
    local rad = math.floor(pill_h / 2)

    if self.is_today then
        bb:paintRoundedRect(px, py, pill_w, pill_h, C_INK, rad)
    elseif self.is_selected then
        bb:paintBorder(px, py, pill_w, pill_h, 2, C_INK, rad, false)
    end

    local tsz = self._txt:getSize()
    local tx = x + math.floor((self.w - tsz.w) / 2)
    local ty = y + math.floor((self.h - tsz.h) / 2) - (self.has_event and 4 or 0)
    self._txt:paintTo(bb, tx, ty)

    if self.has_event then
        local dot_color = self.is_today and C_WHITE or C_INK
        drawFilledCircle(bb, x + self.w / 2, py + pill_h - 5, 2.5, dot_color)
    end
end

function CalendarDayWidget:free(full)
    if self._txt and self._txt.free then
        self._txt:free(full)
    end
end

-- ============================================================
-- Helpers (Environment, Dates, SimpleUI Guard, Reload Stamp)
-- ============================================================

local function readBatteryPct()
    local ok, pct = pcall(function()
        local powerd = Device:getPowerDevice()
        if powerd and powerd.getCapacity then
            return powerd:getCapacity()
        end
        return nil
    end)
    if ok and pct ~= nil then
        return tonumber(pct)
    end
    return nil
end

local function readBrightnessLevel()
    local ok, cur, max_fl = pcall(function()
        local powerd = Device:getPowerDevice()
        if not powerd or not powerd.frontlightIntensity then
            return nil, nil
        end
        local max_v = tonumber(powerd.fl_max) or 24
        local cur_v = tonumber(powerd:frontlightIntensity()) or 0
        cur_v = math.max(0, math.min(max_v, math.floor(cur_v + 0.5)))
        return cur_v, max_v
    end)
    if ok and cur ~= nil then
        return cur, max_fl or 24
    end
    return 0, 24
end

local function setBrightnessLevel(target_level)
    local ok, applied = pcall(function()
        local powerd = Device:getPowerDevice()
        if not powerd or not powerd.setIntensity then
            return target_level
        end
        local max_fl = tonumber(powerd.fl_max) or 24
        local min_fl = tonumber(powerd.fl_min) or 0
        local lvl = math.max(min_fl, math.min(max_fl, math.floor(target_level + 0.5)))
        powerd:setIntensity(lvl)
        if lvl <= min_fl then
            if powerd.isFrontlightOn and powerd:isFrontlightOn() and powerd.turnOffFrontlight then
                powerd:turnOffFrontlight()
            end
        else
            if powerd.isFrontlightOn and (not powerd:isFrontlightOn()) and powerd.turnOnFrontlight then
                powerd:turnOnFrontlight()
            end
        end
        return lvl
    end)
    if not ok then
        if _active_klog and _active_klog.err then
            _active_klog.err("Failed to set frontlight intensity:", tostring(applied))
        end
        return target_level
    end
    return applied
end

local function getReloadStampMtime(plugin_dir)
    if not plugin_dir then
        return nil
    end
    return lfs.attributes(plugin_dir .. "/.reload_stamp", "modification")
end

local function installSimpleUIGuard(state)
    local Patches = package.loaded["infra/sui_patches"]
    if Patches and type(Patches.showHSAfterResume) == "function" and not state._sui_guarded_patches then
        state._orig_sui_showHSAfterResume = Patches.showHSAfterResume
        state._sui_patches_ref = Patches
        Patches.showHSAfterResume = function()
            logger.info("kindlecal: suppressed simpleui showHSAfterResume while open")
        end
        state._sui_guarded_patches = true
    end

    local Topbar = package.loaded["screens/sui_topbar"]
    if Topbar and type(Topbar.scheduleRefresh) == "function" and not state._sui_guarded_topbar then
        state._orig_sui_topbar_refresh = Topbar.scheduleRefresh
        state._sui_topbar_ref = Topbar
        Topbar.scheduleRefresh = function() end
        state._sui_guarded_topbar = true
    end
end

local function restoreSimpleUIGuard(state)
    if state._sui_guarded_patches and state._sui_patches_ref and state._orig_sui_showHSAfterResume then
        state._sui_patches_ref.showHSAfterResume = state._orig_sui_showHSAfterResume
        state._orig_sui_showHSAfterResume = nil
        state._sui_patches_ref = nil
        state._sui_guarded_patches = false
    end

    if state._sui_guarded_topbar and state._sui_topbar_ref and state._orig_sui_topbar_refresh then
        state._sui_topbar_ref.scheduleRefresh = state._orig_sui_topbar_refresh
        state._orig_sui_topbar_refresh = nil
        state._sui_topbar_ref = nil
        state._sui_guarded_topbar = false
    end
end

local function daysInMonth(year, month)
    local next_m = month + 1
    local next_y = year
    if next_m > 12 then
        next_m = 1
        next_y = year + 1
    end
    local t = os.time({ year = next_y, month = next_m, day = 1, hour = 12 }) - 86400
    return tonumber(os.date("%d", t))
end

local function addDaysIso(iso, delta)
    local y, m, d = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    local ts = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
    return os.date("%Y-%m-%d", ts + delta * 86400)
end

local function formatEventBadge(date_iso, today_iso)
    if date_iso == today_iso then
        local _, m, d = date_iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
        return string.format("Today · %d %s", tonumber(d), MONTH_SHORT[tonumber(m)])
    end
    if date_iso == addDaysIso(today_iso, 1) then
        local _, m, d = date_iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
        return string.format("Tmrw · %d %s", tonumber(d), MONTH_SHORT[tonumber(m)])
    end
    local y, m, d = date_iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    local ts = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
    local dt = os.date("*t", ts)
    return string.format("%s %d %s", DAY_SHORT[dt.wday], tonumber(d), MONTH_SHORT[tonumber(m)])
end

local function slicePage(items, page, per_page)
    local total = #items
    local total_pages = math.max(1, math.ceil(total / per_page))
    local p = math.max(1, math.min(page or 1, total_pages))
    local start_idx = (p - 1) * per_page + 1
    local end_idx = math.min(total, p * per_page)
    local slice = {}
    for i = start_idx, end_idx do
        table.insert(slice, items[i])
    end
    return slice, p, total_pages
end

-- ============================================================
-- Anchored Top-Right Overflow Popover (Matches Concept A v7)
-- ============================================================

local OverflowPopover = InputContainer:extend{
    name = "kindlecal_overflow_popover",
    modal = true,
    covers_fullscreen = false,
}

function OverflowPopover:init()
    self:buildPopoverUI()
    self.ges_events = {
        TapOutside = {
            GestureRange:new{
                ges = "tap",
                range = self.dimen,
            },
        },
    }
end

function OverflowPopover:buildPopoverUI()
    local screen_w = self.screen_w or Screen:getWidth()
    local screen_h = self.screen_h or Screen:getHeight()
    local pop_w = 424
    local pad_v = 10
    local row_h = 54
    local pad_h = 20
    local inner_w = pop_w - 6 -- minus 3px border on both sides

    local face_row = Font:getFace("cfont", 12)
    local face_val = Font:getFace("scfont", 10)

    local rows_vg = VerticalGroup:new{ align = "left" }
    table.insert(rows_vg, VerticalSpan:new{ width = pad_v })

    for _, item in ipairs(self.items or {}) do
        if item.divider then
            table.insert(rows_vg, VerticalSpan:new{ width = 6 })
            table.insert(rows_vg, LineWidget:new{
                dimen = Geom:new{ w = inner_w, h = 1 },
                background = C_RULE,
            })
            table.insert(rows_vg, VerticalSpan:new{ width = 6 })
        elseif item.type == "stepper" then
            local val_str = item.get_value and item.get_value() or ""
            local can_dec = (item.can_dec == nil) or item.can_dec()
            local can_inc = (item.can_inc == nil) or item.can_inc()

            local left_g = HorizontalGroup:new{
                align = "center",
                VectorIcon:new{ name = item.icon, size = 24, fgcolor = C_INK },
                HorizontalSpan:new{ width = 14 },
                TextWidget:new{
                    text = item.label,
                    face = face_row,
                    fgcolor = C_INK,
                },
            }

            local dec_btn = TapBox:new{
                w = 42,
                h = 36,
                bg = C_WHITE,
                bordersize = 2,
                border_color = can_dec and C_INK or C_RULE,
                radius = 6,
                child = VectorIcon:new{ name = "minus", size = 18, fgcolor = can_dec and C_INK or C_FAINT, stroke = 3 },
                on_tap = can_dec and function()
                    if item.on_dec then item.on_dec() end
                    self:rebuild(item.refresh_all)
                end or nil,
                on_hold = (can_dec and item.on_dec_fast) and function()
                    item.on_dec_fast()
                    self:rebuild(item.refresh_all)
                end or nil,
            }
            local val_box = CenterContainer:new{
                dimen = Geom:new{ w = 74, h = 36 },
                TextWidget:new{
                    text = val_str,
                    face = face_val,
                    fgcolor = C_INK,
                },
            }
            local inc_btn = TapBox:new{
                w = 42,
                h = 36,
                bg = C_WHITE,
                bordersize = 2,
                border_color = can_inc and C_INK or C_RULE,
                radius = 6,
                child = VectorIcon:new{ name = "plus", size = 18, fgcolor = can_inc and C_INK or C_FAINT, stroke = 3 },
                on_tap = can_inc and function()
                    if item.on_inc then item.on_inc() end
                    self:rebuild(item.refresh_all)
                end or nil,
                on_hold = (can_inc and item.on_inc_fast) and function()
                    item.on_inc_fast()
                    self:rebuild(item.refresh_all)
                end or nil,
            }

            local ctrl_g = HorizontalGroup:new{
                align = "center",
                dec_btn,
                val_box,
                inc_btn,
            }
            local gap = math.max(10, inner_w - (pad_h * 2) - left_g:getSize().w - ctrl_g:getSize().w)
            local stepper_row = HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = pad_h },
                left_g,
                HorizontalSpan:new{ width = gap },
                ctrl_g,
                HorizontalSpan:new{ width = pad_h },
            }
            table.insert(rows_vg, FrameContainer:new{
                bordersize = 0,
                background = C_WHITE,
                padding_top = math.floor((row_h - 36) / 2),
                padding_bottom = math.floor((row_h - 36) / 2),
                padding_left = 0,
                padding_right = 0,
                stepper_row,
            })
        else
            local left_g = HorizontalGroup:new{
                align = "center",
                VectorIcon:new{ name = item.icon, size = 24, fgcolor = C_INK },
                HorizontalSpan:new{ width = 14 },
                TextWidget:new{
                    text = item.label,
                    face = face_row,
                    fgcolor = C_INK,
                },
            }
            local row_content
            if item.right_text then
                local right_w = TextWidget:new{
                    text = item.right_text,
                    face = face_val,
                    fgcolor = C_MUTED,
                }
                local gap = math.max(12, inner_w - (pad_h * 2) - left_g:getSize().w - right_w:getSize().w)
                row_content = HorizontalGroup:new{
                    align = "center",
                    left_g,
                    HorizontalSpan:new{ width = gap },
                    right_w,
                }
            else
                row_content = left_g
            end

            local cb = item.callback
            table.insert(rows_vg, TapBox:new{
                w = inner_w,
                h = row_h,
                pad_h = pad_h,
                align = "left",
                bg = C_WHITE,
                bordersize = 0,
                child = row_content,
                on_tap = function()
                    self:dismiss()
                    if cb then cb() end
                end,
            })
        end
    end
    table.insert(rows_vg, VerticalSpan:new{ width = pad_v })

    local content_sz = rows_vg:getSize()
    local card_w = pop_w
    local card_h = content_sz.h + 6

    local anchor_x = math.max(12, (self.anchor_right or (screen_w - 28)) - card_w)
    local anchor_y = self.anchor_y or 90
    if anchor_y + card_h > screen_h - 12 then
        anchor_y = math.max(12, screen_h - card_h - 12)
    end

    self._card_x = anchor_x
    self._card_y = anchor_y
    self.card_dimen = Geom:new{ x = anchor_x, y = anchor_y, w = card_w, h = card_h }
    self.shadow_dimen = Geom:new{ x = anchor_x, y = anchor_y, w = card_w + 6, h = card_h + 6 }
    self._rows_vg = rows_vg
    self[1] = rows_vg
    self.dimen = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h }
end

function OverflowPopover:rebuild(refresh_all)
    self:buildPopoverUI()
    if refresh_all then
        UIManager:setDirty("all", "ui")
    else
        UIManager:setDirty(self, function()
            return "ui", self.shadow_dimen
        end)
    end
end

function OverflowPopover:dismiss()
    if self._closed then
        return
    end
    self._closed = true
    if self.on_dismiss then
        self.on_dismiss()
    end
    UIManager:close(self)
end

function OverflowPopover:onTapOutside(_, ges)
    if ges and ges.pos and ges.pos:notIntersectWith(self.card_dimen) then
        self:dismiss()
        return true
    end
    return false
end

function OverflowPopover:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.shadow_dimen
    end)
end

function OverflowPopover:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", self.shadow_dimen
    end)
end

function OverflowPopover:paintTo(bb)
    local x, y = self._card_x, self._card_y
    local w, h = self.card_dimen.w, self.card_dimen.h
    -- Crisp subtle e-ink drop shadow + white card with 3px black border
    bb:paintRoundedRect(x + 5, y + 5, w, h, C_SHADOW, 10)
    bb:paintRoundedRect(x, y, w, h, C_WHITE, 10)
    bb:paintBorder(x, y, w, h, 3, C_INK, 10, false)
    self._rows_vg:paintTo(bb, x + 3, y + 3)
end

-- ============================================================
-- Fast, Bounded Paginated Archive Modal (Matches Concept A v7)
-- ============================================================

local ArchiveModal = InputContainer:extend{
    name = "kindlecal_archive_modal",
    modal = true,
    covers_fullscreen = false,
}

function ArchiveModal:init()
    self.page = self.page or 1
    self:buildModalUI()
    self.ges_events = {
        TapOutsideModal = {
            GestureRange:new{
                ges = "tap",
                range = self.dimen,
            },
        },
    }
end

function ArchiveModal:buildModalUI()
    local screen_w = self.screen_w or Screen:getWidth()
    local screen_h = self.screen_h or Screen:getHeight()
    local modal_w = math.floor(screen_w * 0.78)
    local modal_h = math.floor(screen_h * 0.82)
    local pad = 32
    local bs = 3
    local inner_w = modal_w - (pad * 2) - (bs * 2)

    local face_head = Font:getFace("tfont", 14)
    local face_sub  = Font:getFace("cfont", 11)
    local face_item = Font:getFace("cfont", 13)
    local face_meta = Font:getFace("scfont", 10)
    local face_btn  = Font:getFace("cfont", 11)

    local archive_items = self.store:getData().archive
    local title_block = VerticalGroup:new{
        align = "left",
        TextWidget:new{
            text = string.format("COMPLETED ARCHIVE (%d)", #archive_items),
            face = face_head,
            fgcolor = C_INK,
        },
        VerticalSpan:new{ width = 4 },
        TextWidget:new{
            text = "Long-term history of archived Work & Personal tasks.",
            face = face_sub,
            fgcolor = C_MUTED,
            max_width = inner_w - 60,
        },
    }

    local close_btn = TapBox:new{
        w = 48,
        h = 48,
        bg = C_WHITE,
        bordersize = 0,
        child = VectorIcon:new{ name = "close", size = 28, fgcolor = C_INK, stroke = 3 },
        on_tap = function() UIManager:close(self) end,
    }

    local top_gap = math.max(12, inner_w - title_block:getSize().w - close_btn:getSize().w)
    local header = HorizontalGroup:new{
        align = "center",
        title_block,
        HorizontalSpan:new{ width = top_gap },
        close_btn,
    }
    local header_rule = LineWidget:new{
        dimen = Geom:new{ w = inner_w, h = 3 },
        background = C_INK,
    }

    local row_est_h = 84
    local footer_h = 46
    local reserved_h = header:getSize().h + 14 + header_rule:getSize().h + 16 + footer_h + 16
    local avail_h = math.max(row_est_h * 2, modal_h - (pad * 2) - (bs * 2) - reserved_h)
    local per_page = math.max(3, math.floor(avail_h / row_est_h))

    local page_items, cur_page, total_pages = slicePage(archive_items, self.page, per_page)
    self.page = cur_page

    local rows_vg = VerticalGroup:new{ align = "left" }
    if #page_items == 0 then
        table.insert(rows_vg, VerticalSpan:new{ width = 40 })
        table.insert(rows_vg, CenterContainer:new{
            dimen = Geom:new{ w = inner_w, h = 60 },
            TextWidget:new{
                text = "No archived tasks yet. Tap 'Archive done' on completed tasks.",
                face = face_item,
                fgcolor = C_MUTED,
                max_width = inner_w,
            },
        })
    else
        for _, item in ipairs(page_items) do
            local restore_btn = TapBox:new{
                bg = C_WHITE,
                bordersize = 2,
                border_color = C_INK,
                radius = 6,
                pad_h = 16,
                pad_v = 8,
                child = TextWidget:new{
                    text = "↵ Restore",
                    face = face_btn,
                    fgcolor = C_INK,
                },
                on_tap = function()
                    self.store:restoreArchive(item.id)
                    self:rebuild()
                    if self.on_change then self.on_change() end
                end,
            }
            local del_btn = TapBox:new{
                w = 44,
                h = 44,
                bg = C_WHITE,
                bordersize = 0,
                child = VectorIcon:new{ name = "close", size = 24, fgcolor = C_MUTED, stroke = 3 },
                on_tap = function()
                    self.store:deleteArchive(item.id)
                    self:rebuild()
                    if self.on_change then self.on_change() end
                end,
            }
            local btns_w = restore_btn:getSize().w + 10 + del_btn:getSize().w
            local text_max_w = math.max(180, inner_w - btns_w - 20)

            local list_badge = FrameContainer:new{
                bordersize = 1,
                color = C_BORDER_M,
                background = C_WHITE,
                radius = 4,
                padding_left = 8,
                padding_right = 8,
                padding_top = 2,
                padding_bottom = 2,
                TextWidget:new{
                    text = string.upper(item.list or "work"),
                    face = Font:getFace("scfont", 9),
                    fgcolor = C_INK,
                },
            }
            local meta_line = HorizontalGroup:new{
                align = "center",
                list_badge,
                HorizontalSpan:new{ width = 12 },
                TextWidget:new{
                    text = "Archived " .. tostring(item.archived_at or ""),
                    face = face_meta,
                    fgcolor = C_MUTED,
                },
            }
            local left_block = VerticalGroup:new{
                align = "left",
                TextWidget:new{
                    text = item.title or "",
                    face = face_item,
                    fgcolor = C_INK,
                    max_width = text_max_w,
                },
                VerticalSpan:new{ width = 6 },
                meta_line,
            }
            local row_gap = math.max(12, inner_w - left_block:getSize().w - btns_w)
            table.insert(rows_vg, VerticalSpan:new{ width = 12 })
            table.insert(rows_vg, HorizontalGroup:new{
                align = "center",
                left_block,
                HorizontalSpan:new{ width = row_gap },
                restore_btn,
                HorizontalSpan:new{ width = 10 },
                del_btn,
            })
            table.insert(rows_vg, VerticalSpan:new{ width = 12 })
            table.insert(rows_vg, LineWidget:new{
                dimen = Geom:new{ w = inner_w, h = 1 },
                background = C_RULE,
            })
        end
    end

    local body_box = WidgetContainer:new{
        dimen = Geom:new{ w = inner_w, h = avail_h },
        rows_vg,
    }

    local card_vg = VerticalGroup:new{
        align = "left",
        header,
        VerticalSpan:new{ width = 14 },
        header_rule,
        VerticalSpan:new{ width = 10 },
        body_box,
    }

    if total_pages > 1 then
        local prev_btn = TapBox:new{
            bg = C_WHITE,
            bordersize = 2,
            border_color = cur_page > 1 and C_INK or C_RULE,
            radius = 6,
            pad_h = 16,
            pad_v = 8,
            child = TextWidget:new{
                text = "‹ Prev",
                face = face_btn,
                fgcolor = cur_page > 1 and C_INK or C_FAINT,
            },
            on_tap = cur_page > 1 and function()
                self.page = self.page - 1
                self:rebuild()
            end or nil,
        }
        local next_btn = TapBox:new{
            bg = C_WHITE,
            bordersize = 2,
            border_color = cur_page < total_pages and C_INK or C_RULE,
            radius = 6,
            pad_h = 16,
            pad_v = 8,
            child = TextWidget:new{
                text = "Next ›",
                face = face_btn,
                fgcolor = cur_page < total_pages and C_INK or C_FAINT,
            },
            on_tap = cur_page < total_pages and function()
                self.page = self.page + 1
                self:rebuild()
            end or nil,
        }
        local page_lbl = TextWidget:new{
            text = string.format("Page %d / %d", cur_page, total_pages),
            face = face_meta,
            fgcolor = C_MUTED,
        }
        local f_gap = math.max(12, math.floor((inner_w - prev_btn:getSize().w - page_lbl:getSize().w - next_btn:getSize().w) / 2))
        table.insert(card_vg, VerticalSpan:new{ width = 14 })
        table.insert(card_vg, HorizontalGroup:new{
            align = "center",
            prev_btn,
            HorizontalSpan:new{ width = f_gap },
            page_lbl,
            HorizontalSpan:new{ width = f_gap },
            next_btn,
        })
    end

    local card_x = math.floor((screen_w - modal_w) / 2)
    local card_y = math.floor((screen_h - modal_h) / 2)
    self._card_x = card_x
    self._card_y = card_y
    self._pad = pad
    self._bs = bs
    self.card_dimen = Geom:new{ x = card_x, y = card_y, w = modal_w, h = modal_h }
    self.shadow_dimen = Geom:new{ x = card_x, y = card_y, w = modal_w + 8, h = modal_h + 8 }
    self._card_vg = card_vg
    self[1] = card_vg
    self.dimen = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h }
end

function ArchiveModal:onTapOutsideModal(_, ges)
    if ges and ges.pos and ges.pos:notIntersectWith(self.card_dimen) then
        UIManager:close(self)
        return true
    end
    return false
end

function ArchiveModal:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.shadow_dimen
    end)
end

function ArchiveModal:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", self.shadow_dimen
    end)
end

function ArchiveModal:paintTo(bb)
    local x, y = self._card_x, self._card_y
    local w, h = self.card_dimen.w, self.card_dimen.h
    bb:paintRoundedRect(x + 7, y + 7, w, h, C_SHADOW, 12)
    bb:paintRoundedRect(x, y, w, h, C_WHITE, 12)
    bb:paintBorder(x, y, w, h, self._bs, C_INK, 12, false)
    self._card_vg:paintTo(bb, x + self._bs + self._pad, y + self._bs + self._pad)
end

function ArchiveModal:rebuild()
    self:buildModalUI()
    UIManager:setDirty(self, function()
        return "ui", self.shadow_dimen
    end)
end

-- ============================================================
-- Main KindleCal App (Concept A v7 — Pixel-Faithful)
-- ============================================================

local KindleCalApp = InputContainer:extend{
    name = "kindlecal_app",
    covers_fullscreen = true,
}

function KindleCalApp:init()
    self._is_reloading = false
    self._watcher_task = nil
    self._resume_task = nil
    self._minute_task = nil
    self._portal_refresh_task = nil
    self._drawer_region = nil
    self._menu_open = false
    self._header_total_h = 88
    self.log = self.Logger
    _active_klog = self.log

    self.store = self.custom_store or self.StoreClass.new(nil, self.log)
    self.server = self.custom_server or self.ServerClass.new{
        store = self.store,
        plugin_dir = self.plugin_dir,
        port = 8090,
        logger = self.log,
        on_data_changed = function()
            self:schedulePortalRefresh()
        end,
    }

    local state = self.preserved_state
    local today_t = os.date("*t")
    if not state then
        local saved_mode = self.store:getPref("landscape_mode", Screen.DEVICE_ROTATED_CLOCKWISE)
        if saved_mode ~= Screen.DEVICE_ROTATED_CLOCKWISE and saved_mode ~= Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE then
            saved_mode = Screen.DEVICE_ROTATED_CLOCKWISE
        end
        state = {
            orig_rotation = Screen:getRotationMode(),
            landscape_mode = saved_mode,
            orig_ss_type = G_reader_settings and G_reader_settings:readSetting("screensaver_type") or nil,
            orig_ss_show_msg = G_reader_settings and G_reader_settings:readSetting("screensaver_show_message") or nil,
            cal_year = today_t.year,
            cal_month = today_t.month,
            date_filter = nil, -- nil = 2-week view; "YYYY-MM-DD" = temporary single-day view
            active_drawer = nil, -- nil | "upcoming" | "someday"
            work_page = 1,
            personal_page = 1,
            events_page = 1,
            drawer_page = 1,
            is_suspended = false,
            auto_reload = false,
            last_stamp_mtime = getReloadStampMtime(self.plugin_dir),
        }
    else
        state.last_stamp_mtime = getReloadStampMtime(self.plugin_dir)
    end
    self.state = state

    if not self.headless then
        if Screen:getRotationMode() ~= state.landscape_mode then
            Screen:setRotationMode(state.landscape_mode)
        end
        if G_reader_settings then
            G_reader_settings:saveSetting("screensaver_type", "disable")
            G_reader_settings:makeFalse("screensaver_show_message")
        end
        installSimpleUIGuard(state)

        if state._restart_portal then
            state._restart_portal = nil
            self.server:start()
        end
    end

    self:buildUI()
    if not self.headless then
        self:scheduleMinuteTick()
        if state.auto_reload then
            self:scheduleAutoReloadWatcher()
        end
    end
end

-- Intercept taps outside an expanded Upcoming/Someday drawer to collapse it cleanly
function KindleCalApp:onGesture(ev)
    if self.state and self.state.active_drawer and self._drawer_region
            and ev and ev.ges == "tap" and ev.pos
            and ev.pos:notIntersectWith(self._drawer_region) then
        self.state.active_drawer = nil
        self:rebuildAndRefresh("ui")
        return true
    end
    return InputContainer.onGesture(self, ev)
end

-- Called after every on-Kindle mutation: refreshes e-ink AND pushes live to Web Portal via SSE
function KindleCalApp:commitLocalMutation(refresh_mode)
    if self.server and self.server:isRunning() then
        self.server:broadcastState()
    end
    self:rebuildAndRefresh(refresh_mode or "ui")
end

function KindleCalApp:buildUI()
    local screen_w = self.screen_w or Screen:getWidth()
    local screen_h = self.screen_h or Screen:getHeight()

    local today_iso = self.mock_today_iso or os.date("%Y-%m-%d")
    local date_display = self.mock_date_display or os.date("%A, %d %b %Y")
    local clock_display = self.mock_clock_display or os.date("%H:%M")
    local data = self.store:getData()
    local cal_side = self.store:getPref("calendar_side", "left")
    local portal_info = self.server:getInfo()

    -- Font hierarchy tuned to match Concept A (v7) at 1696x1272 (300 DPI):
    --   Header & Calendar/Events rail stay fixed; Task panel scales by task_font_scale% (default 100%)
    local task_scale_pct = tonumber(self.store:getPref("task_font_scale", 100)) or 100
    task_scale_pct = math.max(80, math.min(140, math.floor(task_scale_pct + 0.5)))
    local function scaleTaskSize(base)
        if task_scale_pct == 100 then
            return base
        end
        return math.max(8, math.floor(base * task_scale_pct / 100 + 0.5))
    end
    self._task_scale_pct = task_scale_pct

    local face_date       = Font:getFace("NotoSerif-Bold.ttf", 19)
    local face_clock      = Font:getFace("NimbusMono-Bold.cff", 17)
    local face_mono_sm    = Font:getFace("scfont", 11)
    local face_portal_btn = Font:getFace(portal_info.running and "tfont" or "cfont", 12)
    local face_sec_hdr    = Font:getFace("tfont", scaleTaskSize(12))
    local face_task_cnt   = Font:getFace("scfont", scaleTaskSize(11))
    local face_task       = Font:getFace("cfont", scaleTaskSize(14))
    local face_action_sm  = Font:getFace("cfont", scaleTaskSize(11))
    local face_cal_title  = Font:getFace("tfont", 13)
    local face_rail_hdr   = Font:getFace("smallinfofontbold", 10)
    local face_dow        = Font:getFace("smallinfofontbold", 10)
    local face_cal_num    = Font:getFace("scfont", 11)
    local face_cal_bold   = Font:getFace("NimbusMono-Bold.cff", 11)
    local face_ev_badge   = Font:getFace("scfont", 10)
    local face_ev_badge_b = Font:getFace("NimbusMono-Bold.cff", 10)
    local face_ev_title   = Font:getFace("cfont", 12)

    -- ------------------------------------------------------------
    -- 1. Compact Header (Full-bleed width, px=28, py=14)
    -- ------------------------------------------------------------
    local hdr_pad_h = 28
    local hdr_pad_v = 14
    local hdr_inner_w = screen_w - (hdr_pad_h * 2)

    local date_w = TextWidget:new{
        text = date_display,
        face = face_date,
        fgcolor = C_INK,
    }
    local left_header = HorizontalGroup:new{
        align = "center",
        date_w,
    }
    if portal_info.running and portal_info.ip then
        local pill_box = TapBox:new{
            bg = C_DRAW_BG,
            bordersize = 2,
            border_color = C_INK,
            radius = 6,
            pad_h = 12,
            pad_v = 5,
            child = TextWidget:new{
                text = string.format("%s:%d · %s", portal_info.ip, portal_info.port, portal_info.code or ""),
                face = face_mono_sm,
                fgcolor = C_INK,
            },
            on_tap = function() self:showPortalDialog() end,
        }
        table.insert(left_header, HorizontalSpan:new{ width = 18 })
        table.insert(left_header, pill_box)
    end

    -- Portal pill WITH crisp vector globe icon (frameless OFF, inverted black pill ON)
    local portal_fg = portal_info.running and C_WHITE or C_MUTED
    local portal_bg = portal_info.running and C_INK or C_WHITE
    local portal_btn = TapBox:new{
        bg = portal_bg,
        bordersize = 0,
        radius = 8,
        pad_h = 14,
        pad_v = 10,
        child = HorizontalGroup:new{
            align = "center",
            VectorIcon:new{ name = "portal", size = 24, fgcolor = portal_fg },
            HorizontalSpan:new{ width = 9 },
            TextWidget:new{
                text = "Portal",
                face = face_portal_btn,
                fgcolor = portal_fg,
            },
        },
        on_tap = function() self:togglePortal() end,
    }

    -- Frameless '...' button (NO enclosing square border!)
    local menu_btn = TapBox:new{
        w = 48,
        h = 46,
        bg = self._menu_open and C_DRAW_BG or C_WHITE,
        bordersize = 0,
        radius = 8,
        child = VectorIcon:new{ name = "more", size = 24, fgcolor = C_INK },
        on_tap = function() self:openOverflowMenu() end,
        on_hold = function() self:triggerReload() end,
    }

    local bat_pct = self.mock_battery_pct
    if bat_pct == nil then
        bat_pct = readBatteryPct()
    end

    local right_header_items = { align = "center" }
    if not self.state.is_suspended then
        table.insert(right_header_items, TextWidget:new{
            text = clock_display,
            face = face_clock,
            fgcolor = C_INK,
        })
        table.insert(right_header_items, HorizontalSpan:new{ width = 20 })
    end
    if bat_pct ~= nil then
        table.insert(right_header_items, BatteryIconWidget:new{
            pct = bat_pct,
            w = 36,
            h = 20,
        })
        table.insert(right_header_items, HorizontalSpan:new{ width = 8 })
        table.insert(right_header_items, TextWidget:new{
            text = string.format("%d%%", bat_pct),
            face = face_mono_sm,
            fgcolor = C_MUTED,
        })
        table.insert(right_header_items, HorizontalSpan:new{ width = 18 })
    end
    table.insert(right_header_items, LineWidget:new{
        dimen = Geom:new{ w = 2, h = 30 },
        background = C_RULE,
    })
    table.insert(right_header_items, HorizontalSpan:new{ width = 14 })
    table.insert(right_header_items, portal_btn)
    table.insert(right_header_items, HorizontalSpan:new{ width = 6 })
    table.insert(right_header_items, menu_btn)

    local right_header = HorizontalGroup:new(right_header_items)
    local h_gap = math.max(12, hdr_inner_w - left_header:getSize().w - right_header:getSize().w)
    local header_row = HorizontalGroup:new{
        align = "center",
        left_header,
        HorizontalSpan:new{ width = h_gap },
        right_header,
    }
    local header_frame = FrameContainer:new{
        bordersize = 0,
        padding_left = hdr_pad_h,
        padding_right = hdr_pad_h,
        padding_top = hdr_pad_v,
        padding_bottom = hdr_pad_v,
        background = C_WHITE,
        header_row,
    }
    local header_rule = LineWidget:new{
        dimen = Geom:new{ w = screen_w, h = 3 },
        background = C_INK,
    }

    local header_total_h = header_frame:getSize().h + header_rule:getSize().h
    self._header_total_h = header_total_h
    local body_h = math.max(400, screen_h - header_total_h)

    local divider_w = 3
    local rail_w = math.floor((screen_w - divider_w) * 0.30)
    local tasks_w = screen_w - rail_w - divider_w

    -- ------------------------------------------------------------
    -- 2. Temporal Rail (30% width: Monday-start Calendar + Next 2 Weeks)
    -- ------------------------------------------------------------
    local rail_pad = 26
    local rail_inner_w = rail_w - (rail_pad * 2)

    local cy = self.state.cal_year
    local cm = self.state.cal_month
    local cur_y, cur_m = today_iso:match("^(%d%d%d%d)%-(%d%d)%-")
    local is_cur_month = (cy == tonumber(cur_y) and cm == tonumber(cur_m))
    local active_date_filter = self.state.date_filter

    local cal_title = TextWidget:new{
        text = string.format("%s %d", MONTH_SHORT[cm], cy),
        face = face_cal_title,
        fgcolor = C_INK,
    }
    local cal_nav = HorizontalGroup:new{ align = "center" }
    -- Show 'Today' button when away from current month OR when filtering by a specific calendar date
    if (not is_cur_month) or active_date_filter ~= nil then
        table.insert(cal_nav, TapBox:new{
            h = 36,
            pad_h = 12,
            bg = C_WHITE,
            bordersize = 2,
            border_color = C_INK,
            radius = 6,
            child = TextWidget:new{
                text = "Today",
                face = Font:getFace("cfont", 10),
                fgcolor = C_INK,
            },
            on_tap = function()
                local y0, m0 = today_iso:match("^(%d%d%d%d)%-(%d%d)%-")
                self.state.cal_year = tonumber(y0)
                self.state.cal_month = tonumber(m0)
                self.state.date_filter = nil
                self.state.events_page = 1
                self:rebuildAndRefresh("ui")
            end,
        })
        table.insert(cal_nav, HorizontalSpan:new{ width = 8 })
    end
    -- Wide, comfortable chevron navigation buttons (NOT squished!)
    table.insert(cal_nav, TapBox:new{
        w = 44,
        h = 36,
        bg = C_WHITE,
        bordersize = 2,
        border_color = C_INK,
        radius = 6,
        child = VectorIcon:new{ name = "chevron_left", size = 20, fgcolor = C_INK },
        on_tap = function() self:shiftMonth(-1) end,
    })
    table.insert(cal_nav, HorizontalSpan:new{ width = 8 })
    table.insert(cal_nav, TapBox:new{
        w = 44,
        h = 36,
        bg = C_WHITE,
        bordersize = 2,
        border_color = C_INK,
        radius = 6,
        child = VectorIcon:new{ name = "chevron_right", size = 20, fgcolor = C_INK },
        on_tap = function() self:shiftMonth(1) end,
    })

    local cal_hdr_gap = math.max(8, rail_inner_w - cal_title:getSize().w - cal_nav:getSize().w)
    local cal_hdr_row = HorizontalGroup:new{
        align = "center",
        cal_title,
        HorizontalSpan:new{ width = cal_hdr_gap },
        cal_nav,
    }

    local cell_w = math.floor(rail_inner_w / 7)
    local cell_h = 42
    local dow_row = HorizontalGroup:new{ align = "center" }
    for _, lbl in ipairs({ "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }) do
        table.insert(dow_row, CenterContainer:new{
            dimen = Geom:new{ w = cell_w, h = 28 },
            TextWidget:new{
                text = lbl,
                face = face_dow,
                fgcolor = C_MUTED,
            },
        })
    end

    local first_ts = os.time({ year = cy, month = cm, day = 1, hour = 12 })
    local first_wday = os.date("*t", first_ts).wday -- 1=Sun..7=Sat
    local start_offset = (first_wday + 5) % 7      -- Monday=0..Sunday=6
    local dim = daysInMonth(cy, cm)
    local ev_dates = self.store:getEventDatesSet()

    local cal_grid = VerticalGroup:new{ align = "left" }
    local total_slots = math.ceil((start_offset + dim) / 7) * 7
    local row_cells = {}
    for slot = 1, total_slots do
        local day_num = slot - start_offset
        if day_num >= 1 and day_num <= dim then
            local iso = string.format("%04d-%02d-%02d", cy, cm, day_num)
            table.insert(row_cells, CalendarDayWidget:new{
                label = tostring(day_num),
                w = cell_w,
                h = cell_h,
                is_today = (iso == today_iso),
                is_selected = (active_date_filter ~= nil and iso == active_date_filter and iso ~= today_iso),
                has_event = (ev_dates[iso] == true),
                face = face_cal_num,
                face_bold = face_cal_bold,
                on_tap = function()
                    if self.state.date_filter == iso then
                        self.state.date_filter = nil
                    else
                        self.state.date_filter = iso
                    end
                    self.state.events_page = 1
                    self:rebuildAndRefresh("ui")
                end,
                on_hold = function()
                    self:openAddEventDialog(iso)
                end,
            })
        else
            table.insert(row_cells, HorizontalSpan:new{ width = cell_w })
        end
        if #row_cells == 7 then
            table.insert(cal_grid, HorizontalGroup:new(row_cells))
            row_cells = {}
        end
    end

    local cal_block = VerticalGroup:new{
        align = "left",
        cal_hdr_row,
        VerticalSpan:new{ width = 12 },
        dow_row,
        cal_grid,
    }

    -- Events: Planned · Next 2 Weeks (or temporary single-day view when a calendar date is tapped)
    local add_ev_btn = TapBox:new{
        w = 40,
        h = 40,
        bg = C_WHITE,
        bordersize = 2,
        border_color = C_INK,
        radius = 6,
        child = VectorIcon:new{ name = "plus", size = 22, fgcolor = C_INK, stroke = 3 },
        on_tap = function() self:openAddEventDialog(active_date_filter or today_iso) end,
    }
    local ev_heading_text = active_date_filter
        and ("EVENTS · " .. string.upper(formatEventBadge(active_date_filter, today_iso)))
        or "PLANNED · NEXT 2 WEEKS"
    local ev_heading = TextWidget:new{
        text = ev_heading_text,
        face = face_rail_hdr,
        fgcolor = active_date_filter and C_INK or C_MUTED,
        max_width = rail_inner_w - 50,
    }
    local ev_hdr_gap = math.max(8, rail_inner_w - ev_heading:getSize().w - add_ev_btn:getSize().w)
    local ev_hdr_row = HorizontalGroup:new{
        align = "center",
        ev_heading,
        HorizontalSpan:new{ width = ev_hdr_gap },
        add_ev_btn,
    }

    local ev_used_h = cal_block:getSize().h + 20 + 2 + 20 + ev_hdr_row:getSize().h + 12 + 46
    local ev_avail_h = math.max(160, body_h - (rail_pad * 2) - ev_used_h)
    local ev_row_h = 74
    local ev_per_page = math.max(2, math.floor(ev_avail_h / ev_row_h))

    local visible_events = active_date_filter
        and self.store:getEventsForDate(active_date_filter)
        or self.store:getNextTwoWeeksEvents(today_iso)
    local ev_slice, ev_page, ev_pages = slicePage(visible_events, self.state.events_page, ev_per_page)
    self.state.events_page = ev_page

    local ev_list_vg = VerticalGroup:new{ align = "left" }
    if #ev_slice == 0 then
        table.insert(ev_list_vg, VerticalSpan:new{ width = 10 })
        local empty_ev_msg = active_date_filter
            and ("No events on " .. formatEventBadge(active_date_filter, today_iso) .. ".")
            or "No events in next 14 days."
        table.insert(ev_list_vg, TextWidget:new{
            text = empty_ev_msg,
            face = face_ev_title,
            fgcolor = C_MUTED,
            max_width = rail_inner_w,
        })
        if active_date_filter then
            table.insert(ev_list_vg, VerticalSpan:new{ width = 8 })
            table.insert(ev_list_vg, TextWidget:new{
                text = "Hold date or tap + to add.",
                face = face_ev_badge,
                fgcolor = C_FAINT,
                max_width = rail_inner_w,
            })
        end
    else
        for _, ev in ipairs(ev_slice) do
            local badge_str = formatEventBadge(ev.date, today_iso)
            local time_str = (ev.time and ev.time ~= "") and ev.time or ""
            local is_today_ev = (ev.date == today_iso)

            local badge_widget
            if is_today_ev then
                badge_widget = FrameContainer:new{
                    bordersize = 0,
                    background = C_INK,
                    radius = 4,
                    padding_left = 8,
                    padding_right = 8,
                    padding_top = 2,
                    padding_bottom = 2,
                    TextWidget:new{
                        text = badge_str,
                        face = face_ev_badge_b,
                        fgcolor = C_WHITE,
                    },
                }
            else
                badge_widget = TextWidget:new{
                    text = badge_str,
                    face = face_ev_badge,
                    fgcolor = C_MUTED,
                }
            end

            local ev_meta_row = HorizontalGroup:new{
                align = "center",
                badge_widget,
            }
            if time_str ~= "" then
                table.insert(ev_meta_row, HorizontalSpan:new{ width = 10 })
                table.insert(ev_meta_row, TextWidget:new{
                    text = time_str,
                    face = face_ev_badge,
                    fgcolor = C_FAINT,
                })
            end

            local title_ev_w = TextWidget:new{
                text = ev.title or "",
                face = face_ev_title,
                fgcolor = C_INK,
                max_width = rail_inner_w,
            }
            local ev_row_inner = VerticalGroup:new{
                align = "left",
                ev_meta_row,
                VerticalSpan:new{ width = 4 },
                title_ev_w,
            }
            local ev_tap = TapBox:new{
                w = rail_inner_w,
                h = ev_row_inner:getSize().h + 18,
                align = "left",
                bg = nil,
                bordersize = 0,
                child = ev_row_inner,
                on_tap = function() self:openEventMenu(ev) end,
            }
            table.insert(ev_list_vg, ev_tap)
            table.insert(ev_list_vg, LineWidget:new{
                dimen = Geom:new{ w = rail_inner_w, h = 1 },
                background = C_RULE,
            })
        end
    end

    if ev_pages > 1 then
        table.insert(ev_list_vg, VerticalSpan:new{ width = 12 })
        table.insert(ev_list_vg, self:buildPagerRow(ev_page, ev_pages, rail_inner_w, function(delta)
            self.state.events_page = math.max(1, math.min(ev_pages, ev_page + delta))
            self:rebuildAndRefresh("ui")
        end))
    end

    local temporal_rail = FrameContainer:new{
        bordersize = 0,
        padding = rail_pad,
        background = C_RAIL_BG,
        WidgetContainer:new{
            dimen = Geom:new{ w = rail_inner_w, h = body_h - (rail_pad * 2) },
            VerticalGroup:new{
                align = "left",
                cal_block,
                VerticalSpan:new{ width = 20 },
                LineWidget:new{
                    dimen = Geom:new{ w = rail_inner_w, h = 2 },
                    background = C_RULE,
                },
                VerticalSpan:new{ width = 20 },
                ev_hdr_row,
                VerticalSpan:new{ width = 10 },
                ev_list_vg,
            },
        },
    }

    -- ------------------------------------------------------------
    -- 3. Living Tasks Canvas (70% width: Work, Personal, Bottom Drawers)
    -- ------------------------------------------------------------
    local tasks_pad_h = 36
    local tasks_pad_v = 24
    local tasks_inner_w = tasks_w - (tasks_pad_h * 2)

    local bottom_drawers_raw = self:buildBottomDrawers(tasks_w, data, task_scale_pct)
    local drawers_h = bottom_drawers_raw:getSize().h
    local bottom_drawers = RegionTracker:new{
        on_rect = function(rect)
            self._drawer_region = rect
        end,
        bottom_drawers_raw,
    }

    local tasks_avail_h = math.max(180, body_h - drawers_h - (tasks_pad_v * 2))
    -- Keep section gap constant so PERSONAL headline does not jump when expanding/collapsing drawers
    local sec_gap = 28
    local sec_hdr_h = math.floor(58 * task_scale_pct / 100 + 0.5)
    local row_h = math.floor(74 * task_scale_pct / 100 + 0.5)
    local pager_h = 50

    local total_rows_budget = math.max(2, math.floor((tasks_avail_h - sec_gap - (sec_hdr_h * 2)) / row_h))
    local half_budget = math.max(1, math.floor(total_rows_budget / 2))
    local work_rows, pers_rows
    if #data.work + #data.personal <= total_rows_budget then
        work_rows = math.max(1, #data.work)
        pers_rows = math.max(1, #data.personal)
    else
        work_rows = math.min(math.max(1, #data.work), math.max(half_budget, total_rows_budget - math.min(half_budget, math.max(1, #data.personal))))
        pers_rows = math.max(1, total_rows_budget - work_rows)
        local pagers_needed = ( (#data.work > work_rows) and 1 or 0 ) + ( (#data.personal > pers_rows) and 1 or 0 )
        if pagers_needed > 0 then
            local adj_budget = math.max(2, math.floor((tasks_avail_h - sec_gap - (sec_hdr_h * 2) - (pagers_needed * pager_h)) / row_h))
            work_rows = math.max(1, math.min(work_rows, math.ceil(adj_budget / 2)))
            pers_rows = math.max(1, adj_budget - work_rows)
        end
    end

    local work_sec, pers_sec
    for _ = 1, 8 do
        work_sec = self:buildTaskSection("work", "WORK", data.work, tasks_inner_w, work_rows,
            self.state.work_page, face_sec_hdr, face_task_cnt, face_task, face_action_sm, task_scale_pct)
        pers_sec = self:buildTaskSection("personal", "PERSONAL", data.personal, tasks_inner_w, pers_rows,
            self.state.personal_page, face_sec_hdr, face_task_cnt, face_task, face_action_sm, task_scale_pct)
        if work_sec:getSize().h + sec_gap + pers_sec:getSize().h <= tasks_avail_h then
            break
        end
        if work_rows >= pers_rows and work_rows > 1 then
            work_rows = work_rows - 1
        elseif pers_rows > 1 then
            pers_rows = pers_rows - 1
        else
            break
        end
    end

    local tasks_top = FrameContainer:new{
        bordersize = 0,
        padding_top = tasks_pad_v,
        padding_bottom = tasks_pad_v,
        padding_left = tasks_pad_h,
        padding_right = tasks_pad_h,
        background = C_WHITE,
        WidgetContainer:new{
            dimen = Geom:new{ w = tasks_inner_w, h = tasks_avail_h },
            VerticalGroup:new{
                align = "left",
                work_sec,
                VerticalSpan:new{ width = sec_gap },
                pers_sec,
            },
        },
    }

    local tasks_panel = VerticalGroup:new{
        align = "left",
        tasks_top,
        bottom_drawers,
    }

    local v_divider = LineWidget:new{
        dimen = Geom:new{ w = divider_w, h = body_h },
        background = C_INK,
    }

    local body_row
    if cal_side == "right" then
        body_row = HorizontalGroup:new{ align = "top", tasks_panel, v_divider, temporal_rail }
    else
        body_row = HorizontalGroup:new{ align = "top", temporal_rail, v_divider, tasks_panel }
    end

    self[1] = FrameContainer:new{
        bordersize = 0,
        padding = 0,
        background = C_WHITE,
        VerticalGroup:new{
            align = "left",
            header_frame,
            header_rule,
            body_row,
        },
    }
    self.dimen = Geom:new{ w = screen_w, h = screen_h }
end

function KindleCalApp:buildPagerRow(cur_page, total_pages, width, on_step)
    local prev_b = TapBox:new{
        w = 44,
        h = 36,
        bg = C_WHITE,
        bordersize = 2,
        border_color = cur_page > 1 and C_INK or C_RULE,
        radius = 6,
        child = VectorIcon:new{ name = "chevron_left", size = 18, fgcolor = cur_page > 1 and C_INK or C_FAINT },
        on_tap = cur_page > 1 and function() on_step(-1) end or nil,
    }
    local next_b = TapBox:new{
        w = 44,
        h = 36,
        bg = C_WHITE,
        bordersize = 2,
        border_color = cur_page < total_pages and C_INK or C_RULE,
        radius = 6,
        child = VectorIcon:new{ name = "chevron_right", size = 18, fgcolor = cur_page < total_pages and C_INK or C_FAINT },
        on_tap = cur_page < total_pages and function() on_step(1) end or nil,
    }
    local lbl = TextWidget:new{
        text = string.format("%d / %d", cur_page, total_pages),
        face = Font:getFace("scfont", 10),
        fgcolor = C_MUTED,
    }
    local gap = math.max(8, math.floor((width - prev_b:getSize().w - lbl:getSize().w - next_b:getSize().w) / 2))
    return HorizontalGroup:new{
        align = "center",
        prev_b,
        HorizontalSpan:new{ width = gap },
        lbl,
        HorizontalSpan:new{ width = gap },
        next_b,
    }
end

function KindleCalApp:buildTaskSection(list_name, label, items, width, per_page, cur_page, face_hdr, face_mono, face_task, face_action, task_scale_pct)
    local scale = (task_scale_pct or 100) / 100.0
    local done_count = 0
    for _, t in ipairs(items) do
        if t.done then
            done_count = done_count + 1
        end
    end

    local left_hdr = HorizontalGroup:new{
        align = "center",
        TextWidget:new{
            text = label,
            face = face_hdr,
            fgcolor = C_INK,
        },
        HorizontalSpan:new{ width = 14 },
        TextWidget:new{
            text = string.format("%d/%d", done_count, #items),
            face = face_mono,
            fgcolor = C_MUTED,
        },
    }

    local right_hdr = HorizontalGroup:new{ align = "center" }
    if done_count > 0 then
        table.insert(right_hdr, TapBox:new{
            bg = C_WHITE,
            bordersize = 0,
            pad_h = 10,
            pad_v = 8,
            child = TextWidget:new{
                text = "Archive done",
                face = face_action,
                fgcolor = C_MUTED,
            },
            on_tap = function()
                self.store:archiveDone(list_name)
                self:commitLocalMutation("ui")
            end,
        })
        table.insert(right_hdr, HorizontalSpan:new{ width = 10 })
    end
    -- Crisp square '+' button matching Concept A (v7)
    table.insert(right_hdr, TapBox:new{
        w = 42,
        h = 42,
        bg = C_WHITE,
        bordersize = 2,
        border_color = C_INK,
        radius = 6,
        child = VectorIcon:new{ name = "plus", size = 24, fgcolor = C_INK, stroke = 3 },
        on_tap = function() self:openAddTaskDialog(list_name) end,
    })

    local hdr_gap = math.max(12, width - left_hdr:getSize().w - right_hdr:getSize().w)
    local hdr_row = HorizontalGroup:new{
        align = "center",
        left_hdr,
        HorizontalSpan:new{ width = hdr_gap },
        right_hdr,
    }

    local page_items, clamped_page, total_pages = slicePage(items, cur_page, per_page)
    if list_name == "work" then
        self.state.work_page = clamped_page
    else
        self.state.personal_page = clamped_page
    end

    local vg = VerticalGroup:new{
        align = "left",
        hdr_row,
        VerticalSpan:new{ width = 8 },
        LineWidget:new{
            dimen = Geom:new{ w = width, h = 3 },
            background = C_INK,
        },
    }

    if #page_items == 0 then
        table.insert(vg, VerticalSpan:new{ width = 16 })
        table.insert(vg, TextWidget:new{
            text = string.format("No %s tasks.", list_name),
            face = face_task,
            fgcolor = C_MUTED,
        })
    else
        local cb_sz = math.max(22, math.min(38, math.floor(28 * scale + 0.5)))
        for _, item in ipairs(page_items) do
            -- Full "→ Upcoming" label as requested by user
            local up_btn = TapBox:new{
                bg = C_WHITE,
                bordersize = 2,
                border_color = C_BORDER_M,
                radius = 6,
                pad_h = 13,
                pad_v = 5,
                child = TextWidget:new{
                    text = "→ Upcoming",
                    face = face_action,
                    fgcolor = C_MUTED,
                },
                on_tap = function()
                    self.store:moveTask(list_name, item.id, "upcoming")
                    self:commitLocalMutation("ui")
                end,
            }
            -- Crisp, properly-sized '×' vector icon button
            local del_btn = TapBox:new{
                w = 44,
                h = 42,
                bg = C_WHITE,
                bordersize = 0,
                child = VectorIcon:new{ name = "close", size = 24, fgcolor = C_MUTED, stroke = 3 },
                on_tap = function()
                    self.store:deleteTask(list_name, item.id)
                    self:commitLocalMutation("ui")
                end,
            }
            local right_w = up_btn:getSize().w + 8 + del_btn:getSize().w
            local text_max_w = math.max(180, width - cb_sz - 18 - right_w - 20)

            local prefix = (list_name == "work" and item.anchor and not item.done) and "★ " or ""
            local title_w = StrikeTextWidget:new{
                text = prefix .. (item.title or ""),
                face = face_task,
                max_width = text_max_w,
                strike = (item.done == true),
                fgcolor = item.done and C_MUTED or C_INK,
            }
            local left_content = HorizontalGroup:new{
                align = "center",
                CheckBoxWidget:new{
                    checked = (item.done == true),
                    size = cb_sz,
                },
                HorizontalSpan:new{ width = 18 },
                title_w,
            }
            local left_w = width - right_w - 12
            local left_tap = TapBox:new{
                w = left_w,
                h = math.max(46, left_content:getSize().h + 14),
                align = "left",
                bg = C_WHITE,
                bordersize = 0,
                child = left_content,
                on_tap = function()
                    self.store:toggleTask(list_name, item.id)
                    self:commitLocalMutation("ui")
                end,
                on_hold = function()
                    self:openTaskMenu(list_name, item)
                end,
            }

            table.insert(vg, VerticalSpan:new{ width = 4 })
            table.insert(vg, HorizontalGroup:new{
                align = "center",
                left_tap,
                HorizontalSpan:new{ width = 12 },
                up_btn,
                HorizontalSpan:new{ width = 8 },
                del_btn,
            })
            table.insert(vg, VerticalSpan:new{ width = 4 })
            table.insert(vg, LineWidget:new{
                dimen = Geom:new{ w = width, h = 1 },
                background = C_RULE,
            })
        end
    end

    if total_pages > 1 then
        table.insert(vg, VerticalSpan:new{ width = 10 })
        table.insert(vg, self:buildPagerRow(clamped_page, total_pages, width, function(delta)
            local next_p = math.max(1, math.min(total_pages, clamped_page + delta))
            if list_name == "work" then
                self.state.work_page = next_p
            else
                self.state.personal_page = next_p
            end
            self:rebuildAndRefresh("ui")
        end))
    end

    return vg
end

function KindleCalApp:buildBottomDrawers(panel_w, data, task_scale_pct)
    local scale_pct = task_scale_pct or 100
    local function scaleTaskSize(base)
        if scale_pct == 100 then return base end
        return math.max(8, math.floor(base * scale_pct / 100 + 0.5))
    end
    local pad_h = 36
    local pad_v = 16
    local inner_w = panel_w - (pad_h * 2)
    local active = self.state.active_drawer

    local vg = VerticalGroup:new{ align = "left" }

    if active == "upcoming" or active == "someday" then
        local is_up = (active == "upcoming")
        local items = is_up and data.upcoming or data.someday
        local title_txt = string.format("%s (%d)", is_up and "UPCOMING" or "SOMEDAY", #items)
        local face_hdr = Font:getFace("tfont", scaleTaskSize(11))
        local face_row = Font:getFace("cfont", scaleTaskSize(13))
        local face_btn = Font:getFace("cfont", scaleTaskSize(10))

        local add_b = TapBox:new{
            w = 40,
            h = 40,
            bg = C_WHITE,
            bordersize = 2,
            border_color = C_INK,
            radius = 6,
            child = VectorIcon:new{ name = "plus", size = 22, fgcolor = C_INK, stroke = 3 },
            on_tap = function() self:openAddTaskDialog(active) end,
        }
        local col_b = TapBox:new{
            bg = nil,
            bordersize = 0,
            pad_h = 10,
            pad_v = 8,
            child = TextWidget:new{
                text = "Collapse",
                face = Font:getFace("cfont", scaleTaskSize(11)),
                fgcolor = C_MUTED,
            },
            on_tap = function()
                self.state.active_drawer = nil
                self:rebuildAndRefresh("ui")
            end,
        }
        local hdr_lbl = TextWidget:new{ text = title_txt, face = face_hdr, fgcolor = C_INK }
        local hdr_right = HorizontalGroup:new{
            align = "center",
            add_b,
            HorizontalSpan:new{ width = 12 },
            col_b,
        }
        local hdr_gap = math.max(12, inner_w - hdr_lbl:getSize().w - hdr_right:getSize().w)

        local drawer_vg = VerticalGroup:new{
            align = "left",
            HorizontalGroup:new{
                align = "center",
                hdr_lbl,
                HorizontalSpan:new{ width = hdr_gap },
                hdr_right,
            },
            VerticalSpan:new{ width = 10 },
        }

        local page_items, cur_p, total_p = slicePage(items, self.state.drawer_page, 4)
        self.state.drawer_page = cur_p

        if #page_items == 0 then
            table.insert(drawer_vg, VerticalSpan:new{ width = 8 })
            table.insert(drawer_vg, TextWidget:new{
                text = "Empty list.",
                face = face_row,
                fgcolor = C_MUTED,
            })
        else
            for _, item in ipairs(page_items) do
                local btns = HorizontalGroup:new{ align = "center" }
                local function addMoveBtn(lbl, target, muted_border)
                    table.insert(btns, TapBox:new{
                        bg = C_WHITE,
                        bordersize = 2,
                        border_color = muted_border and C_BORDER_M or C_INK,
                        radius = 6,
                        pad_h = 12,
                        pad_v = 6,
                        child = TextWidget:new{
                            text = lbl,
                            face = face_btn,
                            fgcolor = C_INK,
                        },
                        on_tap = function()
                            self.store:moveTask(active, item.id, target)
                            self:commitLocalMutation("ui")
                        end,
                    })
                    table.insert(btns, HorizontalSpan:new{ width = 8 })
                end

                if not is_up then
                    addMoveBtn("→ Upcoming", "upcoming", false)
                end
                addMoveBtn("→ Work", "work", false)
                addMoveBtn("→ Personal", "personal", false)
                if is_up then
                    addMoveBtn("→ Someday", "someday", true)
                end
                table.insert(btns, TapBox:new{
                    w = 42,
                    h = 40,
                    bg = nil,
                    bordersize = 0,
                    child = VectorIcon:new{ name = "close", size = 23, fgcolor = C_MUTED, stroke = 3 },
                    on_tap = function()
                        self.store:deleteTask(active, item.id)
                        self:commitLocalMutation("ui")
                    end,
                })

                local max_t_w = math.max(140, inner_w - btns:getSize().w - 20)
                local t_w = TapBox:new{
                    w = max_t_w,
                    h = 44,
                    align = "left",
                    bg = nil,
                    bordersize = 0,
                    child = TextWidget:new{
                        text = item.title or "",
                        face = face_row,
                        fgcolor = C_INK,
                        max_width = max_t_w,
                    },
                    on_hold = function() self:openTaskMenu(active, item) end,
                }
                local r_gap = math.max(8, inner_w - t_w:getSize().w - btns:getSize().w)
                table.insert(drawer_vg, VerticalSpan:new{ width = 4 })
                table.insert(drawer_vg, HorizontalGroup:new{
                    align = "center",
                    t_w,
                    HorizontalSpan:new{ width = r_gap },
                    btns,
                })
                table.insert(drawer_vg, VerticalSpan:new{ width = 4 })
                table.insert(drawer_vg, LineWidget:new{
                    dimen = Geom:new{ w = inner_w, h = 1 },
                    background = C_RULE,
                })
            end
        end

        if total_p > 1 then
            table.insert(drawer_vg, VerticalSpan:new{ width = 10 })
            table.insert(drawer_vg, self:buildPagerRow(cur_p, total_p, inner_w, function(delta)
                self.state.drawer_page = math.max(1, math.min(total_p, cur_p + delta))
                self:rebuildAndRefresh("ui")
            end))
        end

        table.insert(vg, LineWidget:new{
            dimen = Geom:new{ w = panel_w, h = 3 },
            background = C_INK,
        })
        table.insert(vg, FrameContainer:new{
            bordersize = 0,
            padding_top = pad_v,
            padding_bottom = pad_v,
            padding_left = pad_h,
            padding_right = pad_h,
            background = C_DRAW_BG,
            drawer_vg,
        })
    end

    -- Equal-width bottom drawer buttons: label left, count right; SOLID BLACK when open
    local btn_gap = 20
    local btn_w = math.floor((inner_w - btn_gap) / 2)
    local btn_h = math.max(50, math.floor(52 * scale_pct / 100 + 0.5))
    local face_dbtn = Font:getFace("tfont", scaleTaskSize(12))
    local face_dcnt = Font:getFace("scfont", scaleTaskSize(11))

    local function buildDrawerToggleBtn(drawer_key, label, count)
        local is_open = (active == drawer_key)
        local fg = is_open and C_WHITE or C_INK
        local bg = is_open and C_INK or C_WHITE
        local left_g = HorizontalGroup:new{
            align = "center",
            VectorIcon:new{ name = is_open and "tri_down" or "tri_right", size = 18, fgcolor = fg },
            HorizontalSpan:new{ width = 8 },
            TextWidget:new{ text = label, face = face_dbtn, fgcolor = fg },
        }
        local cnt_w = TextWidget:new{ text = tostring(count), face = face_dcnt, fgcolor = fg }
        local b_inner_w = btn_w - 4 - 40 -- minus borders & horizontal padding
        local gap = math.max(10, b_inner_w - left_g:getSize().w - cnt_w:getSize().w)
        return TapBox:new{
            w = btn_w,
            h = btn_h,
            pad_h = 20,
            align = "left",
            bg = bg,
            bordersize = 2,
            border_color = C_INK,
            radius = 8,
            child = HorizontalGroup:new{
                align = "center",
                left_g,
                HorizontalSpan:new{ width = gap },
                cnt_w,
            },
            on_tap = function()
                self.state.drawer_page = 1
                if is_open then
                    self.state.active_drawer = nil
                else
                    self.state.active_drawer = drawer_key
                end
                self:rebuildAndRefresh("ui")
            end,
        }
    end

    local up_btn = buildDrawerToggleBtn("upcoming", "Upcoming", #data.upcoming)
    local som_btn = buildDrawerToggleBtn("someday", "Someday", #data.someday)

    table.insert(vg, LineWidget:new{
        dimen = Geom:new{ w = panel_w, h = 2 },
        background = C_RULE,
    })
    table.insert(vg, FrameContainer:new{
        bordersize = 0,
        padding_top = pad_v,
        padding_bottom = pad_v,
        padding_left = pad_h,
        padding_right = pad_h,
        background = C_BAR_BG,
        HorizontalGroup:new{
            align = "center",
            up_btn,
            HorizontalSpan:new{ width = btn_gap },
            som_btn,
        },
    })

    return vg
end

-- ============================================================
-- Dialogs & User Actions
-- ============================================================

function KindleCalApp:buildOverflowPopover()
    local cal_side = self.store:getPref("calendar_side", "left")
    local archive_n = #self.store:getData().archive
    local portal_running = self.server:isRunning()
    local screen_w = self.screen_w or Screen:getWidth()
    local screen_h = self.screen_h or Screen:getHeight()

    local items = {
        {
            icon = "refresh",
            label = "Refresh E-Ink",
            callback = function()
                UIManager:setDirty("all", "full")
            end,
        },
        {
            icon = "rotate",
            label = "Rotate 180°",
            callback = function()
                self:flipOrientation()
            end,
        },
        {
            icon = "flip",
            label = "Calendar Side",
            right_text = (cal_side == "left") and "Left" or "Right",
            callback = function()
                local next_side = (cal_side == "left") and "right" or "left"
                self.store:setPref("calendar_side", next_side)
                self:commitLocalMutation("ui")
            end,
        },
        {
            icon = "archive",
            label = "Archive",
            right_text = tostring(archive_n),
            callback = function()
                self:openArchiveModal()
            end,
        },
    }

    if portal_running then
        table.insert(items, {
            icon = "portal",
            label = "Portal QR & Code",
            callback = function()
                self:showPortalDialog()
            end,
        })
    end

    table.insert(items, { divider = true })

    local function getTaskFontPct()
        return tonumber(self.store:getPref("task_font_scale", 100)) or 100
    end
    local function stepTaskFont(delta)
        local cur = getTaskFontPct()
        local nxt = math.max(80, math.min(140, cur + delta))
        if nxt ~= cur then
            self.store:setPref("task_font_scale", nxt)
            if self.server and self.server:isRunning() then
                self.server:broadcastState()
            end
            self:buildUI()
        end
    end

    table.insert(items, {
        type = "stepper",
        icon = "font",
        label = "Task Font",
        refresh_all = true,
        get_value = function() return string.format("%d%%", getTaskFontPct()) end,
        can_dec = function() return getTaskFontPct() > 80 end,
        can_inc = function() return getTaskFontPct() < 140 end,
        on_dec = function() stepTaskFont(-10) end,
        on_inc = function() stepTaskFont(10) end,
    })

    local function getBrightnessInfo()
        if self.mock_brightness_level ~= nil then
            return self.mock_brightness_level, self.mock_brightness_max or 24
        end
        return readBrightnessLevel()
    end
    local function stepBrightness(delta)
        local cur, max_fl = getBrightnessInfo()
        local nxt = math.max(0, math.min(max_fl, cur + delta))
        if self.mock_brightness_level ~= nil then
            self.mock_brightness_level = nxt
        else
            setBrightnessLevel(nxt)
        end
    end

    table.insert(items, {
        type = "stepper",
        icon = "sun",
        label = "Brightness",
        refresh_all = false,
        get_value = function()
            local cur, max_fl = getBrightnessInfo()
            return string.format("%d/%d", cur, max_fl)
        end,
        can_dec = function()
            local cur = getBrightnessInfo()
            return cur > 0
        end,
        can_inc = function()
            local cur, max_fl = getBrightnessInfo()
            return cur < max_fl
        end,
        on_dec = function() stepBrightness(-1) end,
        on_inc = function() stepBrightness(1) end,
        on_dec_fast = function() stepBrightness(-4) end,
        on_inc_fast = function() stepBrightness(4) end,
    })

    table.insert(items, { divider = true })
    table.insert(items, {
        icon = "close",
        label = "Close KindleCal",
        callback = function()
            self:closeApp()
        end,
    })

    return OverflowPopover:new{
        screen_w = screen_w,
        screen_h = screen_h,
        anchor_right = screen_w - 28,
        anchor_y = self._header_total_h + 8,
        items = items,
        on_dismiss = function()
            self._menu_open = false
        end,
    }
end

function KindleCalApp:openOverflowMenu()
    self._menu_open = true
    self._overflow_dlg = self:buildOverflowPopover()
    UIManager:show(self._overflow_dlg)
end

function KindleCalApp:buildArchiveModal()
    return ArchiveModal:new{
        store = self.store,
        screen_w = self.screen_w or Screen:getWidth(),
        screen_h = self.screen_h or Screen:getHeight(),
        on_change = function()
            self:commitLocalMutation("ui")
        end,
    }
end

function KindleCalApp:openArchiveModal()
    local modal = self:buildArchiveModal()
    UIManager:show(modal)
end

function KindleCalApp:openAddTaskDialog(list_name)
    local label = list_name:sub(1, 1):upper() .. list_name:sub(2)
    local dlg
    dlg = InputDialog:new{
        title = "Add " .. label .. " Task",
        input = "",
        input_hint = "Task title...",
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = "Save",
                    is_enter_default = true,
                    callback = function()
                        local text = dlg:getInputText()
                        UIManager:close(dlg)
                        if text and text:match("%S") then
                            local item, err = self.store:addTask(list_name, text)
                            if not item then
                                UIManager:show(InfoMessage:new{ text = err or "Failed to save task" })
                                return
                            end
                            self:commitLocalMutation("ui")
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function KindleCalApp:openEditTaskDialog(list_name, item)
    local dlg
    dlg = InputDialog:new{
        title = "Edit Task",
        input = item.title or "",
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = "Save",
                    is_enter_default = true,
                    callback = function()
                        local text = dlg:getInputText()
                        UIManager:close(dlg)
                        if text and text:match("%S") then
                            local ok_ed, err = self.store:editTask(list_name, item.id, text)
                            if not ok_ed then
                                UIManager:show(InfoMessage:new{ text = err or "Failed to edit task" })
                                return
                            end
                            self:commitLocalMutation("ui")
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function KindleCalApp:openTaskMenu(list_name, item)
    local dlg
    local buttons = {
        {
            {
                text = "Edit Title",
                callback = function()
                    UIManager:close(dlg)
                    self:openEditTaskDialog(list_name, item)
                end,
            },
        },
    }
    if list_name == "work" then
        table.insert(buttons, {
            {
                text = item.anchor and "Remove ★ Star" or "Mark ★ Daily Anchor",
                callback = function()
                    UIManager:close(dlg)
                    self.store:toggleAnchor(item.id)
                    self:commitLocalMutation("ui")
                end,
            },
        })
    end
    if list_name == "work" or list_name == "personal" then
        table.insert(buttons, {
            {
                text = "Move → Upcoming",
                callback = function()
                    UIManager:close(dlg)
                    self.store:moveTask(list_name, item.id, "upcoming")
                    self:commitLocalMutation("ui")
                end,
            },
        })
    end
    table.insert(buttons, {
        {
            text = "Delete",
            callback = function()
                UIManager:close(dlg)
                self.store:deleteTask(list_name, item.id)
                self:commitLocalMutation("ui")
            end,
        },
    })
    dlg = ButtonDialog:new{
        title = item.title,
        buttons = buttons,
    }
    UIManager:show(dlg)
end

function KindleCalApp:buildEventDialog(opts)
    local is_edit = (opts and opts.event ~= nil)
    local ev = opts and opts.event or nil
    local default_date = (ev and ev.date) or (opts and opts.date_iso) or self.state.date_filter or os.date("%Y-%m-%d")
    local default_time = (ev and ev.time and ev.time ~= "All day") and ev.time or ""
    local default_title = (ev and ev.title) or ""

    -- Compact landscape-safe MultiInputDialog: Title first (auto-focused!), compact padding,
    -- no tall description blocks so ALL 3 fields + Save/Cancel stay well above the virtual keyboard.
    local dlg
    dlg = MultiInputDialog:new{
        title = is_edit and "Edit Event (Title · Date · Time)" or "Add Event (Title · Date · Time)",
        width = math.floor((self.screen_w or Screen:getWidth()) * 0.62),
        input_face = Font:getFace("infont", 15),
        description_padding = 0,
        description_margin = 0,
        focused_field_idx = 1,
        fields = {
            {
                text = default_title,
                hint = "Event title (required)",
                padding = Size.padding.tiny,
                margin = Size.margin.tiny,
            },
            {
                text = default_date,
                hint = "Date (YYYY-MM-DD)",
                padding = Size.padding.tiny,
                margin = Size.margin.tiny,
            },
            {
                text = default_time,
                hint = "Time (e.g. 15:00 · blank = All day)",
                padding = Size.padding.tiny,
                margin = Size.margin.tiny,
            },
        },
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = "Save",
                    is_enter_default = true,
                    callback = function()
                        local fields = dlg:getFields()
                        local title_v, date_v, time_v = fields[1], fields[2], fields[3]
                        local ok_save, err
                        if is_edit then
                            ok_save, err = self.store:editEvent(ev.id, date_v, time_v, title_v)
                        else
                            ok_save, err = self.store:addEvent(date_v, time_v, title_v)
                        end
                        if not ok_save then
                            UIManager:show(InfoMessage:new{ text = err or "Invalid event" })
                            return
                        end
                        UIManager:close(dlg)
                        self:commitLocalMutation("ui")
                    end,
                },
            },
        },
    }
    return dlg
end

function KindleCalApp:openAddEventDialog(date_iso)
    local dlg = self:buildEventDialog({ date_iso = date_iso })
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function KindleCalApp:openEditEventDialog(ev)
    local dlg = self:buildEventDialog({ event = ev })
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function KindleCalApp:openEventMenu(ev)
    local dlg
    dlg = ButtonDialog:new{
        title = string.format("%s · %s\n%s", ev.date or "", ev.time or "", ev.title or ""),
        buttons = {
            {
                {
                    text = "Edit Event",
                    callback = function()
                        UIManager:close(dlg)
                        self:openEditEventDialog(ev)
                    end,
                },
            },
            {
                {
                    text = "Delete Event",
                    callback = function()
                        UIManager:close(dlg)
                        self.store:deleteEvent(ev.id)
                        self:commitLocalMutation("ui")
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
end

-- ============================================================
-- Web Portal Control & QR Modal
-- ============================================================

function KindleCalApp:togglePortal()
    if self.server:isRunning() then
        self.server:stop()
        self:rebuildAndRefresh("ui")
        return
    end

    local start_now = function()
        local ok, info_or_err = self.server:start()
        if not ok then
            UIManager:show(InfoMessage:new{
                text = "Failed to start Web Portal:\n" .. tostring(info_or_err),
            })
            return
        end
        self:rebuildAndRefresh("ui")
        self:showPortalDialog()
    end

    if NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(start_now)
    else
        start_now()
    end
end

function KindleCalApp:showPortalDialog()
    local info = self.server:getInfo()
    if not info.running or not info.url then
        return
    end
    local dlg
    dlg = ButtonDialog:new{
        title = "Web Portal Active",
        buttons = {
            {
                {
                    text = "Stop Portal",
                    callback = function()
                        UIManager:close(dlg)
                        self.server:stop()
                        self:rebuildAndRefresh("ui")
                    end,
                },
                {
                    text = "Hide",
                    callback = function() UIManager:close(dlg) end,
                },
            },
        },
    }
    local qr_sz = Screen:scaleBySize(140)
    local avail_w = dlg:getAddedWidgetAvailableWidth()
    dlg:addWidget(CenterContainer:new{
        dimen = Geom:new{ w = avail_w, h = qr_sz + Size.padding.default },
        QRWidget:new{
            text = info.url,
            width = qr_sz,
            height = qr_sz,
        },
    })
    dlg:addWidget(CenterContainer:new{
        dimen = Geom:new{ w = avail_w, h = Screen:scaleBySize(48) },
        VerticalGroup:new{
            align = "center",
            TextWidget:new{
                text = info.url,
                face = Font:getFace("scfont", 15),
                fgcolor = C_INK,
            },
            VerticalSpan:new{ width = Size.padding.small },
            TextWidget:new{
                text = "Access Code:  " .. tostring(info.code),
                face = Font:getFace("tfont", 20),
                fgcolor = C_INK,
            },
        },
    })
    UIManager:show(dlg)
end

-- ============================================================
-- Calendar Navigation, Timers, Rotation & Lifecycle
-- ============================================================

function KindleCalApp:shiftMonth(delta)
    local m = self.state.cal_month + delta
    local y = self.state.cal_year
    if m < 1 then
        m = 12
        y = y - 1
    elseif m > 12 then
        m = 1
        y = y + 1
    end
    self.state.cal_month = m
    self.state.cal_year = y
    self:rebuildAndRefresh("ui")
end

function KindleCalApp:flipOrientation()
    if self.state.landscape_mode == Screen.DEVICE_ROTATED_CLOCKWISE then
        self.state.landscape_mode = Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
    else
        self.state.landscape_mode = Screen.DEVICE_ROTATED_CLOCKWISE
    end
    self.store:setPref("landscape_mode", self.state.landscape_mode)
    Screen:setRotationMode(self.state.landscape_mode)
    self:rebuildAndRefresh("full")
end

function KindleCalApp:rebuildAndRefresh(refresh_mode)
    self:buildUI()
    if not self.headless then
        UIManager:setDirty(self, refresh_mode or "ui")
    end
end

function KindleCalApp:schedulePortalRefresh()
    if self._portal_refresh_task then
        UIManager:unschedule(self._portal_refresh_task)
    end
    self._portal_refresh_task = function()
        self._portal_refresh_task = nil
        if not self.state.is_suspended then
            self:rebuildAndRefresh("ui")
        end
    end
    UIManager:scheduleIn(0.10, self._portal_refresh_task)
end

function KindleCalApp:scheduleMinuteTick()
    if self._minute_task then
        UIManager:unschedule(self._minute_task)
        self._minute_task = nil
    end
    if self.state.is_suspended then
        return
    end
    local sec = tonumber(os.date("%S")) or 0
    local delay = math.max(5, 61 - sec)
    self._minute_task = function()
        self._minute_task = nil
        if not self.state.is_suspended then
            self:rebuildAndRefresh("ui")
            self:scheduleMinuteTick()
        end
    end
    UIManager:scheduleIn(delay, self._minute_task)
end

function KindleCalApp:triggerReload()
    self:cancelPendingTimers()
    self.plugin:openApp(true, self.state)
end

function KindleCalApp:scheduleAutoReloadWatcher()
    if self._watcher_task then
        UIManager:unschedule(self._watcher_task)
        self._watcher_task = nil
    end
    if not self.state.auto_reload then
        return
    end
    self._watcher_task = function()
        self._watcher_task = nil
        if not self.state.auto_reload then
            return
        end
        local current_mtime = getReloadStampMtime(self.plugin_dir)
        if current_mtime and current_mtime ~= self.state.last_stamp_mtime then
            self.state.last_stamp_mtime = current_mtime
            logger.info("kindlecal: detected .reload_stamp change, hot-reloading")
            self:triggerReload()
            return
        end
        self:scheduleAutoReloadWatcher()
    end
    UIManager:scheduleIn(1.5, self._watcher_task)
end

function KindleCalApp:cancelPendingTimers()
    if self._watcher_task then
        UIManager:unschedule(self._watcher_task)
        self._watcher_task = nil
    end
    if self._resume_task then
        UIManager:unschedule(self._resume_task)
        self._resume_task = nil
    end
    if self._minute_task then
        UIManager:unschedule(self._minute_task)
        self._minute_task = nil
    end
    if self._portal_refresh_task then
        UIManager:unschedule(self._portal_refresh_task)
        self._portal_refresh_task = nil
    end
end

function KindleCalApp:restoreEnvironment()
    restoreSimpleUIGuard(self.state)

    if self.state.orig_ss_type ~= nil then
        G_reader_settings:saveSetting("screensaver_type", self.state.orig_ss_type)
    end
    if self.state.orig_ss_show_msg ~= nil then
        G_reader_settings:saveSetting("screensaver_show_message", self.state.orig_ss_show_msg)
    end
    if self.state.orig_rotation ~= nil and Screen:getRotationMode() ~= self.state.orig_rotation then
        Screen:setRotationMode(self.state.orig_rotation)
    end
end

function KindleCalApp:closeApp()
    self:cancelPendingTimers()
    if self.server and self.server:isRunning() then
        self.server:stop()
    end
    self._is_reloading = false
    UIManager:close(self)
    UIManager:setDirty("all", "full")
end

function KindleCalApp:onCloseWidget()
    self:cancelPendingTimers()
    if self.server and self.server:isRunning() then
        self.server:stop()
    end
    if not self._is_reloading then
        self:restoreEnvironment()
        if self.plugin and self.plugin.active_app == self then
            self.plugin.active_app = nil
        end
    end
end

function KindleCalApp:onSuspend()
    self:cancelPendingTimers()
    if self.server and self.server:isRunning() then
        self.server:stop()
    end
    -- Blank the live clock cleanly before freezing the framebuffer for sleep
    self.state.is_suspended = true
    self:buildUI()
    UIManager:setDirty(self, "ui")
    pcall(function() UIManager:forceRePaint() end)
    if self.log and self.log.info then
        self.log.info("onSuspend (clock hidden, portal stopped)")
    else
        logger.info("kindlecal: onSuspend (clock hidden, portal stopped)")
    end
    return false
end

function KindleCalApp:onResume()
    self.state.is_suspended = false
    if self.log and self.log.info then
        self.log.info("onResume")
    else
        logger.info("kindlecal: onResume")
    end

    if self._resume_task then
        UIManager:unschedule(self._resume_task)
    end
    self._resume_task = function()
        self._resume_task = nil
        if Screen:getRotationMode() ~= self.state.landscape_mode then
            Screen:setRotationMode(self.state.landscape_mode)
        end
        self.store:reloadFromDisk()
        self:rebuildAndRefresh("ui")
        self:scheduleMinuteTick()
        if self.state.auto_reload then
            self:scheduleAutoReloadWatcher()
        end
    end
    UIManager:scheduleIn(0.4, self._resume_task)
    return false
end

return KindleCalApp
