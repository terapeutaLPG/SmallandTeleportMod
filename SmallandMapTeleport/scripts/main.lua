local PREFIX = "[SmallandMapTeleport]"
local saved_position = nil
local operation_pending = false

local function log(message)
    print(string.format("%s %s\n", PREFIX, tostring(message)))
end

local function is_valid(object)
    if object == nil then
        return false
    end

    local ok, valid = pcall(function()
        return object:IsValid()
    end)
    return ok and valid == true
end

local function same_object(left, right)
    if not is_valid(left) or not is_valid(right) then
        return false
    end

    local ok, equal = pcall(function()
        return left == right
    end)
    return ok and equal == true
end

local function object_name(object)
    if not is_valid(object) then
        return "<invalid>"
    end

    local ok, name = pcall(function()
        return object:GetFullName()
    end)
    return ok and name or "<name unavailable>"
end

local function local_player_context()
    local controllers = FindAllOf("PlayerController")
    if controllers == nil then
        return nil, "nie znaleziono żadnego PlayerController"
    end

    local local_controllers = {}
    for _, controller in ipairs(controllers) do
        if is_valid(controller) then
            local ok, is_local = pcall(function()
                return controller:IsLocalController()
            end)
            if ok and is_local == true then
                table.insert(local_controllers, controller)
            end
        end
    end

    if #local_controllers ~= 1 then
        return nil, string.format(
            "oczekiwano jednego lokalnego PlayerController, znaleziono: %d",
            #local_controllers
        )
    end

    local controller = local_controllers[1]
    local pawn = nil
    local pawn_ok = pcall(function()
        pawn = controller.Pawn
    end)
    if not pawn_ok or not is_valid(pawn) then
        local getter_ok = pcall(function()
            pawn = controller:GetPawn()
        end)
        if not getter_ok or not is_valid(pawn) then
            return nil, "lokalny kontroler nie ma poprawnego Pawn"
        end
    end

    local world = nil
    local world_ok = pcall(function()
        world = pawn:GetWorld()
    end)
    if not world_ok or not is_valid(world) then
        return nil, "Pawn nie należy do poprawnego UWorld"
    end

    local controller_world = nil
    local controller_world_ok = pcall(function()
        controller_world = controller:GetWorld()
    end)
    if not controller_world_ok or not same_object(world, controller_world) then
        return nil, "PlayerController i Pawn należą do różnych światów"
    end

    return {
        controller = controller,
        pawn = pawn,
        world = world,
    }
end

local function tarray_count(array)
    if array == nil then
        return nil
    end

    local ok, count = pcall(function()
        return array:GetArrayNum()
    end)
    if ok and type(count) == "number" then
        return count
    end
    return nil
end

local function confirm_standalone(context)
    -- Fail closed. At least one standard Unreal indicator must be readable,
    -- and no multiplayer indicator may be present.
    local checked_indicator = false

    local net_driver = nil
    local net_driver_readable = pcall(function()
        net_driver = context.world.NetDriver
    end)
    if net_driver_readable then
        checked_indicator = true
        if is_valid(net_driver) then
            return false, "UWorld ma aktywny NetDriver (sesja sieciowa)"
        end
    end

    local game_state = nil
    local game_state_readable = pcall(function()
        game_state = context.world.GameState
    end)
    if game_state_readable and is_valid(game_state) then
        local player_array = nil
        local player_array_readable = pcall(function()
            player_array = game_state.PlayerArray
        end)
        if player_array_readable then
            local player_count = tarray_count(player_array)
            if player_count ~= nil then
                checked_indicator = true
                if player_count > 1 then
                    return false, string.format(
                        "GameState.PlayerArray zawiera %d graczy",
                        player_count
                    )
                end
            end
        end
    end

    if not checked_indicator then
        return false, "nie udało się potwierdzić trybu solo; teleport anulowany"
    end

    return true
end

local function read_location(pawn)
    local location = nil
    local ok, err = pcall(function()
        location = pawn:K2_GetActorLocation()
    end)
    if not ok or location == nil then
        return nil, "K2_GetActorLocation nie powiodło się: " .. tostring(err)
    end

    local xyz_ok, x, y, z = pcall(function()
        return location.X, location.Y, location.Z
    end)
    if not xyz_ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil, "K2_GetActorLocation nie zwróciło poprawnego FVector"
    end

    return { X = x, Y = y, Z = z }
end

local function read_rotation(pawn)
    local rotation = nil
    local ok, err = pcall(function()
        rotation = pawn:K2_GetActorRotation()
    end)
    if not ok or rotation == nil then
        return nil, "K2_GetActorRotation nie powiodło się: " .. tostring(err)
    end

    local values_ok, pitch, yaw, roll = pcall(function()
        return rotation.Pitch, rotation.Yaw, rotation.Roll
    end)
    if not values_ok then
        return nil, "K2_GetActorRotation nie zwróciło poprawnego FRotator"
    end

    return { Pitch = pitch, Yaw = yaw, Roll = roll }
