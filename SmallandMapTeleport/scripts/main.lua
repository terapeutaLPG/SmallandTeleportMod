-- SmallandMapTeleport v2 (UE4SS Lua) - tylko świat solo.
-- Rdzeń teleportu + konsola + skróty + pływający panel UMG (bez ImGui / bez .pak).
--
-- Skróty:
--   F4  - max zdrowie / jedzenie / stamina (Energy)
--   F6  - szybki zapis pozycji
--   F7  - powrót do szybkiego zapisu
--   F8  - cofnij ostatni teleport
--   F9  - otwórz/zamknij panel Teleportacja
--
-- Konsola gry (~), wymaga ConsoleEnablerMod w UE4SS:
--   tphelp | tplist | tpsave <nazwa> | tp <nazwa|nr> | tpdel <nazwa|nr>
--   tpxyz X Y Z | tpback | tppos | tppins | tppin [nr] | tpmaxstats

local PREFIX = "[SmallandMapTeleport]"
local FORMAT_VERSION = "SMT1"
local Z_OFFSET = 15.0
local PANEL_W = 340
local PANEL_OFFSET = 22
local PANEL_PAD = 16
local SECTION_GAP = 18
local ITEM_GAP = 8
local LIST_H = 150
local BTN_H = 36
local POLL_MS = 33

local COL_BG = { R = 0.075, G = 0.090, B = 0.110, A = 0.87 }
local COL_TITLE = { R = 0.95, G = 0.96, B = 0.97, A = 1.0 }
local COL_SECTION = { R = 0.604, G = 0.639, B = 0.682, A = 1.0 }
local COL_ROW = { R = 0.118, G = 0.141, B = 0.169, A = 0.67 }
local COL_ROW_SEL = { R = 0.176, G = 0.424, B = 0.875, A = 1.0 }
local COL_COORDS = { R = 0.773, G = 0.796, B = 0.827, A = 1.0 }
local COL_ACCENT = { R = 0.176, G = 0.424, B = 0.875, A = 0.95 }
local COL_DELETE = { R = 0.722, G = 0.298, B = 0.298, A = 0.95 }
local COL_MAX = { R = 0.247, G = 0.608, B = 0.369, A = 0.95 }
local COL_MUTED = { R = 0.55, G = 0.58, B = 0.62, A = 1.0 }
local COL_OK = { R = 0.55, G = 0.82, B = 0.62, A = 1.0 }
local COL_ERR = { R = 0.90, G = 0.45, B = 0.45, A = 1.0 }
local COL_NEUTRAL = { R = 0.70, G = 0.73, B = 0.76, A = 1.0 }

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
local panel_status_kind = "neutral"
local panel_widget = nil
local name_edit = nil
local status_label = nil
local list_host = nil
local pin_list_host = nil
local tp_btn_ref = nil
local del_btn_ref = nil
local pin_tp_btn_ref = nil
local uid_counter = 0
local poll_running = false
local previous_show_cursor = false
local base_controls = {}
local row_controls = {}
local map_pins = {}
local pin_schema_logged = false
local array_get_method_logged = false
local map_annotations_schema_logged = false
local live_pin_count = 0
local live_pin_known = false
local click_by_button = {}
local click_by_name = {}
local click_debounce = {}
local poll_diag_elapsed_ms = 0
local last_ma_save_content = nil
local mouse_click_pending = false
local MAP_ANNOTATION_CLASSES = {
    "BP_SG_MapAnnotations_C",
    "BP_SG_MapAnnotations",
}

local PIN_POSITION_FIELDS = {
    "Position",
    "Position_4_6C69C0594D37355B7CD64FA5E6518127",
}

local PIN_LABEL_FIELDS = {
    "String",
    "String_5_93B2D7AB406244468B34F8B6C31234F7",
    "Label",
    "Name",
    "MarkerName",
    "MapMarkerLabel",
    "MarkerText",
}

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

local function ellipsize(text, max_chars)
    text = tostring(text or "")
    if #text <= max_chars then return text end
    return text:sub(1, math.max(1, max_chars - 1)) .. "…"
end

local function is_finite_number(value)
    return type(value) == "number" and value == value and value > -1e12 and value < 1e12
end

local function as_xyz(value)
    if value == nil then return nil end
    local ok, x, y, z = pcall(function()
        if type(value) == "table" then
            return value.X or value.x, value.Y or value.y, value.Z or value.z
        end
        return value.X, value.Y, value.Z
    end)
    if not ok then return nil end
    if not (is_finite_number(x) and is_finite_number(y) and is_finite_number(z)) then return nil end
    return { X = x, Y = y, Z = z }
end

local function is_confirmed_world_xyz(xyz)
    if xyz == nil then return false end
    if not (is_finite_number(xyz.X) and is_finite_number(xyz.Y) and is_finite_number(xyz.Z)) then
        return false
    end
    if xyz.X == 0 and xyz.Y == 0 and xyz.Z == 0 then return false end
    if math.abs(xyz.X) < 1.0 and math.abs(xyz.Y) < 1.0 then return false end
    return true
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

local function find_class(path)
    local cls = StaticFindObject(path)
    if not is_valid(cls) then return nil end
    return cls
end

local function hit_location(hit)
    if hit == nil then return nil end
    local xyz = as_xyz(hit)
    if xyz ~= nil then return xyz end
    local ok, loc = pcall(function()
        if hit.Location ~= nil then return hit.Location end
        if hit.ImpactPoint ~= nil then return hit.ImpactPoint end
        return nil
    end)
    return ok and as_xyz(loc) or nil
end

