-- FiveM Project: fp_jobs settings. Coords marked "guessed" were placed from the map, not tested in game.
-- If one is off, stand where it should be, type /aicoords, and send the numbers.
Config = {}

-- Hotdog stand (job: hotdog, take it at City Hall). Depot = Chihuahua Hotdogs, south of Legion Square.
Config.Hotdog = {
    job = 'hotdog',
    depotPed = vec4(39.31, -1005.54, 29.48, 240.57),
    depotModel = `s_m_m_linecook`,
    standSpawn = vec4(38.15, -1001.65, 29.44, 342.5),
    standModel = `prop_hotdogstand_01`,
    deposit = 250,             -- paid when you rent, refunded when you bring the stand back
    batchSize = 5,             -- hotdogs per cook
    batchCost = 10,            -- ingredient cost per cook ($2 a hotdog)
    maxStock = 20,
    npcPrice = { min = 15, max = 25 },   -- what an NPC customer pays per hotdog (cash)
    playerPrice = 15,                    -- what another player pays (goes to the vendor)
    customerEvery = { min = 35, max = 60 }, -- seconds between NPC customers while selling
    minSecondsBetweenSales = 12,
    -- FiveM Project: load the stand into a nearby pickup, van, or flatbed (2026-12-05).
    carryDistance = 6.0,
    -- Vehicle classes: 10 industrial, 11 utility, 12 vans, 20 commercial.
    -- Tiny cars, bikes, and sedans are never allowed. Addon trucks in these classes also work.
    carryClasses = {
        [10] = true,
        [11] = true,
        [12] = true,
        [20] = true,
    },
    -- Pickups and bed trucks whose class is not in carryClasses (off-road, muscle, SUV).
    carryModels = {
        [`bison`] = true, [`bison2`] = true, [`bison3`] = true,
        [`bobcatxl`] = true,
        [`sadler`] = true, [`sadler2`] = true,
        [`rebel`] = true, [`rebel2`] = true,
        [`sandking`] = true, [`sandking2`] = true,
        [`rancherxl`] = true, [`rancherxl2`] = true,
        [`dloader`] = true,
        [`riata`] = true,
        [`caracara`] = true, [`caracara2`] = true,
        [`kamacho`] = true,
        [`everon`] = true, [`everon2`] = true,
        [`yosemite`] = true, [`yosemite2`] = true, [`yosemite3`] = true,
        [`slamvan`] = true, [`slamvan2`] = true, [`slamvan3`] = true,
        [`slamvan4`] = true, [`slamvan5`] = true, [`slamvan6`] = true,
        [`slamtruck`] = true,
        [`guardian`] = true,
        [`bodhi2`] = true,
        [`contender`] = true,
        [`ratloader`] = true, [`ratloader2`] = true,
        [`technical`] = true, [`technical2`] = true, [`technical3`] = true,
        [`squaddie`] = true,
        [`patriot3`] = true,
        [`draugur`] = true,
        [`boor`] = true,
        [`waltonl35`] = true, [`l35`] = true,
        [`flatbed`] = true,
        [`tiptruck`] = true, [`tiptruck2`] = true,
        [`mule`] = true, [`mule2`] = true, [`mule3`] = true, [`mule4`] = true, [`mule5`] = true,
        [`benson`] = true, [`benson2`] = true,
        [`pounder`] = true, [`pounder2`] = true,
        [`burrito`] = true, [`burrito2`] = true, [`burrito3`] = true, [`burrito4`] = true, [`burrito5`] = true,
        [`gburrito`] = true, [`gburrito2`] = true,
        [`speedo`] = true, [`speedo2`] = true, [`speedo3`] = true, [`speedo4`] = true, [`speedo5`] = true,
        [`rumpo`] = true, [`rumpo2`] = true, [`rumpo3`] = true,
        [`pony`] = true, [`pony2`] = true,
        [`youga`] = true, [`youga2`] = true, [`youga3`] = true, [`youga4`] = true,
        [`minivan`] = true, [`minivan2`] = true,
        [`paradise`] = true,
        [`surfer`] = true, [`surfer2`] = true, [`surfer3`] = true,
        [`journey`] = true, [`journey2`] = true,
        [`camper`] = true,
        [`taco`] = true,
        [`boxville`] = true, [`boxville2`] = true, [`boxville3`] = true, [`boxville4`] = true, [`boxville5`] = true, [`boxville6`] = true,
        [`moonbeam`] = true, [`moonbeam2`] = true,
        [`scrap`] = true,
        [`utillitruck`] = true, [`utillitruck2`] = true, [`utillitruck3`] = true,
    },
    -- Utility / van-class vehicles that cannot reasonably carry a stand.
    blockedModels = {
        [`caddy`] = true, [`caddy2`] = true, [`caddy3`] = true,
        [`mower`] = true,
        [`tractor`] = true, [`tractor2`] = true, [`tractor3`] = true,
        [`airtug`] = true, [`docktug`] = true,
        [`forklift`] = true, [`ripley`] = true,
        [`towtruck`] = true, [`towtruck2`] = true,
        [`mixer`] = true, [`mixer2`] = true,
        [`handler`] = true, [`cutter`] = true, [`bulldozer`] = true,
        [`phantom`] = true, [`phantom2`] = true, [`phantom3`] = true,
        [`hauler`] = true, [`hauler2`] = true,
        [`packer`] = true,
        [`stockade`] = true, [`stockade3`] = true,
        [`trash`] = true, [`trash2`] = true,
        [`bus`] = true, [`airbus`] = true, [`coach`] = true, [`tourbus`] = true, [`rentalbus`] = true, [`pbus`] = true, [`pbus2`] = true,
        [`kalahari`] = true,
    },
    -- Optional per-model attach offset if a truck's bed sits too high or too low.
    -- [model] = { pos = vec3(x, y, z), rot = vec3(rx, ry, rz) },
    loadOffsets = {},
}

