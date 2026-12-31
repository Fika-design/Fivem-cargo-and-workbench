local records, rendered = {}, {}
local requested = {}
local dirty = true
local placing, preview = false, nil
local nextSnapshot = 0

local function notify(response)
    if type(response) ~= 'table' then
        response = { ok = false, message = 'Workbench action unavailable.' }
    end
    lib.notify({
        title = 'Cargo Workbench',
        description = response.message,
        type = response.ok and 'success' or 'error'
    })
end

local function resolveModel(name, fallback)
    local hash = joaat(name)
    if IsModelInCdimage(hash) and IsModelValid(hash) then return hash end
    if fallback then
        hash = joaat(fallback)
        if IsModelInCdimage(hash) and IsModelValid(hash) then return hash end
    end
end

local benchModel = resolveModel(Config.BenchModel)
local cargoModel = resolveModel(Config.CargoModel, Config.CargoFallback)

local function acquire(model)
    if not model then return false end
    if model == benchModel then RequestCollisionForModel(model) end
    if not HasModelLoaded(model) then
        RequestModel(model)
        requested[model] = true
        return false
    end
    return true
end

local function deleteObject(object)
    if object and DoesEntityExist(object) then
        SetEntityAsMissionEntity(object, true, true)
        DeleteEntity(object)
    end
end

local function destroy(id)
    local e = rendered[id]
    if not e then return end
    if e.zone then
        pcall(function() exports.ox_target:removeZone(e.zone) end)
    end
    if e.localTarget and e.bench then
        pcall(function() exports.ox_target:removeLocalEntity(e.bench) end)
    end
    deleteObject(e.cargo)
    deleteObject(e.bench)
    rendered[id] = nil
end

local function remaining(rec)
    return math.max(0, math.ceil((rec.finishMs - GetGameTimer())/1000))
end

local function action(id, name)
    local ok, resp = pcall(lib.callback.await, 'cargo_workbench:action', false, id, name)
    notify(ok and resp or nil)
    dirty = true
end

local function allowed(id, condition)
    local rec = records[id]
    return rec and rec.owned and condition(rec)
end

local function targetOptions(id)
    return {
        {
            name = 'cargo_workbench_load_' .. id,
            label = 'Place cargo on workbench',
            icon = 'fa-solid fa-box',
            distance = 2.2,
            canInteract = function()
                return allowed(id, function(rec) return rec.stage == 'empty' end)
            end,
            onSelect = function() action(id, 'load') end,
        },
        {
            name = 'cargo_workbench_status_' .. id,
            label = 'Check cargo timer',
            icon = 'fa-solid fa-clock',
            distance = 2.2,
            canInteract = function()
                return allowed(id, function(rec) return rec.stage == 'processing' and remaining(rec) > 0 end)
            end,
            onSelect = function() action(id, 'status') end,
        },
        {
            name = 'cargo_workbench_claim_' .. id,
            label = 'Collect cargo reward',
            icon = 'fa-solid fa-box-open',
            distance = 2.2,
            canInteract = function()
                return allowed(id, function(rec) return rec.stage == 'processing' and remaining(rec) <= 0 end)
            end,
            onSelect = function() action(id, 'claim') end,
        },
        {
            name = 'cargo_workbench_pickup_' .. id,
            label = 'Pick up workbench',
            icon = 'fa-solid fa-hand',
            distance = 2.2,
            canInteract = function()
                return allowed(id, function(rec) return rec.stage == 'empty' end)
            end,
            onSelect = function() action(id, 'pickup') end,
        },
        {
            name = 'cargo_workbench_review_' .. id,
            label = 'Check locked workbench',
            icon = 'fa-solid fa-circle-info',
            distance = 2.2,
            canInteract = function()
                return allowed(id, function(rec)
                    return rec.stage ~= 'empty' and rec.stage ~= 'processing'
                end)
            end,
            onSelect = function() action(id, 'status') end,
        },
        {
            name = 'cargo_workbench_inspect_other_' .. id,
            label = 'Inspect workbench',
            icon = 'fa-solid fa-circle-info',
            distance = 2.2,
            canInteract = function()
                local rec = records[id]
                return rec and not rec.owned
            end,
            onSelect = function()
                notify({ ok = false, message = 'This workbench belongs to another character.' })
            end,
        },
    }
