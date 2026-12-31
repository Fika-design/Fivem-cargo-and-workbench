-- Every viewer creates local, non-colliding cosmetic props for streamed
-- players. Only the server-authoritative item type is replicated.
local props = {}
local requestedModels = {}
local resolvedModels = {}
local playingPed
local anim = Config.Animation

local function resolveModel(item)
    if resolvedModels[item] ~= nil then
        return resolvedModels[item] or nil
    end

    local cargo = Config.Cargo[item]
    if not cargo then return end

    local model = joaat(cargo.Model)
    if not IsModelInCdimage(model) or not IsModelValid(model) then
        print(('[cargo_carry] Model %s unavailable; using configured fallback.'):format(cargo.Model))
        model = cargo.FallbackModel and joaat(cargo.FallbackModel) or nil
        if not model or not IsModelInCdimage(model) or not IsModelValid(model) then
            print(('[cargo_carry] No valid model for %s.'):format(item))
            resolvedModels[item] = false
            return
        end
    end

    resolvedModels[item] = model
    return model
end

local function removeProp(serverId)
    local entry = props[serverId]
    if not entry then return end
    if DoesEntityExist(entry.object) then
        SetEntityAsMissionEntity(entry.object, true, true)
        DeleteEntity(entry.object)
    end
    props[serverId] = nil
end

local function stopPose()
    if playingPed and DoesEntityExist(playingPed) then
        -- Stop only our animation; leave other scripts' tasks intact.
        StopAnimTask(playingPed, anim.Dict, anim.Clip, 2.0)
    end
    playingPed = nil
end

local function canCarry(ped, state)
    return ped ~= 0 and DoesEntityExist(ped)
        and not IsEntityDead(ped)
        and (not Config.HideInVehicle or not IsPedInAnyVehicle(ped, false))
        and not IsPedRagdoll(ped)
        and not IsPedSwimming(ped)
        and not IsPedClimbing(ped)
        and not IsPedFalling(ped)
        and (not Config.PauseWhileInvBusy or not state.invBusy)
end

local function syncPose(ped, show)
    if not show then
        if playingPed then stopPose() end
        return
    end

    if playingPed and playingPed ~= ped then stopPose() end

    if not HasAnimDictLoaded(anim.Dict) then
        RequestAnimDict(anim.Dict)
        return
    end

    if not IsEntityPlayingAnim(ped, anim.Dict, anim.Clip, 3) then
        TaskPlayAnim(ped, anim.Dict, anim.Clip, 4.0, -4.0, -1,
            anim.Flag, 0.0, false, false, false)
        playingPed = ped
    end
end

local function attachProp(serverId, ped, item, model)
    local old = props[serverId]
    if old then
        if old.ped == ped and old.item == item and old.model == model
            and DoesEntityExist(old.object) and IsEntityAttachedToEntity(old.object, ped) then
            return
        end
        removeProp(serverId)
    end

    if not HasModelLoaded(model) then
        RequestModel(model)
        requestedModels[model] = true
        return
    end

    local coords = GetEntityCoords(ped)
    local object = CreateObjectNoOffset(model, coords.x, coords.y, coords.z, false, false, false)
    if object == 0 or not DoesEntityExist(object) then return end

    SetEntityAsMissionEntity(object, true, true)
    SetEntityCollision(object, false, false)

    local cargo = Config.Cargo[item]
    local o, r = cargo.Offset, cargo.Rotation
    AttachEntityToEntity(object, ped, GetPedBoneIndex(ped, cargo.Bone),
        o.x, o.y, o.z, r.x, r.y, r.z, false, false, false, true, 2, true)

    props[serverId] = { object = object, ped = ped, item = item, model = model }
end

CreateThread(function()
    while true do
        local wanted = {}
        local neededModels = {}
        local myPed = PlayerPedId()
        local myPosition = GetEntityCoords(myPed)
        local poseWanted = false

        for _, player in ipairs(GetActivePlayers()) do
            local serverId = GetPlayerServerId(player)
            local ped = GetPlayerPed(player)
            local state = serverId > 0 and Player(serverId).state

            if state then
                local item = state[Config.StateKey]
                if type(item) == 'string' and Config.Cargo[item] and canCarry(ped, state) then
                    local nearby = player == PlayerId()
                        or #(GetEntityCoords(ped) - myPosition) <= Config.RenderDistance

                    if nearby then
                        local model = resolveModel(item)
                        if model then
                            if player == PlayerId() then poseWanted = true end
                            wanted[serverId] = true
                            neededModels[model] = true
                            attachProp(serverId, ped, item, model)
                        end
                    end
                end
            end
        end

        syncPose(myPed, poseWanted)

        for serverId in pairs(props) do
            if not wanted[serverId] then removeProp(serverId) end
        end

        for model in pairs(requestedModels) do
            if not neededModels[model] then
                SetModelAsNoLongerNeeded(model)
                requestedModels[model] = nil
            end
        end

        Wait(Config.ClientCheckMs)
    end
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    stopPose()
    for serverId in pairs(props) do removeProp(serverId) end
    for model in pairs(requestedModels) do SetModelAsNoLongerNeeded(model) end
    if HasAnimDictLoaded(anim.Dict) then RemoveAnimDict(anim.Dict) end
end)
