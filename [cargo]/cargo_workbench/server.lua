-- The server owns every bench, timer and reward decision.
-- Workbench state persists in resource KVP (including completed rewards).
local STORAGE_KEY = 'cargo_workbenches_v1'
local state = { nextId = 1, benches = {} }
local readOnly = false
local locks, cooldowns = {}, {}
local pending = { placing = true, loading = true, claiming = true, picking_up = true, review = true }

local function result(ok, message) return { ok = ok, message = message } end

local function save()
    local ok, err = pcall(function()
        SetResourceKvp(STORAGE_KEY, json.encode(state))
    end)
    if not ok then
        print(('[cargo_workbench] Storage failure: %s'):format(tostring(err)))
    end
    return ok
end

do
    local ok, raw = pcall(GetResourceKvpString, STORAGE_KEY)
    if not ok then
        readOnly = true
    elseif raw and raw ~= '' then
        local decodedOK, decoded = pcall(json.decode, raw)
        if decodedOK and type(decoded) == 'table' and type(decoded.benches) == 'table'
            and type(decoded.nextId) == 'number' then
            state = decoded
        else
            readOnly = true
        end
    end
    if readOnly then
        print('[cargo_workbench] Stored data could not be loaded. Actions disabled to protect existing inventory.')
    end
    for id, bench in pairs(state.benches) do
        if pending[bench.stage] then
            print(('[cargo_workbench] Bench %s has a pending operation (%s). Manual review required; no repeat payout will be attempted.'):format(id, bench.stage))
        end
    end
end

local function refresh()
    TriggerClientEvent('cargo_workbench:refresh', -1)
end

local function characterId(src)
    local ok, player = pcall(function() return exports.qbx_core:GetPlayer(src) end)
    if ok and player and player.PlayerData then
        return player.PlayerData.citizenid
    end
end

local function finite(n)
    return type(n) == 'number' and n == n and math.abs(n) < 1000000
end

local function coordsValid(c)
    return type(c) == 'table' and finite(c.x) and finite(c.y) and finite(c.z)
end

local function distance2(a, b)
    return (a.x-b.x)^2 + (a.y-b.y)^2 + (a.z-b.z)^2
end