local function resolve_landing(ctx, destination)
    if destination == nil or not is_confirmed_world_xyz(destination) then
        return nil, "Brak potwierdzonych współrzędnych świata."
    end

    local x, y = destination.X, destination.Y
    local hint_z = destination.Z
    local needs_trace = (not is_finite_number(hint_z)) or math.abs(hint_z) < 1.0

    if not needs_trace then
        return { X = x, Y = y, Z = hint_z }, nil
    end

    local world = ctx.world
    if not is_valid(world) then
        return nil, "Brak World do walidacji gruntu."
    end

    local ksl = find_class("/Script/Engine.Default__KismetSystemLibrary")
    if not is_valid(ksl) then
        return nil, "Brak KismetSystemLibrary do LineTraceSingle."
    end

    local start_z = 120000.0
    if is_finite_number(hint_z) and math.abs(hint_z) >= 1.0 then
        start_z = hint_z + 8000.0
    end
    local start = { X = x, Y = y, Z = start_z }
    local finish = { X = x, Y = y, Z = -50000.0 }
    local hit = {}
    local ignore = {}
    local ok, did_hit = pcall(function()
        return ksl:LineTraceSingle(
            world, start, finish, 0, false, ignore, 0, hit, true,
            color(1, 0, 0, 0), color(0, 1, 0, 0), 0.0
        )
    end)
    if not ok then
        return nil, "LineTraceSingle nieudany: " .. tostring(did_hit)
    end
    if did_hit ~= true then
        return nil, "Brak gruntu pod pinezką (trace miss) — teleport anulowany."
    end
    local land = hit_location(hit)
    if land == nil or not is_confirmed_world_xyz({ X = x, Y = y, Z = land.Z }) then
        return nil, "Trace nie zwrócił bezpiecznego Z."
    end
    return { X = x, Y = y, Z = land.Z }, nil
end

local function teleport(ctx, destination)
    local pawn = ctx.pawn
    local origin = read_location(pawn)
    local resolved, rerr = resolve_landing(ctx, destination)
    if resolved == nil then return false, rerr end

    local target = { X = resolved.X, Y = resolved.Y, Z = resolved.Z + Z_OFFSET }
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
-- Introspekcja
---------------------------------------------------------------------------
local function full_name(object)
    if not is_valid(object) then return "" end
    local ok, name = pcall(function() return object:GetFullName() end)
    return ok and tostring(name) or ""
end

local function dump_schema(object, label, max_props)
    if not is_valid(object) then
        log("SCHEMA " .. label .. " invalid")
        return
    end
    max_props = max_props or 80
    local class = nil
    pcall(function() class = object:GetClass() end)
    log(string.format("SCHEMA %s object=%s class=%s", label, full_name(object), full_name(class)))
    local count = 0
    local depth = 0
    while is_valid(class) and depth < 8 and count < max_props do
        pcall(function()
            class:ForEachProperty(function(property)
                if count >= max_props then return end
                local pname = ""
                local ptype = ""
                pcall(function() pname = property:GetFName():ToString() end)
                pcall(function() ptype = property:GetClass():GetFName():ToString() end)
                log(string.format("SCHEMA_PROPERTY %s depth=%d name=%s type=%s", label, depth, pname, ptype))
                count = count + 1
            end)
        end)
        local super = nil
        pcall(function() super = class:GetSuperStruct() end)
        if not is_valid(super) then break end
        class = super
        depth = depth + 1
    end
end

---------------------------------------------------------------------------
-- Operacje na punktach
---------------------------------------------------------------------------
local refresh_point_rows
local refresh_pin_rows
local update_action_buttons
local apply_status_style
local rebuild_row_controls

local function notify_panel_lists()
    if not panel_open then return end
    rebuild_row_controls()
end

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
    notify_panel_lists()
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
    if selected_index == index then
        selected_index = 0
    elseif selected_index > index then
        selected_index = selected_index - 1
    end
    if selected_index > #points then selected_index = #points end
    notify_panel_lists()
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
-- Pinezki z mapy (BP_SG_MapAnnotations / MarkedLocations)
---------------------------------------------------------------------------
local function read_field_string(entry, field)
    local ok, value = pcall(function() return entry[field] end)
    if not ok or value == nil then return nil end
    if type(value) == "string" then
        local text = trim(value)
        return text ~= "" and text or nil
    end
    local sok, text = pcall(function()
        if value.ToString ~= nil then return value:ToString() end
        return tostring(value)
    end)
    if sok then
        text = trim(text)
        if text ~= "" and text ~= "nil" then return text end
    end
    return nil
end

local function read_pin_xyz(entry)
    for _, field in ipairs(PIN_POSITION_FIELDS) do
        local ok, value = pcall(function() return entry[field] end)
        local xyz = ok and as_xyz(value) or nil
        if is_confirmed_world_xyz(xyz) then
            return xyz, field
        end
    end
    return nil, nil
end

local function read_pin_label(entry, index)
    for _, field in ipairs(PIN_LABEL_FIELDS) do
        local text = read_field_string(entry, field)
        if text ~= nil and not text:find("^/Game/", 1) and not text:find("Default__", 1, true) then
            return text
        end
    end
    return string.format("Pinezka %d", index)
end

local function array_len(arr)
    if arr == nil then return 0 end
    local ok, n = pcall(function()
        if arr.GetArrayNum ~= nil then return arr:GetArrayNum() end
        if arr.Num ~= nil then return arr:Num() end
        return #arr
    end)
    if ok and type(n) == "number" then return n end
    return 0
end

