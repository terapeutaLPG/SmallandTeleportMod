-- SmallandMapTeleport v2 (UE4SS Lua) - tylko świat solo.
-- Uproszczony rdzeń teleportu + "panel" w konsoli gry + skróty klawiszowe.
--
-- Skróty:
--   F6  - szybki zapis pozycji
--   F7  - powrót do szybkiego zapisu
--   F8  - cofnij ostatni teleport (wróć tam, gdzie stałeś przed nim)
--   F9  - otwórz/zamknij pływający panel ImGui (jeśli API dostępne)
--
-- Konsola gry (~), wymaga ConsoleEnablerMod w UE4SS:
--   tphelp                 - pomoc
--   tplist                 - lista punktów
--   tpsave <nazwa>         - zapisz obecną pozycję
--   tp <nazwa|nr>          - teleport do punktu
--   tpdel <nazwa|nr>       - usuń punkt
--   tpxyz <X> <Y> <Z>      - teleport na współrzędne
--   tpback                 - cofnij ostatni teleport
--   tppos                  - pokaż obecną pozycję

local PREFIX = "[SmallandMapTeleport]"
local FORMAT_VERSION = "SMT1"
local Z_OFFSET = 15.0 -- lekko nad punktem, żeby kapsuła nie utknęła w ziemi
local PANEL_W, PANEL_H = 360, 420
local PANEL_OFFSET = 24

local UEHelpers = nil
pcall(function() UEHelpers = require("UEHelpers") end)

---------------------------------------------------------------------------
-- Ścieżka zapisu: liczona od położenia tego skryptu, a nie od katalogu
-- roboczego gry (stara ścieżka "Mods/..." nie istniała przy ue4ss/Mods).
---------------------------------------------------------------------------
local MOD_DIR = (function()
    local source = ""
    pcall(function() source = debug.getinfo(1, "S").source or "" end)
    source = source:gsub("^@", ""):gsub("\\", "/")
    local dir = source:match("^(.*)/[Ss]cripts/[^/]*$")
    return dir or "ue4ss/Mods/SmallandMapTeleport"
end)()
local SAVE_PATH = MOD_DIR .. "/Saved/points.tsv"

local points = {}
local next_point_id = 1
local quick_position = nil
local last_origin = nil      -- pozycja sprzed ostatniego teleportu (dla F8/tpback)
local cycle_index = 0
local operation_pending = false

local panel_open = false
local selected_index = 0
local name_input = ""
local panel_status = ""
local imgui_available = false

local function log(message)
    print(string.format("%s %s\n", PREFIX, tostring(message)))
end

local function is_valid(object)
    if object == nil then return false end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid == true
end

local function trim(value)
    return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

---------------------------------------------------------------------------
-- Zapis / odczyt punktów (format zgodny ze starą wersją: SMT1 + 6 pól)
---------------------------------------------------------------------------
local function percent_encode(value)
    return (tostring(value):gsub("([^%w%-%._ ])", function(c)
        return string.format("%%%02X", string.byte(c))
    end):gsub(" ", "%%20"))
end