end

local function addTarget(id, entry)
    if entry.zone or entry.localTarget then return end
    local low, high = GetModelDimensions(benchModel)
    local center = GetOffsetFromEntityInWorldCoords(entry.bench,
        (low.x + high.x) / 2.0, (low.y + high.y) / 2.0, (low.z + high.z) / 2.0)
    local zoneOk, zone = pcall(function()
        return exports.ox_target:addBoxZone({
            name = 'cargo_workbench_zone_' .. id,
            coords = vec3(center.x, center.y, center.z),
            size = vec3(high.x - low.x + 0.24, high.y - low.y + 0.24, high.z - low.z + 0.50),
            rotation = GetEntityHeading(entry.bench),
            debug = Config.TargetDebug == true,
            drawSprite = true,
            options = targetOptions(id),
        })
    end)
    if zoneOk and type(zone) == 'number' and zone > 0 then
        entry.zone = zone
        return
    end

    -- Older/custom target builds may not support zones. The solid local object
    -- can now receive the raycast, so register local entity options instead.
    local localOk, err = pcall(function()
        exports.ox_target:addLocalEntity(entry.bench, targetOptions(id))
    end)
    if localOk then
        entry.localTarget = true
    elseif not entry.targetWarned then
        entry.targetWarned = true
        print(('[cargo_workbench] ox_target registration failed for %s: %s / %s; /cargo_bench is available.'):format(id, tostring(zone), tostring(err)))
    end
end

local function makeObject(model, coords, heading, solid)
    local object = CreateObjectNoOffset(model, coords.x, coords.y, coords.z, false, false, false)
    if object == 0 or not DoesEntityExist(object) then return end
    SetEntityAsMissionEntity(object, true, true)
    SetEntityHeading(object, heading)
    if solid then
        RequestCollisionAtCoord(coords.x, coords.y, coords.z)
        SetEntityCollision(object, true, true)
    else
        -- Only the positioning preview and cargo decoration are ghost props.
        SetEntityCollision(object, false, false)
    end
    FreezeEntityPosition(object, true)
    return object
end

local function tabletopPoint(bench)
    local min, max = GetModelDimensions(benchModel)
    local o = Config.CargoOffset or { x = 0.0, y = 0.0, z = 0.02 }
    -- Aim at the center of the bench (the blue blueprint area). X/Y are
    -- optional offsets relative to the center of its model bounds.
    local x = (min.x + max.x) / 2.0 + (o.x or 0.0)
    local y = (min.y + max.y) / 2.0 + (o.y or 0.0)
    local top = GetOffsetFromEntityInWorldCoords(bench, x, y, max.z + 0.45)
    local bottom = GetOffsetFromEntityInWorldCoords(bench, x, y, min.z - 0.05)
    local fallback = GetOffsetFromEntityInWorldCoords(bench, x, y,
        min.z + (max.z-min.z) * (Config.CargoSurfaceRatio or 0.78))

    -- Raycast down onto the actual tabletop instead of the tallest tool
    -- included in the model's bounding box.
    local handle = StartShapeTestLosProbe(top.x, top.y, top.z,
        bottom.x, bottom.y, bottom.z, 16, PlayerPedId(), 7)
    if handle and handle ~= 0 then
        local deadline = GetGameTimer() + 180
        repeat
            local status, hit, point, normal, entity = GetShapeTestResult(handle)
            if status == 2 then
                if (hit == true or hit == 1) and entity == bench and point
                    and normal and normal.z > 0.3 then
                    return { x = fallback.x, y = fallback.y, z = point.z + (o.z or 0.02) }
                end
                break
            elseif status == 0 then
                break
            end
            Wait(0)
        until GetGameTimer() >= deadline
    end
    return { x = fallback.x, y = fallback.y, z = fallback.z + (o.z or 0.02) }