local function consider_marked_entry(entry, found, seen)
    if entry == nil then return end
    if not pin_schema_logged then
        pin_schema_logged = true
        if is_valid(entry) then
            dump_schema(entry, "PIN_ENTRY")
        else
            log(string.format("SCHEMA PIN_ENTRY note=struct_or_non_uobject type=%s", type(entry)))
        end
        local class = nil
        pcall(function() class = entry:GetClass() end)
        if not is_valid(class) then
            log("SCHEMA PIN_ENTRY note=struct_or_non_uobject; trying field probes")
            for _, field in ipairs(PIN_POSITION_FIELDS) do
                local ok, value = pcall(function() return entry[field] end)
                log(string.format("PIN_PROBE field=%s ok=%s value=%s", field, tostring(ok), tostring(value)))
            end
            for _, field in ipairs(PIN_LABEL_FIELDS) do
                local ok, value = pcall(function() return entry[field] end)
                log(string.format("PIN_PROBE field=%s ok=%s value=%s", field, tostring(ok), tostring(value)))
            end
        end
    end

    local xyz = select(1, read_pin_xyz(entry))
    if not is_confirmed_world_xyz(xyz) then return end
    local key = string.format("%.3f:%.3f:%.3f", xyz.X, xyz.Y, xyz.Z)
    if seen[key] then return end
    seen[key] = true
    local index = #found + 1
    local label = read_pin_label(entry, index)
    table.insert(found, {
        name = label,
        X = xyz.X, Y = xyz.Y, Z = xyz.Z,
        confirmed = true,
    })
end

local function collect_from_annotations_object(object, found, seen)
    if not is_valid(object) then return end
    if not map_annotations_schema_logged then
        map_annotations_schema_logged = true
        dump_schema(object, "MAP_ANNOTATIONS")
    end
    local ok, arr = pcall(function() return object.MarkedLocations end)
    if not ok or arr == nil then
        log("MAP_ANNOTATIONS brak MarkedLocations na " .. full_name(object))
        return
    end
    local n = array_len(arr)
    log(string.format("MAP_ANNOTATIONS %s MarkedLocations=%d", full_name(object), n))
    live_pin_known = true
    if n > live_pin_count then live_pin_count = n end
    if n <= 0 then return end
    if not array_get_method_logged then
        array_get_method_logged = true
        log("ARRAY_GET: pomijam odczyt elementów TArray<struct> (index/GetInner/ForEach crashuje UE4SS 3.0.1) — pinezki z .sav")
    end
end