local function percent_decode(value)
    return (tostring(value):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function split_tabs(line)
    local fields = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do table.insert(fields, field) end
    return fields
end

local function load_points()
    points, next_point_id = {}, 1
    local file = io.open(SAVE_PATH, "r")
    if file == nil then
        log("brak pliku punktów (" .. SAVE_PATH .. "), zostanie utworzony przy zapisie")
        return
    end
    if file:read("*l") ~= FORMAT_VERSION then
        file:close()
        log("nieznany format pliku punktów, pomijam")
        return
    end
    for line in file:lines() do
        local f = split_tabs(line)
        local id, x, y, z = tonumber(f[1]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6])
        if #f == 6 and id and x and y and z then
            table.insert(points, {
                id = tostring(id), name = percent_decode(f[2]), world_id = percent_decode(f[3]),
                X = x, Y = y, Z = z,
            })
            if id >= next_point_id then next_point_id = id + 1 end
        end
    end
    file:close()
    log(string.format("wczytano %d punktów z %s", #points, SAVE_PATH))
end

local function persist_points()
    local file, err = io.open(SAVE_PATH, "w")
    if file == nil then
        return false, "Nie można zapisać " .. SAVE_PATH .. " (" .. tostring(err) ..
            "). Sprawdź, czy istnieje folder Saved obok folderu scripts."
    end
    file:write(FORMAT_VERSION, "\n")
    for _, p in ipairs(points) do
        file:write(string.format("%s\t%s\t%s\t%.17g\t%.17g\t%.17g\n",
            p.id, percent_encode(p.name), percent_encode(p.world_id or ""), p.X, p.Y, p.Z))
    end
    file:close()
    return true
end

---------------------------------------------------------------------------
-- Kontekst gracza
---------------------------------------------------------------------------
local function get_context()
    local controller = nil
    if UEHelpers ~= nil and UEHelpers.GetPlayerController ~= nil then
        pcall(function() controller = UEHelpers.GetPlayerController() end)
    end
    if not is_valid(controller) then
        for _, c in ipairs(FindAllOf("PlayerController") or {}) do
            if is_valid(c) then
                local ok, is_local = pcall(function() return c:IsLocalController() end)
                if ok and is_local == true then controller = c break end
            end
        end
    end
    if not is_valid(controller) then
        return nil, "Nie znaleziono PlayerController (czy jesteś już w świecie?)."
    end

    local pawn = nil
    pcall(function() pawn = controller.Pawn end)
    if not is_valid(pawn) then pcall(function() pawn = controller:K2_GetPawn() end) end
    if not is_valid(pawn) then return nil, "Kontroler nie ma postaci (Pawn)." end

    local world_id = ""
    pcall(function()
        local world = pawn:GetWorld()
        if is_valid(world) then world_id = world:GetFullName() end
    end)
    return { controller = controller, pawn = pawn, world_id = world_id }
end

local function read_location(pawn)
    local ok, x, y, z = pcall(function()
        local v = pawn:K2_GetActorLocation()
        return v.X, v.Y, v.Z
    end)
    if not ok or type(x) ~= "number" then return nil, "Nie można odczytać pozycji postaci." end
    return { X = x, Y = y, Z = z }
end

local function read_rotation(pawn)
    local rotation = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }
    pcall(function()
        local r = pawn:K2_GetActorRotation()
        rotation = { Pitch = 0.0, Yaw = r.Yaw, Roll = 0.0 }
    end)
    return rotation
end

---------------------------------------------------------------------------
-- Rdzeń teleportu: K2_TeleportTo, a gdy silnik odmówi -> K2_SetActorLocation
---------------------------------------------------------------------------
local function teleport(ctx, destination)
    local pawn = ctx.pawn
    local origin = read_location(pawn)
    local target = { X = destination.X, Y = destination.Y, Z = destination.Z + Z_OFFSET }
    local rotation = read_rotation(pawn)

    -- wyzeruj prędkość, żeby po teleporcie postać nie "poleciała" dalej
    pcall(function() pawn.CharacterMovement:StopMovementImmediately() end)

    local method = "K2_TeleportTo"
    local ok, result = pcall(function() return pawn:K2_TeleportTo(target, rotation) end)
    if not ok or result == false then
        log("K2_TeleportTo odrzucone (" .. tostring(result) .. "), próbuję K2_SetActorLocation")
        method = "K2_SetActorLocation"
        local hit = {}
        local ok2, err2 = pcall(function() return pawn:K2_SetActorLocation(target, false, hit, true) end)
        if not ok2 then return false, "Teleport nieudany: " .. tostring(err2) end
    end

    pcall(function() pawn.CharacterMovement:StopMovementImmediately() end)

    if origin ~= nil then last_origin = origin end
    local now = read_location(pawn)
    if now == nil then return true, "Teleport wykonany (" .. method .. ")." end
    local dx, dy = now.X - target.X, now.Y - target.Y
    local text = string.format("Teleport (%s): %.0f, %.0f, %.0f", method, now.X, now.Y, now.Z)
    if dx * dx + dy * dy > 100.0 * 100.0 then
        text = text .. string.format("  UWAGA: cel był %.0f, %.0f, %.0f - gra mogła cofnąć pozycję",
            target.X, target.Y, target.Z)
    end
    return true, text
end

---------------------------------------------------------------------------
-- Operacje na punktach
---------------------------------------------------------------------------
local function find_point(query)
    query = trim(query)
    if query == "" then return nil end
    local number = tonumber(query)
    if number ~= nil and points[number] ~= nil then return points[number], number end
    local lower = query:lower()
    for index, p in ipairs(points) do
        if p.name:lower() == lower then return p, index end
    end
    for index, p in ipairs(points) do
        if p.name:lower():find(lower, 1, true) then return p, index end
    end
    return nil
end

local function cmd_save(name)
    name = trim(name):gsub("[\r\n\t]", " ")
    if name == "" then name = "Punkt " .. next_point_id end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local loc, lerr = read_location(ctx.pawn)
    if loc == nil then return lerr end
    local point = {
        id = tostring(next_point_id), name = name, world_id = ctx.world_id,
        X = loc.X, Y = loc.Y, Z = loc.Z,
    }
    table.insert(points, point)
    next_point_id = next_point_id + 1
    local ok, perr = persist_points()
    if not ok then
        table.remove(points)
        next_point_id = next_point_id - 1
        return perr
    end
    return string.format("Zapisano #%d \"%s\": %.0f, %.0f, %.0f", #points, name, loc.X, loc.Y, loc.Z)
end

local function cmd_tp(query)
    local point, index = find_point(query)
    if point == nil then return "Nie ma punktu \"" .. tostring(query) .. "\". Wpisz tplist." end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local _, message = teleport(ctx, point)
    return string.format("#%d %s -> %s", index, point.name, message)
end

local function cmd_delete(query)
    local point, index = find_point(query)
    if point == nil then return "Nie ma punktu \"" .. tostring(query) .. "\"." end
    table.remove(points, index)
    local ok, perr = persist_points()
    if not ok then
        table.insert(points, index, point)
        return perr
    end
    return "Usunięto: " .. point.name
end

local function cmd_list()
    if #points == 0 then return { "Brak zapisanych punktów. Użyj: tpsave <nazwa>" } end
    local lines = { "Zapisane punkty:" }
    for index, p in ipairs(points) do
        table.insert(lines, string.format("  %d. %s  (%.0f, %.0f, %.0f)", index, p.name, p.X, p.Y, p.Z))
    end
    return lines
end

local function cmd_xyz(args)
    local x, y, z = args:match("^%s*(%-?[%d%.]+)[,%s]+(%-?[%d%.]+)[,%s]+(%-?[%d%.]+)")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not (x and y and z) then return "Użycie: tpxyz X Y Z" end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local _, message = teleport(ctx, { X = x, Y = y, Z = z })
    return message
end

local function cmd_back()
    if last_origin == nil then return "Nie ma dokąd wrócić (brak wcześniejszego teleportu)." end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local destination = { X = last_origin.X, Y = last_origin.Y, Z = last_origin.Z - Z_OFFSET }
    local _, message = teleport(ctx, destination)
    return "Powrót -> " .. message
end

local function cmd_pos()
    local ctx, err = get_context()
    if ctx == nil then return err end
    local loc, lerr = read_location(ctx.pawn)
    if loc == nil then return lerr end
    return string.format("Pozycja: %.0f, %.0f, %.0f", loc.X, loc.Y, loc.Z)
end

local HELP = {
    "SmallandMapTeleport - komendy:",
    "  tplist | tpsave <nazwa> | tp <nazwa|nr> | tpdel <nazwa|nr>",
    "  tpxyz X Y Z | tpback | tppos",
    "  Skróty: F6 zapis szybki, F7 powrót, F8 cofnij teleport, F9 panel ImGui",
}

---------------------------------------------------------------------------
-- Konsola gry ("mini panel" bez Unreal Editora)
---------------------------------------------------------------------------
local function output(ar, result)
    local lines = type(result) == "table" and result or { tostring(result) }
    for _, line in ipairs(lines) do
        log(line)
        if ar ~= nil then pcall(function() ar:Log(line) end) end
    end
end

local function args_of(full_command)
    return trim(tostring(full_command or ""):match("^%s*%S+%s*(.*)$") or "")
end

local function console(name, handler)
    if RegisterConsoleCommandHandler == nil then return end
    RegisterConsoleCommandHandler(name, function(full_command, _, ar)
        local ok, result = xpcall(function() return handler(args_of(full_command)) end, debug.traceback)
        output(ar, ok and result or ("Błąd: " .. tostring(result)))
        return true
    end)
end

console("tphelp", function() return HELP end)
console("tplist", function() return cmd_list() end)
console("tpsave", cmd_save)
console("tp", cmd_tp)
console("tpdel", cmd_delete)
console("tpxyz", cmd_xyz)
console("tpback", function() return cmd_back() end)
console("tppos", function() return cmd_pos() end)

---------------------------------------------------------------------------
-- Skróty klawiszowe (callback klawisza nie jest w game thread)
---------------------------------------------------------------------------
local function on_game_thread(label, callback)
    if operation_pending then return end
    operation_pending = true
    ExecuteInGameThread(function()
        local ok, result = xpcall(callback, debug.traceback)
        operation_pending = false
        output(nil, label .. ": " .. (ok and tostring(result) or ("błąd " .. tostring(result))))
    end)
end

RegisterKeyBind(Key.F6, function()
    on_game_thread("F6", function()
        local ctx, err = get_context()
        if ctx == nil then return err end
        local loc, lerr = read_location(ctx.pawn)
        if loc == nil then return lerr end
        quick_position = loc
        return string.format("zapisano %.0f, %.0f, %.0f", loc.X, loc.Y, loc.Z)
    end)
end)

RegisterKeyBind(Key.F7, function()
    on_game_thread("F7", function()
        if quick_position == nil then return "najpierw naciśnij F6" end
        local ctx, err = get_context()
        if ctx == nil then return err end
        local _, message = teleport(ctx, {
            X = quick_position.X, Y = quick_position.Y, Z = quick_position.Z,
        })
        return message
    end)
end)

RegisterKeyBind(Key.F8, function()
    on_game_thread("F8", cmd_back)
end)

---------------------------------------------------------------------------
-- Panel ImGui (opcjonalny — wymaga RegisterDrawImGui + tabeli ImGui w UE4SS)
---------------------------------------------------------------------------
local function set_panel_status(message)
    panel_status = tostring(message or "")
    log(panel_status)
end

local function queue_panel_action(label, callback)
    if operation_pending then return end
    operation_pending = true
    ExecuteInGameThread(function()
        local ok, result = xpcall(callback, debug.traceback)
        operation_pending = false
        local text = ok and tostring(result) or ("błąd " .. tostring(result))
        set_panel_status(label .. ": " .. text)
    end)
end

local function panel_save()
    queue_panel_action("Panel/zapisz", function()
        return cmd_save(name_input)
    end)
end

local function panel_teleport()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Panel/teleport: najpierw zaznacz punkt na liście")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/teleport", function()
        return cmd_tp(tostring(index))
    end)
end

local function panel_delete()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Panel/usuń: najpierw zaznacz punkt na liście")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/usuń", function()
        local message = cmd_delete(tostring(index))
        if selected_index > #points then selected_index = #points end
        if selected_index < 0 then selected_index = 0 end
        return message
    end)
