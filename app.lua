-- Launcher de aplicaciones: daemon con trigger file.
-- Uso:
--   echo toggle > /tmp/lane-launcher.cmd
--   echo show   > /tmp/lane-launcher.cmd
--   echo hide   > /tmp/lane-launcher.cmd
--   echo quit   > /tmp/lane-launcher.cmd
--
-- Atajo sugerido (sxhkdrc):
--   super + d
--       echo toggle > /tmp/lane-launcher.cmd
--
-- Cada show crea un tab nuevo (estado limpio). Cada hide lo destruye.
-- El proceso queda vivo entre shows.

local Server  = require("lib.server")
local Window  = require("lib.window")
local theme   = require("lib.theme")
local cairo   = require("lib.cairo")
local log     = require("lib.log")
local xanim   = require("lib.xshape_anim")
local session = require("lib.session")
local config  = require("lib.config")
local screens = require("lib.screens")
local xcb     = require("lib.xcb")
local ffi     = require("ffi")
ffi.cdef[[int usleep(unsigned int usec);]]

local TRIGGER = "/tmp/lane-launcher.cmd"

-- Defaults. Se reasignan desde config.launcher.size en ensure_window.
local W_LAUNCHER = 640
local H_LAUNCHER = 460
local cur_w, cur_h = W_LAUNCHER, H_LAUNCHER

local srv = Server.new({ exit_on_empty = false })
local mem = require("lib.mem")
mem.attach(srv, "launcher")

local anim    = require("lib.anim")

-- Sistema de animación (necesario para las animaciones del tema).
anim.init(srv, { fps = 30 })

local sess = session.new(srv, "lane-launcher")

local T = theme.load()
log.info("launcher", "paleta: %s", T.path)

-- Prewarm: hacer scan de apps y resolver los iconos del top 20 del
-- historial ANTES de srv:run(). Sin esto, el primer super+d paga el
-- costo entero (scan + primera construccion del indice de iconos,
-- que hace find sobre /usr/share/icons) y el usuario ve el fondo
-- sin iconos durante medio segundo.
do
    local D = require("lib.data.launcher")
    local t0 = os.time()
    log.info("launcher", "prewarm: scan...")
    local n = D.scan()
    log.info("launcher", "prewarm: scan OK (%d apps)", n or 0)
    local hist = D.history_top(20)
    local n_icons = 0
    for _, e in ipairs(hist) do
        if e.icon and e.icon ~= "" then
            D.find_icon(e.icon)
            n_icons = n_icons + 1
        end
    end
    log.info("launcher", "prewarm done: %d iconos en %ds",
        n_icons, os.time() - t0)
end

local DOCK_GEO_FILE = "/tmp/lane-dock-geometry"
local LOCK_FILE     = "/tmp/lane-launcher-open"
local RADIUS        = 14
local ANIM_MS       = 260

local win = nil
local tab = nil
local win_handle = nil

-- Devuelve true solo si el handle esta visible Y la ventana sigue
-- viva.
local function launcher_is_open()
    if not win_handle then return false end
    if not win or win.destroyed then return false end
    return win_handle:visible()
end

-- Primario: VGA-1 si existe, si no el primero.
local function pick_primary_screen()
    local list = screens.list()
    for _, s in ipairs(list) do
        if s.name == "VGA-1" then return s end
    end
    return list[1]
end

-- Resuelve monitor por nombre. Mismos modos que lane-bar.
local function resolve_monitor(name)
    name = name or "primary"
    if name == "primary" then
        return pick_primary_screen()
    elseif name == "cursor" then
        local cx, cy = xcb.query_pointer(srv.conn)
        if cx then
            local m = screens.at(cx, cy)
            if m then return m end
        end
        return pick_primary_screen()
    elseif name == "focused" then
        local h = io.popen("bspc query -M --names -d 2>/dev/null")
        if h then
            local mname = h:read("*l")
            h:close()
            if mname and mname ~= "" then
                for _, s in ipairs(screens.list()) do
                    if s.name == mname then return s end
                end
            end
        end
        return pick_primary_screen()
    else
        for _, s in ipairs(screens.list()) do
            if s.name == name then return s end
        end
        log.warn("launcher", "monitor desconocido: %s", tostring(name))
        return pick_primary_screen()
    end
