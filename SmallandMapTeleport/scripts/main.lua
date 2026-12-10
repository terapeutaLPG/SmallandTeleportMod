-- SmallandMapTeleport v2 (UE4SS Lua) - tylko świat solo.
-- Rdzeń teleportu + konsola + skróty + pływający panel UMG (bez ImGui / bez .pak).
--
-- Skróty:
--   F6  - szybki zapis pozycji
--   F7  - powrót do szybkiego zapisu
--   F8  - cofnij ostatni teleport
--   F9  - otwórz/zamknij panel Teleportacja
--
-- Konsola gry (~), wymaga ConsoleEnablerMod w UE4SS:
--   tphelp | tplist | tpsave <nazwa> | tp <nazwa|nr> | tpdel <nazwa|nr>
--   tpxyz X Y Z | tpback | tppos | tppins | tppin [nr]

local PREFIX = "[SmallandMapTeleport]"
local FORMAT_VERSION = "SMT1"
local Z_OFFSET = 15.0
local PANEL_W, PANEL_H = 360, 460
local PANEL_OFFSET = 24
local MAX_LIST_ROWS = 8
local POLL_MS = 33

local UEHelpers = nil
pcall(function() UEHelpers = require("UEHelpers") end)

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
local last_origin = nil
local operation_pending = false

local panel_open = false
local selected_index = 0
local selected_pin_index = 0
local panel_status = ""
local panel_widget = nil
local name_edit = nil
local status_label = nil
local list_host = nil
local pin_list_host = nil
local uid_counter = 0
local poll_running = false
local previous_show_cursor = false
local base_controls = {}
local row_controls = {}
local map_pins = {}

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

local function next_uid(prefix)
    uid_counter = uid_counter + 1
    return string.format("%s_%d", prefix, uid_counter)
end

local function ftext(value)
    local ok, text = pcall(function() return FText(tostring(value or "")) end)
    if ok then return text end
    return tostring(value or "")
end

local function set_text(widget, value)
    if widget == nil then return end
    pcall(function() widget:SetText(ftext(value)) end)
end

local function read_edit_text(edit)
    if not is_valid(edit) then return "" end
    local ok, text = pcall(function()
        local t = edit:GetText()
        if type(t) == "string" then return t end
        if t ~= nil and t.ToString ~= nil then return t:ToString() end
        return tostring(t)
    end)
    if ok and text ~= nil then return tostring(text) end
    return ""
end

local function color(r, g, b, a)
    return { R = r, G = g, B = b, A = a or 1.0 }
end

local function slate_color(r, g, b, a)
    return { SpecifiedColor = color(r, g, b, a), ColorUseRule = 0 }
end

---------------------------------------------------------------------------
-- Zapis / odczyt punktów (SMT1 + TSV)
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
    local world = nil
    pcall(function()
        world = pawn:GetWorld()
        if is_valid(world) then world_id = world:GetFullName() end
    end)
    return { controller = controller, pawn = pawn, world_id = world_id, world = world }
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

local function teleport(ctx, destination)
    local pawn = ctx.pawn
    local origin = read_location(pawn)
    local target = { X = destination.X, Y = destination.Y, Z = destination.Z + Z_OFFSET }
    local rotation = read_rotation(pawn)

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

---------------------------------------------------------------------------
-- Pinezki z mapy (heurystyka klas/właściwości — bez wymaganego .pak)
---------------------------------------------------------------------------
local PIN_CLASS_HINTS = {
    "MapPin", "MapMarker", "CustomPin", "UserPin", "Waypoint", "WorldMapPin",
    "PlayerMapPin", "MapIcon", "POIMarker", "PointOfInterest", "WorldMarker",
    "MarkerActor", "MapPoint", "CustomMarker", "UserMarker",
}

local PIN_NAME_TERMS = {
    "mappin", "map_pin", "mapmarker", "map_marker", "custompin", "userpin",
    "waypoint", "worldmarker", "playermarker", "markeronmap", "poimarker",
}

local function full_name(object)
    if not is_valid(object) then return "" end
    local ok, name = pcall(function() return object:GetFullName() end)
    return ok and tostring(name) or ""
end