end

local function imgui_call(name, ...)
    if ImGui == nil or type(ImGui[name]) ~= "function" then return false end
    local args = { ... }
    local ok, a, b, c = pcall(function() return ImGui[name](table.unpack(args)) end)
    if not ok then return false end
    return true, a, b, c
end

local function imgui_input_text(label, value)
    value = tostring(value or "")
    local ok, a, b = imgui_call("InputText", label, value, 128)
    if ok then
        if type(a) == "string" then return a end
        if type(a) == "boolean" and type(b) == "string" then return b end
    end
    ok, a, b = imgui_call("InputText", label, value)
    if ok then
        if type(a) == "string" then return a end
        if type(a) == "boolean" and type(b) == "string" then return b end
    end
    return value
end

local function imgui_selectable(label, selected)
    local ok, clicked = imgui_call("Selectable", label, selected == true)
    if ok then return clicked == true end
    ok, clicked = imgui_call("Selectable", label)
    return ok and clicked == true
end

local function imgui_button(label, w, h)
    if w ~= nil then
        local ok, clicked = imgui_call("Button", label, w, h or 0)
        if ok then return clicked == true end
        ok, clicked = imgui_call("Button", label, { w, h or 0 })
        if ok then return clicked == true end
    end
    local ok, clicked = imgui_call("Button", label)
    return ok and clicked == true
