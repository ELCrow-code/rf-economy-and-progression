-- FiveM Project: hotdog stand job (server). Rent a stand at the depot, cook hotdogs, sell to NPCs or players.
local cfg = Config.Hotdog
local rentals = {} -- [src] = { netId, stock, selling, lastSale, vehNetId }

local function getPlayer(src)
    return exports.qbx_core:GetPlayer(src)
end

local function isVendor(player)
    return player and player.PlayerData.job.name == cfg.job
end

local function distanceTo(src, coords)
    local ped = GetPlayerPed(src)
    if ped == 0 then return math.huge end
    return #(GetEntityCoords(ped) - coords)
end

local function standCoords(rental)
    if not rental or not rental.netId then return end
    local entity = NetworkGetEntityFromNetworkId(rental.netId)
    if entity == 0 or not DoesEntityExist(entity) then return end
    return GetEntityCoords(entity), entity
end

-- FiveM Project: clear a stand-in-vehicle pairing (2026-12-05).
local function clearVehicleState(r)
    if not r then return end
    if r.vehNetId then
        local veh = NetworkGetEntityFromNetworkId(r.vehNetId)
        if veh and veh ~= 0 then
            Entity(veh).state:set('fpHotdogStand', nil, true)
        end
        r.vehNetId = nil
    end
    local _, standEnt = standCoords(r)
    if standEnt then
        Entity(standEnt).state:set('fpHotdogVehicle', nil, true)
    end
end

local function deleteStand(rental)
    clearVehicleState(rental)
    local _, entity = standCoords(rental)
    if entity then DeleteEntity(entity) end
end

local function takeMoney(player, amount, reason)
    if player.PlayerData.money.cash >= amount then
        return player.Functions.RemoveMoney('cash', amount, reason)
    end
    return player.Functions.RemoveMoney('bank', amount, reason)
end

local function syncStock(src)
    local r = rentals[src]
    if not r then return end
    if r.netId then
        local _, entity = standCoords(r)
        if entity then Entity(entity).state:set('fpHotdogStock', r.stock, true) end
    end
    TriggerClientEvent('fp_jobs:hotdog:stock', src, r.stock)
end

local function vehicleClass(entity)
    local ok, class = pcall(GetVehicleClass, entity)
    if ok then return class end
end

lib.callback.register('fp_jobs:hotdog:rent', function(src)
    local player = getPlayer(src)
    if not isVendor(player) then return false, 'You need the Hotdog Vendor job (City Hall).' end
    if rentals[src] then return false, 'You already have a stand out.' end
    if distanceTo(src, cfg.depotPed.xyz) > 6.0 then return false, 'Go to the hotdog depot.' end
    if not takeMoney(player, cfg.deposit, 'hotdog-stand-deposit') then
        return false, ('You need $%d for the deposit.'):format(cfg.deposit)
    end
    rentals[src] = { stock = 0, selling = false, lastSale = 0 }
    return true
end)

RegisterNetEvent('fp_jobs:hotdog:registerStand', function(netId)
    local src = source
    local r = rentals[src]
    if not r or r.netId or type(netId) ~= 'number' then return end
    r.netId = netId
    local _, entity = standCoords(r)
    if entity then
        Entity(entity).state:set('fpHotdogOwner', src, true)
        Entity(entity).state:set('fpHotdogStock', 0, true)
    end
end)

lib.callback.register('fp_jobs:hotdog:return', function(src)
    local player = getPlayer(src)
    local r = rentals[src]
    if not player or not r then return false, 'You have no stand out.' end
    if r.vehNetId then return false, 'Unload the stand before returning it.' end
    local coords = standCoords(r)
    if not coords or #(coords - cfg.depotPed.xyz) > 15.0 then
        return false, 'Bring the stand back to the depot first.'
    end
    deleteStand(r)
    rentals[src] = nil
    player.Functions.AddMoney('cash', cfg.deposit, 'hotdog-stand-deposit-refund')
    return true
end)

lib.callback.register('fp_jobs:hotdog:cook', function(src)
    local player = getPlayer(src)
    local r = rentals[src]
    if not isVendor(player) or not r then return false, 'You have no stand out.' end
    if r.vehNetId then return false, 'Unload the stand first.' end
    local coords = standCoords(r)
    if not coords or distanceTo(src, coords) > 4.0 then return false, 'Stand next to your stand.' end
    if r.stock >= cfg.maxStock then return false, 'Your stand is full.' end
    if not takeMoney(player, cfg.batchCost, 'hotdog-ingredients') then
        return false, ('Ingredients cost $%d.'):format(cfg.batchCost)
    end
    r.stock = math.min(cfg.maxStock, r.stock + cfg.batchSize)
    syncStock(src)
    return true, r.stock
end)

lib.callback.register('fp_jobs:hotdog:setSelling', function(src, state)
    local r = rentals[src]
    if not r then return false end
    if state == true and r.vehNetId then return false end
    r.selling = state == true
    return r.selling
end)

