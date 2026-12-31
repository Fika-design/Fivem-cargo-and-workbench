-- Server-side collectible bundles, generated once per deposited cargo.
CargoRewards = {}

local labels = {
    rolex = 'Gold watch',
    lucky_necklace_silver = 'Silver lucky necklace',
    gold_coin = 'Gold coin',
    lucky_necklace_gold = 'Golden lucky necklace',
    eclipse_display_bottle = 'Eclipse display bottle',
}
local limits = {
    rolex = 3,
    lucky_necklace_silver = 1,
    gold_coin = 2,
    lucky_necklace_gold = 1,
    eclipse_display_bottle = 1,
}

function CargoRewards.roll(random)
    random = random or math.random
    local bundle = { { item = 'rolex', count = random(2, 3) } }
    if random(1, 100) <= 35 then bundle[#bundle+1] = { item = 'lucky_necklace_silver', count = 1 } end
    if random(1, 100) <= 25 then bundle[#bundle+1] = { item = 'gold_coin', count = random(1, 2) } end
    if random(1, 100) <= 5 then bundle[#bundle+1] = { item = 'lucky_necklace_gold', count = 1 } end
    if random(1, 100) <= 5 then bundle[#bundle+1] = { item = 'eclipse_display_bottle', count = 1 } end
    return bundle
end

function CargoRewards.label(item)
    return labels[item]
end

-- Validate persisted entries (including outstanding rewards from the old version).
function CargoRewards.valid(entry)
    return type(entry) == 'table' and labels[entry.item] ~= nil
        and type(entry.count) == 'number' and entry.count % 1 == 0
        and entry.count > 0 and entry.count <= limits[entry.item]
end