end

-- Lee geometria del dock. Session primero, archivo como fallback.
local function read_dock_geo_session()
    local d = sess:get("dock")
    if not d then return nil end
    if d.present == false then return nil end
    if not d.x or not d.y or not d.w or not d.h then return nil end
    return { x = d.x, y = d.y, w = d.w, h = d.h,
             edge = d.edge, monitor = d.monitor }
end

local function read_dock_geo_file()
    local f = io.open(DOCK_GEO_FILE, "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    if not line then return nil end
    local x, y, w, h = line:match("(%d+)%s+(%d+)%s+(%d+)%s+(%d+)")
    if not x then return nil end
    return { x = tonumber(x), y = tonumber(y),
             w = tonumber(w), h = tonumber(h) }
end

local function read_dock_geo()
    return read_dock_geo_session() or read_dock_geo_file()
end

-- Resuelve posicion segun cfg.launcher.anchor.
--   dock           -> encima del dock (default)
--   monitor-center -> centrado en monitor
--   monitor-top    -> arriba del monitor, centrado H
--   cursor         -> sobre el puntero
--   free           -> cfg.launcher.pos = {x,y} desde monitor
local function resolve_anchor(cfg)
    local anchor = cfg.launcher.anchor or "dock"
    local gap    = cfg.launcher.gap or 8

    if anchor == "dock" then
        local g = read_dock_geo()
        if g then
            local edge = g.edge or "bottom"
            if edge == "bottom" then
                -- Barra abajo: launcher encima.
                local x = g.x + math.floor((g.w - cur_w) / 2)
                local y = g.y - cur_h - gap
                if y < 0 then y = 0 end
                return x, y
            elseif edge == "top" then
                -- Barra arriba: launcher debajo.
                local x = g.x + math.floor((g.w - cur_w) / 2)
                local y = g.y + g.h + gap
                return x, y
            elseif edge == "left" then
                -- Barra a la izquierda: launcher a la derecha,
                -- centrado vertical.
                local x = g.x + g.w + gap
                local y = g.y + math.floor((g.h - cur_h) / 2)
                if y < 0 then y = 0 end
                return x, y
            elseif edge == "right" then
                -- Barra a la derecha: launcher a la izquierda,
                -- centrado vertical.
                local x = g.x - cur_w - gap
                local y = g.y + math.floor((g.h - cur_h) / 2)
                if y < 0 then y = 0 end
                return x, y
            end
            -- edge desconocido: caer a monitor-center.
        end
        anchor = "monitor-center"
    end

    -- Resolución del monitor:
    --   1. Si hay dock publicado, usar SU monitor (coherencia con
    --      "el launcher vive donde vive la barra").
    --   2. Si no, cfg.launcher.monitor o "cursor" como fallback.
    local mon = nil
    do
        local g = read_dock_geo()
        if g and g.monitor and g.monitor ~= "" then
            for _, s in ipairs(screens.list()) do
                if s.name == g.monitor then mon = s; break end
            end
        end
    end
    if not mon then
        mon = resolve_monitor(cfg.launcher.monitor or "cursor")
    end
    if not mon then return nil end

    if anchor == "monitor-center" then
        return mon.x + math.floor((mon.w - cur_w) / 2),
               mon.y + math.floor((mon.h - cur_h) / 2)
    elseif anchor == "monitor-top" then
        return mon.x + math.floor((mon.w - cur_w) / 2),
               mon.y + gap
    elseif anchor == "cursor" then
        local cx, cy = xcb.query_pointer(srv.conn)
        if not cx then return nil end
        local mcur = screens.at(cx, cy) or mon
        local x = mcur.x + math.floor((mcur.w - cur_w) / 2)
        local y = cy - cur_h - gap
        if y < mcur.y then y = mcur.y + gap end
        return x, y
    elseif anchor == "monitor-bottom-right"
        or anchor == "monitor-bottom-left"
        or anchor == "monitor-top-right"
        or anchor == "monitor-top-left" then
        local margin = cfg.launcher.margin or 12
        local x, y
        if anchor:find("right") then
            x = mon.x + mon.w - cur_w - margin
        else
            x = mon.x + margin
        end
        if anchor:find("bottom") then
            y = mon.y + mon.h - cur_h - margin
        else
            y = mon.y + margin
        end
        return x, y
    elseif anchor == "start" then
        -- Anclaje al botón start de la barra. Requiere que la barra
        -- haya publicado su posición en session.start.
        local s = sess:get("start")
        local g = read_dock_geo()
        if not s or not s.x then
            -- Sin start publicado: caer a "dock".
            return resolve_anchor({ launcher = { anchor = "dock",
                                                gap = gap } })
        end
        -- Determinar el monitor del dock (donde vive el start).
        local mon_start = nil
        if g and g.monitor and g.monitor ~= "" then
            for _, sc in ipairs(screens.list()) do
                if sc.name == g.monitor then mon_start = sc; break end
            end
        end
        if not mon_start then
            mon_start = resolve_monitor(cfg.launcher.monitor or "cursor")
        end
        -- Eje X: alineado al borde izquierdo del botón.
        local x = s.x
        -- Clamp para no salirse del monitor por la derecha.
        if mon_start then
            local max_x = mon_start.x + mon_start.w - cur_w - 12
            if x > max_x then x = max_x end
            if x < mon_start.x + 12 then x = mon_start.x + 12 end
        end
        -- Eje Y: depende del edge del dock.
        local y
        local edge = g and g.edge or "top"
        if edge == "bottom" then
            y = (g and g.y or 0) - cur_h - gap
        else
            -- top (default) o unknown: debajo del dock.
            y = (g and (g.y + g.h) or 0) + gap
        end
        if y < 0 then y = 0 end
        return x, y
    elseif anchor == "free" then
        local pos = cfg.launcher.pos or { x = 0, y = 0 }
        return mon.x + (pos.x or 0), mon.y + (pos.y or 0)
    end
    return nil
end

local function compute_position()
    return resolve_anchor(config.get())
end

-- Publica el estado de apertura. Idempotente respecto al canal.
local function publish_open(is_open, x, y)
    local v = { open = is_open }
    if is_open then
        v.x = x or (win and win.x)
        v.y = y or (win and win.y)
        v.w = cur_w
        v.h = cur_h
    end
    sess:set("launcher", v)
end

local function ensure_window()
    local cfg = config.get()
    -- Re-resolver tamano desde config (puede haber cambiado).
    cur_w = (cfg.launcher.size and cfg.launcher.size.w) or W_LAUNCHER
    cur_h = (cfg.launcher.size and cfg.launcher.size.h) or H_LAUNCHER

    local x, y = compute_position()
    if win and not win.destroyed then
        if x and y then win:move(x, y) end
        return win
    end
    local opts = {
        kind = "menu",
        title = "lane-launcher",
        width  = cur_w,
        height = cur_h,
        disable_q_close = true,
        backing_store = 2,
        on_draw = function(cr, cw, ch)
            local bg  = T.bg_rgb
            local bcg = T.bg_card_rgb
            if not bg or not bcg then
                cairo.set_rgb(cr, 0.04, 0.05, 0.08)
                cairo.paint(cr)
                return
            end
            cairo.set_rgb(cr, bg[1], bg[2], bg[3])
            cairo.rounded_rect(cr, 0, 0, cw, ch, 14)
            cairo.fill(cr)
            cairo.set_rgb(cr, bcg[1], bcg[2], bcg[3])
            cairo.rounded_rect(cr, 2, 2, cw - 4, ch - 4, 12)
            cairo.fill(cr)
        end,
        on_focus_in = function()
            if tab and tab.focus then tab.focus() end
        end,
        on_close = function()
            os.remove(LOCK_FILE)
            publish_open(false)
        end,
    }
    if x then opts.x = x; opts.y = y
    else opts.x = "cursor-screen"; opts.y = "cursor-screen" end
    win = Window.new(srv, opts)
    win_handle = xanim.attach {
        srv = srv, win = win,
        w = cur_w, h = cur_h,
        radius = RADIUS, ms = ANIM_MS,
    }
    return win
end

local function do_show()
    if launcher_is_open() then return end
    ensure_window()

    if not win.root then
        local launcher_mod = require("tab")
        tab = launcher_mod.new(srv, T)
        win:set_root(tab.widget)
        tab.start()
        win:damage_all()
        win:draw()
        if win.cr and win.image_surface then
            cairo.save(win.cr)
            cairo.set_operator(win.cr, cairo.OPERATOR.SOURCE)
            cairo.set_source_surface(win.cr, win.image_surface, 0, 0)
            cairo.paint(win.cr)
            cairo.restore(win.cr)
            cairo.flush_surface(win.surface)
        end
    end

    win:set_input_focus()
    if tab and tab.focus then tab.focus() end

    local lf = io.open(LOCK_FILE, "w")
    if lf then lf:write("1\n"); lf:close() end
    publish_open(true, win.x, win.y)

    win_handle:show()
    log.info("launcher", "mostrado")
end

local function do_hide()
    os.remove(LOCK_FILE)
    publish_open(false)

    if not win_handle or not win_handle:visible() then return end
    if not win or win.destroyed then
        win_handle:reset()
        return
    end
    log.info("launcher", "ocultando")
    pcall(function() win:restore_input_focus() end)
    win_handle:hide()
end

local function do_toggle()
    if launcher_is_open() then
        local x, y = compute_position()
        if x and win and not win.destroyed then
            local moved = (win.x ~= x or win.y ~= y)
            if moved then
                log.info("launcher", "reposicionando")
                do_hide()
                local tm
                tm = srv:add_timer(50, function()
                    tm:cancel()
                    do_show()
                end)
                return
            end
        end
        do_hide()
    else
        do_show()
    end
end

-- Hot reload de paleta.
theme.watch(function()
    if not tab then return end
    log.info("launcher", "rebuild por cambio de paleta")
    do_hide()
    local tm
    tm = srv:add_timer(80, function()
        tm:cancel()
        do_show()
    end)
end)

local reload = require("lib.reload")
reload.install(srv, function()
    log.info("launcher", "SIGUSR1: rebuild cross-process")
    theme.reload_in_place(T)
    if tab then
        do_hide()
        local tm
        tm = srv:add_timer(80, function()
            tm:cancel()
            do_show()
        end)
    end
end)

-- Cambio de desktop.lua: destruir la ventana para que el proximo
-- show la recree con nuevo size/anchor. Si estaba visible, hide
-- primero para la animacion de salida.
config.watch(srv, function(cfg)
    log.info("launcher", "config cambio, descartando ventana")
    if win and not win.destroyed then
        do_hide()
        local tm
        tm = srv:add_timer(80, function()
            tm:cancel()
            if win and not win.destroyed then
                win:close("config")
                win = nil
                win_handle = nil
                tab = nil
            end
        end)
    end
end)

srv:watch_trigger(TRIGGER, function(cmd)
    log.info("launcher", "trigger: %s", cmd)
    if cmd == "toggle" or cmd == "" then
        do_toggle()
    elseif cmd == "show" then
        do_show()
    elseif cmd == "hide" then
        do_hide()
    elseif cmd == "quit" then
        do_hide()
        srv:stop()
    else
        log.warn("launcher", "comando desconocido: %s", cmd)
    end
end)

-- Seguimiento del dock mientras el launcher esta visible.
-- Solo si anchor == "dock" y follow_dock == true.
local function watch_dock_position()
    if not win_handle or not win_handle:visible() then return end
    if not win or win.destroyed then return end
    local cfg = config.get()
    if cfg.launcher.anchor ~= "dock" then return end
    if cfg.launcher.follow_dock == false then return end
    if cfg.coupling and cfg.coupling.dock_move_reanchors_launcher == false then return end
    local x, y = compute_position()
    if not x or not y then return end
    if win.x ~= x or win.y ~= y then
        log.info("launcher", "siguiendo al dock: (%d,%d) -> (%d,%d)",
            win.x, win.y, x, y)
        win:move(x, y)
        publish_open(true, x, y)
    end
end

srv:add_timer(250, watch_dock_position)

-- Scope "launcher" existe desde el arranque, con open=false.
publish_open(false)

log.info("launcher", "daemon listo. trigger: %s", TRIGGER)
srv:run()
sess:clear("launcher")
sess:close()
log.info("launcher", "adios")