lib.callback.register('fp_jobs:hotdog:sellNpc', function(src)
    local player = getPlayer(src)
    local r = rentals[src]
    if not isVendor(player) or not r or not r.selling then return false end
    if r.stock < 1 then return false, 'Out of hotdogs. Cook some more.' end
    local coords = standCoords(r)
    if not coords or distanceTo(src, coords) > 6.0 then return false, 'Stay by your stand.' end
    local now = os.time()
    if now - r.lastSale < cfg.minSecondsBetweenSales then return false end
    r.lastSale = now
    r.stock = r.stock - 1
    local price = math.random(cfg.npcPrice.min, cfg.npcPrice.max)
    player.Functions.AddMoney('cash', price, 'hotdog-sale')
    syncStock(src)
    return true, price, r.stock
end)

-- another player buys a hotdog from a vendor's stand
lib.callback.register('fp_jobs:hotdog:buy', function(src, netId)
    if type(netId) ~= 'number' then return false end
    local ownerSrc
    for s, r in pairs(rentals) do
        if r.netId == netId then ownerSrc = s break end
    end
    if not ownerSrc or ownerSrc == src then return false, 'Nobody is selling here.' end
    local r = rentals[ownerSrc]
    if r.vehNetId then return false, 'The vendor is packing up.' end
    local buyer, owner = getPlayer(src), getPlayer(ownerSrc)
    if not buyer or not owner then return false end
    local coords = standCoords(r)
    if not coords or distanceTo(src, coords) > 4.0 then return false, 'Get closer to the stand.' end
    if distanceTo(ownerSrc, coords) > 10.0 then return false, 'The vendor is away from the stand.' end
    if r.stock < 1 then return false, 'Sold out.' end
    if not exports.ox_inventory:CanCarryItem(src, 'hotdog', 1) then return false, 'Your pockets are full.' end
    if not buyer.Functions.RemoveMoney('cash', cfg.playerPrice, 'hotdog-bought') then
        return false, ('A hotdog is $%d cash.'):format(cfg.playerPrice)
    end
    r.stock = r.stock - 1
    exports.ox_inventory:AddItem(src, 'hotdog', 1)
    owner.Functions.AddMoney('cash', cfg.playerPrice, 'hotdog-sale-player')
    exports.qbx_core:Notify(ownerSrc, ('You sold a hotdog for $%d.'):format(cfg.playerPrice), 'success')
    syncStock(ownerSrc)
    return true
end)

-- FiveM Project: load / unload the stand in a pickup, van, or flatbed (2026-12-05).
lib.callback.register('fp_jobs:hotdog:loadVehicle', function(src, standNetId, vehNetId)
    local player = getPlayer(src)
    local r = rentals[src]
    if not isVendor(player) or not r then return false, 'You have no stand out.' end
    if type(standNetId) ~= 'number' or type(vehNetId) ~= 'number' then return false, 'Could not load the stand.' end
    if r.netId ~= standNetId then return false, 'That is not your stand.' end
    if r.vehNetId then return false, 'Your stand is already in a vehicle.' end
    local standEnt = NetworkGetEntityFromNetworkId(standNetId)
    local vehEnt = NetworkGetEntityFromNetworkId(vehNetId)
    if standEnt == 0 or vehEnt == 0 or not DoesEntityExist(standEnt) or not DoesEntityExist(vehEnt) then
        return false, 'Could not find the vehicle.'
    end
    if #(GetEntityCoords(standEnt) - GetEntityCoords(vehEnt)) > 8.0 then
        return false, 'Back the vehicle up to the stand.'
    end
    local vtype = GetVehicleType(vehEnt)
    if vtype and vtype ~= 'automobile' and vtype ~= 'trailer' then
        return false, 'Use a pickup, van, or flatbed.'
    end
    if not Config.IsHotdogCarryVehicle(GetEntityModel(vehEnt), vehicleClass(vehEnt)) then
        return false, 'Use a pickup, van, or flatbed.'
    end
    if Entity(vehEnt).state.fpHotdogStand then
        return false, 'That vehicle already has a stand in it.'
    end
    r.selling = false
    r.vehNetId = vehNetId
    Entity(standEnt).state:set('fpHotdogVehicle', vehNetId, true)
    Entity(vehEnt).state:set('fpHotdogStand', standNetId, true)
    return true
end)