---True if this vehicle can carry a rented hotdog stand (pickups, vans, flatbeds).
---@param model number
---@param class number?
function Config.IsHotdogCarryVehicle(model, class)
    if not model then return false end
    if Config.Hotdog.blockedModels[model] then return false end
    if Config.Hotdog.carryModels[model] then return true end
    return class ~= nil and Config.Hotdog.carryClasses[class] == true
end

-- FiveM Project: lawyer at the courthouse front entrance; judge inside the courtroom.
-- Lawyer is a few meters to the side of the door, facing the street, so the
-- teleport circle stays clear. Judge is ~12 m into the room from the official
-- MAIN DOOR spawn (heading 253), offset 2 m, facing the gallery. The judge
-- spot is guessed from the author's door — stand at the bench, type /aicoords,
-- and replace judgePed if it is off.
Config.Law = {
    lawyerPed = vec4(230.20, -405.14, 48.11, 235.0),
    lawyerModel = `a_f_y_business_02`,
    judgePed = vec4(241.95, -426.41, -22.82, 73.0),
    judgeModel = `a_m_y_business_02`,
    bailPerMinute = 150,  -- bail = $150 x minutes left, paid by the inmate (bank)
    minBail = 500,
    lawyerFeePercent = 25, -- the lawyer who posts bail earns 25% of it (bank)
}

-- Vehicle dealer desk inside the luxury showroom (free Patoche MLO, Morningwood). Guessed spot.
Config.Dealer = {
    job = 'cardealer',
    deskPed = vec4(-1258.0, -357.5, 36.91, 120.0),
    deskModel = `a_m_y_business_03`,
}

-- Wine buyer at the vineyard (job: vineyard). Guessed spot near the processing station.
Config.Wine = {
    buyerPed = vec4(-1926.5, 2062.0, 140.8, 250.0),
    buyerModel = `a_m_m_farmer_01`,
    prices = {
        wine = { min = 40, max = 55 },
        grapejuice = { min = 5, max = 8 },
    },
}
