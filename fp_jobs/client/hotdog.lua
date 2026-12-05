-- FiveM Project: hotdog stand job (client)
local cfg = Config.Hotdog
local stand = nil       -- local entity handle of my stand
local pushing = false
local selling = false
local stock = 0
local customer = nil
local loadedVeh = nil   -- FiveM Project: vehicle the stand is loaded into
local endCustomer, resetLocal

local function notify(msg, kind) exports.qbx_core:Notify(msg, kind or 'inform') end
local function isVendor() return FpJob().name == cfg.job end

-- FiveM Project: placement helpers. Forward-declared so parking after a push
-- never freezes the stand on top of a vehicle (2026-12-05).
local placeStandSafely, placeStandOnGround, findWedgedVehicle

local function stopPushing()
    if not pushing then return end
    pushing = false
    lib.hideTextUI()
    ClearPedTasks(cache.ped)
    placeStandOnGround()
end

local function getControl(entity)
    local tries = 0
    NetworkRequestControlOfEntity(entity)
    while not NetworkHasControlOfEntity(entity) and tries < 30 do
        Wait(50)
        NetworkRequestControlOfEntity(entity)
        tries = tries + 1
    end
    return NetworkHasControlOfEntity(entity)
end

-- FiveM Project: true if a world position sits in or on a vehicle's bounding box.
local function isOverVehicle(pos, veh)
    if not veh or not DoesEntityExist(veh) or not pos then return false end
    local vmin, vmax = GetModelDimensions(GetEntityModel(veh))
    local localPos = GetOffsetFromEntityGivenWorldCoords(veh, pos.x, pos.y, pos.z)
    return localPos.x >= (vmin.x - 0.35) and localPos.x <= (vmax.x + 0.35)
        and localPos.y >= (vmin.y - 0.35) and localPos.y <= (vmax.y + 0.35)
        and localPos.z >= (vmin.z - 0.4) and localPos.z <= (vmax.z + 1.5)
end

local function nearbyVehicleUnder(pos, ignoreVeh)
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if veh ~= ignoreVeh and DoesEntityExist(veh) and #(GetEntityCoords(veh) - pos) < 8.0 then
            if isOverVehicle(pos, veh) then return veh end
        end
    end
end

function findWedgedVehicle(standEnt)
    if not standEnt or not DoesEntityExist(standEnt) then return end
    if IsEntityAttached(standEnt) then
        local att = GetEntityAttachedTo(standEnt)
        if att and att ~= 0 and GetEntityType(att) == 2 then return att end
    end
    local pos = GetEntityCoords(standEnt)
    local best, bestDist
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if DoesEntityExist(veh) then
            local d = #(GetEntityCoords(veh) - pos)
            if d < 8.0 and (IsEntityTouchingEntity(standEnt, veh) or isOverVehicle(pos, veh)) then
                if not bestDist or d < bestDist then
                    best, bestDist = veh, d
                end
            end
        end
    end
    return best
end

