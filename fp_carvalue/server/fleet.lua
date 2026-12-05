-- FiveM Project 2026-12-04: Police Fleet desk.
-- On-duty LSPD/BCSO/SASP officers at a Mission Row car garage spot buy the rank-gated police lineup at
-- catalog price. The car is a normal owned vehicle stored in the qbx_garages 'police' garage (back lot).
-- Personal police cars can only be taken out by an on-duty officer (locked if they leave the force),
-- and can only be parked in the police garage.

local VEHICLES = exports.qbx_core:GetVehiclesByName()

local function notify(src, msg, nType, duration)
    exports.qbx_core:Notify(src, msg, nType or 'inform', duration or 7000)
end

local function getCop(src)
    local player = exports.qbx_core:GetPlayer(src)
    local job = player and player.PlayerData.job
    if not job or not Config.PoliceJobs[job.name] or job.type ~= 'leo' then return nil, player end
    return job, player
end

local function onDutyCop(src)
    local job, player = getCop(src)
    if not job or not job.onduty then return nil, player end
    return job, player
end
CarValue.onDutyCop = onDutyCop

local function atDesk(src, stationId)
    if stationId ~= Config.Fleet.Station then return false end
    if GetResourceState('fp_spoteditor') ~= 'started' then return false end
    local ok, res = pcall(function()
        return exports.fp_spoteditor:IsNearSpot(src, stationId, 'garage', Config.Fleet.Reach)
    end)
    return ok and res == true
end

local function catalogFor(jobName)
    return Config.Fleet.Catalog[jobName] or {}
end

local function payCashThenBank(player, amount, reason)
    if player.Functions.GetMoney('cash') >= amount then
        return player.Functions.RemoveMoney('cash', amount, reason) and 'cash' or nil
    end
    if player.Functions.GetMoney('bank') >= amount then
        return player.Functions.RemoveMoney('bank', amount, reason) and 'bank' or nil
    end
    return nil
end

local function ownedFleetCars(citizenid)
    local rows = MySQL.query.await('SELECT id, vehicle, plate, state, garage FROM player_vehicles WHERE citizenid = ?', { citizenid }) or {}
    local out = {}
    for _, r in ipairs(rows) do
        if CarValue.isFleetModel(r.vehicle) then
            local value = CarValue.getValue(r.id)
            out[#out + 1] = {
                id = r.id, model = r.vehicle, plate = r.plate, state = r.state, garage = r.garage,
                label = Config.Fleet.Labels[r.vehicle] or (VEHICLES[r.vehicle] and VEHICLES[r.vehicle].name) or r.vehicle,
                value = value or 0,
                block = CarValue.getSaleBlock(r.id, { allowEmergency = true }),
            }
        end
    end
    return out
end

lib.callback.register('fp_carvalue:fleet:open', function(src, stationId)
    local job, player = onDutyCop(src)
    if not job then return { ok = false, reason = 'Only on-duty LSPD, BCSO or SASP officers can use the fleet desk.' } end
    if not atDesk(src, stationId) then return { ok = false, reason = 'Stand at a Mission Row car garage spot to use the fleet desk.' } end
    local grade = job.grade.level
    local list = {}
    for model, minGrade in pairs(catalogFor(job.name)) do
        local v = VEHICLES[model]
        if v and tonumber(v.price) then
            list[#list + 1] = {
                model = model,
                label = Config.Fleet.Labels[model] or v.name or model,
                price = math.floor(tonumber(v.price)),
                minGrade = minGrade,
                locked = grade < minGrade,
                unavailable = Config.Fleet.Unavailable and Config.Fleet.Unavailable[model] == true or false, -- FiveM Project 2026-12-04 (policecars): needs a newer game build
            }
        end
    end
    table.sort(list, function(a, b)
        if a.minGrade ~= b.minGrade then return a.minGrade < b.minGrade end
        return a.price < b.price
    end)
    return {
        ok = true,
        grade = grade,
        catalog = list,
        owned = ownedFleetCars(player.PlayerData.citizenid),
        sellBack = Config.Fleet.SellBack == true,
    }
end)

local busy = {}