local function name_looks_like_pin(name)
    local lower = tostring(name or ""):lower()
    for _, term in ipairs(PIN_NAME_TERMS) do
        if lower:find(term, 1, true) then return true end
    end
    if lower:find("pin", 1, true)
        and not lower:find("spin", 1, true)
        and not lower:find("pink", 1, true)
        and not lower:find("spine", 1, true)
        and not lower:find("painting", 1, true) then
        return true
    end
    return lower:find("marker", 1, true) ~= nil
end

local function as_xyz(value)
    if value == nil then return nil end
    local ok, x, y, z = pcall(function()
        if type(value) == "table" then
            return value.X or value.x, value.Y or value.y, value.Z or value.z
        end
        return value.X, value.Y, value.Z
    end)
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return { X = x, Y = y, Z = z }
    end
    return nil
end

local function read_object_xyz(object)
    if not is_valid(object) then return nil end

    local ok, loc = pcall(function() return object:K2_GetActorLocation() end)
    local xyz = ok and as_xyz(loc) or nil
    if xyz ~= nil then return xyz end

    for _, field in ipairs({
        "Location", "WorldLocation", "Coordinates", "Position", "MarkerLocation",
        "PinLocation", "TargetLocation", "CachedLocation", "WorldPosition",
    }) do
        local vok, value = pcall(function() return object[field] end)
        xyz = vok and as_xyz(value) or nil
        if xyz ~= nil then return xyz end
    end

    ok, loc = pcall(function() return object:GetActorLocation() end)
    return ok and as_xyz(loc) or nil
end

local function collect_map_pins()
    local found = {}
    local seen = {}

    local function consider(object, source)
        if not is_valid(object) then return end
        local name = full_name(object)
        if name == "" or seen[name] then return end
        if name:find("Default__", 1, true) then return end
        if not name_looks_like_pin(name) and source ~= "hint" then return end
        local xyz = read_object_xyz(object)
        if xyz == nil then return end
        if xyz.X == 0 and xyz.Y == 0 and xyz.Z == 0 then return end
        seen[name] = true
        table.insert(found, {
            name = name:match("([^%s]+)$") or name,
            full = name,
            X = xyz.X, Y = xyz.Y, Z = xyz.Z,
        })
    end

    for _, hint in ipairs(PIN_CLASS_HINTS) do
        local ok, list = pcall(function() return FindAllOf(hint) end)
        if ok and type(list) == "table" then
            for _, object in ipairs(list) do
                consider(object, "hint")
            end
        end
    end

    local ok_actors, actors = pcall(function() return FindAllOf("Actor") end)
    if ok_actors and type(actors) == "table" then
        for _, object in ipairs(actors) do
            consider(object, "scan")
        end
    end

    table.sort(found, function(a, b)
        return tostring(a.name) < tostring(b.name)
    end)
    map_pins = found
    return found
end