local function playerPosition(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return end
    return GetEntityCoords(ped)
end

local function nearby(src, coords, max)
    local pos = playerPosition(src)
    return pos and distance2(pos, coords) <= max * max
end

local function getSlot(src, slot)
    return exports.ox_inventory:GetSlot(src, slot)
end

local function isReady()
    return GetResourceState('ox_inventory') == 'started'
end

-- Journal transitions before modifying inventory. If a crash interrupts
-- a transition, the pending record cannot repeat a grant on restart.
local function commitBefore(bench, stage)
    local old = bench.stage
    bench.stage = stage
    if not save() then
        bench.stage = old
        return false
    end
    return true
end

local function committed(bench)
    if save() then refresh(); return true end
    bench.stage = 'review'
    save()
    refresh()
    print(('[cargo_workbench] Bench %s final write failed; locked for manual review.'):format(bench.id))
    return false
end

local function locked(src, key, fn)
    if readOnly or not isReady() then return result(false, 'Workbench storage is unavailable.') end
    local pkey, bkey = ('player:%s'):format(src), ('bench:%s'):format(key)
    if locks[pkey] or locks[bkey] then return result(false, 'A workbench action is already running.') end
    local now = GetGameTimer()
    if cooldowns[src] and now - cooldowns[src] < 500 then
        return result(false, 'Please wait a moment.')
    end
    cooldowns[src] = now
    locks[pkey], locks[bkey] = true, true

    local ok, response = xpcall(fn, debug.traceback)
    locks[pkey], locks[bkey] = nil, nil
    if not ok then
        print(('[cargo_workbench] Action error: %s'):format(tostring(response)))
        refresh()
        return result(false, 'Workbench action interrupted. Contact an administrator if it remains locked.')
    end
    return response
end

AddEventHandler('playerDropped', function()
    cooldowns[source] = nil
end)

lib.callback.register('cargo_workbench:snapshot', function(src)
    local player = playerPosition(src)
    local owner = characterId(src)
    if not player or not owner then return {} end

    local bucket = GetPlayerRoutingBucket(src)
    local list = {}
    local radius = Config.RenderDistance + 25.0
    for id, bench in pairs(state.benches) do
        if bench.bucket == bucket and coordsValid(bench.coords)
            and distance2(player, bench.coords) <= radius * radius then
            list[#list+1] = {
                id = id,
                coords = bench.coords,
                heading = bench.heading,
                owned = bench.owner == owner,
                stage = bench.stage,
                remaining = bench.readyAt and math.max(0, bench.readyAt-os.time()) or 0
            }
        end
    end
    return list
end)

lib.callback.register('cargo_workbench:place', function(src, data)
    if type(data) ~= 'table' or not coordsValid(data.coords)
        or not finite(data.heading) or not finite(data.slot)
        or data.slot < 1 or data.slot % 1 ~= 0 then
        return result(false, 'Invalid placement.')
    end

    local owner = characterId(src)
    if type(owner) ~= 'string' then return result(false, 'Character not available.') end

    return locked(src, 'place:' .. owner, function()
        if characterId(src) ~= owner or not nearby(src, data.coords, Config.PlaceDistance) then
            return result(false, 'Place the bench within reach.')
        end

        local bucket, owned = GetPlayerRoutingBucket(src), 0
        for _, bench in pairs(state.benches) do
            if bench.owner == owner then owned = owned + 1 end
            if bench.bucket == bucket and distance2(bench.coords, data.coords) < Config.MinBenchSeparation^2 then
                return result(false, 'There is already a workbench nearby.')
            end
        end
        if owned >= Config.MaxBenchesPerCharacter then
            return result(false, 'Pick up your existing workbench first.')
        end

        local slot = getSlot(src, data.slot)
        if not slot or slot.name ~= Config.BenchItem or slot.count < 1 then
            return result(false, 'You no longer have this workbench.')
        end

        local id = tostring(state.nextId)
        state.nextId = state.nextId + 1
        local bench = {
            id = id, owner = owner, bucket = bucket,
            coords = { x = data.coords.x, y = data.coords.y, z = data.coords.z },
            heading = data.heading % 360, stage = 'placing',
        }
        state.benches[id] = bench
        if not save() then
            state.benches[id] = nil
            return result(false, 'Could not save your workbench.')
        end

        if not exports.ox_inventory:RemoveItem(src, Config.BenchItem, 1, nil, data.slot) then
            state.benches[id] = nil
            save()
            return result(false, 'Could not remove the workbench item.')
        end
        bench.stage = 'empty'
        if not committed(bench) then return result(false, 'Placement saved for administrator review.') end
        return result(true, 'Workbench placed.')
    end)
end)

lib.callback.register('cargo_workbench:action', function(src, id, action)
    if type(id) ~= 'string' or not id:match('^%d+$') or type(action) ~= 'string' then
        return result(false, 'Invalid workbench action.')
    end

    return locked(src, id, function()
        local bench = state.benches[id]
        if not bench or bench.owner ~= characterId(src)
            or bench.bucket ~= GetPlayerRoutingBucket(src)
            or not nearby(src, bench.coords, Config.InteractDistance) then
            return result(false, 'This workbench is not available to you.')
        end
        if pending[bench.stage] then
            return result(false, 'This workbench requires administrator review.')
        end

        if action == 'status' then
            if bench.stage == 'empty' then return result(true, 'The workbench is empty.') end
            local remaining = math.max(0, (bench.readyAt or 0) - os.time())
            if remaining == 0 then return result(true, 'Cargo is ready to collect.') end
            return result(true, ('Cargo opens in %d min %02d sec.'):format(math.floor(remaining/60), remaining%60))
        end

        if action == 'load' and bench.stage == 'empty' then
            if exports.ox_inventory:GetItemCount(src, Config.CargoItem) < 1 then
                return result(false, 'You need an Uncommon Cargo item.')
            end
            -- Generate a single collectible bundle and persist it before consuming cargo.
            local bundle = CargoRewards.roll()
            for _, entry in ipairs(bundle) do
                if not CargoRewards.valid(entry) or not exports.ox_inventory:Items(entry.item) then
                    return result(false, 'A collectible reward is not registered. Ask an administrator.')
                end
            end
            bench.rewards, bench.reward = bundle, nil
            if not commitBefore(bench, 'loading') then
                bench.rewards = nil
                return result(false, 'Could not save the cargo.')
            end
            if not exports.ox_inventory:RemoveItem(src, Config.CargoItem, 1) then
                bench.stage, bench.rewards = 'empty', nil
                committed(bench)
                return result(false, 'Could not remove the cargo item.')
            end
            bench.stage = 'processing'
            bench.readyAt = os.time() + Config.WaitSeconds
            if not committed(bench) then return result(false, 'Cargo saved for administrator review.') end
            return result(true, ('Cargo placed. Ready in %d minutes.'):format(math.ceil(Config.WaitSeconds/60)))
        end

        if action == 'claim' and bench.stage == 'processing' then
            if not bench.readyAt or os.time() < bench.readyAt then
                return result(false, 'The cargo is not ready yet.')
            end
            -- Preserve the exact outstanding reward of pre-update cargo.
            if not bench.rewards and bench.reward then
                bench.rewards = { { item = bench.reward, count = 1 } }
                bench.reward = nil
            end
            local bundle = bench.rewards
            if type(bundle) ~= 'table' or #bundle == 0 then
                return result(false, 'The collectible bundle is unavailable. Contact an administrator.')
            end
            local seen = {}
            for _, entry in ipairs(bundle) do
                if not CargoRewards.valid(entry) or seen[entry.item] or not exports.ox_inventory:Items(entry.item) then
                    return result(false, 'A collectible reward is unavailable. Contact an administrator.')
                end
                seen[entry.item] = true
            end

            -- Journal each unit individually. If space runs out, only the
            -- remaining items are left on the bench; no rerolls or repeat grants.
            local collected, i = {}, 1
            while i <= #bundle do
                local entry = bundle[i]
                local item = entry.item
                if not exports.ox_inventory:CanCarryItem(src, item, 1) then
                    i = i + 1
                else
                    if not commitBefore(bench, 'claiming') then
                        return result(false, 'Could not save the next reward claim. Uncollected items remain saved.')
                    end
                    if not exports.ox_inventory:AddItem(src, item, 1) then
                        bench.stage = 'processing'
                        if not committed(bench) then
                            return result(false, 'Bench locked for administrator review.')
                        end
                        i = i + 1
                    else
                        local label = CargoRewards.label(item)
                        collected[label] = (collected[label] or 0) + 1
                        entry.count = entry.count - 1
                        if entry.count == 0 then table.remove(bundle, i) end
                        bench.stage = #bundle > 0 and 'processing' or 'empty'
                        if #bundle == 0 then
                            bench.rewards, bench.reward, bench.readyAt = nil, nil, nil
                        end
                        if not committed(bench) then
                            return result(false, 'Reward issued; bench locked for administrator review.')
                        end
                    end
                end
            end
            local summary = {}
            for label, count in pairs(collected) do
                summary[#summary+1] = ('%dx %s'):format(count, label)
            end
            table.sort(summary)
            if #summary == 0 then
                return result(false, 'Make space in your inventory. Your remaining rewards are saved.')
            end
            local message = 'Collected: ' .. table.concat(summary, ', ') .. '.'
            if #bundle > 0 then message = message .. ' The remaining rewards are saved.' end
            return result(true, message)
        end

        if action == 'pickup' and bench.stage == 'empty' then
            if not exports.ox_inventory:CanCarryItem(src, Config.BenchItem, 1) then
                return result(false, 'You need space to pick up the workbench.')
            end
            if not commitBefore(bench, 'picking_up') then
                return result(false, 'Could not save the pickup.')
            end
            if not exports.ox_inventory:AddItem(src, Config.BenchItem, 1) then
                bench.stage = 'empty'
                committed(bench)
                return result(false, 'Could not return your workbench.')
            end
            state.benches[id] = nil
            if not save() then
                bench.stage = 'review'
                state.benches[id] = bench
                save()
                refresh()
                return result(false, 'Workbench returned; record locked for administrator review.')
            end
            refresh()
            return result(true, 'Workbench picked up.')
        end

        return result(false, 'That action is not available while cargo is present.')
    end)
end)