end

local function imgui_begin_child(id, height)
    local ok, opened = imgui_call("BeginChild", id, 0, height, true)
    if ok then return opened ~= false end
    ok, opened = imgui_call("BeginChild", id, { 0, height }, true)
    if ok then return opened ~= false end
    ok, opened = imgui_call("BeginChild", id)
    return ok and opened ~= false
end

local function imgui_status_text(text)
    local ok = select(1, imgui_call("TextWrapped", text))
    if ok then return end
    ok = select(1, imgui_call("TextDisabled", text))
    if ok then return end
    imgui_call("Text", text)
end

local function draw_teleport_panel()
    if not panel_open or not imgui_available then return end

    imgui_call("SetNextWindowPos", PANEL_OFFSET, PANEL_OFFSET, 1)
    imgui_call("SetNextWindowPos", { PANEL_OFFSET, PANEL_OFFSET }, 1)
    imgui_call("SetNextWindowSize", PANEL_W, PANEL_H, 1)
    imgui_call("SetNextWindowSize", { PANEL_W, PANEL_H }, 1)
    imgui_call("SetNextWindowBgAlpha", 0.82)

    local began = false
    local ok, visible = imgui_call("Begin", "Teleportacja")
    if ok then
        began = true
        if visible == false then
            imgui_call("End")
            return
        end
    else
        return
    end

    imgui_call("Text", "Teleportacja")
    imgui_call("Separator")

    imgui_call("Text", "Nazwa nowego punktu")
    name_input = imgui_input_text("##smt_name", name_input)

    if imgui_button("Zapisz obecną pozycję", PANEL_W - 32, 0) then
        panel_save()
    end

    imgui_call("Separator")
    imgui_call("Text", string.format("Punkty (%d)", #points))

    if imgui_begin_child("##smt_points", PANEL_H - 210) then
        if #points == 0 then
            imgui_call("Text", "Brak punktów. Zapisz pozycję powyżej.")
        else
            for index, p in ipairs(points) do
                local label = string.format("%d. %s  (%.0f, %.0f, %.0f)", index, p.name, p.X, p.Y, p.Z)
                if imgui_selectable(label, selected_index == index) then
                    selected_index = index
                end
            end
        end
        imgui_call("EndChild")
    end

    local has_selection = selected_index >= 1 and selected_index <= #points
    if has_selection then
        if imgui_button("Teleportuj", 160, 0) then
            panel_teleport()
        end
        imgui_call("SameLine")
        if imgui_button("Usuń", 160, 0) then
            panel_delete()
        end
    else
        imgui_status_text("Zaznacz punkt, aby teleportować lub usunąć")
    end

    imgui_call("Separator")
    if panel_status ~= "" then
        imgui_status_text(panel_status)
    else
        imgui_status_text("Status: brak akcji")
    end

    if began then imgui_call("End") end
end

local function try_register_imgui_panel()
    if type(RegisterDrawImGui) ~= "function" then
        log("ImGui niedostępne (brak RegisterDrawImGui) — panel F9 wyłączony; konsola i F6–F8 bez zmian")
        return false
    end
    if type(ImGui) ~= "table" then
        log("ImGui niedostępne (brak tabeli ImGui) — panel F9 wyłączony; konsola i F6–F8 bez zmian")
        return false
    end
    local ok, err = pcall(function()
        RegisterDrawImGui(draw_teleport_panel)
    end)
    if not ok then
        log("RegisterDrawImGui nieudane (" .. tostring(err) .. ") — panel F9 wyłączony; konsola i F6–F8 bez zmian")
        return false
    end
    imgui_available = true
    log("RegisterDrawImGui OK — panel ImGui aktywny (F9 przełącza widoczność)")
    return true
end

RegisterKeyBind(Key.F9, function()
    if not imgui_available then
        on_game_thread("F9", function()
            if #points == 0 then return "brak zapisanych punktów (tpsave <nazwa>); panel ImGui niedostępny" end
            cycle_index = cycle_index % #points + 1
            return cmd_tp(tostring(cycle_index))
        end)
        return
    end
    panel_open = not panel_open
    log(panel_open and "panel ImGui: otwarty" or "panel ImGui: zamknięty")
end)

load_points()
try_register_imgui_panel()
log("załadowano v2; MOD_DIR=" .. MOD_DIR .. "; wpisz tphelp w konsoli gry")