lib.callback.register('fp_carvalue:fleet:buy', function(src, stationId, model)
    if busy[src] then return false, 'Please wait a moment.' end
    local job, player = onDutyCop(src)
    if not job then return false, 'Only on-duty LSPD, BCSO or SASP officers can buy here.' end
    if not atDesk(src, stationId) then return false, 'Stand at the fleet desk.' end
    if type(model) ~= 'string' then return false, 'Pick a vehicle.' end
    local minGrade = catalogFor(job.name)[model]
    if minGrade == nil then return false, 'Your department does not sell that vehicle.' end
    if job.grade.level < minGrade then return false, 'Your rank cannot buy that vehicle yet.' end
    if Config.Fleet.Unavailable and Config.Fleet.Unavailable[model] then return false, 'That car is not available on this server yet (it needs a newer GTA game build).' end -- FiveM Project 2026-12-04 (policecars): needs a newer game build
    local v = VEHICLES[model]
    local price = v and tonumber(v.price)
    if not price or price <= 0 then return false, 'That vehicle has no catalog price.' end
    price = math.floor(price)

    busy[src] = true
    local paidFrom = payCashThenBank(player, price, 'police-fleet-purchase')
    if not paidFrom then
        busy[src] = nil
        return false, ('You need $%s in cash or bank.'):format(lib.math.groupdigits(price))
    end

    local props = {}
    local livery = Config.Fleet.LiveryModByJob[model]
    if livery and livery[job.name] then props.modLivery = livery[job.name] end

    local ok, vehicleId = pcall(function()
        return exports.qbx_vehicles:CreatePlayerVehicle({
            model = model,
            citizenid = player.PlayerData.citizenid,
            garage = Config.Fleet.Garage,
            props = props,
        })
    end)
    if not ok or not vehicleId then
        player.Functions.AddMoney(paidFrom, price, 'police-fleet-refund')
        busy[src] = nil
        return false, 'The car could not be registered. You were refunded.'
    end

    CarValue.addSpend(vehicleId, 'purchase', price, player.PlayerData.citizenid, 'police fleet desk')
    busy[src] = nil
    local plate = MySQL.scalar.await('SELECT plate FROM player_vehicles WHERE id = ?', { vehicleId })
    print(('[fp_carvalue] fleet: %s bought %s (%s) for %d'):format(player.PlayerData.citizenid, model, tostring(plate), price))
    return true, ('Bought %s for $%s (plate %s). It is in the Police garage at the Mission Row back lot; take it out there while on duty.'):format(
        Config.Fleet.Labels[model] or model, lib.math.groupdigits(price), tostring(plate))
end)

local function plateOnMap(plate)
    for _, veh in ipairs(GetAllVehicles()) do
        if DoesEntityExist(veh) and CarValue.trim(GetVehicleNumberPlateText(veh)) == plate then return veh end
    end
end
CarValue.plateOnMap = plateOnMap

lib.callback.register('fp_carvalue:fleet:sellBack', function(src, stationId, vehicleId)
    if not Config.Fleet.SellBack then return false, 'Sell-back is turned off.' end
    if busy[src] then return false, 'Please wait a moment.' end
    local job, player = onDutyCop(src)
    if not job then return false, 'Only on-duty officers can sell back here.' end
    if not atDesk(src, stationId) then return false, 'Stand at the fleet desk.' end
    vehicleId = math.tointeger(tonumber(vehicleId))
    if not vehicleId then return false, 'Pick a vehicle.' end
    local pv = CarValue.vehicleRow(vehicleId)
    if not pv or pv.citizenid ~= player.PlayerData.citizenid or not CarValue.isFleetModel(pv.vehicle) then
        return false, 'That is not your police car.'
    end
    if tonumber(pv.state) ~= 1 or plateOnMap(pv.plate) then
        return false, 'Park it in the Police garage first.'
    end
    local block = CarValue.getSaleBlock(vehicleId, { allowEmergency = true })
    if block then return false, block end
    local value = CarValue.getValue(vehicleId) or 0

    busy[src] = true
    local deleted = MySQL.update.await('DELETE FROM player_vehicles WHERE id = ? AND citizenid = ?', { vehicleId, player.PlayerData.citizenid })
    if not deleted or deleted < 1 then
        busy[src] = nil
        return false, 'Could not sell that car.'
    end
    CarValue.forget(pv.plate)
    if value > 0 then player.Functions.AddMoney('bank', value, 'police-fleet-sellback') end
    busy[src] = nil
    print(('[fp_carvalue] fleet: %s sold back %s (%s) for %d'):format(player.PlayerData.citizenid, pv.vehicle, pv.plate, value))
    return true, ('Sold back %s for $%s.'):format(Config.Fleet.Labels[pv.vehicle] or pv.vehicle, lib.math.groupdigits(value))
end)

AddEventHandler('playerDropped', function() busy[source] = nil end)

-- ---------------------------------------------------------------------------
-- qbx_garages hooks: personal police cars are on-duty only, and live in the police garage
-- ---------------------------------------------------------------------------
local hookIds = {}

local function registerGarageHooks()
    if GetResourceState('qbx_garages') ~= 'started' then return end
    for _, id in ipairs(hookIds) do pcall(function() exports.qbx_garages:removeHooks(id) end) end
    hookIds = {}

    hookIds[#hookIds + 1] = exports.qbx_garages:registerHook('spawnVehicle', function(payload)
        local pv = exports.qbx_vehicles:GetPlayerVehicle(payload.vehicleId)
        if not pv or not CarValue.isFleetModel(pv.modelName) then return true end
        if not onDutyCop(payload.source) then
            notify(payload.source, 'Personal police cars can only be taken out by an on-duty LSPD, BCSO or SASP officer.', 'error')
            return false
        end
        return true
    end)

    hookIds[#hookIds + 1] = exports.qbx_garages:registerHook('parkVehicle', function(payload)
        local pv = exports.qbx_vehicles:GetPlayerVehicle(payload.vehicleId)
        if not pv or not CarValue.isFleetModel(pv.modelName) then return true end
        if payload.garageName ~= Config.Fleet.Garage then
            notify(payload.source, 'Park your police car at the Police garage (Mission Row back lot).', 'error')
            return false
        end
        return true
    end)
    print('[fp_carvalue] garage hooks registered')
end

AddEventHandler('onResourceStart', function(res)
    if res == 'qbx_garages' then SetTimeout(1000, registerGarageHooks) end
end)
CreateThread(function()
    Wait(1000)
    registerGarageHooks()
end)
