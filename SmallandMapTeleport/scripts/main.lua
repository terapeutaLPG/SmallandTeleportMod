local PREFIX = "[SmallandMapTeleport]"
local SAVE_PATH = "Mods/SmallandMapTeleport/Saved/points.tsv"
local UI_ACTOR_CLASS = "BP_SMT_ModActor_C"
local FORMAT_VERSION = "SMT1"
local MAP_ANNOTATIONS_CLASS = "BP_SG_MapAnnotations_C"
local MARKED_POSITION_NAMES = {
    "Position",
    "Position_4_6C69C0594D37355B7CD64FA5E6518127",
}
local MARKED_LABEL_NAMES = {
    "String",
    "String_5_93B2D7AB406244468B34F8B6C31234F7",
}

local UEHelpers = nil
pcall(function() UEHelpers = require("UEHelpers") end)

local quick_position = nil
local operation_pending = false
local points = {}
local next_point_id = 1

local function log(message)
    print(string.format("%s %s\n", PREFIX, tostring(message)))
end

local function is_valid(object)
    if object == nil then return false end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid == true
end

local function same_object(left, right)
    if not is_valid(left) or not is_valid(right) then
        return false
    end

    local ok, left_address, right_address = pcall(function()
        return left:GetAddress(), right:GetAddress()
    end)

    return ok
        and type(left_address) == "number"
        and type(right_address) == "number"
        and left_address ~= 0
        and left_address == right_address
end

local function object_name(object)
    if not is_valid(object) then return "<invalid>" end
    local ok, name = pcall(function() return object:GetFullName() end)
    return ok and name or "<name unavailable>"
end

local function trim(value)
    return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clean_point_name(value)
    local name = trim(value):gsub("[\r\n\t]", " "):gsub("%s%s+", " ")
    if name == "" then return nil, "Wpisz nazwę punktu." end
    if #name > 80 then return nil, "Nazwa może mieć najwyżej 80 bajtów." end
    return name
end

local function percent_encode(value)
    return (tostring(value):gsub("([^%w%-%._ ])", function(character)
        return string.format("%%%02X", string.byte(character))
    end):gsub(" ", "%%20"))
end

