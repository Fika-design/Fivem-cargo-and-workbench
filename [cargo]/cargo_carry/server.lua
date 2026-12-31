-- Publish only the type of cargo directly owned in the player's inventory.
-- This resource does not grant, remove or otherwise modify inventory items.
local function setCargo(id, item)
    local player = Player(id)
    if player and player.state and player.state[Config.StateKey] ~= item then
        player.state:set(Config.StateKey, item, true)
    end
end

CreateThread(function()
    while true do
        local inventoryReady = GetResourceState('ox_inventory') == 'started'
        for _, playerId in ipairs(GetPlayers()) do
            local id = tonumber(playerId)
            if id then
                local cargo = false

                if inventoryReady then
                    for _, item in ipairs(Config.Priority) do
                        if Config.Cargo[item] then
                            local ok, count = pcall(function()
                                return exports.ox_inventory:GetItemCount(id, item)
                            end)
                            if ok and type(count) == 'number' and count > 0 then
                                cargo = item
                                break
                            end
                        end
                    end
                end

                setCargo(id, cargo)
            end
        end
        Wait(Config.ServerCheckMs)
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() and resource ~= 'ox_inventory' then return end
    for _, playerId in ipairs(GetPlayers()) do
        local id = tonumber(playerId)
        if id then setCargo(id, false) end
    end
end)