end

local function render(id, rec)
    local e = rendered[id]
    if e and not DoesEntityExist(e.bench) then
        destroy(id)
        e = nil
    end

    if not e then
        if not acquire(benchModel) then return end
        local bench = makeObject(benchModel, rec.coords, rec.heading, true)
        if not bench then return end
        e = { bench = bench }
        rendered[id] = e
    end

    if not e.zone and not e.localTarget and (not e.nextTarget or GetGameTimer() >= e.nextTarget) then
        e.nextTarget = GetGameTimer() + 3000
        addTarget(id, e)
    end

    if rec.stage == 'processing' and cargoModel then
        if e.cargo and DoesEntityExist(e.cargo) then return end
        if not acquire(cargoModel) then return end
        local cargoMin, cargoMax = GetModelDimensions(cargoModel)
        local surface = tabletopPoint(e.bench)
        if rendered[id] ~= e or not DoesEntityExist(e.bench) then return end
        local heading = rec.heading + (Config.CargoHeadingOffset or 0.0)
        local coords = { x = surface.x, y = surface.y, z = surface.z - cargoMin.z }
        e.cargo = makeObject(cargoModel, coords, heading, false)
        if e.cargo then
            -- Center the crate's physical bounds over the blueprint point,
            -- even when the prop has an off-center model pivot.
            local center = GetOffsetFromEntityInWorldCoords(e.cargo,
                (cargoMin.x + cargoMax.x) / 2.0, (cargoMin.y + cargoMax.y) / 2.0, 0.0)
            SetEntityCoordsNoOffset(e.cargo, coords.x + surface.x - center.x,
                coords.y + surface.y - center.y, coords.z, false, false, false)
        end
    elseif e.cargo then
        deleteObject(e.cargo)
        e.cargo = nil
    end
end

RegisterNetEvent('cargo_workbench:refresh', function()
    dirty = true
end)

CreateThread(function()
    while true do
        local now = GetGameTimer()
        if dirty or now >= nextSnapshot then
            dirty = false
            nextSnapshot = now + 5000
            local ok, rows = pcall(lib.callback.await, 'cargo_workbench:snapshot', false)
            if ok and type(rows) == 'table' then
                local updated = {}
                local receivedAt = GetGameTimer()
                for _, rec in pairs(rows) do
                    rec.finishMs = receivedAt + (rec.remaining or 0) * 1000
                    updated[rec.id] = rec
                end
                records = updated
            end
        end

        local ped = PlayerPedId()
        local pos = GetEntityCoords(ped)
        local visible = {}
        for id, rec in pairs(records) do
            local c = rec.coords
            local d2 = (pos.x-c.x)^2 + (pos.y-c.y)^2 + (pos.z-c.z)^2
            if d2 <= Config.RenderDistance^2 then
                visible[id] = true
                render(id, rec)
            end
        end
        for id in pairs(rendered) do
            if not visible[id] then destroy(id) end
        end

        Wait(350)
    end
end)

