local PREFIX = "[SmallandMapTeleport][DIAG]"
local hooks_armed = false
local hooked_paths = {}
local MAX_CANDIDATES = 400
local MAX_HOOKS = 120

local discovery_terms = {
    "marker",
    "waypoint",
    "mappin",
    "map_pin",
    "custompin",
    "userpin",
    "mapmarker",
    "map_marker",
    "worldmap",
    "mapwidget",
    "mapmanager",
    "mapcomponent",
    "pointofinterest",
    "point_of_interest",
}

local property_terms = {
    "marker",
    "waypoint",
    "pin",
    "custom",
    "user",
    "location",
    "position",
    "coordinate",
    "world",
    "owner",
    "type",
    "category",
    "timestamp",
    "time",
}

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

local function full_name(object)
    if not is_valid(object) then
        return "<invalid>"
    end
    local ok, name = pcall(function()
        return object:GetFullName()
    end)
    return ok and name or "<unavailable>"
end

local function contains_term(text, terms)
    local lower = string.lower(tostring(text))
    for _, term in ipairs(terms) do
        if string.find(lower, term, 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function ue_type(value)
    if value == nil then
        return "nil"
    end
    local ok, value_type = pcall(function()
        return value:type()
    end)
    if ok then
        return tostring(value_type)
    end
    return type(value)
end

local function value_summary(value)
    if value == nil then
        return "nil"
    end

    local lua_type = type(value)
    if lua_type == "string" or lua_type == "number" or lua_type == "boolean" then
        return tostring(value)
    end

    if is_valid(value) then
        return full_name(value)
    end

    local ok, text = pcall(function()
        return value:ToString()
    end)
    if ok then
        return tostring(text)
    end

    local xyz_ok, x, y, z = pcall(function()
        return value.X, value.Y, value.Z
    end)
    if xyz_ok and (x ~= nil or y ~= nil or z ~= nil) then
        return string.format("{X=%s,Y=%s,Z=%s}", tostring(x), tostring(y), tostring(z))
    end

    local array_ok, count = pcall(function()
        return value:GetArrayNum()
    end)
    if array_ok then
        return string.format("TArray(num=%s)", tostring(count))
    end

    return string.format("%s(%s)", ue_type(value), tostring(value))
end

local function unwrap_parameter(value)
    local kind = ue_type(value)
    if kind == "RemoteUnrealParam" or kind == "LocalUnrealParam" then
        local ok, unwrapped = pcall(function()
            return value:get()
        end)
        if ok then
            return unwrapped
        end
    end
    return value
end

local function dump_class_schema(object, label)
    if not is_valid(object) then
        log(label .. " invalid")
        return
    end

    local class = nil
    local class_ok = pcall(function()
        class = object:GetClass()
    end)
    if not class_ok or not is_valid(class) then
        log(label .. " class unavailable for " .. full_name(object))
        return
    end

    local depth = 0
    while is_valid(class) and depth < 32 do
        log(string.format("SCHEMA %s depth=%d class=%s", label, depth, full_name(class)))

        local properties_ok, properties_error = pcall(function()
            class:ForEachProperty(function(property)
                local property_name = property:GetFName():ToString()
                log(string.format(
                    "SCHEMA_PROPERTY %s class=%s name=%s type=%s",
                    label,
                    full_name(class),
                    property_name,
                    property:GetClass():GetFName():ToString()
                ))
            end)
        end)
        if not properties_ok then
            log("SCHEMA_ERROR properties " .. tostring(properties_error))
        end

        local functions_ok, functions_error = pcall(function()
            class:ForEachFunction(function(func)
                local name = full_name(func)
                if contains_term(name, discovery_terms) or contains_term(name, property_terms) then
                    log(string.format("SCHEMA_FUNCTION %s name=%s", label, name))
                end
            end)
        end)
        if not functions_ok then
            log("SCHEMA_ERROR functions " .. tostring(functions_error))
        end

        local super = nil
        local super_ok = pcall(function()
            super = class:GetSuperStruct()
        end)
        if not super_ok or not is_valid(super) then
            break
        end
        class = super
        depth = depth + 1
    end
end

local function dump_matching_values(object, label)
    if not is_valid(object) then
        return
    end

    local class = object:GetClass()
    local seen = {}
    local depth = 0
    while is_valid(class) and depth < 32 do
        local ok, err = pcall(function()
            class:ForEachProperty(function(property)
                local name = property:GetFName():ToString()
                if not seen[name] and contains_term(name, property_terms) then
                    seen[name] = true
                    local read_ok, value = pcall(function()
                        return object:GetPropertyValue(name)
                    end)
                    if read_ok then
                        log(string.format(
                            "VALUE %s property=%s kind=%s value=%s",
                            label,
                            name,
                            ue_type(value),
                            value_summary(value)
                        ))
                    else
                        log(string.format("VALUE_ERROR %s property=%s error=%s", label, name, tostring(value)))
                    end
                end
            end)
        end)
        if not ok then
            log("VALUE_SCHEMA_ERROR " .. label .. " " .. tostring(err))
        end

        local super = class:GetSuperStruct()
        if not is_valid(super) then
            break
        end
        class = super
        depth = depth + 1
    end
end

local function find_context()
    local controllers = FindAllOf("PlayerController") or {}
    for _, controller in ipairs(controllers) do
        if is_valid(controller) then
            local ok, is_local = pcall(function()
                return controller:IsLocalController()
            end)
            if ok and is_local then
                local pawn = nil
                pcall(function()
                    pawn = controller.Pawn
                end)
                if not is_valid(pawn) then
                    pcall(function()
                        pawn = controller:GetPawn()
                    end)
                end
                local world = nil
                if is_valid(pawn) then
                    pcall(function()
                        world = pawn:GetWorld()
                    end)
                end
                return controller, pawn, world
            end
        end
    end
    return nil, nil, nil
end

local function log_environment()
    local ue4ss_version = "unknown"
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
            ue4ss_version = string.format("%d.%d.%d", major, minor, hotfix)
        end
    end

    local unreal_version = "unknown"
    if UnrealVersion ~= nil then
        local ok, major, minor = pcall(function()
            return UnrealVersion:GetMajor(), UnrealVersion:GetMinor()
        end)
        if ok then
            unreal_version = string.format("%d.%d", major, minor)
        end
    end
    log(string.format("ENV UE4SS=%s Unreal=%s", ue4ss_version, unreal_version))
end

local function hook_candidate(path)
    if hooks_armed or hooked_paths[path] then
        return false
    end
    if path == nil or path == "" then
        return false
    end

    local hook_path = string.gsub(path, "^Function%s+", "")
    local ok, pre_id, post_id = pcall(function()
        return RegisterHook(hook_path, function(context, ...)
            local parts = { "HOOK path=" .. hook_path, "context=" .. full_name(context) }
            for index = 1, select("#", ...) do
                local parameter = unwrap_parameter(select(index, ...))
                table.insert(parts, string.format(
                    "arg%d[%s]=%s",
                    index,
                    ue_type(parameter),
                    value_summary(parameter)
                ))
            end
            log(table.concat(parts, " | "))
        end)
    end)
    if ok then
        hooked_paths[hook_path] = { pre_id, post_id }
        log("HOOK_ARMED " .. hook_path)
        return true
    end
    log("HOOK_ERROR path=" .. hook_path .. " error=" .. tostring(pre_id))
    return false
end

local function scan_candidates(arm_hooks)
    local object_count = 0
    local function_count = 0
    local hook_count = 0
    local candidate_objects = {}
    local candidate_functions = {}

    ForEachUObject(function(object)
        if not is_valid(object) then
            return
        end

        local name = full_name(object)
        if contains_term(name, discovery_terms) then
            local is_function = string.find(name, "Function ", 1, true) == 1
            if is_function then
                function_count = function_count + 1
                log("CANDIDATE_FUNCTION " .. name)
                if #candidate_functions < MAX_HOOKS then
                    table.insert(candidate_functions, name)
                end
            elseif object_count < MAX_CANDIDATES then
                object_count = object_count + 1
                table.insert(candidate_objects, { object = object, name = name })
            end
        end
    end)

    -- Do reflection and hook registration after GUObjectArray iteration. This
    -- avoids re-entering object discovery while UE4SS is walking the array.
    for index, candidate in ipairs(candidate_objects) do
        if is_valid(candidate.object) then
            local class_name = "<unavailable>"
            pcall(function()
                class_name = full_name(candidate.object:GetClass())
            end)
            log(string.format(
                "CANDIDATE_OBJECT #%d name=%s class=%s",
                index,
                candidate.name,
                class_name
            ))
            dump_matching_values(candidate.object, "candidate#" .. index)
        end
    end

    if arm_hooks then
        for _, path in ipairs(candidate_functions) do
            if hook_candidate(path) then
                hook_count = hook_count + 1
            end
        end
    end

    if arm_hooks then
        hooks_armed = true
    end
    log(string.format(
        "CANDIDATE_SUMMARY objects=%d functions=%d hooks_armed_now=%d capped_objects=%s capped_hooks=%s",
        object_count,
        function_count,
        hook_count,
        tostring(object_count >= MAX_CANDIDATES),
        tostring(hook_count >= MAX_HOOKS)
    ))
end

local function snapshot(label, arm_hooks)
    ExecuteInGameThread(function()
        log("===== BEGIN " .. label .. " =====")
        log_environment()

        local controller, pawn, world = find_context()
        log("CONTEXT controller=" .. full_name(controller))
        log("CONTEXT pawn=" .. full_name(pawn))
        log("CONTEXT world=" .. full_name(world))

        if is_valid(pawn) then
            local ok, location = pcall(function()
                return pawn:K2_GetActorLocation()
            end)
            if ok then
                log("POSITION " .. value_summary(location))
            else
                log("POSITION_ERROR " .. tostring(location))
            end
        end

        dump_class_schema(controller, "controller")
        dump_class_schema(pawn, "pawn")
        if is_valid(world) then
            dump_matching_values(world, "world")
            local game_state = nil
            pcall(function()
                game_state = world.GameState
            end)
            dump_class_schema(game_state, "game_state")
            dump_matching_values(game_state, "game_state")
        end

        scan_candidates(arm_hooks)
        log("===== END " .. label .. " =====")
    end)
end

RegisterKeyBind(Key.F5, function()
    snapshot("F5", true)
end)

RegisterKeyBind(Key.F10, function()
    snapshot("F10", false)
end)

log("załadowano diagnostykę; F5=snapshot i uzbrojenie hooków, F10=snapshot po postawieniu pinezki")
