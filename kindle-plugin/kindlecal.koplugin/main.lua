--[[--
KindleCal persistent plugin wrapper.
Keeps menu/dispatcher registration alive while loading kc_logger, kc_store, kc_server,
and kc_app dynamically so changes deployed over Wi-Fi SSH hot-reload without restarting KOReader.
--]]--

local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$")

local KindleCal = WidgetContainer:extend{
    name = "kindlecal",
    is_doc_only = false,
}

function KindleCal:onDispatcherRegisterActions()
    Dispatcher:registerAction("kindlecal_open", {
        category = "none",
        event = "OpenKindleCal",
        title = _("KindleCal Desk Planner"),
        general = true,
    })
end

function KindleCal:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function KindleCal:addToMainMenu(menu_items)
    menu_items.kindlecal = {
        text = _("KindleCal Desk Planner"),
        sorting_hint = "more_tools",
        callback = function()
            self:openApp(false)
        end,
    }
end

function KindleCal:onOpenKindleCal()
    self:openApp(false)
    return true
end

local function loadModuleFresh(path)
    local chunk, load_err = loadfile(path)
    if not chunk then
        error(load_err)
    end
    return chunk()
end

function KindleCal:openApp(force_reload, preserved_state)
    if not PLUGIN_DIR then
        UIManager:show(InfoMessage:new{
            text = _("KindleCal error: could not determine plugin directory."),
        })
        return
    end

    local was_portal_running = false
    if self.active_app then
        if self.active_app.server and self.active_app.server:isRunning() then
            was_portal_running = true
            self.active_app.server:stop()
        end
        self.active_app._is_reloading = true
        UIManager:close(self.active_app)
        self.active_app = nil
    end

    local ok_mods, LogMod, StoreMod, ServerMod, AppMod = xpcall(function()
        local lg = loadModuleFresh(PLUGIN_DIR .. "/kc_logger.lua")
        lg.init()
        local s = loadModuleFresh(PLUGIN_DIR .. "/kc_store.lua")
        local srv = loadModuleFresh(PLUGIN_DIR .. "/kc_server.lua")
        local app = loadModuleFresh(PLUGIN_DIR .. "/kc_app.lua")
        return lg, s, srv, app
    end, function(err)
        return debug.traceback(tostring(err), 2)
    end)

    if not ok_mods then
        logger.err("kindlecal: failed to load modules:", LogMod)
        UIManager:show(InfoMessage:new{
            text = _("KindleCal load error:\n") .. tostring(LogMod),
        })
        return
    end

    LogMod.info(force_reload and "Hot-reloading KindleCal" or "Opening KindleCal")

    if preserved_state and was_portal_running then
        preserved_state._restart_portal = true
    end

    local ok_init, app_or_err = LogMod.pcall("KindleCalApp:new", function()
        return AppMod:new{
            plugin = self,
            plugin_dir = PLUGIN_DIR,
            Logger = LogMod,
            StoreClass = StoreMod,
            ServerClass = ServerMod,
            preserved_state = preserved_state,
            is_reload = force_reload,
        }
    end)

    if not ok_init then
        UIManager:show(InfoMessage:new{
            text = _("KindleCal init error (logged to kindlecal logs):\n") .. tostring(app_or_err),
        })
        return
    end

    self.active_app = app_or_err
    UIManager:show(self.active_app)
end

return KindleCal