-- Optional accessible backup when a custom target fork does not display
-- its eye. The server still validates owner, distance, stage and inventory.
RegisterCommand('cargo_bench', function()
    local pos = GetEntityCoords(PlayerPedId())
    local closest, best
    for id, rec in pairs(records) do
        if rec.owned then
            local c = rec.coords
            local d2 = (pos.x-c.x)^2 + (pos.y-c.y)^2 + (pos.z-c.z)^2
            if d2 <= Config.InteractDistance^2 and (not best or d2 < best) then
                closest, best = id, d2
            end
        end
    end
    if not closest then
        return notify({ ok = false, message = 'Stand next to your workbench.' })
    end
    local id = closest
    local rec = records[id]
    local options = {}
    local function option(title, name)
        options[#options+1] = {
            title = title,
            onSelect = function() action(id, name) end
        }
    end
    if rec.stage == 'empty' then
        option('Place cargo on workbench', 'load')
        option('Pick up workbench', 'pickup')
    elseif rec.stage == 'processing' then
        if remaining(rec) > 0 then
            option('Check cargo timer', 'status')
        else
            option('Collect cargo reward', 'claim')
        end
    else
        option('Check locked workbench', 'status')
    end
    lib.registerContext({ id = 'cargo_workbench_nearby', title = 'Cargo Workbench', options = options })
    lib.showContext('cargo_workbench_nearby')
end, false)

local function endPlacement()
    deleteObject(preview)
    preview, placing = nil, false
    lib.hideTextUI()
end

RegisterNetEvent('cargo_workbench:client:place', function(data, slot)
    if placing then return end
    local slotId = slot and slot.slot or data and data.slot
    if type(slotId) ~= 'number' then return notify({ ok = false, message = 'Invalid inventory slot.' }) end
    if not benchModel then return notify({ ok = false, message = 'Workbench model unavailable.' }) end

    placing = true
    local start = GetGameTimer()
    while not acquire(benchModel) do
        if GetGameTimer() - start > 5000 then
            endPlacement()
            return notify({ ok = false, message = 'The workbench model could not load.' })
        end
        Wait(30)
    end

    local ped = PlayerPedId()
    local pos = GetEntityCoords(ped)
    preview = makeObject(benchModel, pos, GetEntityHeading(ped), false)
    if not preview then
        endPlacement()
        return notify({ ok = false, message = 'Could not create placement preview.' })
    end

    SetEntityAlpha(preview, 150, false)
    local min = GetModelDimensions(benchModel)
    local rotation = 0.0
    local placedCoords, placedHeading
    lib.showTextUI('[E] Place  [Q/R] Rotate  [Backspace] Cancel', { position = 'top-center' })

    while placing and DoesEntityExist(preview) do
        ped = PlayerPedId()
        if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then break end

        local where = GetOffsetFromEntityInWorldCoords(ped, 0.0, Config.PreviewDistance, 0.0)
        local found, groundZ = GetGroundZFor_3dCoord(where.x, where.y, where.z + 1.5, false)
        local heading = (GetEntityHeading(ped) + rotation) % 360

        local z = found and groundZ - min.z or where.z - 1.0 - min.z
        SetEntityHeading(preview, heading)
        SetEntityCoordsNoOffset(preview, where.x, where.y, z, false, false, false)
        local canPlace = found
        if not found then canPlace = PlaceObjectOnGroundProperly(preview) end

        DisableControlAction(0, 38, true)
        DisableControlAction(0, 44, true)
        DisableControlAction(0, 45, true)
        DisableControlAction(0, 177, true)

        if IsDisabledControlJustPressed(0, 44) then rotation = rotation - 15.0 end
        if IsDisabledControlJustPressed(0, 45) then rotation = rotation + 15.0 end

        if IsDisabledControlJustPressed(0, 177) then
            break
        elseif IsDisabledControlJustPressed(0, 38) then
            if canPlace then
                local c = GetEntityCoords(preview)
                placedCoords = { x = c.x, y = c.y, z = c.z }
                placedHeading = heading
                break
            else
                notify({ ok = false, message = 'Choose a spot on solid ground.' })
            end
        end
        Wait(0)
    end

    endPlacement()
    if placedCoords then
        local ok, resp = pcall(lib.callback.await, 'cargo_workbench:place', false, {
            slot = slotId,
            coords = placedCoords,
            heading = placedHeading
        })
        notify(ok and resp or nil)
        dirty = true
    end
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if placing then endPlacement() end
    for id in pairs(rendered) do destroy(id) end
    for model in pairs(requested) do SetModelAsNoLongerNeeded(model) end
end)
