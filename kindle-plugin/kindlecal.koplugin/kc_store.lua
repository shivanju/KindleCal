--[[--
KindleCal Atomic JSON Store (`kc_store.lua`).
Single source of truth stored on Kindle at `<full_data_dir>/settings/kindlecal/planner.json`.
Supports Work, Personal, Upcoming, Someday, Events, Archive, UI Preferences,
atomic writes with transactional RAM rollback on failure, and monotonic revision tracking.
--]]--

local rapidjson = require("rapidjson")
local lfs = require("libs/libkoreader-lfs")

local Store = {}
Store.__index = Store

local TASK_LISTS = {
    work = true,
    personal = true,
    upcoming = true,
    someday = true,
}

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function deepCopy(val)
    if type(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deepCopy(v)
    end
    return out
end

local function ensureParentDir(filepath)
    local dir = filepath:match("^(.+)/[^/]+$")
    if not dir or dir == "" then
        return true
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
                local ok, err = lfs.mkdir(cur)
                if not ok and lfs.attributes(cur, "mode") ~= "directory" then
                    return false, "Failed to create directory " .. cur .. ": " .. tostring(err)
                end
            end
        end
    end
    return true
end

local function makeJsonArray(arr)
    local out = {}
    if type(arr) == "table" then
        for i = 1, #arr do
            out[i] = arr[i]
        end
    end
    if rapidjson and type(rapidjson.array) == "function" then
        return rapidjson.array(out)
    end
    return setmetatable(out, { __jsontype = "array" })
end

local function clonePlainArray(arr)
    local out = {}
    if type(arr) == "table" then
        for i = 1, #arr do
            out[i] = arr[i]
        end
    end
    return out
end

local function defaultData()
    return {
        schema_version = 1,
        next_id = 1,
        prefs = {
            landscape_mode = 1,
            calendar_side = "left",
            task_font_scale = 100,
        },
        work = {},
        personal = {},
        upcoming = {},
        someday = {},
        events = {},
        archive = {},
    }
end

local function normalizeData(raw)
    local d = defaultData()
    if type(raw) ~= "table" then
        return d
    end

    d.schema_version = tonumber(raw.schema_version) or 1
    d.next_id = tonumber(raw.next_id) or 1

    if type(raw.prefs) == "table" then
        local lm = tonumber(raw.prefs.landscape_mode)
        if lm == 1 or lm == 3 then
            d.prefs.landscape_mode = lm
        end
        if raw.prefs.calendar_side == "left" or raw.prefs.calendar_side == "right" then
            d.prefs.calendar_side = raw.prefs.calendar_side
        end
        local tfs = tonumber(raw.prefs.task_font_scale)
        if tfs and tfs >= 80 and tfs <= 140 then
            d.prefs.task_font_scale = math.floor(tfs + 0.5)
        end
    end

    for list_name in pairs(TASK_LISTS) do
        d[list_name] = clonePlainArray(raw[list_name])
    end
    d.events = clonePlainArray(raw.events)
    d.archive = clonePlainArray(raw.archive)

    -- Ensure next_id is strictly greater than any existing ID
    local max_id = d.next_id - 1
    for _, arr_name in ipairs({ "work", "personal", "upcoming", "someday", "events", "archive" }) do
        for _, item in ipairs(d[arr_name]) do
            local id_num = tonumber(item.id) or 0
            if id_num > max_id then
                max_id = id_num
            end
        end
    end
    if d.next_id <= max_id then
        d.next_id = max_id + 1
    end

    return d
end

local function resolveDefaultPath()
    local DataStorage = require("datastorage")
    -- Prefer absolute full data dir (e.g. /mnt/us/koreader) because getSettingsDir()
    -- can return relative "./settings" on Kindle.
    if DataStorage.getFullDataDir then
        local full_dir = DataStorage:getFullDataDir()
        if type(full_dir) == "string" and full_dir ~= "" then
            full_dir = full_dir:gsub("/+$", "")
            return full_dir .. "/settings/kindlecal/planner.json"
        end
    end
    local settings_dir = DataStorage:getSettingsDir()
    if type(settings_dir) == "string" and settings_dir ~= "" then
        settings_dir = settings_dir:gsub("/+$", "")
        return settings_dir .. "/kindlecal/planner.json"
    end
    return "/mnt/us/koreader/settings/kindlecal/planner.json"
end

function Store.new(file_path, klog)
    local self = setmetatable({}, Store)
    self.path = file_path or resolveDefaultPath()
    self.log = klog
    self.data = defaultData()
    self.revision = 0
    self:load()
    return self
end

function Store:getPath()
    return self.path
end

function Store:getRevision()
    return self.revision
end

function Store:load()
    local f = io.open(self.path, "r")
    if not f then
        self.data = defaultData()
        self.revision = math.max(1, self.revision)
        return self.data
    end
    local content = f:read("*a")
    f:close()

    if not content or trim(content) == "" then
        self.data = defaultData()
        self.revision = math.max(1, self.revision)
        return self.data
    end

    local ok, decoded = pcall(rapidjson.decode, content)
    if ok and type(decoded) == "table" then
        self.data = normalizeData(decoded)
    else
        self.data = defaultData()
    end
    self.revision = self.revision + 1
    return self.data
end

function Store:reloadFromDisk()
    return self:load()
end

function Store:prepareForJson()
    local d = self.data
    return {
        schema_version = d.schema_version,
        next_id = d.next_id,
        prefs = {
            landscape_mode = d.prefs.landscape_mode,
            calendar_side = d.prefs.calendar_side,
            task_font_scale = d.prefs.task_font_scale or 100,
        },
        work = makeJsonArray(d.work),
        personal = makeJsonArray(d.personal),
        upcoming = makeJsonArray(d.upcoming),
        someday = makeJsonArray(d.someday),
        events = makeJsonArray(d.events),
        archive = makeJsonArray(d.archive),
    }
end

function Store:exportJson(pretty)
    local opts = (pretty == false) and {} or { pretty = true }
    return rapidjson.encode(self:prepareForJson(), opts)
end

function Store:save()
    local dir_ok, dir_err = ensureParentDir(self.path)
    if not dir_ok then
        return false, dir_err
    end

    local encoded = self:exportJson(true)
    local tmp_path = self.path .. ".tmp"
    local f, err = io.open(tmp_path, "w")
    if not f then
        return false, "Failed to open temp file (" .. tostring(tmp_path) .. "): " .. tostring(err)
    end
    local w_ok, w_err = f:write(encoded)
    if not w_ok then
        f:close()
        os.remove(tmp_path)
        return false, "Failed to write temp file: " .. tostring(w_err)
    end
    f:flush()
    f:close()

    local ok, ren_err = os.rename(tmp_path, self.path)
    if not ok then
        os.remove(tmp_path)
        return false, "Failed to rename temp file: " .. tostring(ren_err)
    end
    self.revision = self.revision + 1
    return true
end

-- Runs a state mutation transactionally: if disk save fails, RAM state rolls back cleanly.
function Store:_mutate(fn)
    local snapshot = deepCopy(self.data)
    local r1, r2 = fn()
    if not r1 then
        self.data = snapshot
        return r1, r2
    end
    local ok, err = self:save()
    if not ok then
        self.data = snapshot
        if self.log and self.log.err then
            self.log.err("Store save failed (rolled back RAM):", tostring(err))
        end
        return nil, err
    end
    return r1, r2
end

function Store:getData()
    return self.data
end

function Store:allocId()
    local id = self.data.next_id
    self.data.next_id = id + 1
    return id
end

function Store:getPref(key, default_val)
    local val = self.data.prefs[key]
    if val == nil then
        return default_val
    end
    return val
end

function Store:setPref(key, val)
    local ok, err = self:_mutate(function()
        self.data.prefs[key] = val
        return true
    end)
    return ok == true, err
end

local function findById(arr, id)
    local target = tonumber(id)
    if not target then
        return nil, nil
    end
    for i, item in ipairs(arr) do
        if tonumber(item.id) == target then
            return i, item
        end
    end
    return nil, nil
end

function Store:addTask(list_name, title)
    if not TASK_LISTS[list_name] then
        return nil, "Invalid task list"
    end
    local clean = trim(title)
    if clean == "" then
        return nil, "Task title cannot be empty"
    end

    return self:_mutate(function()
        local now = os.date("%Y-%m-%dT%H:%M:%S")
        local item = {
            id = self:allocId(),
            title = clean,
            created_at = now,
            updated_at = now,
        }
        if list_name == "work" or list_name == "personal" then
            item.done = false
            if list_name == "work" then
                item.anchor = false
            end
        end
        table.insert(self.data[list_name], item)
        return item
    end)
end

function Store:toggleTask(list_name, id)
    if list_name ~= "work" and list_name ~= "personal" then
        return nil, "Only work/personal tasks can be toggled"
    end
    return self:_mutate(function()
        local _, item = findById(self.data[list_name], id)
        if not item then
            return nil, "Task not found"
        end
        item.done = not item.done
        item.updated_at = os.date("%Y-%m-%dT%H:%M:%S")
        return item
    end)
end

function Store:editTask(list_name, id, new_title)
    if not TASK_LISTS[list_name] then
        return nil, "Invalid task list"
    end
    local clean = trim(new_title)
    if clean == "" then
        return nil, "Task title cannot be empty"
    end
    return self:_mutate(function()
        local _, item = findById(self.data[list_name], id)
        if not item then
            return nil, "Task not found"
        end
        item.title = clean
        item.updated_at = os.date("%Y-%m-%dT%H:%M:%S")
        return item
    end)
end

function Store:toggleAnchor(id)
    return self:_mutate(function()
        local _, item = findById(self.data.work, id)
        if not item then
            return nil, "Work task not found"
        end
        item.anchor = not item.anchor
        item.updated_at = os.date("%Y-%m-%dT%H:%M:%S")
        return item
    end)
end

function Store:deleteTask(list_name, id)
    if not TASK_LISTS[list_name] then
        return false, "Invalid task list"
    end
    local ok, err = self:_mutate(function()
        local idx = findById(self.data[list_name], id)
        if not idx then
            return nil, "Task not found"
        end
        table.remove(self.data[list_name], idx)
        return true
    end)
    return ok == true, err
end

function Store:moveTask(from_list, id, to_list)
    if not TASK_LISTS[from_list] or not TASK_LISTS[to_list] then
        return nil, "Invalid source or target list"
    end
    if from_list == to_list then
        local _, existing = findById(self.data[from_list], id)
        return existing
    end

    return self:_mutate(function()
        local idx, item = findById(self.data[from_list], id)
        if not idx then
            return nil, "Task not found"
        end

        table.remove(self.data[from_list], idx)
        local now = os.date("%Y-%m-%dT%H:%M:%S")
        local moved = {
            id = item.id,
            title = item.title,
            created_at = item.created_at or now,
            updated_at = now,
        }
        if to_list == "work" or to_list == "personal" then
            moved.done = false
            if to_list == "work" then
                moved.anchor = false
            end
            table.insert(self.data[to_list], moved)
        else
            -- Demoting or moving into backlog puts newest at top for visibility
            table.insert(self.data[to_list], 1, moved)
        end
        return moved
    end)
end

function Store:archiveDone(list_name)
    local targets
    if list_name == nil or list_name == "all" or list_name == "" then
        targets = { "work", "personal" }
    elseif list_name == "work" or list_name == "personal" then
        targets = { list_name }
    else
        return 0, "Invalid archive source"
    end

    local snapshot = deepCopy(self.data)
    local stamp = os.date("%d %b · %H:%M")
    local iso_now = os.date("%Y-%m-%dT%H:%M:%S")
    local archived_count = 0

    for _, lname in ipairs(targets) do
        local kept = {}
        local moved = {}
        for _, t in ipairs(self.data[lname]) do
            if t.done then
                table.insert(moved, {
                    id = t.id,
                    title = t.title,
                    list = lname,
                    archived_at = stamp,
                    archived_iso = iso_now,
                })
                archived_count = archived_count + 1
            else
                table.insert(kept, t)
            end
        end
        self.data[lname] = kept
        for i = #moved, 1, -1 do
            table.insert(self.data.archive, 1, moved[i])
        end
    end

    if archived_count > 0 then
        local ok, err = self:save()
        if not ok then
            self.data = snapshot
            return 0, err
        end
    end
    return archived_count
end

function Store:restoreArchive(id)
    return self:_mutate(function()
        local idx, item = findById(self.data.archive, id)
        if not idx then
            return nil, "Archived item not found"
        end
        table.remove(self.data.archive, idx)

        local target_list = (item.list == "personal") and "personal" or "work"
        local now = os.date("%Y-%m-%dT%H:%M:%S")
        local restored = {
            id = item.id or self:allocId(),
            title = item.title,
            done = false,
            created_at = now,
            updated_at = now,
        }
        if target_list == "work" then
            restored.anchor = false
        end
        table.insert(self.data[target_list], restored)
        return restored, target_list
    end)
end

function Store:deleteArchive(id)
    local ok, err = self:_mutate(function()
        local idx = findById(self.data.archive, id)
        if not idx then
            return nil, "Archived item not found"
        end
        table.remove(self.data.archive, idx)
        return true
    end)
    return ok == true, err
end

local function isValidIsoDate(date_str)
    if type(date_str) ~= "string" then
        return false
    end
    local y, m, d = date_str:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then
        return false
    end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 or d > 31 then
        return false
    end
    local ts = os.time({ year = y, month = m, day = d, hour = 12 })
    local check = os.date("*t", ts)
    return check.year == y and check.month == m and check.day == d
end

function Store:addEvent(date_iso, time_str, title)
    local clean_date = trim(date_iso)
    if not isValidIsoDate(clean_date) then
        return nil, "Date must be YYYY-MM-DD"
    end
    local clean_title = trim(title)
    if clean_title == "" then
        return nil, "Event title cannot be empty"
    end
    local clean_time = trim(time_str)
    if clean_time == "" then
        clean_time = "All day"
    end

    return self:_mutate(function()
        local now = os.date("%Y-%m-%dT%H:%M:%S")
        local ev = {
            id = self:allocId(),
            date = clean_date,
            time = clean_time,
            title = clean_title,
            created_at = now,
            updated_at = now,
        }
        table.insert(self.data.events, ev)
        return ev
    end)
end

function Store:editEvent(id, date_iso, time_str, title)
    local clean_date = trim(date_iso)
    if not isValidIsoDate(clean_date) then
        return nil, "Date must be YYYY-MM-DD"
    end
    local clean_title = trim(title)
    if clean_title == "" then
        return nil, "Event title cannot be empty"
    end
    local clean_time = trim(time_str)
    if clean_time == "" then
        clean_time = "All day"
    end

    return self:_mutate(function()
        local _, ev = findById(self.data.events, id)
        if not ev then
            return nil, "Event not found"
        end
        ev.date = clean_date
        ev.time = clean_time
        ev.title = clean_title
        ev.updated_at = os.date("%Y-%m-%dT%H:%M:%S")
        return ev
    end)
end

function Store:deleteEvent(id)
    local ok, err = self:_mutate(function()
        local idx = findById(self.data.events, id)
        if not idx then
            return nil, "Event not found"
        end
        table.remove(self.data.events, idx)
        return true
    end)
    return ok == true, err
end

local function addDaysIso(iso, days)
    local y, m, d = iso:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    local ts = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
    return os.date("%Y-%m-%d", ts + (days * 86400))
end

local function eventTimeSortKey(t)
    if not t or t == "" or t:lower() == "all day" then
        return "00:00"
    end
    return t
end

function Store:getNextTwoWeeksEvents(today_iso)
    local start_iso = today_iso or os.date("%Y-%m-%d")
    local end_iso = addDaysIso(start_iso, 14)
    local out = {}
    for _, ev in ipairs(self.data.events) do
        if ev.date >= start_iso and ev.date <= end_iso then
            table.insert(out, ev)
        end
    end
    table.sort(out, function(a, b)
        if a.date ~= b.date then
            return a.date < b.date
        end
        local ka = eventTimeSortKey(a.time)
        local kb = eventTimeSortKey(b.time)
        if ka ~= kb then
            return ka < kb
        end
        return (a.id or 0) < (b.id or 0)
    end)
    return out
end

function Store:getEventsForDate(date_iso)
    local out = {}
    if type(date_iso) ~= "string" or date_iso == "" then
        return out
    end
    for _, ev in ipairs(self.data.events) do
        if ev.date == date_iso then
            table.insert(out, ev)
        end
    end
    table.sort(out, function(a, b)
        local ka = eventTimeSortKey(a.time)
        local kb = eventTimeSortKey(b.time)
        if ka ~= kb then
            return ka < kb
        end
        return (a.id or 0) < (b.id or 0)
    end)
    return out
end

function Store:getEventDatesSet()
    local set = {}
    for _, ev in ipairs(self.data.events) do
        set[ev.date] = true
    end
    return set
end

return Store