local function cmd_list_pins()
    local pins = collect_map_pins()
    if #pins == 0 then
        return { "Brak wykrytych pinezek mapy. Postaw pinezkę, zamknij mapę i spróbuj ponownie (tppins)." }
    end
    local lines = { string.format("Wykryte pinezki (%d):", #pins) }
    for index, pin in ipairs(pins) do
        table.insert(lines, string.format("  %d. %s  (%.0f, %.0f, %.0f)", index, pin.name, pin.X, pin.Y, pin.Z))
    end
    return lines
end

local function cmd_tp_pin(query)
    local pins = collect_map_pins()
    if #pins == 0 then
        return "Brak wykrytych pinezek. Postaw pinezkę na mapie, zamknij mapę i użyj tppin / tppins."
    end
    local index = tonumber(trim(query))
    if index == nil then
        if #pins == 1 then
            index = 1
        elseif selected_pin_index >= 1 and selected_pin_index <= #pins then
            index = selected_pin_index
        else
            return "Wiele pinezek — użyj: tppin <nr>  (lista: tppins)"
        end
    end
    local pin = pins[index]
    if pin == nil then return "Nie ma pinezki nr " .. tostring(index) end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local _, message = teleport(ctx, pin)
    return string.format("Pinezka #%d %s -> %s", index, pin.name, message)
end

local HELP = {
    "SmallandMapTeleport - komendy:",
    "  tplist | tpsave <nazwa> | tp <nazwa|nr> | tpdel <nazwa|nr>",
    "  tpxyz X Y Z | tpback | tppos | tppins | tppin [nr]",
    "  Skróty: F6 zapis szybki, F7 powrót, F8 cofnij teleport, F9 panel",
}

---------------------------------------------------------------------------
-- Konsola gry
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
console("tppins", function() return cmd_list_pins() end)
console("tppin", cmd_tp_pin)

---------------------------------------------------------------------------
-- Skróty klawiszowe (callback nie jest w game thread)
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
-- Panel UMG budowany w Lua (UE4SS 3.0.1 nie ma RegisterDrawImGui)
---------------------------------------------------------------------------
local function set_panel_status(message)
    panel_status = tostring(message or "")
    set_text(status_label, panel_status)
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

local function find_class(path)
    local cls = StaticFindObject(path)
    if not is_valid(cls) then return nil end
    return cls
end

local function construct(class_path, outer, name)
    local cls = find_class(class_path)
    if cls == nil or not is_valid(outer) then return nil end
    local ok, obj = pcall(function()
        return StaticConstructObject(cls, outer, FName(name))
    end)
    if ok and is_valid(obj) then return obj end
    return nil
end

local function style_text(block, size, col)
    if block == nil then return end
    pcall(function()
        if block.Font ~= nil then block.Font.Size = size or 14 end
        block:SetColorAndOpacity(slate_color(col.R, col.G, col.B, col.A))
    end)
end

local function add_vbox(parent, child, pad_bottom)
    if parent == nil or child == nil then return nil end
    local slot = nil
    pcall(function() slot = parent:AddChildToVerticalBox(child) end)
    if slot ~= nil then
        pcall(function()
            slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = pad_bottom or 6 })
            slot:SetSize({ SizeRule = 0, Value = 0.0 })
        end)
    end
    return slot
end

local function add_hbox(parent, child, pad_right)
    if parent == nil or child == nil then return nil end
    local slot = nil
    pcall(function() slot = parent:AddChildToHorizontalBox(child) end)
    if slot ~= nil then
        pcall(function()
            slot:SetPadding({ Left = 0, Top = 0, Right = pad_right or 6, Bottom = 0 })
            slot:SetVerticalAlignment(2)
        end)
    end
    return slot
end

local function make_label(outer, name, text, size, col)
    local block = construct("/Script/UMG.TextBlock", outer, name)
    style_text(block, size or 14, col or color(0.92, 0.94, 0.96, 1))
    set_text(block, text)
    pcall(function() block:SetAutoWrapText(true) end)
    return block
end

local function make_button(outer, name, caption, bg)
    local button = construct("/Script/UMG.Button", outer, name)
    local label = construct("/Script/UMG.TextBlock", button, name .. "_L")
    style_text(label, 13, color(1, 1, 1, 1))
    set_text(label, caption)
    pcall(function()
        button:SetContent(label)
        button:SetBackgroundColor(bg or color(0.18, 0.42, 0.86, 0.95))
        if button.SetClickMethod ~= nil then button:SetClickMethod(1) end
        if button.SetTouchMethod ~= nil then button:SetTouchMethod(1) end
    end)
    return button, label
end

local function clear_children(panel)
    if not is_valid(panel) then return end
    pcall(function()
        local n = panel:GetChildrenCount()
        for i = n - 1, 0, -1 do
            local child = panel:GetChildAt(i)
            if is_valid(child) then child:RemoveFromParent() end
        end
    end)
end

local function widget_is_down(widget)
    if not is_valid(widget) then return false end
    local ok, pressed = pcall(function() return widget:IsPressed() end)
    if ok and (pressed == true or pressed == 1) then return true end
    ok, pressed = pcall(function() return widget:HasMouseCapture() end)
    return ok and (pressed == true or pressed == 1)
end

local function register_click(button, on_click, into)
    if not is_valid(button) or type(on_click) ~= "function" then return end
    table.insert(into or base_controls, { widget = button, was = false, on_click = on_click })
end

local refresh_point_rows
local refresh_pin_rows

local function rebuild_row_controls()
    row_controls = {}
    refresh_point_rows()
    refresh_pin_rows()