end

local function distance_squared(left, right)
    local dx = left.X - right.X
    local dy = left.Y - right.Y
    local dz = left.Z - right.Z
    return dx * dx + dy * dy + dz * dz
end

local function queue_game_thread(label, callback)
    if operation_pending then
        log(label .. ": poprzednia operacja jeszcze oczekuje")
        return
    end

    operation_pending = true
    ExecuteInGameThread(function()
        local ok, err = xpcall(callback, debug.traceback)
        operation_pending = false
        if not ok then
            log(label .. ": błąd Lua; operacja przerwana: " .. tostring(err))
        end
    end)
end

local function save_position()
    queue_game_thread("F6", function()
        local context, context_error = local_player_context()
        if context == nil then
            log("F6: nie zapisano pozycji: " .. context_error)
            return
        end

        local location, location_error = read_location(context.pawn)
        if location == nil then
            log("F6: nie zapisano pozycji: " .. location_error)
            return
        end

        saved_position = {
            X = location.X,
            Y = location.Y,
            Z = location.Z,
            world = context.world,
            world_name = object_name(context.world),
        }

        log(string.format(
            "F6: zapisano pozycję X=%.6f Y=%.6f Z=%.6f; world=%s",
            location.X,
            location.Y,
            location.Z,
            saved_position.world_name
        ))
    end)
end

local function restore_position()
    queue_game_thread("F7", function()
        if saved_position == nil then
            log("F7: brak zapisanej pozycji; najpierw naciśnij F6")
            return
        end

        local context, context_error = local_player_context()
        if context == nil then
            log("F7: teleport anulowany: " .. context_error)
            return
        end

        if not same_object(saved_position.world, context.world) then
            log("F7: teleport anulowany: zapis pochodzi z innego lub już nieważnego świata")
            return
        end

        local standalone, standalone_error = confirm_standalone(context)
        if not standalone then
            log("F7: teleport anulowany: " .. standalone_error)
            return
        end

        local rotation, rotation_error = read_rotation(context.pawn)
        if rotation == nil then
            log("F7: teleport anulowany: " .. rotation_error)
            return
        end

        local destination = {
            X = saved_position.X,
            Y = saved_position.Y,
            Z = saved_position.Z,
        }
        local call_ok, teleported = pcall(function()
            return context.pawn:K2_TeleportTo(destination, rotation)
        end)
        if not call_ok then
            log("F7: K2_TeleportTo zgłosiło błąd; teleport anulowany: " .. tostring(teleported))
            return
        end
        if teleported == false then
            log("F7: K2_TeleportTo odrzuciło miejsce docelowe")
            return
        end

        local actual, actual_error = read_location(context.pawn)
        if actual == nil then
            log("F7: wywołano teleport, ale nie udało się potwierdzić wyniku: " .. actual_error)
            return
        end

        -- Five Unreal units allows for the engine's collision adjustment while
        -- still detecting a failed or redirected teleport.
        if distance_squared(actual, destination) > 25.0 then
            log(string.format(
                "F7: wynik poza tolerancją; cel=(%.6f, %.6f, %.6f), wynik=(%.6f, %.6f, %.6f)",
                destination.X,
                destination.Y,
                destination.Z,
                actual.X,
                actual.Y,
                actual.Z
            ))
            return
        end

        log(string.format(
            "F7: teleport potwierdzony X=%.6f Y=%.6f Z=%.6f",
            actual.X,
            actual.Y,
            actual.Z
        ))
    end)
end

local function pin_teleport_disabled()
    log(
        "F8: funkcja wyłączona. Nazwy i semantyka własnej pinezki Smalland " ..
        "nie zostały jeszcze potwierdzone danymi z działającej gry; użyj osobnego diagnostyka."
    )
end

RegisterKeyBind(Key.F6, save_position)
RegisterKeyBind(Key.F7, restore_position)
RegisterKeyBind(Key.F8, pin_teleport_disabled)

local version = "nieznana"
if UE4SS ~= nil and UE4SS.GetVersion ~= nil then
    local ok, major, minor, hotfix = pcall(function()
        return UE4SS:GetVersion()
    end)
    if not ok then
        ok, major, minor, hotfix = pcall(function()
            return UE4SS.GetVersion()
        end)
    end
    if ok then
        version = string.format("%d.%d.%d", major, minor, hotfix)
    end
end

log("załadowano; UE4SS=" .. version .. "; F6=zapis, F7=powrót, F8=wyłączone do weryfikacji pinezki")
