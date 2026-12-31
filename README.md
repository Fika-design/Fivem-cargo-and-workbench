Rob Run, inspired, cargo carry, and a workbench, for fivem, the item is still in development, and it's free to use, idc much, it uses qbox and ox_lib, target, and inventory. the item will be every 2 days updated for new versions and improvements.

And the reward items, you set them as you like.

the items you need to add are:

```['cargo_uncommon'] = {
    label = 'Uncommon Cargo',
    description = 'A sealed cargo crate carried with both hands.',
    weight = 5000,
    rarity = 'uncommon',
    stack = false,
    close = false,
    consume = 0,
}, 
   ['cargo_workbench'] = {
    label = 'Cargo Workbench',
    description = 'A placeable table for processing sealed collectible cargo.',
    weight = 10000,
    rarity = 'uncommon',
    stack = false,
    close = true,
    consume = 0,
    client = {
        event = 'cargo_workbench:client:place'
    }
},


