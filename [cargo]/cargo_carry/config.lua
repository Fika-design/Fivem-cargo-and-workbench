Config = {
    StateKey = 'cargo_carry:item',
    ServerCheckMs = 1000,
    ClientCheckMs = 300,
    RenderDistance = 70.0,

    -- The server checks these from top to bottom. If several crates are
    -- owned, only the first matching type is displayed.
    Priority = { 'cargo_uncommon' },

    -- Standard two-handed box-carry pose, with movement allowed.
    Animation = {
        Dict = 'anim@heists@box_carry@',
        Clip = 'idle',
        Flag = 49
    },

    HideInVehicle = true,
    PauseWhileInvBusy = true,

    Cargo = {
        ['cargo_uncommon'] = {
            Model = 'm23_2_prop_m32_weaponcrate_01a',
            FallbackModel = 'prop_cs_cardbox_01',
            Bone = 28422,
            -- Starting values for the box-carry pose. Fine-tune in game
            -- to match the dimensions/origin of this particular model.
            Offset = { x = 0.0, y = -0.02, z = -0.22 },
            Rotation = { x = 0.0, y = 0.0, z = 0.0 }
        },
    }
}