local function read_fstring(binary, pos)
    if pos < 1 or pos + 3 > #binary then return nil, pos end
    local len = string.unpack("<i4", binary, pos)
    if len == 0 then return "", pos + 4 end
    if len > 0 and len < 4096 then
        if pos + 3 + len > #binary then return nil, pos end
        return binary:sub(pos + 4, pos + 2 + len), pos + 4 + len
    end
    if len < 0 and len > -4096 then
        local count = -len
        if pos + 3 + count * 2 > #binary then return nil, pos end
        local chars = {}
        for i = 0, count - 2 do
            local cp = string.unpack("<I2", binary, pos + 4 + i * 2)
            if cp >= 0xD800 and cp <= 0xDFFF then cp = 0x3F end
            chars[#chars + 1] = utf8.char(cp)
        end
        return table.concat(chars), pos + 4 + count * 2
    end
    return nil, pos
end

local function find_tag_names(binary, prefix)
    local tags = {}
    local start = 1
    while true do
        local at = string.find(binary, prefix, start, true)
        if at == nil then break end
        start = at + #prefix
        local name_end = string.find(binary, "\0", at, true)
        if name_end ~= nil and name_end - at < 128 and at > 4 then
            local name = binary:sub(at, name_end - 1)
            local declared = string.unpack("<i4", binary, at - 4)
            if declared == #name + 1 then
                table.insert(tags, { at = at, name = name })
            end
        end
    end
    return tags
end

local function read_tag_value(binary, tag)
    local p = tag.at + #tag.name + 1
    local ptype
    ptype, p = read_fstring(binary, p)
    if ptype == nil then return nil end
    p = p + 8
    if ptype == "StrProperty" or ptype == "NameProperty" then
        local value = read_fstring(binary, p + 1)
        return ptype, value
    end
    if ptype == "StructProperty" then
        local struct_name
        struct_name, p = read_fstring(binary, p)
        if struct_name == "Vector" then
            p = p + 17
            if p + 11 <= #binary then
                local x, y, z = string.unpack("<fff", binary, p)
                return ptype, { X = x, Y = y, Z = z }
            end
        end
        return ptype, nil
    end
    return ptype, nil
end

local function parse_pins_from_ma_save(binary)
    local found = {}
    local positions = find_tag_names(binary, "Position_4_6C69C0594D37355B7CD64FA5E6518127")
    if #positions == 0 then positions = find_tag_names(binary, "Position") end
    local labels = find_tag_names(binary, "String_5_93B2D7AB406244468B34F8B6C31234F7")

    for index, pos_tag in ipairs(positions) do
        local _, xyz = read_tag_value(binary, pos_tag)
        local next_at = positions[index + 1] and positions[index + 1].at or #binary + 1
        local prev_at = positions[index - 1] and positions[index - 1].at or 1
        local label = nil
        local label_type = nil
        if #labels == #positions then
            label_type, label = read_tag_value(binary, labels[index])
        else
            for _, lt in ipairs(labels) do
                if lt.at > pos_tag.at and lt.at < next_at then
                    label_type, label = read_tag_value(binary, lt)
                    break
                end
            end
            if label == nil then
                for _, lt in ipairs(labels) do
                    if lt.at < pos_tag.at and lt.at > prev_at then
                        label_type, label = read_tag_value(binary, lt)
                    end
                end
            end
        end
        label = trim(label or "")
        if label == "" then label = string.format("Pinezka %d", #found + 1) end
        log(string.format("PIN_DISK #%d label=%s (%s) xyz=%s", index, label, tostring(label_type),
            xyz and string.format("%.0f, %.0f, %.0f", xyz.X, xyz.Y, xyz.Z) or "nil"))
        if xyz ~= nil and is_confirmed_world_xyz(xyz) then
            table.insert(found, { name = label, X = xyz.X, Y = xyz.Y, Z = xyz.Z, confirmed = true })
        end
    end
    return found
end

local ma_save_path = nil

local function newest_ma_save_path()
    if ma_save_path ~= nil then return ma_save_path end
    local local_app = os.getenv("LOCALAPPDATA") or ""
    if local_app == "" then return nil end
    local dir = local_app:gsub("\\", "/") .. "/SMALLAND/Saved/SaveGames"
    local pipe = io.popen('dir /b /o-d "' .. dir:gsub("/", "\\") .. '\\*_MA.sav" 2>nul')
    if pipe == nil then return nil end
    for name in pipe:lines() do
        if type(name) == "string" and name:find("_MA.sav", 1, true) then
            ma_save_path = dir .. "/" .. name
            break
        end
    end
    pipe:close()
    if ma_save_path ~= nil then log("MAP_ANNOTATIONS plik zapisu: " .. ma_save_path) end
    return ma_save_path
end

local function read_ma_save()
    local path = newest_ma_save_path()
    if path == nil then return nil, nil end
    local file = io.open(path, "rb")
    if file == nil then return nil, path end
    local binary = file:read("*a")
    file:close()
    return binary, path
end

local function collect_pins_from_disk()
    local binary, path = read_ma_save()
    if type(binary) ~= "string" then return {} end
    last_ma_save_content = binary
    local pins = parse_pins_from_ma_save(binary)
    log(string.format("MAP_ANNOTATIONS disk %s -> %d", tostring(path), #pins))
    return pins
end

local function collect_map_pins()
    local found = {}
    local seen = {}
    live_pin_count = 0
    live_pin_known = false

    for _, class_name in ipairs(MAP_ANNOTATION_CLASSES) do
        local ok, list = pcall(function() return FindAllOf(class_name) end)
        if ok and type(list) == "table" then
            for _, object in ipairs(list) do
                collect_from_annotations_object(object, found, seen)
            end
        end
    end

    if #found == 0 then
        for _, pin in ipairs(collect_pins_from_disk()) do
            local key = string.format("%.3f:%.3f:%.3f", pin.X, pin.Y, pin.Z)
            if not seen[key] and is_confirmed_world_xyz(pin) then
                seen[key] = true
                table.insert(found, pin)
            end
        end
    end

    if live_pin_known and live_pin_count == 0 then
        found = {}
    end

    table.sort(found, function(a, b)
        return tostring(a.name) < tostring(b.name)
    end)
    map_pins = found
    return found
end

local function cmd_list_pins()
    local pins = collect_map_pins()
    notify_panel_lists()
    if #pins == 0 then
        return { "Brak potwierdzonych pinezek mapy. Postaw pinezkę, zamknij mapę i spróbuj ponownie (tppins)." }
    end
    local lines = { string.format("Potwierdzone pinezki (%d):", #pins) }
    for index, pin in ipairs(pins) do
        table.insert(lines, string.format("  %d. %s  (%.0f, %.0f, %.0f)", index, pin.name, pin.X, pin.Y, pin.Z))
    end
    return lines
end

local function cmd_tp_pin(query)
    local pins = collect_map_pins()
    notify_panel_lists()
    if #pins == 0 then
        return "Brak potwierdzonych pinezek. Postaw pinezkę na mapie, zamknij mapę i użyj tppin / tppins."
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
    if pin == nil or not pin.confirmed or not is_confirmed_world_xyz(pin) then
        return "Nie ma potwierdzonej pinezki nr " .. tostring(index)
    end
    local ctx, err = get_context()
    if ctx == nil then return err end
    local ok, message = teleport(ctx, pin)
    if not ok then return message end
    return string.format("Pinezka #%d %s -> %s", index, pin.name, message)
end

---------------------------------------------------------------------------
-- Max staty (Health / Food / Energy)
---------------------------------------------------------------------------
local function attr_current(set, name)
    local ok, value = pcall(function()
        local attr = set[name]
        if attr == nil then return nil end
        return attr.CurrentValue
    end)
    if ok and is_finite_number(value) then return value end
    return nil
end

local function fill_attribute(set, cur_name, max_name)
    local max_value = attr_current(set, max_name)
    if max_value == nil or max_value <= 0 then
        return false, string.format("%s: brak %s", cur_name, max_name)
    end
    local before = attr_current(set, cur_name)
    if before == nil then
        return false, string.format("%s: nie da się odczytać", cur_name)
    end
    pcall(function()
        local attr = set[cur_name]
        attr.BaseValue = max_value
        attr.CurrentValue = max_value
    end)
    local after = attr_current(set, cur_name)
    if after == nil or math.abs(after - max_value) > 0.01 then
        pcall(function()
            set[cur_name] = { BaseValue = max_value, CurrentValue = max_value }
        end)
        after = attr_current(set, cur_name)
    end
    if after ~= nil and math.abs(after - max_value) <= 0.01 then
        return true, string.format("%s %.0f->%.0f", cur_name, before, after)
    end
    return false, string.format("%s: zapis nie zadziałał (%.0f, max %.0f)", cur_name, before, max_value)
end

local STAT_PAIRS = {
    { set = "AttributeSet", cur = "Health", max = "MaxHealth" },
    { set = "AttributeSet", cur = "Energy", max = "MaxEnergy" },
    { set = "AttributeSet", cur = "Resilience", max = "MaxResilience" },
    { set = "SurvivalAttributeSet", cur = "Food", max = "MaxFood" },
    { set = "SurvivalAttributeSet", cur = "Water", max = "MaxWater" },
}

local function cmd_max_stats()
    local ctx, err = get_context()
    if ctx == nil then return err end
    local pawn = ctx.pawn

    local parts = {}
    local ok_count, fail_count = 0, 0
    for _, pair in ipairs(STAT_PAIRS) do
        local set = nil
        pcall(function() set = pawn[pair.set] end)
        if is_valid(set) then
            local ok, msg = fill_attribute(set, pair.cur, pair.max)
            if ok then ok_count = ok_count + 1 else fail_count = fail_count + 1 end
            table.insert(parts, msg)
        else
            fail_count = fail_count + 1
            table.insert(parts, pair.cur .. ": brak " .. pair.set)
        end
    end

    local summary = table.concat(parts, " | ")
    if fail_count == 0 then return "Max staty OK: " .. summary end
    if ok_count > 0 then return "Max staty częściowo: " .. summary end
    return "Max staty nieudane: " .. summary
end

local HELP = {
    "SmallandMapTeleport - komendy:",
    "  tplist | tpsave <nazwa> | tp <nazwa|nr> | tpdel <nazwa|nr>",
    "  tpxyz X Y Z | tpback | tppos | tppins | tppin [nr] | tpmaxstats",
    "  Skróty: F4 max staty, F6 zapis szybki, F7 powrót, F8 cofnij teleport, F9 panel",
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
console("tpmaxstats", function() return cmd_max_stats() end)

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

RegisterKeyBind(Key.F4, function()
    on_game_thread("F4", cmd_max_stats)
end)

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
-- Panel UMG
---------------------------------------------------------------------------
local function set_panel_status(message, kind)
    panel_status = tostring(message or "")
    panel_status_kind = kind or "neutral"
    set_text(status_label, panel_status)
    apply_status_style()
    log(panel_status)
end

local function queue_panel_action(label, callback)
    if operation_pending then return end
    operation_pending = true
    ExecuteInGameThread(function()
        local ok, result = xpcall(callback, debug.traceback)
        operation_pending = false
        local text = ok and tostring(result) or ("błąd " .. tostring(result))
        local kind = "neutral"
        if not ok then
            kind = "error"
        else
            local lower = text:lower()
            if lower:find("błąd", 1, true) or lower:find("error", 1, true) or lower:find("nieud", 1, true)
                or lower:find("brak", 1, true) or lower:find("err", 1, true) then
                kind = "error"
            elseif lower:find("ok", 1, true) or lower:find("zapisano", 1, true)
                or lower:find("teleport", 1, true) or lower:find("usunięto", 1, true)
                or lower:find("wykryto", 1, true) or lower:find("max staty", 1, true) then
                kind = "ok"
            end
        end
        set_panel_status(label .. ": " .. text, kind)
        notify_panel_lists()
    end)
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

apply_status_style = function()
    if not is_valid(status_label) then return end
    local col = COL_NEUTRAL
    if panel_status_kind == "ok" then col = COL_OK end
    if panel_status_kind == "error" then col = COL_ERR end
    style_text(status_label, 11, col)
end

local function add_vbox(parent, child, pad_bottom)
    if parent == nil or child == nil then return nil end
    local slot = nil
    pcall(function() slot = parent:AddChildToVerticalBox(child) end)
    if slot ~= nil then
        pcall(function()
            slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = pad_bottom or ITEM_GAP })
            slot:SetSize({ SizeRule = 0, Value = 0.0 })
            slot:SetHorizontalAlignment(0)
        end)
    end
    return slot
end

local function add_hbox(parent, child, pad_right, fill)
    if parent == nil or child == nil then return nil end
    local slot = nil
    pcall(function() slot = parent:AddChildToHorizontalBox(child) end)
    if slot ~= nil then
        pcall(function()
            slot:SetPadding({ Left = 0, Top = 0, Right = pad_right or ITEM_GAP, Bottom = 0 })
            slot:SetVerticalAlignment(2)
            if fill then
                slot:SetSize({ SizeRule = 1, Value = 1.0 })
            else
                slot:SetSize({ SizeRule = 0, Value = 0.0 })
            end
        end)
    end
    return slot
end

local function make_label(outer, name, text, size, col)
    local block = construct("/Script/UMG.TextBlock", outer, name)
    style_text(block, size or 14, col or COL_TITLE)
    set_text(block, text)
    pcall(function()
        block:SetAutoWrapText(true)
        if block.SetOverflowPolicy ~= nil then block:SetOverflowPolicy(1) end
    end)
    return block
end

local function wrap_height(outer, child, height)
    local box = construct("/Script/UMG.SizeBox", outer, next_uid("SZ"))
    if box == nil then return child end
    pcall(function()
        box:SetHeightOverride(height)
        if box.SetWidthOverride ~= nil then
        end
        box:SetContent(child)
    end)
    return box
end

local function make_button(outer, name, caption, bg)
    local button = construct("/Script/UMG.Button", outer, name)
    local label = construct("/Script/UMG.TextBlock", button, name .. "_L")
    style_text(label, 13, color(1, 1, 1, 1))
    set_text(label, caption)
    pcall(function()
        button:SetContent(label)
        button:SetBackgroundColor(bg or COL_ACCENT)
        if button.SetClickMethod ~= nil then button:SetClickMethod(0) end
        if button.SetTouchMethod ~= nil then button:SetTouchMethod(0) end
        if button.SetIsFocusable ~= nil then button:SetIsFocusable(true) end
        if button.SetVisibility ~= nil then button:SetVisibility(0) end
        if button.SetIsEnabled ~= nil then button:SetIsEnabled(true) end
    end)
    return wrap_height(outer, button, BTN_H), button, label
end

local function set_button_enabled(button, enabled, active_color)
    if not is_valid(button) then return end
    pcall(function() button:SetIsEnabled(enabled == true) end)
    pcall(function()
        if enabled then
            button:SetBackgroundColor(active_color or COL_ACCENT)
        else
            button:SetBackgroundColor(color(0.25, 0.27, 0.30, 0.55))
        end
    end)
end

update_action_buttons = function()
    local has_point = selected_index >= 1 and selected_index <= #points
    local has_pin = selected_pin_index >= 1 and selected_pin_index <= #map_pins
        and map_pins[selected_pin_index] ~= nil and map_pins[selected_pin_index].confirmed == true
    set_button_enabled(tp_btn_ref, has_point, COL_ACCENT)
    set_button_enabled(del_btn_ref, has_point, COL_DELETE)
    set_button_enabled(pin_tp_btn_ref, has_pin, COL_ACCENT)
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
    if not is_valid(widget) then return false, false, false, false end
    local pressed, capture, hovered = false, false, false
    local ok, value = pcall(function() return widget:IsPressed() end)
    if ok and (value == true or value == 1) then pressed = true end
    ok, value = pcall(function() return widget:HasMouseCapture() end)
    if ok and (value == true or value == 1) then capture = true end
    ok, value = pcall(function() return widget:IsHovered() end)
    if ok and (value == true or value == 1) then hovered = true end
    return pressed or capture, pressed, capture, hovered
end

local function fire_registered_click(ctrl, source)
    if ctrl == nil or type(ctrl.on_click) ~= "function" then return end
    local now = os.clock()
    local key = ctrl
    if click_debounce[key] ~= nil and (now - click_debounce[key]) < 0.25 then return end
    click_debounce[key] = now
    log(string.format("CLICK fire source=%s widget=%s", tostring(source), full_name(ctrl.widget)))
    local ok, err = xpcall(ctrl.on_click, debug.traceback)
    if not ok then set_panel_status("Błąd UI: " .. tostring(err), "error") end
end

local function register_click(button, on_click, into)
    if not is_valid(button) or type(on_click) ~= "function" then return end
    local ctrl = {
        widget = button,
        was = false,
        on_click = on_click,
        use_poll = true,
    }
    table.insert(into or base_controls, ctrl)
    click_by_button[button] = on_click
    local name = full_name(button)
    if name ~= "" then click_by_name[name] = on_click end
end

rebuild_row_controls = function()
    for _, ctrl in ipairs(row_controls) do
        if is_valid(ctrl.widget) then
            click_by_button[ctrl.widget] = nil
            local name = full_name(ctrl.widget)
            if name ~= "" then click_by_name[name] = nil end
        end
    end
    row_controls = {}
    refresh_point_rows()
    refresh_pin_rows()
    update_action_buttons()
end

local function panel_save()
    local name = read_edit_text(name_edit)
    queue_panel_action("Panel/zapisz", function()
        return cmd_save(name)
    end)
end

local function panel_teleport()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Zaznacz punkt na liście", "error")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/teleport", function()
        return cmd_tp(tostring(index))
    end)
end

local function panel_delete()
    if selected_index < 1 or selected_index > #points then
        set_panel_status("Zaznacz punkt na liście", "error")
        return
    end
    local index = selected_index
    queue_panel_action("Panel/usuń", function()
        return cmd_delete(tostring(index))
    end)
end

local function panel_refresh_pins()
    queue_panel_action("Panel/pinezki", function()
        local pins = collect_map_pins()
        if live_pin_known and live_pin_count ~= #pins then
            return string.format("Na mapie %d, w zapisie %d — zapisz grę i odśwież", live_pin_count, #pins)
        end
        if #pins == 0 then
            return "Brak potwierdzonych pinezek — postaw na mapie, zapisz grę i odśwież"
        end
        return string.format("Wykryto %d potwierdzonych pinezek", #pins)
    end)
end

local function panel_tp_pin()
    if selected_pin_index < 1 or selected_pin_index > #map_pins then
        set_panel_status("Zaznacz pinezkę na liście", "error")
        return
    end
    local index = selected_pin_index
    queue_panel_action("Panel/tppin", function()
        return cmd_tp_pin(tostring(index))
    end)
end

local function panel_max_stats()
    queue_panel_action("Panel/maxstaty", function()
        return cmd_max_stats()
    end)
end

refresh_point_rows = function()
    clear_children(list_host)
    if not is_valid(list_host) then return end
    if #points == 0 then
        add_vbox(list_host, make_label(list_host, next_uid("empty"), "Brak zapisanych punktów", 12, COL_MUTED), 2)
        return
    end
    for index, p in ipairs(points) do
        local selected = selected_index == index
        local caption = string.format("%s%d. %s\n%.0f, %.0f, %.0f",
            selected and "> " or "", index, ellipsize(p.name, 28), p.X, p.Y, p.Z)
        local bg = selected and COL_ROW_SEL or COL_ROW
        local wrapped, btn = make_button(list_host, next_uid("row"), caption, bg)
        add_vbox(list_host, wrapped, 4)
        local captured = index
        register_click(btn, function()
            selected_index = captured
            selected_pin_index = 0
            rebuild_row_controls()
            set_panel_status(string.format("Zaznaczono #%d %s", captured, points[captured].name), "neutral")
        end, row_controls)
    end
end

refresh_pin_rows = function()
    clear_children(pin_list_host)
    if not is_valid(pin_list_host) then return end
    if #map_pins == 0 then
        add_vbox(pin_list_host, make_label(pin_list_host, next_uid("nopin"),
            "Brak pinezek na mapie", 12, COL_MUTED), 2)
        return
    end
    for index, pin in ipairs(map_pins) do
        if pin.confirmed and is_confirmed_world_xyz(pin) then
            local selected = selected_pin_index == index
            local caption = string.format("%s%d. %s\n%.0f, %.0f, %.0f",
                selected and "> " or "", index, ellipsize(pin.name, 28), pin.X, pin.Y, pin.Z)
            local bg = selected and COL_ROW_SEL or COL_ROW
            local wrapped, btn = make_button(pin_list_host, next_uid("pin"), caption, bg)
            add_vbox(pin_list_host, wrapped, 4)
            local captured = index
            register_click(btn, function()
                selected_pin_index = captured
                selected_index = 0
                rebuild_row_controls()
                set_panel_status(string.format("Zaznaczono pinezkę #%d %s", captured, map_pins[captured].name), "neutral")
            end, row_controls)
        end
    end
end

local function try_input_call(label, fn)
    local ok, err = pcall(fn)
    if ok then
        log(string.format("INPUT %s ok=true", label))
    else
        local msg = tostring(err)
        if #msg > 120 then msg = msg:sub(1, 120) .. "…" end
        log(string.format("INPUT %s ok=false err=%s", label, msg))
    end
    return ok
end

local function set_input_mode(ui_only, widget)
    local ctx = select(1, get_context())
    if ctx == nil or not is_valid(ctx.controller) then
        log("INPUT set_input_mode: brak PlayerController")
        return
    end
    local pc = ctx.controller
    local wbl = find_class("/Script/UMG.Default__WidgetBlueprintLibrary")
    if ui_only then
        pcall(function() previous_show_cursor = pc.bShowMouseCursor == true end)
        pcall(function()
            pc.bShowMouseCursor = true
            pc.bEnableClickEvents = true
            pc.bEnableMouseOverEvents = true
        end)
        local mode_ok = false
        local mode_name = "none"
        if is_valid(wbl) then
            local attempts = {
                { "UIOnlyEx(3)", function() wbl:SetInputMode_UIOnlyEx(pc, widget, 0) end },
                { "UIOnlyEx(4)", function() wbl:SetInputMode_UIOnlyEx(pc, widget, 0, false) end },
                { "UIOnly(3)", function() wbl:SetInputMode_UIOnly(pc, widget, false) end },
                { "UIOnly(2)", function() wbl:SetInputMode_UIOnly(pc, widget) end },
                { "GameAndUIEx(4)", function() wbl:SetInputMode_GameAndUIEx(pc, widget, 0, false) end },
                { "GameAndUIEx(5)", function() wbl:SetInputMode_GameAndUIEx(pc, widget, 0, false, false) end },
                { "GameAndUI(3)", function() wbl:SetInputMode_GameAndUI(pc, widget, false) end },
                { "GameAndUI(2)", function() wbl:SetInputMode_GameAndUI(pc, widget) end },
            }
            for _, attempt in ipairs(attempts) do
                if try_input_call(attempt[1], attempt[2]) then
                    mode_ok = true
                    mode_name = attempt[1]
                    break
                end
            end
        else
            log("INPUT brak Default__WidgetBlueprintLibrary")
        end
        local cursor = false
        pcall(function() cursor = pc.bShowMouseCursor == true end)
        log(string.format("INPUT mode=%s mode_ok=%s bShowMouseCursor=%s",
            mode_name, tostring(mode_ok), tostring(cursor)))
        pcall(function()
            if is_valid(widget) then
                if widget.SetIsFocusable ~= nil then widget:SetIsFocusable(true) end
                if widget.SetVisibility ~= nil then widget:SetVisibility(0) end
            end
        end)
    else
        if is_valid(wbl) then
            if not try_input_call("GameOnly(1)", function() wbl:SetInputMode_GameOnly(pc) end) then
                try_input_call("GameOnly(2)", function() wbl:SetInputMode_GameOnly(pc, false) end)
            end
        end
        pcall(function() pc.bShowMouseCursor = previous_show_cursor end)
    end
end

local function destroy_panel()
    panel_open = false
    base_controls = {}
    row_controls = {}
    click_by_button = {}
    click_by_name = {}
    click_debounce = {}
    poll_diag_elapsed_ms = 0
    if is_valid(panel_widget) then
        pcall(function() panel_widget:RemoveFromParent() end)
    end
    panel_widget, name_edit, status_label, list_host, pin_list_host = nil, nil, nil, nil, nil
    tp_btn_ref, del_btn_ref, pin_tp_btn_ref = nil, nil, nil
    set_input_mode(false, nil)
end

local function poll_control_list(list, mouse_click)
    for _, ctrl in ipairs(list) do
        local down, pressed, capture, hovered = widget_is_down(ctrl.widget)
        if down and not ctrl.was then
            ctrl.was = true
            fire_registered_click(ctrl, "poll_IsPressed")
            return true
        elseif not down then
            ctrl.was = false
        end
        if mouse_click and hovered then
            fire_registered_click(ctrl, "LMB+IsHovered")
            return true
        end
    end
    return false
end

local function poll_clicks()
    if not panel_open then
        mouse_click_pending = false
        return false
    end
    local mouse_click = mouse_click_pending
    mouse_click_pending = false
    if not poll_control_list(base_controls, mouse_click) then
        poll_control_list(row_controls, mouse_click)
    end
    poll_diag_elapsed_ms = poll_diag_elapsed_ms + POLL_MS
    if poll_diag_elapsed_ms >= 2000 then
        poll_diag_elapsed_ms = 0
        local binary = read_ma_save()
        if type(binary) == "string" and binary ~= last_ma_save_content then
            local pins = collect_map_pins()
            rebuild_row_controls()
            set_panel_status(string.format("Gra zapisała mapę — pinezek: %d", #pins), "ok")
        end
    end
    return true
end

local function ensure_poll()
    if poll_running then return end
    poll_running = true
    log("CLICK poll: start")
    if LoopAsync ~= nil then
        LoopAsync(POLL_MS, function()
            if not panel_open then
                poll_running = false
                log("CLICK poll: stop")
                return true
            end
            ExecuteInGameThread(function()
                local ok, err = pcall(poll_clicks)
                if not ok then log("CLICK poll error: " .. tostring(err)) end
            end)
            return false
        end)
    else
        local function tick()
            if not panel_open then
                poll_running = false
                return
            end
            local ok, cont = pcall(poll_clicks)
            if not ok or not cont then
                poll_running = false
                return
            end
            ExecuteWithDelay(POLL_MS, function()
                ExecuteInGameThread(tick)
            end)
        end
        ExecuteInGameThread(tick)
    end
end

local function make_scroll_list(outer, host_name)
    local scroll = construct("/Script/UMG.ScrollBox", outer, next_uid("Scroll"))
    local host = construct("/Script/UMG.VerticalBox", scroll or outer, host_name)
    if is_valid(scroll) and is_valid(host) then
        pcall(function() scroll:AddChild(host) end)
        local sized = wrap_height(outer, scroll, LIST_H)
        return sized, host
    end
    local sized = wrap_height(outer, host, LIST_H)
    return sized, host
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
        border:SetBrushColor(COL_BG)
        border:SetPadding({ Left = PANEL_PAD, Top = PANEL_PAD, Right = PANEL_PAD, Bottom = PANEL_PAD })
    end)
    local slot = nil
    pcall(function() slot = canvas:AddChildToCanvas(border) end)
    if slot ~= nil then
        pcall(function()
            slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
            slot:SetAlignment({ X = 0, Y = 0 })
            slot:SetPosition({ X = PANEL_OFFSET, Y = PANEL_OFFSET })
            slot:SetSize({ X = PANEL_W, Y = 0 })
            if slot.SetAutoSize ~= nil then slot:SetAutoSize(true) end
        end)
    end

    local width_box = construct("/Script/UMG.SizeBox", border, next_uid("Width"))
    local root = construct("/Script/UMG.VerticalBox", width_box or border, next_uid("Root"))
    if is_valid(width_box) then
        pcall(function()
            width_box:SetWidthOverride(PANEL_W - PANEL_PAD * 2)
            width_box:SetContent(root)
            border:SetContent(width_box)
        end)
    else
        pcall(function() border:SetContent(root) end)
    end

    add_vbox(root, make_label(root, next_uid("title"), "Teleportacja", 21, COL_TITLE), SECTION_GAP)

    local name_row = construct("/Script/UMG.VerticalBox", root, next_uid("NameRow"))
    add_vbox(name_row, make_label(name_row, next_uid("nl"), "Nazwa nowego punktu", 12, COL_SECTION), 4)
    name_edit = construct("/Script/UMG.EditableTextBox", name_row, next_uid("NameEdit"))
    pcall(function()
        name_edit:SetHintText(ftext("Nazwa punktu"))
        name_edit:SetText(ftext(""))
    end)
    add_vbox(name_row, name_edit, 0)
    add_vbox(root, name_row, ITEM_GAP)

    local save_wrap, save_btn = make_button(root, next_uid("Save"), "Zapisz obecną pozycję", COL_ACCENT)
    add_vbox(root, save_wrap, SECTION_GAP)
    register_click(save_btn, panel_save)

    add_vbox(root, make_label(root, next_uid("pl"), "Punkty zapisane", 12, COL_SECTION), ITEM_GAP)
    local points_scroll
    points_scroll, list_host = make_scroll_list(root, next_uid("List"))
    add_vbox(root, points_scroll, ITEM_GAP)

    local actions = construct("/Script/UMG.HorizontalBox", root, next_uid("Actions"))
    local tp_wrap, tp_btn = make_button(actions, next_uid("TP"), "Teleportuj", COL_ACCENT)
    local del_wrap, del_btn = make_button(actions, next_uid("Del"), "Usuń", COL_DELETE)
    tp_btn_ref, del_btn_ref = tp_btn, del_btn
    add_hbox(actions, tp_wrap, ITEM_GAP, true)
    add_hbox(actions, del_wrap, 0, true)
    add_vbox(root, actions, SECTION_GAP)
    register_click(tp_btn, panel_teleport)
    register_click(del_btn, panel_delete)

    add_vbox(root, make_label(root, next_uid("pins"), "Pinezki z mapy", 12, COL_SECTION), ITEM_GAP)
    local pins_scroll
    pins_scroll, pin_list_host = make_scroll_list(root, next_uid("PinList"))
    add_vbox(root, pins_scroll, ITEM_GAP)

    local pin_actions = construct("/Script/UMG.HorizontalBox", root, next_uid("PinActions"))
    local refresh_wrap, refresh_btn = make_button(pin_actions, next_uid("PinRef"), "Odśwież", color(0.25, 0.35, 0.45, 0.95))
    local pin_tp_wrap, pin_tp_btn = make_button(pin_actions, next_uid("PinTP"), "Teleportuj", COL_ACCENT)
    pin_tp_btn_ref = pin_tp_btn
    add_hbox(pin_actions, refresh_wrap, ITEM_GAP, true)
    add_hbox(pin_actions, pin_tp_wrap, 0, true)
    add_vbox(root, pin_actions, SECTION_GAP)
    register_click(refresh_btn, panel_refresh_pins)
    register_click(pin_tp_btn, panel_tp_pin)

    local max_wrap, max_btn = make_button(root, next_uid("MaxStats"), "Max staty", COL_MAX)
    add_vbox(root, max_wrap, ITEM_GAP)
    register_click(max_btn, panel_max_stats)

    status_label = make_label(root, next_uid("Status"),
        panel_status ~= "" and panel_status or "Status: F9 zamyka panel · F4 max staty", 11, COL_NEUTRAL)
    add_vbox(root, wrap_height(root, status_label, 32), 0)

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
                    set_panel_status("Nie udało się otworzyć panelu UMG", "error")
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

if Key.LEFT_MOUSE_BUTTON ~= nil then
    RegisterKeyBind(Key.LEFT_MOUSE_BUTTON, function()
        if panel_open then
            mouse_click_pending = true
        end
    end)
end

load_points()
log("załadowano v2 (panel UMG); MOD_DIR=" .. MOD_DIR .. "; wpisz tphelp; F9 = panel; F4 = max staty")