lib.callback.register('fp_jobs:hotdog:unloadVehicle', function(src, vehNetId)
    local r = rentals[src]
    if not r then return false, 'You have no stand out.' end
    if not r.vehNetId then return false, 'The stand is not in a vehicle.' end
    if type(vehNetId) == 'number' and vehNetId ~= 0 and r.vehNetId ~= vehNetId then
        local coords = standCoords(r)
        if not coords or distanceTo(src, coords) > 20.0 then
            return false, 'That is not the vehicle carrying your stand.'
        end
    end
    local ped = GetPlayerPed(src)
    local pedCoords = ped ~= 0 and GetEntityCoords(ped) or nil
    local close = false
    local coords, standEnt = standCoords(r)
    if coords and distanceTo(src, coords) <= 15.0 then close = true end
    local function nearEnt(netId)
        if type(netId) ~= 'number' or netId == 0 or not pedCoords then return false end
        local ent = NetworkGetEntityFromNetworkId(netId)
        return ent and ent ~= 0 and #(GetEntityCoords(ent) - pedCoords) <= 15.0
    end
    if nearEnt(r.vehNetId) or nearEnt(vehNetId) then close = true end
    if coords and not close then
        return false, 'Get closer to the vehicle.'
    end
    clearVehicleState(r)
    return true
end)

-- FiveM Project: rescue a stuck, wedged, or missing stand (2026-12-05).
-- forceRecover deletes a stand the client can no longer see and refunds the deposit.
lib.callback.register('fp_jobs:hotdog:unstick', function(src, forceRecover)
    local player = getPlayer(src)
    local r = rentals[src]
    if not r then return false, 'You have no stand out.' end
    r.selling = false
    clearVehicleState(r)
    local coords, entity = standCoords(r)
    if entity and not forceRecover then
        return true, { netId = r.netId, stock = r.stock }
    end
    deleteStand(r)
    rentals[src] = nil
    if player then
        player.Functions.AddMoney('cash', cfg.deposit, 'hotdog-stand-deposit-refund')
    end
    return true, {
        gone = true,
        message = ('Your stand was gone. The $%d deposit was refunded. You can rent again at the depot.'):format(cfg.deposit),
    }
end)

lib.addCommand('unloadstand', {
    help = 'Unstick your hotdog stand and place it on the ground next to you',
}, function(src)
    TriggerClientEvent('fp_jobs:hotdog:unstick', src)
end)

lib.addCommand('adminunloadstand', {
    help = "Admin: unstick a player's hotdog stand, or the nearest stand if no id is given",
    restricted = 'group.admin',
    params = {
        { name = 'id', type = 'playerId', help = 'Vendor server ID (optional)', optional = true },
    },
}, function(src, args)
    if args.id then
        if not rentals[args.id] then
            return exports.qbx_core:Notify(src, 'That player has no stand out.', 'error')
        end
        TriggerClientEvent('fp_jobs:hotdog:unstick', args.id)
        exports.qbx_core:Notify(src, 'Told that player to unstick their stand.', 'success')
        if args.id ~= src then
            exports.qbx_core:Notify(args.id, 'An admin is unsticking your hotdog stand.', 'inform')
        end
        return
    end
    if rentals[src] then
        TriggerClientEvent('fp_jobs:hotdog:unstick', src)
        return
    end
    local ped = GetPlayerPed(src)
    if ped == 0 then return end
    local origin = GetEntityCoords(ped)
    local bestSrc, bestDist
    for s, r in pairs(rentals) do
        local coords = standCoords(r)
        if coords then
            local d = #(coords - origin)
            if d <= 40.0 and (not bestDist or d < bestDist) then
                bestSrc, bestDist = s, d
            end
        end
    end
    if bestSrc then
        TriggerClientEvent('fp_jobs:hotdog:unstick', bestSrc)
        exports.qbx_core:Notify(src, ('Unstuck player %d\'s stand.'):format(bestSrc), 'success')
        if bestSrc ~= src then
            exports.qbx_core:Notify(bestSrc, 'An admin unstuck your hotdog stand.', 'inform')
        end
        return
    end
    TriggerClientEvent('fp_jobs:hotdog:adminUnstickNearest', src)
end)

lib.callback.register('fp_jobs:hotdog:vehicleLost', function(src)
    local r = rentals[src]
    if not r or not r.vehNetId then return end
    local veh = NetworkGetEntityFromNetworkId(r.vehNetId)
    if veh and veh ~= 0 and DoesEntityExist(veh) then return end
    clearVehicleState(r)
    return true
end)

AddEventHandler('playerDropped', function()
    local r = rentals[source]
    if r then deleteStand(r) end
    rentals[source] = nil
end)

-- losing the job (or switching) sends the stand away; deposit refunded so nobody loses money by accident
AddEventHandler('QBCore:Server:OnJobUpdate', function(src, job)
    local r = rentals[src]
    if not r or (job and job.name == cfg.job) then return end
    deleteStand(r)
    rentals[src] = nil
    local player = getPlayer(src)
    if player then player.Functions.AddMoney('cash', cfg.deposit, 'hotdog-stand-deposit-refund') end
    TriggerClientEvent('fp_jobs:hotdog:reset', src)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    -- FiveM Project: refund deposits on restart so a live restart does not eat the $250.
    for src, r in pairs(rentals) do
        deleteStand(r)
        local player = getPlayer(src)
        if player then
            player.Functions.AddMoney('cash', cfg.deposit, 'hotdog-stand-deposit-refund')
            TriggerClientEvent('fp_jobs:hotdog:reset', src)
        end
    end
end)