local function percent_decode(value)
    return (tostring(value):gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function split_tabs(line)
    local fields = {}
    local start = 1
    while true do
        local position = string.find(line, "\t", start, true)
        if position == nil then
            table.insert(fields, string.sub(line, start))
            break
        end
        table.insert(fields, string.sub(line, start, position - 1))
        start = position + 1
    end
    return fields
end

local function load_points()
    points = {}
    next_point_id = 1
    local file = io.open(SAVE_PATH, "r")
    if file == nil then
        log("brak pliku punktów; zostanie utworzony przy pierwszym zapisie")
        return
    end
    local header = file:read("*l")
    if header ~= FORMAT_VERSION then
        file:close()
        log("nieobsługiwany format pliku punktów; dane nie zostały wczytane")
        return
    end
    for line in file:lines() do
        local fields = split_tabs(line)
        if #fields == 6 then
            local numeric_id = tonumber(fields[1])
            local x, y, z = tonumber(fields[4]), tonumber(fields[5]), tonumber(fields[6])
            if numeric_id and x and y and z then
                table.insert(points, {
                    id = tostring(numeric_id),
                    name = percent_decode(fields[2]),
                    world_id = percent_decode(fields[3]),
                    X = x, Y = y, Z = z,
                })
                if numeric_id >= next_point_id then next_point_id = numeric_id + 1 end
            end
        end
    end
    file:close()
    log(string.format("wczytano %d zapisanych punktów", #points))
end

local function persist_points()
    local file, open_error = io.open(SAVE_PATH, "w")
    if file == nil then
        return false, "Nie można zapisać " .. SAVE_PATH .. ": " .. tostring(open_error)
    end
    file:write(FORMAT_VERSION, "\n")
    for _, point in ipairs(points) do
        file:write(string.format(
            "%s\t%s\t%s\t%.17g\t%.17g\t%.17g\n",
            point.id, percent_encode(point.name), percent_encode(point.world_id),
            point.X, point.Y, point.Z
        ))
    end
    file:close()
    return true
end

local function local_player_context()
    local controllers = FindAllOf("PlayerController")
    if controllers == nil then return nil, "Nie znaleziono PlayerController." end
    local local_controllers = {}
    for _, controller in ipairs(controllers) do
        if is_valid(controller) then
            local ok, is_local = pcall(function() return controller:IsLocalController() end)
            if ok and is_local == true then table.insert(local_controllers, controller) end
        end
    end
    if #local_controllers ~= 1 then
        return nil, string.format("Oczekiwano jednego lokalnego kontrolera, znaleziono: %d.", #local_controllers)
    end
    local controller = local_controllers[1]
    local pawn = nil
    pcall(function() pawn = controller.Pawn end)
    if not is_valid(pawn) then pcall(function() pawn = controller:GetPawn() end) end
    if not is_valid(pawn) then return nil, "Lokalny kontroler nie ma poprawnego Pawn." end
    local world = nil
    pcall(function() world = pawn:GetWorld() end)
    if not is_valid(world) then return nil, "Pawn nie należy do poprawnego świata." end
    local controller_world = nil
    pcall(function() controller_world = controller:GetWorld() end)
    if not same_object(world, controller_world) then
        return nil, "PlayerController i Pawn należą do różnych światów."
    end
    return { controller = controller, pawn = pawn, world = world }
end

local function tarray_count(array)
    if array == nil then return nil end
    local ok, count = pcall(function() return array:GetArrayNum() end)
    return ok and type(count) == "number" and count or nil
end

local function confirm_standalone(context)
    local checked_indicator = false
    local net_driver = nil
    local net_driver_readable = pcall(function() net_driver = context.world.NetDriver end)
    if net_driver_readable then
        checked_indicator = true
        if is_valid(net_driver) then return false, "Aktywny NetDriver: teleport działa tylko solo." end
    end
    local game_state = nil
    pcall(function() game_state = context.world.GameState end)
    if is_valid(game_state) then
        local player_array = nil
        local readable = pcall(function() player_array = game_state.PlayerArray end)
        if readable then
            local count = tarray_count(player_array)
            if count ~= nil then
                checked_indicator = true
                if count > 1 then return false, string.format("W świecie jest %d graczy.", count) end
            end
        end
    end
    if not checked_indicator then return false, "Nie udało się potwierdzić trybu solo." end
    return true
end

local function world_identifier(world)
    local identifier = object_name(world)
    if identifier == "<invalid>" or identifier == "<name unavailable>" then
        return nil, "Nie udało się odczytać identyfikatora świata."
    end
    return identifier
end

local function read_location(pawn)
    local location = nil
    local ok, err = pcall(function() location = pawn:K2_GetActorLocation() end)
    if not ok or location == nil then return nil, "K2_GetActorLocation: " .. tostring(err) end
    local xyz_ok, x, y, z = pcall(function() return location.X, location.Y, location.Z end)
    if not xyz_ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil, "K2_GetActorLocation nie zwróciło poprawnego FVector."
    end
    return { X = x, Y = y, Z = z }
end

local function read_rotation(pawn)
    local rotation = nil
    local ok, err = pcall(function() rotation = pawn:K2_GetActorRotation() end)
    if not ok or rotation == nil then return nil, "K2_GetActorRotation: " .. tostring(err) end
    local values_ok, pitch, yaw, roll = pcall(function()
        return rotation.Pitch, rotation.Yaw, rotation.Roll
    end)
    if not values_ok then return nil, "K2_GetActorRotation nie zwróciło FRotator." end
    return { Pitch = pitch, Yaw = yaw, Roll = roll }
end

local function distance_squared(left, right)
    local dx, dy, dz = left.X - right.X, left.Y - right.Y, left.Z - right.Z
    return dx * dx + dy * dy + dz * dz
end

local function ui_actor_for_world(world)
    local actors = FindAllOf(UI_ACTOR_CLASS) or {}
    for _, actor in ipairs(actors) do
        if is_valid(actor) then
            local actor_world = nil
            pcall(function() actor_world = actor:GetWorld() end)
            if same_object(actor_world, world) then return actor end
        end
    end
    return nil
end

local function preflight_landing(context, destination)
    local ui_actor = ui_actor_for_world(context.world)
    if not is_valid(ui_actor) then
        return nil, "Brak LogicModu UMG, który sprawdza grunt i miejsce dla postaci."
    end
    local accepted = nil
    local ok, call_error = pcall(function()
        accepted = ui_actor:SMT_ValidateLanding(context.pawn, destination)
    end)
    if not ok then return nil, "Walidacja lądowania nie działa: " .. tostring(call_error) end
    local message = "Miejsce docelowe zostało odrzucone."
    pcall(function()
        local value = ui_actor.SMT_ValidationMessage
        message = value.ToString and value:ToString() or tostring(value)
    end)
    if accepted ~= true then return nil, message end
    local validated = nil
    pcall(function() validated = ui_actor.SMT_ValidatedDestination end)
    if validated == nil then return nil, "Walidator nie zwrócił bezpiecznego punktu lądowania." end
    local values_ok, x, y, z = pcall(function() return validated.X, validated.Y, validated.Z end)
    if not values_ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil, "Walidator zwrócił niepoprawny FVector."
    end
    return { X = x, Y = y, Z = z }
end

local function teleport_destination(context, destination, require_preflight)
    local standalone, standalone_error = confirm_standalone(context)
    if not standalone then return false, standalone_error end
    local target = destination
    if require_preflight then
        local validated, validation_error = preflight_landing(context, destination)
        if validated == nil then return false, validation_error end
        target = validated
    end
    local rotation, rotation_error = read_rotation(context.pawn)
    if rotation == nil then return false, rotation_error end
    local call_ok, teleported = pcall(function()
        return context.pawn:K2_TeleportTo(target, rotation)
    end)
    if not call_ok then return false, "K2_TeleportTo: " .. tostring(teleported) end
    if teleported == false then return false, "Postać nie mieści się w miejscu docelowym." end
    local actual, actual_error = read_location(context.pawn)
    if actual == nil then return false, "Nie można potwierdzić wyniku: " .. actual_error end
    if distance_squared(actual, target) > 25.0 then
        return false, string.format(
            "Silnik przesunął postać poza tolerancję; wynik %.2f, %.2f, %.2f.",
            actual.X, actual.Y, actual.Z
        )
    end
    return true, string.format("Teleportowano: %.2f, %.2f, %.2f.", actual.X, actual.Y, actual.Z), actual, target
end

local function notify_player(context, message)
    log(message)
    if context == nil or not is_valid(context.controller) then return end
    pcall(function()
        context.controller:ClientMessage(message)
    end)
    if UEHelpers == nil then return end
    local ksl = nil
    pcall(function() ksl = UEHelpers.GetKismetSystemLibrary() end)
    if not is_valid(ksl) then return end
    pcall(function()
        ksl:PrintString(
            context.world,
            tostring(message),
            true,
            true,
            { R = 1.0, G = 0.85, B = 0.2, A = 1.0 },
            6.0
        )
    end)
end

local function read_xyz_value(value)
    if value == nil then return nil end
    local ok, x, y, z = pcall(function() return value.X, value.Y, value.Z end)
    if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
        return { X = x, Y = y, Z = z }
    end
    return nil
end

local function property_value(object, name)
    if not is_valid(object) then return nil end
    local ok, value = pcall(function() return object:GetPropertyValue(name) end)
    if ok then return value end
    ok, value = pcall(function() return object[name] end)
    if ok then return value end
    return nil
end

local function struct_field(object, names)
    for _, name in ipairs(names) do
        local value = property_value(object, name)
        if value ~= nil then return value, name end
    end
    return nil, nil
end

local function tarray_items(array)
    local items = {}
    if array == nil then return items end
    local count = tarray_count(array)
    if count == nil then
        local ok, length = pcall(function() return #array end)
        if ok and type(length) == "number" then count = length end
    end
    if type(count) ~= "number" or count <= 0 then return items end
    for index = 1, count do
        local item = nil
        local ok = pcall(function() item = array[index] end)
        if (not ok or item == nil) and index - 1 >= 0 then
            ok = pcall(function() item = array[index - 1] end)
        end
        if (not ok or item == nil) then
            pcall(function() item = array:Get(index - 1) end)
        end
        if item ~= nil then table.insert(items, item) end
    end
    return items
end

local function marked_location_from_entry(entry)
    local position_value = struct_field(entry, MARKED_POSITION_NAMES)
    local position = read_xyz_value(position_value)
    if position == nil then return nil end
    local label_value = struct_field(entry, MARKED_LABEL_NAMES)
    local label = ""
    if label_value ~= nil then
        local ok, text = pcall(function()
            if type(label_value) == "string" then return label_value end
            if label_value.ToString then return label_value:ToString() end
            return tostring(label_value)
        end)
        if ok and text ~= nil then label = tostring(text) end
    end
    return {
        X = position.X,
        Y = position.Y,
        Z = position.Z,
        label = label,
        source = "runtime",
    }
end

local function annotations_candidates()
    local found = {}
    local seen = {}
    local function add(object)
        if not is_valid(object) then return end
        local name = object_name(object)
        if seen[name] then return end
        seen[name] = true
        table.insert(found, object)
    end
    local by_class = FindAllOf(MAP_ANNOTATIONS_CLASS) or {}
    for _, object in ipairs(by_class) do add(object) end
    local first = FindFirstOf(MAP_ANNOTATIONS_CLASS)
    add(first)
    return found
end

local function last_pin_from_annotations(object)
    local locations = property_value(object, "MarkedLocations")
    local items = tarray_items(locations)
    if #items == 0 then return nil end
    for index = #items, 1, -1 do
        local pin = marked_location_from_entry(items[index])
        if pin ~= nil then
            pin.source = object_name(object)
            pin.index = index
            pin.count = #items
            return pin
        end
    end
    return nil
end

local function parse_marked_locations_from_save(binary)
    local pins = {}
    local needle = "Position_4_6C69C0594D37355B7CD64FA5E6518127"
    local start = 1
    while true do
        local at = string.find(binary, needle, start, true)
        if at == nil then break end
        local vector_at = string.find(binary, "Vector\0", at, true)
        if vector_at ~= nil and vector_at < at + 160 then
            local data_at = vector_at + 7 + 17
            if data_at + 11 <= #binary then
                local x, y, z = string.unpack("<fff", binary, data_at)
                if type(x) == "number" and type(y) == "number" and type(z) == "number"
                    and x == x and y == y and z == z then
                    table.insert(pins, {
                        X = x, Y = y, Z = z,
                        label = "",
                        source = "save",
                        index = #pins + 1,
                    })
                end
            end
        end
        start = at + #needle
    end
    return pins
end

local function save_annotation_paths()
    local paths = {}
    local roots = {
        os.getenv("LOCALAPPDATA"),
        os.getenv("USERPROFILE"),
    }
    for _, root in ipairs(roots) do
        if root ~= nil and root ~= "" then
            table.insert(paths, root .. "\\SMALLAND\\Saved\\SaveGames")
        end
    end
    return paths
end

local function list_ma_save_files()
    local files = {}
    for _, directory in ipairs(save_annotation_paths()) do
        local command = string.format('cmd /c dir /b /a-d /o-d "%s\\*_MA.sav" 2>nul', directory)
        local handle = io.popen(command)
        if handle ~= nil then
            for line in handle:lines() do
                local name = trim(line)
                if name ~= "" and not string.find(name, "_L%d+%.sav$") then
                    table.insert(files, directory .. "\\" .. name)
                end
            end
            handle:close()
        end
    end
    return files
end

local function last_pin_from_save_files()
    for _, path in ipairs(list_ma_save_files()) do
        local handle = io.open(path, "rb")
        if handle ~= nil then
            local binary = handle:read("*a")
            handle:close()
            if binary ~= nil and #binary > 0 then
                local pins = parse_marked_locations_from_save(binary)
                if #pins > 0 then
                    local pin = pins[#pins]
                    pin.source = path
                    pin.count = #pins
                    pin.index = #pins
                    return pin
                end
            end
        end
    end
    return nil
end

local function find_last_own_pin()
    local runtime_best = nil
    for _, object in ipairs(annotations_candidates()) do
        local pin = last_pin_from_annotations(object)
        if pin ~= nil then
            if runtime_best == nil or (pin.index or 0) >= (runtime_best.index or 0) then
                runtime_best = pin
            end
        end
    end
    if runtime_best ~= nil then return runtime_best end
    return last_pin_from_save_files()
end

local function try_map_to_world(context, map_x, map_y)
    local names = {
        "WBP_WorldMap_C",
        "BP_WorldMap_C",
        "WorldMap_C",
        "WBP_Map_C",
    }
    for _, class_name in ipairs(names) do
        local objects = FindAllOf(class_name) or {}
        for _, object in ipairs(objects) do
            if is_valid(object) then
                for _, method in ipairs({ "GetWorldLocation", "GetWorldLocationRaw", "MapToWorld", "ConvertMapToWorld" }) do
                    local ok, result = pcall(function()
                        return object[method](object, map_x, map_y)
                    end)
                    local xyz = read_xyz_value(result)
                    if ok and xyz ~= nil then
                        return xyz, method .. "@" .. object_name(object)
                    end
                    ok, result = pcall(function()
                        return object[method](object, { X = map_x, Y = map_y })
                    end)
                    xyz = read_xyz_value(result)
                    if ok and xyz ~= nil then
                        return xyz, method .. "@" .. object_name(object)
                    end
                end
            end
        end
    end
    if is_valid(context.controller) then
        for _, method in ipairs({ "GetWorldLocation", "MapToWorld" }) do
            local ok, result = pcall(function()
                return context.controller[method](context.controller, map_x, map_y)
            end)
            local xyz = read_xyz_value(result)
            if ok and xyz ~= nil then
                return xyz, method .. "@controller"
            end
        end
    end
    return nil, nil
end

local function pin_to_world_xy(context, pin)
    local scale = math.max(math.abs(pin.X), math.abs(pin.Y))
    if scale > 100.0 then
        return { X = pin.X, Y = pin.Y, Z = pin.Z }, "world"
    end
    local converted, how = try_map_to_world(context, pin.X, pin.Y)
    if converted ~= nil then
        return converted, "map->" .. tostring(how)
    end
    return nil, "układ mapy bez znanej konwersji"
end

local function capsule_half_height(pawn)
    local half = 88.0
    pcall(function()
        local capsule = pawn.CapsuleComponent
        if capsule ~= nil then
            local value = capsule.CapsuleHalfHeight
            if type(value) == "number" then half = value end
        end
    end)
    pcall(function()
        local capsule = pawn:GetComponentByClass(StaticFindObject("/Script/Engine.CapsuleComponent"))
        if is_valid(capsule) and type(capsule.CapsuleHalfHeight) == "number" then
            half = capsule.CapsuleHalfHeight
        end
    end)
    return half
end

local function line_trace_ground(context, x, y, reference_z)
    if UEHelpers == nil then return nil, "Brak UEHelpers do śledzenia gruntu." end
    local ksl = nil
    pcall(function() ksl = UEHelpers.GetKismetSystemLibrary() end)
    if not is_valid(ksl) then return nil, "KismetSystemLibrary niedostępne." end
    local start_z = reference_z + 5000.0
    local end_z = reference_z - 20000.0
    if math.abs(reference_z) < 1.0 then
        local player = read_location(context.pawn)
        if player ~= nil then
            start_z = player.Z + 5000.0
            end_z = player.Z - 20000.0
        else
            start_z = 100000.0
            end_z = -100000.0
        end
    end
    local hit_result = {}
    local actors_to_ignore = { context.pawn }
    local was_hit = false
    local ok, err = pcall(function()
        was_hit = ksl:LineTraceSingle(
            context.pawn,
            { X = x, Y = y, Z = start_z },
            { X = x, Y = y, Z = end_z },
            0,
            true,
            actors_to_ignore,
            0,
            hit_result,
            true,
            { R = 0, G = 0, B = 0, A = 0 },
            { R = 0, G = 0, B = 0, A = 0 },
            0.0
        )
    end)
    if not ok then return nil, "LineTraceSingle: " .. tostring(err) end
    if was_hit ~= true then return nil, "Brak wczytanego gruntu pod pinezką." end
    local impact = read_xyz_value(hit_result.ImpactPoint)
    if impact == nil then
        pcall(function() impact = read_xyz_value(hit_result.Location) end)
    end
    if impact == nil then return nil, "Ślad gruntu bez ImpactPoint." end
    local normal_z = nil
    pcall(function() normal_z = hit_result.ImpactNormal.Z end)
    if type(normal_z) == "number" and normal_z < 0.65 then
        return nil, "Podłoże pod pinezką jest zbyt strome."
    end
    local half = capsule_half_height(context.pawn)
    return {
        X = x,
        Y = y,
        Z = impact.Z + half + 5.0,
        ground_z = impact.Z,
        normal_z = normal_z,
    }
end

local function resolve_safe_pin_destination(context, world_xy)
    local seed = {
        X = world_xy.X,
        Y = world_xy.Y,
        Z = world_xy.Z or 0.0,
    }
    local validated = preflight_landing(context, seed)
    if validated ~= nil then return validated, "logicmod" end
    local traced, trace_error = line_trace_ground(context, seed.X, seed.Y, seed.Z)
    if traced == nil then return nil, trace_error end
    return {
        X = traced.X,
        Y = traced.Y,
        Z = traced.Z,
    }, "linetrace"
end

local function teleport_to_last_pin()
    local context, context_error = local_player_context()
    if context == nil then return false, context_error end
    local pin = find_last_own_pin()
    if pin == nil then
        return false, "Brak własnej pinezki do teleportu."
    end
    log(string.format(
        "F8 pinezka: X=%.6f Y=%.6f Z=%.6f źródło=%s index=%s/%s label=%s",
        pin.X, pin.Y, pin.Z,
        tostring(pin.source),
        tostring(pin.index),
        tostring(pin.count),
        tostring(pin.label)
    ))
    local world_xy, conversion = pin_to_world_xy(context, pin)
    if world_xy == nil then
        return false, "Nie udało się przeliczyć współrzędnych pinezki na świat (" .. tostring(conversion) .. ")."
    end
    log(string.format(
        "F8 konwersja=%s worldXY=%.6f, %.6f",
        tostring(conversion),
        world_xy.X,
        world_xy.Y
    ))
    local destination, resolve_info = resolve_safe_pin_destination(context, world_xy)
    if destination == nil then
        return false, "Nie udało się ustalić bezpiecznego celu: " .. tostring(resolve_info)
    end
    log(string.format(
        "F8 cel XYZ=%.6f, %.6f, %.6f metoda=%s",
        destination.X, destination.Y, destination.Z,
        tostring(resolve_info)
    ))
    local ok, message, actual = teleport_destination(context, destination, false)
    if not ok then return false, message end
    if actual ~= nil then
        log(string.format(
            "F8 pozycja po teleporcie: X=%.6f Y=%.6f Z=%.6f",
            actual.X, actual.Y, actual.Z
        ))
    end
    return true, message
end

local function capture_current_position(name)
    local clean_name, name_error = clean_point_name(name)
    if clean_name == nil then return false, name_error end
    local context, context_error = local_player_context()
    if context == nil then return false, context_error end
    local world_id, world_error = world_identifier(context.world)
    if world_id == nil then return false, world_error end
    local location, location_error = read_location(context.pawn)
    if location == nil then return false, location_error end
    local point = {
        id = tostring(next_point_id), name = clean_name, world_id = world_id,
        X = location.X, Y = location.Y, Z = location.Z,
    }
    next_point_id = next_point_id + 1
    table.insert(points, point)
    local persisted, persist_error = persist_points()
    if not persisted then
        table.remove(points)
        next_point_id = next_point_id - 1
        return false, persist_error
    end
    return true, "Zapisano punkt: " .. clean_name
end

local function point_for_id(id)
    for index, point in ipairs(points) do
        if point.id == tostring(id) then return point, index end
    end
    return nil
end

local function teleport_to_point(id)
    local point = point_for_id(id)
    if point == nil then return false, "Wybrany punkt nie istnieje." end
    local context, context_error = local_player_context()
    if context == nil then return false, context_error end
    local world_id, world_error = world_identifier(context.world)
    if world_id == nil then return false, world_error end
    if point.world_id ~= world_id then return false, "Punkt pochodzi z innego świata." end
    local ok, message = teleport_destination(context, point, true)
    if ok then return true, "Teleportowano do punktu: " .. point.name end
    return false, message
end

local function delete_point(id)
    local point, index = point_for_id(id)
    if point == nil then return false, "Wybrany punkt nie istnieje." end
    table.remove(points, index)
    local persisted, persist_error = persist_points()
    if not persisted then
        table.insert(points, index, point)
        return false, persist_error
    end
    return true, "Usunięto punkt: " .. point.name
end

local function points_payload_for_current_world()
    local context, context_error = local_player_context()
    if context == nil then return "", context_error end
    local world_id, world_error = world_identifier(context.world)
    if world_id == nil then return "", world_error end
    local rows = {}
    for _, point in ipairs(points) do
        if point.world_id == world_id then
            table.insert(rows, string.format(
                "%s\t%s\tX %.2f  Y %.2f  Z %.2f",
                point.id, point.name, point.X, point.Y, point.Z
            ))
        end
    end
    return table.concat(rows, "\n"), ""
end

local function set_out(parameter, value)
    if parameter == nil then return end
    local ok, err = pcall(function() parameter:set(value) end)
    if not ok then log("nie udało się ustawić parametru wyjściowego UI: " .. tostring(err)) end
end

local function string_param(parameter)
    if parameter == nil then return "" end
    local ok, value = pcall(function() return parameter:get() end)
    if not ok or value == nil then return "" end
    local text_ok, text = pcall(function() return value:ToString() end)
    return text_ok and text or tostring(value)
end

local function ui_result(success, message, out_success, out_message, out_payload)
    set_out(out_success, success)
    set_out(out_message, message)
    local payload = points_payload_for_current_world()
    set_out(out_payload, payload)
    log(message)
end

RegisterCustomEvent("SMT_BackendGetState", function(_, out_payload, out_pin_available, out_message)
    local payload, payload_error = points_payload_for_current_world()
    local pin = find_last_own_pin()
    local pin_available = pin ~= nil
    local message = payload_error
    if message == "" then
        if pin_available then
            message = string.format(
                "Ostatnia pinezka: %.1f, %.1f, %.1f",
                pin.X, pin.Y, pin.Z
            )
        else
            message = "Brak własnej pinezki"
        end
    end
    set_out(out_payload, payload)
    set_out(out_pin_available, pin_available)
    set_out(out_message, message)
end)

RegisterCustomEvent("SMT_BackendSavePoint", function(_, name, out_success, out_message, out_payload)
    local success, message = capture_current_position(string_param(name))
    ui_result(success, message, out_success, out_message, out_payload)
end)

RegisterCustomEvent("SMT_BackendTeleportPoint", function(_, id, out_success, out_message, out_payload)
    local success, message = teleport_to_point(string_param(id))
    ui_result(success, message, out_success, out_message, out_payload)
end)

RegisterCustomEvent("SMT_BackendDeletePoint", function(_, id, out_success, out_message, out_payload)
    local success, message = delete_point(string_param(id))
    ui_result(success, message, out_success, out_message, out_payload)
end)

RegisterCustomEvent("SMT_BackendTeleportPin", function(_, out_success, out_message)
    local context = select(1, local_player_context())
    local success, message = teleport_to_last_pin()
    set_out(out_success, success)
    set_out(out_message, message)
    if context ~= nil then
        notify_player(context, message)
    else
        log(message)
    end
end)

local function queue_game_thread(label, callback)
    if operation_pending then log(label .. ": poprzednia operacja jeszcze oczekuje") return end
    operation_pending = true
    ExecuteInGameThread(function()
        local ok, err = xpcall(callback, debug.traceback)
        operation_pending = false
        if not ok then log(label .. ": błąd Lua: " .. tostring(err)) end
    end)
end

local function save_quick_position()
    queue_game_thread("F6", function()
        local context, context_error = local_player_context()
        if context == nil then log("F6: " .. context_error) return end
        local location, location_error = read_location(context.pawn)
        if location == nil then log("F6: " .. location_error) return end
        quick_position = {
            X = location.X, Y = location.Y, Z = location.Z,
            world = context.world, world_name = object_name(context.world),
        }
        log(string.format("F6: zapisano X=%.6f Y=%.6f Z=%.6f", location.X, location.Y, location.Z))
    end)
end

local function restore_quick_position()
    queue_game_thread("F7", function()
        if quick_position == nil then log("F7: najpierw naciśnij F6") return end
        local context, context_error = local_player_context()
        if context == nil then log("F7: " .. context_error) return end
        if not same_object(quick_position.world, context.world) then
            log("F7: zapis pochodzi z innego lub nieważnego świata")
            return
        end
        local _, message = teleport_destination(context, quick_position, false)
        log("F7: " .. message)
    end)
end

local function teleport_pin_hotkey()
    queue_game_thread("F8", function()
        local context = select(1, local_player_context())
        local _, message = teleport_to_last_pin()
        local text = "F8: " .. tostring(message)
        if context ~= nil then
            notify_player(context, text)
        else
            log(text)
        end
    end)
end

local function toggle_panel()
    queue_game_thread("Insert", function()
        local context, context_error = local_player_context()
        if context == nil then
            log("Insert: " .. context_error)
            return
        end
        local standalone, standalone_error = confirm_standalone(context)
        if not standalone then
            log("Insert: " .. standalone_error)
            return
        end
        local actor = ui_actor_for_world(context.world)
        if not is_valid(actor) then
            log("Insert: panel UMG nie jest zainstalowany; wymagany LogicMod BP_SMT_ModActor_C")
            return
        end
        local ok, err = pcall(function() actor:SMT_TogglePanel() end)
        if not ok then log("Insert: SMT_TogglePanel nie powiodło się: " .. tostring(err)) end
    end)
end

RegisterKeyBind(Key.F6, save_quick_position)
RegisterKeyBind(Key.F7, restore_quick_position)
RegisterKeyBind(Key.F8, teleport_pin_hotkey)
RegisterKeyBind(Key.INS, toggle_panel)

load_points()

local version = "nieznana"
if UE4SS ~= nil and UE4SS.GetVersion ~= nil then
    local ok, major, minor, hotfix = pcall(function() return UE4SS.GetVersion() end)
    if ok then version = string.format("%d.%d.%d", major, minor, hotfix) end
end
log("załadowano; UE4SS=" .. version .. "; F6=zapis szybki, F7=powrót, F8=pinezka, Insert=panel UMG")