end

local function panel_save()
    local name = read_edit_text(name_edit)
    queue_panel_action("Panel/zapisz", function()
        local message = cmd_save(name)
        rebuild_row_controls()
        return message
    end)
end

local function panel_teleport()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Panel/teleport: zaznacz punkt na liście")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/teleport", function()
        return cmd_tp(tostring(index))
    end)
end

local function panel_delete()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Panel/usuń: zaznacz punkt na liście")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/usuń", function()
        local message = cmd_delete(tostring(index))
        if selected_index > #points then selected_index = #points end
        rebuild_row_controls()
        return message
    end)
end

local function panel_refresh_pins()
    queue_panel_action("Panel/pinezki", function()
        local pins = collect_map_pins()
        rebuild_row_controls()
        if #pins == 0 then
            return "Brak pinezek — postaw na mapie, zamknij mapę i odśwież"
        end
        return string.format("Wykryto %d pinezek", #pins)
    end)
end

local function panel_tp_pin()
    queue_panel_action("Panel/tppin", function()
        local message = cmd_tp_pin(tostring(selected_pin_index > 0 and selected_pin_index or ""))
        rebuild_row_controls()
        return message
    end)
end

refresh_point_rows = function()
    clear_children(list_host)
    if not is_valid(list_host) then return end
    if #points == 0 then
        add_vbox(list_host, make_label(list_host, next_uid("empty"), "Brak punktów. Zapisz pozycję powyżej.", 12, color(0.7, 0.72, 0.75, 1)), 2)
        return
    end
    local start = 1
    if #points > MAX_LIST_ROWS and selected_index > MAX_LIST_ROWS then
        start = selected_index - MAX_LIST_ROWS + 1
    end
    local finish = math.min(#points, start + MAX_LIST_ROWS - 1)
    for index = start, finish do
        local p = points[index]
        local selected = selected_index == index
        local caption = string.format("%s%d. %s (%.0f, %.0f, %.0f)",
            selected and "> " or "", index, p.name, p.X, p.Y, p.Z)
        local bg = selected and color(0.18, 0.42, 0.86, 0.95) or color(0.16, 0.18, 0.22, 0.95)
        local btn = make_button(list_host, next_uid("row"), caption, bg)
        add_vbox(list_host, btn, 3)
        local captured = index
        register_click(btn, function()
            selected_index = captured
            rebuild_row_controls()
            set_panel_status(string.format("Zaznaczono #%d %s", captured, points[captured].name))
        end, row_controls)
    end
end

refresh_pin_rows = function()
    clear_children(pin_list_host)
    if not is_valid(pin_list_host) then return end
    if #map_pins == 0 then
        add_vbox(pin_list_host, make_label(pin_list_host, next_uid("nopin"),
            "Brak pinezek (Odśwież po postawieniu na mapie).", 11, color(0.7, 0.72, 0.75, 1)), 2)
        return
    end
    local finish = math.min(#map_pins, MAX_LIST_ROWS)
    for index = 1, finish do
        local pin = map_pins[index]
        local selected = selected_pin_index == index
        local caption = string.format("%sP%d. %s (%.0f, %.0f, %.0f)",
            selected and "> " or "", index, pin.name, pin.X, pin.Y, pin.Z)
        local bg = selected and color(0.20, 0.55, 0.35, 0.95) or color(0.14, 0.20, 0.16, 0.95)
        local btn = make_button(pin_list_host, next_uid("pin"), caption, bg)
        add_vbox(pin_list_host, btn, 3)
        local captured = index
        register_click(btn, function()
            selected_pin_index = captured
            rebuild_row_controls()
            set_panel_status(string.format("Zaznaczono pinezkę #%d", captured))
        end, row_controls)
    end
end

local function set_input_mode(ui_only, widget)
    local ctx = select(1, get_context())
    if ctx == nil or not is_valid(ctx.controller) then return end
    local pc = ctx.controller
    local wbl = find_class("/Script/UMG.Default__WidgetBlueprintLibrary")
    if ui_only then
        pcall(function() previous_show_cursor = pc.bShowMouseCursor == true end)
        pcall(function() pc.bShowMouseCursor = true end)
        if is_valid(wbl) then
            local ok = pcall(function() wbl:SetInputMode_UIOnlyEx(pc, widget, 0, true) end)
            if not ok then pcall(function() wbl:SetInputMode_GameAndUIEx(pc, widget, 0, false, true) end) end
        end
    else
        if is_valid(wbl) then
            pcall(function() wbl:SetInputMode_GameOnly(pc, true) end)
        end
        pcall(function() pc.bShowMouseCursor = previous_show_cursor end)
    end
end

local function destroy_panel()
    panel_open = false
    base_controls = {}
    row_controls = {}
    if is_valid(panel_widget) then
        pcall(function() panel_widget:RemoveFromParent() end)
    end
    panel_widget, name_edit, status_label, list_host, pin_list_host = nil, nil, nil, nil, nil
    set_input_mode(false, nil)
end

local function poll_control_list(list)
    for _, ctrl in ipairs(list) do
        local down = widget_is_down(ctrl.widget)
        if down and not ctrl.was then
            ctrl.was = true
            local ok, err = xpcall(ctrl.on_click, debug.traceback)
            if not ok then set_panel_status("Błąd UI: " .. tostring(err)) end
        elseif not down then
            ctrl.was = false
        end
    end
end

local function poll_clicks()
    if not panel_open then
        poll_running = false
        return false
    end
    poll_control_list(base_controls)
    poll_control_list(row_controls)
    return true
end

local function ensure_poll()
    if poll_running then return end
    poll_running = true
    if LoopAsync ~= nil then
        LoopAsync(POLL_MS, function()
            local ok, cont = pcall(poll_clicks)
            if not ok then
                poll_running = false
                return false
            end
            if not cont then poll_running = false end
            return cont == true
        end)
    else
        local function tick()
            if not poll_clicks() then return end
            ExecuteWithDelay(POLL_MS, function()
                ExecuteInGameThread(tick)
            end)
        end
        ExecuteInGameThread(tick)
    end
end

local function build_panel()
    destroy_panel()
    local ctx, err = get_context()
    if ctx == nil then
        log("panel: " .. tostring(err))
        return false
    end

    local outer = ctx.world
    if not is_valid(outer) then
        pcall(function()
            if UEHelpers ~= nil and UEHelpers.GetGameInstance ~= nil then
                outer = UEHelpers.GetGameInstance()
            end
        end)
    end
    if not is_valid(outer) then
        log("panel: brak World/GameInstance do budowy UI")
        return false
    end

    local widget = nil
    local wbl = find_class("/Script/UMG.Default__WidgetBlueprintLibrary")
    local user_widget_class = find_class("/Script/UMG.UserWidget")
    if is_valid(wbl) and is_valid(user_widget_class) then
        pcall(function()
            widget = wbl:Create(ctx.world or outer, user_widget_class, ctx.controller)
        end)
    end
    if not is_valid(widget) then
        widget = construct("/Script/UMG.UserWidget", outer, next_uid("SMTPanel"))
    end
    if not is_valid(widget) then
        log("panel: nie udało się utworzyć UserWidget")
        return false
    end

    local tree = widget.WidgetTree
    if not is_valid(tree) then
        tree = construct("/Script/UMG.WidgetTree", widget, next_uid("Tree"))
        widget.WidgetTree = tree
    end
    if not is_valid(tree) then
        log("panel: brak WidgetTree")
        return false
    end

    local canvas = construct("/Script/UMG.CanvasPanel", tree, next_uid("Canvas"))
    tree.RootWidget = canvas

    local border = construct("/Script/UMG.Border", canvas, next_uid("Border"))
    pcall(function()
        border:SetBrushColor(color(0.07, 0.08, 0.11, 0.88))
        border:SetPadding({ Left = 12, Top = 10, Right = 12, Bottom = 10 })
    end)
    local slot = nil
    pcall(function() slot = canvas:AddChildToCanvas(border) end)
    if slot ~= nil then
        pcall(function()
            slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
            slot:SetAlignment({ X = 0, Y = 0 })
            slot:SetPosition({ X = PANEL_OFFSET, Y = PANEL_OFFSET })
            slot:SetSize({ X = PANEL_W, Y = PANEL_H })
        end)
    end

    local root = construct("/Script/UMG.VerticalBox", border, next_uid("Root"))
    pcall(function() border:SetContent(root) end)

    add_vbox(root, make_label(root, next_uid("title"), "Teleportacja", 18, color(0.95, 0.96, 0.98, 1)), 8)

    local name_row = construct("/Script/UMG.VerticalBox", root, next_uid("NameRow"))
    add_vbox(name_row, make_label(name_row, next_uid("nl"), "Nazwa nowego punktu", 12, color(0.75, 0.78, 0.82, 1)), 2)
    name_edit = construct("/Script/UMG.EditableTextBox", name_row, next_uid("NameEdit"))
    pcall(function()
        name_edit:SetHintText(ftext("Nazwa punktu"))
        name_edit:SetText(ftext(""))
    end)
    add_vbox(name_row, name_edit, 4)
    add_vbox(root, name_row, 6)

    local save_btn = make_button(root, next_uid("Save"), "Zapisz obecną pozycję", color(0.18, 0.42, 0.86, 0.95))
    add_vbox(root, save_btn, 8)
    register_click(save_btn, panel_save)

    add_vbox(root, make_label(root, next_uid("pl"), "Punkty zapisane", 13, color(0.85, 0.88, 0.92, 1)), 4)
    list_host = construct("/Script/UMG.VerticalBox", root, next_uid("List"))
    add_vbox(root, list_host, 6)

    local actions = construct("/Script/UMG.HorizontalBox", root, next_uid("Actions"))
    local tp_btn = make_button(actions, next_uid("TP"), "Teleportuj", color(0.18, 0.55, 0.32, 0.95))
    local del_btn = make_button(actions, next_uid("Del"), "Usuń", color(0.65, 0.22, 0.22, 0.95))
    add_hbox(actions, tp_btn, 8)
    add_hbox(actions, del_btn, 0)
    add_vbox(root, actions, 8)
    register_click(tp_btn, panel_teleport)
    register_click(del_btn, panel_delete)

    add_vbox(root, make_label(root, next_uid("pins"), "Pinezki z mapy", 13, color(0.85, 0.88, 0.92, 1)), 4)
    pin_list_host = construct("/Script/UMG.VerticalBox", root, next_uid("PinList"))
    add_vbox(root, pin_list_host, 4)

    local pin_actions = construct("/Script/UMG.HorizontalBox", root, next_uid("PinActions"))
    local refresh_btn = make_button(pin_actions, next_uid("PinRef"), "Odśwież", color(0.25, 0.35, 0.45, 0.95))
    local pin_tp_btn = make_button(pin_actions, next_uid("PinTP"), "Teleportuj do pinezki", color(0.20, 0.55, 0.35, 0.95))
    add_hbox(pin_actions, refresh_btn, 8)
    add_hbox(pin_actions, pin_tp_btn, 0)
    add_vbox(root, pin_actions, 8)
    register_click(refresh_btn, panel_refresh_pins)
    register_click(pin_tp_btn, panel_tp_pin)

    status_label = make_label(root, next_uid("Status"), panel_status ~= "" and panel_status or "Status: F9 zamyka panel", 11, color(0.78, 0.82, 0.70, 1))
    add_vbox(root, status_label, 0)

    pcall(function() widget:AddToViewport(10000) end)
    panel_widget = widget
    panel_open = true
    set_input_mode(true, widget)
    collect_map_pins()
    rebuild_row_controls()
    ensure_poll()
    log("panel UMG: otwarty")
    return true
end

local function toggle_panel()
    ExecuteInGameThread(function()
        local ok, err = xpcall(function()
            if panel_open then
                destroy_panel()
                log("panel UMG: zamknięty")
            else
                if not build_panel() then
                    set_panel_status("Nie udało się otworzyć panelu UMG")
                end
            end
        end, debug.traceback)
        if not ok then
            log("panel błąd: " .. tostring(err))
            destroy_panel()
        end
    end)
end

RegisterKeyBind(Key.F9, toggle_panel)

load_points()
log("załadowano v2 (panel UMG); MOD_DIR=" .. MOD_DIR .. "; wpisz tphelp; F9 = panel")