local function pickDropCoords(veh)
    local candidates = {}
    if veh and DoesEntityExist(veh) then
        local minDim, maxDim = GetModelDimensions(GetEntityModel(veh))
        local heading = GetEntityHeading(veh)
        candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(veh, 0.0, minDim.y - 1.8, 0.0), heading = heading }
        candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(veh, minDim.x - 1.5, 0.0, 0.0), heading = heading }
        candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(veh, maxDim.x + 1.5, 0.0, 0.0), heading = heading }
        candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(veh, 0.0, maxDim.y + 1.8, 0.0), heading = heading }
    end
    local ped = cache.ped
    local ph = GetEntityHeading(ped)
    candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(ped, 1.8, 0.4, 0.0), heading = ph }
    candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(ped, -1.8, 0.4, 0.0), heading = ph }
    candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(ped, 0.0, 2.2, 0.0), heading = ph }
    candidates[#candidates + 1] = { pos = GetOffsetFromEntityInWorldCoords(ped, 0.0, -2.2, 0.0), heading = ph }
    for _, c in ipairs(candidates) do
        if not isOverVehicle(c.pos, veh) and not nearbyVehicleUnder(c.pos, veh) then
            return c.pos, c.heading
        end
    end
    return GetOffsetFromEntityInWorldCoords(cache.ped, 3.0, 0.0, 0.0), GetEntityHeading(cache.ped)
end

-- Place the stand on the ground beside the player or behind the vehicle, never on a car.
function placeStandSafely(veh)
    if not stand or not DoesEntityExist(stand) then return false end
    getControl(stand)
    DetachEntity(stand, true, true)
    SetEntityCollision(stand, true, true)
    FreezeEntityPosition(stand, false)
    local pos, heading = pickDropCoords(veh)
    SetEntityCoords(stand, pos.x, pos.y, pos.z + 0.4, false, false, false, false)
    SetEntityHeading(stand, heading or 0.0)
    PlaceObjectOnGroundProperly(stand)
    local after = GetEntityCoords(stand)
    local under = (veh and isOverVehicle(after, veh) and veh) or nearbyVehicleUnder(after, nil)
    if under then
        local pos2, heading2 = pickDropCoords(under)
        SetEntityCoords(stand, pos2.x, pos2.y, pos2.z + 0.5, false, false, false, false)
        SetEntityHeading(stand, heading2 or heading or 0.0)
        PlaceObjectOnGroundProperly(stand)
    end
    FreezeEntityPosition(stand, true)
    return true
end

function placeStandOnGround()
    if not stand or not DoesEntityExist(stand) then return end
    local veh
    if loadedVeh and DoesEntityExist(loadedVeh) then
        veh = loadedVeh
    else
        veh = findWedgedVehicle(stand) or nearbyVehicleUnder(GetEntityCoords(stand), nil)
    end
    placeStandSafely(veh)
end

local function standIsCarried()
    if not stand or not DoesEntityExist(stand) then return false end
    if loadedVeh and DoesEntityExist(loadedVeh) then return true end
    if Entity(stand).state.fpHotdogVehicle then return true end
    if IsEntityAttached(stand) and not pushing then return true end
    return findWedgedVehicle(stand) ~= nil
end

-- FiveM Project: load the stand into a nearby pickup, van, or flatbed (2026-12-05).
local function getLoadAttach(vehicle)
    local model = GetEntityModel(vehicle)
    local custom = cfg.loadOffsets and cfg.loadOffsets[model]
    if custom and custom.pos then
        return custom.pos, custom.rot or vec3(0.0, 0.0, 0.0)
    end
    local minDim = GetModelDimensions(model)
    local class = GetVehicleClass(vehicle)
    local z = 0.80
    if class == 12 then
        z = 0.42
    elseif class == 10 or class == 20 then
        z = 1.18
    elseif class == 9 then
        z = 0.90
    elseif class == 11 then
        z = 0.80
    elseif class == 4 then
        z = 0.72
    end
    local y = minDim.y + 1.20
    if y > -0.20 then y = minDim.y + 0.85 end
    return vec3(0.0, y, z), vec3(0.0, 0.0, 0.0)
end

local function attachStandToVehicle(standEnt, veh)
    local pos, rot = getLoadAttach(veh)
    FreezeEntityPosition(standEnt, false)
    SetEntityCollision(standEnt, false, false)
    AttachEntityToEntity(standEnt, veh, 0, pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, false, false, false, false, 2, true)
end

local function vehicleBigEnough(veh)
    local minDim, maxDim = GetModelDimensions(GetEntityModel(veh))
    return (maxDim.y - minDim.y) >= 4.0 and (maxDim.x - minDim.x) >= 1.6
end

local function canCarryIn(veh)
    if not DoesEntityExist(veh) or IsEntityDead(veh) then return false end
    local model = GetEntityModel(veh)
    if not Config.IsHotdogCarryVehicle(model, GetVehicleClass(veh)) then return false end
    if not cfg.carryModels[model] and not vehicleBigEnough(veh) then return false end
    return true
end

local function findCarryVehicle(origin, maxDist)
    local best, bestDist
    for _, veh in ipairs(GetGamePool('CVehicle')) do
        if canCarryIn(veh) and not Entity(veh).state.fpHotdogStand then
            local minDim = GetModelDimensions(GetEntityModel(veh))
            local rear = GetOffsetFromEntityInWorldCoords(veh, 0.0, minDim.y, 0.0)
            local d = #(rear - origin)
            local body = #(GetEntityCoords(veh) - origin)
            if body < d then d = body end
            if d <= maxDist and (not bestDist or d < bestDist) then
                best, bestDist = veh, d
            end
        end
    end
    return best
end

local function loadStandIntoVehicle()
    if not stand or not DoesEntityExist(stand) then return end
    if loadedVeh and DoesEntityExist(loadedVeh) then
        return notify('The stand is already in a vehicle.', 'error')
    end
    if selling then
        selling = false
        lib.callback.await('fp_jobs:hotdog:setSelling', false, false)
        endCustomer(true)
    end
    if pushing then stopPushing() end
    local veh = findCarryVehicle(GetEntityCoords(stand), cfg.carryDistance or 6.0)
    if not veh then
        return notify('Back a pickup, van, or flatbed up to the stand (within 6 m).', 'error')
    end
    if GetEntitySpeed(veh) > 1.5 then
        return notify('Stop the vehicle first.', 'error')
    end
    if not getControl(stand) then
        return notify('Could not grab the stand, try again.', 'error')
    end
    local ok, err = lib.callback.await('fp_jobs:hotdog:loadVehicle', false, ObjToNet(stand), VehToNet(veh))
    if not ok then return notify(err or 'Could not load the stand.', 'error') end
    attachStandToVehicle(stand, veh)
    loadedVeh = veh
    notify('Stand loaded. Drive it, then hold Left Alt on the vehicle to unload.', 'success')
end

local function resolveStand(netId)
    if stand and DoesEntityExist(stand) then return stand end
    if type(netId) == 'number' then
        local ent = NetToObj(netId)
        if ent and ent ~= 0 and DoesEntityExist(ent) then
            stand = ent
            return stand
        end
    end
    local myId = cache.serverId
    for _, obj in ipairs(GetGamePool('CObject')) do
        if GetEntityModel(obj) == cfg.standModel and Entity(obj).state.fpHotdogOwner == myId then
            stand = obj
            return stand
        end
    end
end

local function unloadStand(veh)
    veh = veh or loadedVeh
    if veh and DoesEntityExist(veh) and GetEntitySpeed(veh) > 1.5 then
        return notify('Stop the vehicle first.', 'error')
    end
    if selling then
        selling = false
        lib.callback.await('fp_jobs:hotdog:setSelling', false, false)
        endCustomer(true)
    end
    if pushing then
        pushing = false
        lib.hideTextUI()
        ClearPedTasks(cache.ped)
    end
    local vehNet = (veh and DoesEntityExist(veh)) and VehToNet(veh) or 0
    -- Still unstick if the server has no load record (wedged / desynced stands).
    local ok, err = lib.callback.await('fp_jobs:hotdog:unloadVehicle', false, vehNet)
    if not ok and err and err ~= 'The stand is not in a vehicle.' and err ~= 'You have no stand out.' then
        return notify(err, 'error')
    end
    if not resolveStand() then
        local recovered, info = lib.callback.await('fp_jobs:hotdog:unstick', false, true)
        if recovered and type(info) == 'table' and info.gone then
            resetLocal()
            return notify(info.message or 'Your stand was gone. Deposit refunded. You can rent again at the depot.', 'inform')
        end
        return notify('Could not find your stand. Try /unloadstand, or rent again if the deposit was refunded.', 'error')
    end
    getControl(stand)
    placeStandSafely(veh or findWedgedVehicle(stand))
    loadedVeh = nil
    notify('Stand unloaded.', 'success')
end

local function startPushing()
    if not stand or not DoesEntityExist(stand) or pushing then return end
    if loadedVeh and DoesEntityExist(loadedVeh) then notify('Unload the stand first.', 'error') return end
    if selling then notify('Stop selling first.', 'error') return end
    if not getControl(stand) then notify('Could not grab the stand, try again.', 'error') return end
    FreezeEntityPosition(stand, false)
    AttachEntityToEntity(stand, cache.ped, GetPedBoneIndex(cache.ped, 28422), -0.45, -1.2, -0.82, 180.0, 180.0, 270.0, false, false, false, false, 1, true)
    lib.requestAnimDict('missfinale_c2ig_11', 5000)
    TaskPlayAnim(cache.ped, 'missfinale_c2ig_11', 'pushcar_offcliff_f', 2.0, 2.0, -1, 49, 0, false, false, false)
    pushing = true
    lib.showTextUI('[G] Park the stand', { position = 'left-center' })
    CreateThread(function()
        while pushing do
            if IsControlJustPressed(0, 47) or IsPedInAnyVehicle(cache.ped, false) or IsPedRagdoll(cache.ped) then
                stopPushing()
                break
            end
            if not IsEntityPlayingAnim(cache.ped, 'missfinale_c2ig_11', 'pushcar_offcliff_f', 3) then
                TaskPlayAnim(cache.ped, 'missfinale_c2ig_11', 'pushcar_offcliff_f', 2.0, 2.0, -1, 49, 0, false, false, false)
            end
            DisableControlAction(0, 21, true) -- no sprinting with a cart
            DisableControlAction(0, 22, true) -- no jumping
            Wait(0)
        end
    end)
end

-- FiveM Project: customers walk away after being served or dismissed, then get cleaned up (2026-12-05).
local usedCustomers = {}

local function pruneUsedCustomers()
    for ped in pairs(usedCustomers) do
        if not DoesEntityExist(ped) then usedCustomers[ped] = nil end
    end
end

local function dismissCustomerPed(ped)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return end
    usedCustomers[ped] = true
    pcall(function()
        exports.ox_target:removeLocalEntity(ped, 'fp_hotdog_serve')
    end)
    SetBlockingOfNonTemporaryEvents(ped, false)
    SetPedKeepTask(ped, false)
    ClearPedTasks(ped)
    local pos = GetEntityCoords(ped)
    local from = pos
    if stand and DoesEntityExist(stand) then
        from = GetEntityCoords(stand)
    else
        from = GetEntityCoords(cache.ped)
    end
    local dx, dy = pos.x - from.x, pos.y - from.y
    if (dx * dx + dy * dy) < 0.25 then
        local heading = math.rad(GetEntityHeading(ped))
        dx, dy = -math.sin(heading), math.cos(heading)
    end
    local mag = math.sqrt(dx * dx + dy * dy)
    if mag < 0.1 then
        dx, dy, mag = 1.0, 0.0, 1.0
    end
    dx, dy = dx / mag, dy / mag
    local dist = 30.0 + math.random() * 20.0
    local destX = pos.x + dx * dist + (math.random() - 0.5) * 8.0
    local destY = pos.y + dy * dist + (math.random() - 0.5) * 8.0
    TaskGoToCoordAnyMeans(ped, destX, destY, pos.z, 1.15, 0, false, 786603, 0.0)
    SetPedAsNoLongerNeeded(ped)
    SetEntityAsNoLongerNeeded(ped)
    CreateThread(function()
        local started = GetGameTimer()
        local playerStart = GetEntityCoords(cache.ped)
        while DoesEntityExist(ped) do
            Wait(1000)
            local now = GetGameTimer() - started
            local pedPos = GetEntityCoords(ped)
            local playerPos = GetEntityCoords(cache.ped)
            local distPlayer = #(pedPos - playerPos)
            local playerMovedOn = #(playerPos - playerStart) > 20.0
            if now >= 4000 and distPlayer < 15.0 and GetEntitySpeed(ped) < 0.2 then
                SetBlockingOfNonTemporaryEvents(ped, false)
                ClearPedTasks(ped)
                TaskWanderStandard(ped, 10.0, 10)
            end
            if distPlayer > 45.0 then
                SetPedAsNoLongerNeeded(ped)
                SetEntityAsNoLongerNeeded(ped)
                break
            end
            -- Still nearby after a short wait, or the vendor has moved on: delete them.
            if (now >= 12000 and distPlayer < 18.0) or (playerMovedOn and now >= 6000) or now >= 25000 then
                SetPedAsNoLongerNeeded(ped)
                SetEntityAsNoLongerNeeded(ped)
                SetEntityAsMissionEntity(ped, true, true)
                DeletePed(ped)
                if DoesEntityExist(ped) then DeleteEntity(ped) end
                break
            end
        end
        usedCustomers[ped] = nil
    end)
end

function endCustomer(walkAway)
    local ped = customer
    customer = nil
    if ped and ped ~= 0 and DoesEntityExist(ped) then
        -- Always send them away; walkAway is kept so existing call sites still work.
        if walkAway == false then
            usedCustomers[ped] = true
        end
        dismissCustomerPed(ped)
    end
end

local function serveCustomer()
    local ped = customer
    if not ped or usedCustomers[ped] then
        if customer == ped then endCustomer(true) end
        return
    end
    if lib.progressCircle({
        label = 'Serving a hotdog...',
        duration = 2500,
        position = 'bottom',
        canCancel = true,
        disable = { move = true, car = true, combat = true },
        anim = { dict = 'mp_common', clip = 'givetake1_a' },
    }) then
        local ok, price, left = lib.callback.await('fp_jobs:hotdog:sellNpc', false)
        if ok then
            stock = left
            usedCustomers[ped] = true
            notify(('Sold a hotdog for $%d. %d left.'):format(price, left), 'success')
        elseif price then
            notify(price, 'error')
        end
    end
    if customer == ped then
        endCustomer(true)
    elseif ped and DoesEntityExist(ped) then
        dismissCustomerPed(ped)
    end
end

local function findCustomer(origin)
    pruneUsedCustomers()
    local best, bestDist
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= cache.ped and not IsPedAPlayer(ped) and IsPedHuman(ped) and not IsPedInAnyVehicle(ped, false)
            and not IsPedDeadOrDying(ped, true) and not IsEntityAMissionEntity(ped) and GetPedType(ped) ~= 28
            and not usedCustomers[ped] then
            local d = #(GetEntityCoords(ped) - origin)
            if d > 6.0 and d < 45.0 and (not bestDist or d < bestDist) then
                best, bestDist = ped, d
            end
        end
    end
    return best
end

local function sellingLoop()
    CreateThread(function()
        while selling do
            Wait(math.random(cfg.customerEvery.min, cfg.customerEvery.max) * 1000)
            if not selling or not stand or not DoesEntityExist(stand) then
                if customer then endCustomer(true) end
                break
            end
            local standPos = GetEntityCoords(stand)
            if #(GetEntityCoords(cache.ped) - standPos) > 15.0 then
                if customer then endCustomer(true) end
                notify('Customers only come while you are at your stand.', 'error')
            elseif stock < 1 then
                if customer then endCustomer(true) end
                notify('A customer walked off. Cook more hotdogs.', 'error')
            elseif not customer then
                local ped = findCustomer(standPos)
                if ped then
                    customer = ped
                    usedCustomers[ped] = nil
                    SetEntityAsMissionEntity(ped, true, true)
                    SetBlockingOfNonTemporaryEvents(ped, true)
                    TaskGoToCoordAnyMeans(ped, standPos.x, standPos.y, standPos.z, 1.0, 0, false, 786603, 0.0)
                    exports.ox_target:addLocalEntity(ped, {
                        {
                            name = 'fp_hotdog_serve',
                            icon = 'fas fa-hotdog',
                            label = 'Sell a hotdog',
                            distance = 3.0,
                            canInteract = function()
                                return selling and stock > 0 and customer == ped and not usedCustomers[ped]
                            end,
                            onSelect = serveCustomer,
                        }
                    })
                    notify('A customer is coming to your stand.', 'inform')
                    local waited = 0
                    while selling and customer == ped and waited < 45 do
                        Wait(1000)
                        waited = waited + 1
                        if DoesEntityExist(ped) and #(GetEntityCoords(ped) - standPos) < 2.5 then
                            TaskTurnPedToFaceEntity(ped, cache.ped, 2000)
                        end
                    end
                    if customer == ped then endCustomer(true) end
                end
            end
        end
        if customer then endCustomer(true) end
    end)
end

local function spawnStand()
    lib.requestModel(cfg.standModel, 10000)
    local s = cfg.standSpawn
    local obj = CreateObject(cfg.standModel, s.x, s.y, s.z, true, true, false)
    SetModelAsNoLongerNeeded(cfg.standModel)
    SetEntityHeading(obj, s.w)
    PlaceObjectOnGroundProperly(obj)
    FreezeEntityPosition(obj, true)
    SetEntityAsMissionEntity(obj, true, true)
    local timeout = 0
    while not NetworkGetEntityIsNetworked(obj) and timeout < 40 do
        NetworkRegisterEntityAsNetworked(obj)
        Wait(50)
        timeout = timeout + 1
    end
    stand = obj
    TriggerServerEvent('fp_jobs:hotdog:registerStand', ObjToNet(obj))
end

function resetLocal()
    stopPushing()
    selling = false
    endCustomer(true)
    loadedVeh = nil
    stand = nil
    stock = 0
end

RegisterNetEvent('fp_jobs:hotdog:stock', function(value) stock = value end)
RegisterNetEvent('fp_jobs:hotdog:reset', function()
    resetLocal()
    notify('Your hotdog stand was returned and your deposit refunded.', 'inform')
end)

local function isMyParkedStand(entity)
    return stand == entity and not pushing and not (loadedVeh and DoesEntityExist(loadedVeh))
end

-- stand options (owner sees cook / push / sell / load, everyone else sees buy)
exports.ox_target:addModel(cfg.standModel, {
    {
        name = 'fp_hotdog_push',
        icon = 'fas fa-cart-shopping',
        label = 'Push the stand',
        distance = 2.0,
        canInteract = function(entity) return isMyParkedStand(entity) end,
        onSelect = startPushing,
    },
    {
        name = 'fp_hotdog_load',
        icon = 'fas fa-truck-pickup',
        label = 'Load stand into nearby vehicle',
        distance = 2.5,
        canInteract = function(entity) return isMyParkedStand(entity) end,
        onSelect = loadStandIntoVehicle,
    },
    {
        name = 'fp_hotdog_unload',
        icon = 'fas fa-box-open',
        label = 'Unload the hotdog stand',
        distance = 5.0,
        canInteract = function(entity) return stand == entity and standIsCarried() end,
        onSelect = function()
            unloadStand(loadedVeh or findWedgedVehicle(stand))
        end,
    },
    {
        name = 'fp_hotdog_cook',
        icon = 'fas fa-fire-burner',
        label = ('Cook %d hotdogs ($%d)'):format(cfg.batchSize, cfg.batchCost),
        distance = 2.0,
        canInteract = function(entity) return isMyParkedStand(entity) end,
        onSelect = function()
            if lib.progressCircle({
                label = 'Grilling hotdogs...',
                duration = 6000,
                position = 'bottom',
                canCancel = true,
                disable = { move = true, car = true, combat = true },
                anim = { scenario = 'PROP_HUMAN_BBQ' },
            }) then
                local ok, result = lib.callback.await('fp_jobs:hotdog:cook', false)
                if ok then
                    stock = result
                    notify(('Hotdogs ready. Stock: %d'):format(result), 'success')
                else
                    notify(result or 'Could not cook.', 'error')
                end
            end
            ClearPedTasks(cache.ped)
        end,
    },
    {
        name = 'fp_hotdog_sell_on',
        icon = 'fas fa-bullhorn',
        label = 'Open for business (NPC customers)',
        distance = 2.0,
        canInteract = function(entity) return isMyParkedStand(entity) and not selling end,
        onSelect = function()
            selling = lib.callback.await('fp_jobs:hotdog:setSelling', false, true)
            if selling then
                notify('Open for business. Customers will walk up; hold Left Alt on them to sell.', 'success')
                sellingLoop()
            end
        end,
    },
    {
        name = 'fp_hotdog_sell_off',
        icon = 'fas fa-store-slash',
        label = 'Close the stand',
        distance = 2.0,
        canInteract = function(entity) return stand == entity and selling end,
        onSelect = function()
            selling = false
            lib.callback.await('fp_jobs:hotdog:setSelling', false, false)
            endCustomer(true)
            notify('Stand closed.', 'inform')
        end,
    },
    {
        name = 'fp_hotdog_buy',
        icon = 'fas fa-hotdog',
        label = ('Buy a hotdog ($%d)'):format(cfg.playerPrice),
        distance = 2.0,
        canInteract = function(entity)
            return stand ~= entity and Entity(entity).state.fpHotdogOwner ~= nil and (Entity(entity).state.fpHotdogStock or 0) > 0
                and not Entity(entity).state.fpHotdogVehicle
        end,
        onSelect = function(data)
            local ok, err = lib.callback.await('fp_jobs:hotdog:buy', false, ObjToNet(data.entity))
            if ok then notify('Enjoy your hotdog!', 'success') elseif err then notify(err, 'error') end
        end,
    },
})

-- unload from the vehicle itself (owner only, including a wedged / clipped stand)
exports.ox_target:addGlobalVehicle({
    {
        name = 'fp_hotdog_unload_veh',
        icon = 'fas fa-box-open',
        label = 'Unload the hotdog stand',
        distance = 5.0,
        canInteract = function(entity)
            if not stand or not DoesEntityExist(stand) then return false end
            if loadedVeh == entity then return true end
            if IsEntityAttachedToEntity(stand, entity) then return true end
            local standNet = Entity(entity).state.fpHotdogStand
            if standNet and NetworkGetNetworkIdFromEntity(stand) == standNet then return true end
            return findWedgedVehicle(stand) == entity
        end,
        onSelect = function(data)
            unloadStand(data.entity)
        end,
    },
})

-- keep the stand attached while driving; put it on the ground if the vehicle disappears
CreateThread(function()
    while true do
        Wait(1000)
        if not stand or not DoesEntityExist(stand) then
            loadedVeh = nil
        else
            local vehNet = Entity(stand).state.fpHotdogVehicle
            if vehNet then
                local veh = NetToVeh(vehNet)
                if veh ~= 0 and DoesEntityExist(veh) then
                    loadedVeh = veh
                    if NetworkHasControlOfEntity(stand) and not IsEntityAttachedToEntity(stand, veh) then
                        attachStandToVehicle(stand, veh)
                    end
                elseif NetworkHasControlOfEntity(stand) then
                    lib.callback.await('fp_jobs:hotdog:vehicleLost', false)
                    placeStandSafely(nil)
                    loadedVeh = nil
                    notify('The vehicle is gone. Your stand was placed on the ground.', 'error')
                end
            elseif loadedVeh then
                loadedVeh = nil
            end
        end
    end
end)

-- depot NPC: rent / return
FpPedPoint('hotdog_depot', cfg.depotModel, cfg.depotPed, {
    {
        name = 'fp_hotdog_rent',
        icon = 'fas fa-hotdog',
        label = ('Rent a hotdog stand ($%d deposit)'):format(cfg.deposit),
        distance = 2.5,
        canInteract = function() return isVendor() and not stand end,
        onSelect = function()
            local ok, err = lib.callback.await('fp_jobs:hotdog:rent', false)
            if not ok then return notify(err or 'Could not rent a stand.', 'error') end
            spawnStand()
            notify('Your stand is out front. Hold Left Alt on it to push, load, cook, or open for business. If it gets stuck on a car, type /unloadstand.', 'success')
        end,
    },
    {
        name = 'fp_hotdog_return',
        icon = 'fas fa-rotate-left',
        label = ('Return the stand (get $%d back)'):format(cfg.deposit),
        distance = 2.5,
        canInteract = function() return stand ~= nil end,
        onSelect = function()
            if pushing then stopPushing() end
            if loadedVeh and DoesEntityExist(loadedVeh) then
                return notify('Unload the stand before returning it.', 'error')
            end
            local ok, err = lib.callback.await('fp_jobs:hotdog:return', false)
            if not ok then return notify(err or 'Could not return the stand.', 'error') end
            resetLocal()
            notify('Stand returned. Deposit refunded.', 'success')
        end,
    },
    {
        name = 'fp_hotdog_info',
        icon = 'fas fa-circle-info',
        label = 'How does this work?',
        distance = 2.5,
        canInteract = function() return not isVendor() end,
        onSelect = function()
            notify('Take the Hotdog Vendor job at City Hall, then come back to rent a stand.', 'inform')
        end,
    },
}, 'WORLD_HUMAN_CLIPBOARD')

CreateThread(function()
    FpBlip(cfg.depotPed, 52, 5, 'Hotdog Stand Rental')
end)

-- FiveM Project: unstick a loaded, attached, or merely wedged stand, or recover a missing one (2026-12-05).
local stuckHintAt = 0

local function unstickStand()
    if selling then
        selling = false
        lib.callback.await('fp_jobs:hotdog:setSelling', false, false)
        endCustomer(true)
    end
    if pushing then
        pushing = false
        lib.hideTextUI()
        ClearPedTasks(cache.ped)
    end
    local ok, info = lib.callback.await('fp_jobs:hotdog:unstick', false)
    if not ok then
        return notify((type(info) == 'string' and info) or 'You have no stand to unstick.', 'error')
    end
    if type(info) == 'table' and info.gone then
        resetLocal()
        return notify(info.message or 'Your stand was gone. Deposit refunded. You can rent again at the depot.', 'inform')
    end
    local netId = type(info) == 'table' and info.netId or nil
    if not resolveStand(netId) then
        local recovered, info2 = lib.callback.await('fp_jobs:hotdog:unstick', false, true)
        if recovered and type(info2) == 'table' and info2.gone then
            resetLocal()
            return notify(info2.message or 'Your stand was gone. Deposit refunded. You can rent again at the depot.', 'inform')
        end
        return notify('Could not find your stand.', 'error')
    end
    local veh = loadedVeh
    if not (veh and DoesEntityExist(veh)) then
        veh = findWedgedVehicle(stand)
    end
    if veh and DoesEntityExist(veh) and GetEntitySpeed(veh) > 5.0 then
        return notify('Stop the vehicle first, then type /unloadstand again.', 'error')
    end
    getControl(stand)
    placeStandSafely(veh)
    loadedVeh = nil
    notify('Stand placed on the ground next to you.', 'success')
end

RegisterNetEvent('fp_jobs:hotdog:unstick', function()
    unstickStand()
end)

-- Admin fallback for an orphaned stand that is not in a rental record.
RegisterNetEvent('fp_jobs:hotdog:adminUnstickNearest', function()
    local origin = GetEntityCoords(cache.ped)
    local best, bestDist
    for _, obj in ipairs(GetGamePool('CObject')) do
        if GetEntityModel(obj) == cfg.standModel then
            local d = #(GetEntityCoords(obj) - origin)
            if d <= 30.0 and (not bestDist or d < bestDist) then
                best, bestDist = obj, d
            end
        end
    end
    if not best then return notify('No hotdog stand nearby.', 'error') end
    local saved = stand
    stand = best
    getControl(best)
    placeStandSafely(findWedgedVehicle(best))
    stand = saved
    notify('That stand was placed on the ground.', 'success')
end)

CreateThread(function()
    while true do
        Wait(4000)
        if stand and DoesEntityExist(stand) and not pushing and standIsCarried() then
            local now = GetGameTimer()
            if now - stuckHintAt > 30000 then
                stuckHintAt = now
                if not (loadedVeh and DoesEntityExist(loadedVeh) and Entity(stand).state.fpHotdogVehicle) then
                    notify('Your stand looks stuck. Hold Left Alt on the vehicle or type /unloadstand.', 'inform')
                end
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if customer then endCustomer(true) end
    if pushing then ClearPedTasks(cache.ped) end
    lib.hideTextUI()
end)
