-- FiveM Project 2026-12-04: car value ledger.
-- Records money actually paid for each owned car (dealer cash, finance down payment and each finance
-- payment as it is paid) and money paid at LS Customs for performance/cosmetic work. Repairs are kept
-- for history only. Larry's dealer buyback, the suggested price on listings and /transfervehicle, and
-- the Police Fleet buyback all use GetValue below. Keyed by plate so it survives Larry's listings.

CarValue = CarValue or {}
CarValue.ready = false

local VEHICLES = exports.qbx_core:GetVehiclesByName()

local function dbg(...)
    if Config.Debug then print('[fp_carvalue]', ...) end
end

local function trim(p)
    if type(p) ~= 'string' then return nil end
    p = p:gsub('^%s+', ''):gsub('%s+$', '')
    return p ~= '' and p or nil
end
CarValue.trim = trim

local function clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local SCHEMA = {
    [[CREATE TABLE IF NOT EXISTS `fp_vehicle_ledger` (
        `plate` VARCHAR(15) NOT NULL,
        `vehicle_id` INT NULL,
        `model` VARCHAR(50) NULL,
        `purchase_paid` INT NOT NULL DEFAULT 0,
        `upgrades_spent` INT NOT NULL DEFAULT 0,
        `repairs_spent` INT NOT NULL DEFAULT 0,
        `origin` VARCHAR(24) NOT NULL DEFAULT 'dealer',
        `estimated` TINYINT(1) NOT NULL DEFAULT 0,
        `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (`plate`),
        KEY `idx_fp_ledger_vehicle` (`vehicle_id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
    [[CREATE TABLE IF NOT EXISTS `fp_vehicle_spend` (
        `id` INT NOT NULL AUTO_INCREMENT,
        `plate` VARCHAR(15) NOT NULL,
        `vehicle_id` INT NULL,
        `citizenid` VARCHAR(50) NULL,
        `kind` VARCHAR(24) NOT NULL,
        `amount` INT NOT NULL,
        `note` VARCHAR(128) NULL,
        `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`id`),
        KEY `idx_fp_spend_plate` (`plate`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
    -- FiveM Project 2026-12-04 (plate fix): old plates of cars whose plate changed, so a reference saved
    -- under the old plate (e.g. an upgrade-loan record) still finds the same car
    [[CREATE TABLE IF NOT EXISTS `fp_vehicle_plate_history` (
        `old_plate` VARCHAR(15) NOT NULL,
        `vehicle_id` INT NOT NULL,
        `changed_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`old_plate`),
        KEY `idx_fp_plate_hist_vehicle` (`vehicle_id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
    [[CREATE TABLE IF NOT EXISTS `fp_carvalue_meta` (
        `k` VARCHAR(32) NOT NULL,
        `v` VARCHAR(255) NULL,
        PRIMARY KEY (`k`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
    [[CREATE TABLE IF NOT EXISTS `fp_forfeitures` (
        `id` INT NOT NULL AUTO_INCREMENT,
        `plate` VARCHAR(15) NOT NULL,
        `vehicle_id` INT NULL,
        `model` VARCHAR(50) NULL,
        `owner_citizenid` VARCHAR(50) NULL,
        `owner_name` VARCHAR(100) NULL,
        `orig_garage` VARCHAR(50) NULL,
        `report_id` INT NULL,
        `case_id` INT NULL,
        `warrant_id` INT NULL,
        `reason` VARCHAR(255) NULL,
        `requested_by` VARCHAR(50) NULL,
        `requested_by_name` VARCHAR(100) NULL,
        `requested_at` INT NOT NULL DEFAULT 0,
        `confirmed_by` VARCHAR(50) NULL,
        `confirmed_by_name` VARCHAR(100) NULL,
        `confirmed_at` INT NULL,
        `status` VARCHAR(16) NOT NULL DEFAULT 'pending',
        `appeal_until` INT NULL,
        `appeal_text` VARCHAR(500) NULL,
        `finance_balance` INT NOT NULL DEFAULT 0,
        `value_at_seizure` INT NOT NULL DEFAULT 0,
        `occasion_id` VARCHAR(50) NULL,
        `sale_price` INT NULL,
        `ruled_by` VARCHAR(50) NULL,
        `ruling_note` VARCHAR(255) NULL,
        `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (`id`),
        KEY `idx_fp_forfeit_plate` (`plate`),
        KEY `idx_fp_forfeit_status` (`status`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
}

local PV_COLUMNS = 'id, citizenid, vehicle, plate, mods, engine, body, state, garage'

---@param ref number|string vehicleId or plate
---@param followOldPlate boolean? FiveM Project 2026-12-04 (plate fix): if no car has this plate now, follow it to the car that used to have it
local function vehicleRow(ref, followOldPlate)
    if type(ref) == 'number' then
        return MySQL.single.await(('SELECT %s FROM player_vehicles WHERE id = ? LIMIT 1'):format(PV_COLUMNS), { ref })
    end
    local plate = trim(ref)
    if not plate then return nil end
    local pv = MySQL.single.await(('SELECT %s FROM player_vehicles WHERE plate = ? LIMIT 1'):format(PV_COLUMNS), { plate })
    if pv or not followOldPlate then return pv end
    local id = MySQL.scalar.await('SELECT vehicle_id FROM fp_vehicle_plate_history WHERE old_plate = ?', { plate })
    if not id then
        id = MySQL.scalar.await('SELECT vehicle_id FROM fp_vehicle_ledger WHERE plate = ? AND vehicle_id IS NOT NULL', { plate })
    end
    if not id then return nil end
    return MySQL.single.await(('SELECT %s FROM player_vehicles WHERE id = ? LIMIT 1'):format(PV_COLUMNS), { id })
end
CarValue.vehicleRow = vehicleRow

-- FiveM Project 2026-12-04 (plate fix): the ledger is found by the car's permanent row id
-- (player_vehicles.id, which never changes when a plate changes), and the plate is only a fallback.
-- Whenever a car's current plate differs from the plate its ledger row is stored under, the row is
-- renamed to the current plate, unless another ledger row already has that plate; then the two cars'
-- histories are NOT merged: the car keeps its own row under its old plate and is still found by id.
local warnedCollision = {}

local function ledgerByPlate(plate)
    return MySQL.single.await('SELECT * FROM fp_vehicle_ledger WHERE plate = ?', { plate })
end

---@return table? row, string? problem  row is nil when the car has no ledger; problem = 'collision' when a row cannot be created
local function resolveLedger(pv, depth)
    depth = depth or 0
    local row = MySQL.single.await('SELECT * FROM fp_vehicle_ledger WHERE vehicle_id = ? ORDER BY updated_at DESC LIMIT 1', { pv.id })
    if row then
        if row.plate ~= pv.plate then
            if not ledgerByPlate(pv.plate) then
                local oldPlate = row.plate
                local ok, n = pcall(MySQL.update.await, 'UPDATE fp_vehicle_ledger SET plate = ? WHERE plate = ? AND vehicle_id = ?', { pv.plate, oldPlate, pv.id })
                if ok and n and n > 0 then
                    row.plate = pv.plate
                    MySQL.update('UPDATE fp_vehicle_spend SET plate = ? WHERE plate = ? AND vehicle_id = ?', { pv.plate, oldPlate, pv.id })
                    MySQL.insert('INSERT INTO fp_vehicle_plate_history (old_plate, vehicle_id) VALUES (?, ?) ON DUPLICATE KEY UPDATE vehicle_id = VALUES(vehicle_id), changed_at = CURRENT_TIMESTAMP', { oldPlate, pv.id })
                    print(('[fp_carvalue] vehicle %d changed plate %s -> %s; spending record moved with it'):format(pv.id, oldPlate, pv.plate))
                end
            elseif not warnedCollision[pv.id] then
                warnedCollision[pv.id] = true
                print(('^3[fp_carvalue] vehicle %d now has plate %s but that plate already has another ledger row; keeping its record under %s (found by vehicle id, not merged)^7'):format(pv.id, pv.plate, row.plate))
            end
        end
        return row
    end

    local byPlate = ledgerByPlate(pv.plate)
    if not byPlate then return nil end
    local otherId = tonumber(byPlate.vehicle_id)
    if not otherId or otherId == pv.id then
        MySQL.update('UPDATE fp_vehicle_ledger SET vehicle_id = ? WHERE plate = ?', { pv.id, pv.plate })
        byPlate.vehicle_id = pv.id
        return byPlate
    end
    local otherPv = MySQL.single.await(('SELECT %s FROM player_vehicles WHERE id = ? LIMIT 1'):format(PV_COLUMNS), { otherId })
    if not otherPv then
        -- the car that row belonged to is gone (sold through Larry's lot and bought again): the record follows the car
        MySQL.update('UPDATE fp_vehicle_ledger SET vehicle_id = ? WHERE plate = ?', { pv.id, pv.plate })
        byPlate.vehicle_id = pv.id
        return byPlate
    end
    -- this plate's row belongs to another live car that no longer has this plate (plate swap or reuse):
    -- move that car's row to its own plate if it is free, then this car simply has no record yet
    if depth < 1 and otherPv.plate ~= byPlate.plate then
        resolveLedger(otherPv, depth + 1)
        if not ledgerByPlate(pv.plate) then return nil end
    end
    return nil, 'collision'
end
CarValue.resolveLedger = resolveLedger

local COLUMN = { purchase = 'purchase_paid', upgrade = 'upgrades_spent', repair = 'repairs_spent' }

---@param ref number|string vehicleId or plate
---@param kind 'purchase'|'upgrade'|'repair'
local function addSpend(ref, kind, amount, citizenid, note)
    amount = math.floor(tonumber(amount) or 0)
    local col = COLUMN[kind]
    if amount <= 0 or not col then return false end
    local pv = vehicleRow(ref, true) -- FiveM Project 2026-12-04 (plate fix): a plate saved before a plate change still finds the car
    if not pv then return false end -- not an owned car (NPC car, free police car)
    local row, problem = resolveLedger(pv)
    if problem then
        print(('^1[fp_carvalue] could not record %s $%d for vehicle %d (%s): its plate belongs to another car\'s ledger row^7'):format(kind, amount, pv.id, pv.plate))
        return false
    end
    if not row then
        -- a car first seen through an upgrade has no purchase on record
        MySQL.insert.await('INSERT IGNORE INTO fp_vehicle_ledger (plate, vehicle_id, model, origin, estimated) VALUES (?, ?, ?, ?, 0)',
            { pv.plate, pv.id, pv.vehicle, kind == 'purchase' and 'dealer' or 'unrecorded' })
        row = { plate = pv.plate }
    end
    if kind == 'purchase' then
        MySQL.update.await("UPDATE fp_vehicle_ledger SET purchase_paid = purchase_paid + ?, origin = IF(origin = 'unrecorded', 'dealer', origin), vehicle_id = ?, model = ? WHERE plate = ?",
            { amount, pv.id, pv.vehicle, row.plate })
    else
        MySQL.update.await(('UPDATE fp_vehicle_ledger SET %s = %s + ?, vehicle_id = ?, model = ? WHERE plate = ?'):format(col, col),
            { amount, pv.id, pv.vehicle, row.plate })
    end
    MySQL.insert('INSERT INTO fp_vehicle_spend (plate, vehicle_id, citizenid, kind, amount, note) VALUES (?, ?, ?, ?, ?, ?)',
        { row.plate, pv.id, citizenid or pv.citizenid, kind, amount, note and tostring(note):sub(1, 128) or nil })
    dbg('spend', pv.plate, kind, amount, note)
    return true
end

CarValue.addSpend = addSpend
exports('AddPurchase', function(ref, amount, citizenid, note) return addSpend(ref, 'purchase', amount, citizenid, note) end)
exports('AddUpgrade', function(ref, amount, citizenid, note) return addSpend(ref, 'upgrade', amount, citizenid, note) end)
exports('AddRepair', function(ref, amount, citizenid, note) return addSpend(ref, 'repair', amount, citizenid, note) end)

--- Start a fresh ledger for a car (police auction buyer). Does not need the player_vehicles row yet.
local function setPurchase(plate, amount, origin, model, citizenid)
    plate = trim(plate)
    amount = math.floor(tonumber(amount) or 0)
    if not plate then return false end
    local pv = vehicleRow(plate) -- FiveM Project 2026-12-04 (plate fix): remember the car's row id when it already exists
    MySQL.update.await([[
        INSERT INTO fp_vehicle_ledger (plate, vehicle_id, model, purchase_paid, upgrades_spent, repairs_spent, origin, estimated)
        VALUES (?, ?, ?, ?, 0, 0, ?, 0)
        ON DUPLICATE KEY UPDATE vehicle_id = VALUES(vehicle_id), model = VALUES(model), purchase_paid = VALUES(purchase_paid), upgrades_spent = 0,
            repairs_spent = 0, origin = VALUES(origin), estimated = 0
    ]], { plate, pv and pv.id or nil, model, amount, origin or 'dealer' })
    MySQL.insert('INSERT INTO fp_vehicle_spend (plate, citizenid, kind, amount, note) VALUES (?, ?, ?, ?, ?)',
        { plate, citizenid, 'purchase', amount, ('reset (%s)'):format(origin or 'dealer') })
    return true
end
exports('SetPurchase', setPurchase)
CarValue.setPurchase = setPurchase

local function forget(plate)
    plate = trim(plate)
    if not plate then return end
    MySQL.query.await('DELETE FROM fp_vehicle_ledger WHERE plate = ?', { plate })
end
exports('Forget', forget)
CarValue.forget = forget

local function isFleetModel(model)
    if type(model) ~= 'string' then return false end
    for _, list in pairs(Config.Fleet.Catalog) do
        if list[model] then return true end
    end
    return Config.Fleet.ExtraModels[model] == true
end
CarValue.isFleetModel = isFleetModel
exports('IsPoliceFleetModel', isFleetModel)

local function conditionFactor(engine, body)
    engine = clamp(tonumber(engine) or 1000.0, 0.0, 1000.0)
    body = clamp(tonumber(body) or 1000.0, 0.0, 1000.0)
    return clamp(((engine + body) / 2) / 1000.0, Config.Value.MinCondition, 1.0)
end

---@param ref number|string vehicleId or plate
---@param entity number? live vehicle entity (uses its current engine/body health)
---@return integer? value, table? breakdown
local function getValue(ref, entity)
    local pv = vehicleRow(ref)
    if not pv then return nil end
    local l = resolveLedger(pv) -- FiveM Project 2026-12-04 (plate fix): by vehicle id first, plate as fallback
    local catalog = (VEHICLES[pv.vehicle] and tonumber(VEHICLES[pv.vehicle].price)) or 0
    local purchase, upgrades, origin = 0, 0, 'unrecorded'
    if l then
        purchase, upgrades, origin = tonumber(l.purchase_paid) or 0, tonumber(l.upgrades_spent) or 0, l.origin
    end
    local purchasePart
    if origin == 'unrecorded' then
        purchasePart = catalog * Config.Value.UnrecordedCatalogPercent
    else
        purchasePart = purchase * Config.Value.PurchasePercent
    end
    local engine, body = pv.engine, pv.body
    if entity and entity ~= 0 and DoesEntityExist(entity) then
        engine, body = GetVehicleEngineHealth(entity), GetVehicleBodyHealth(entity)
    end
    local cond = conditionFactor(engine, body)
    local value = math.floor((purchasePart + upgrades * Config.Value.UpgradePercent) * cond)
    return value, {
        purchase = purchase, upgrades = upgrades, condition = cond, origin = origin,
        catalog = catalog, estimated = l and tonumber(l.estimated) == 1 or false,
        vehicleId = pv.id, plate = pv.plate, model = pv.vehicle,
    }
end
exports('GetValue', getValue)
CarValue.getValue = getValue

local function activeForfeiture(plate, vehicleId)
    -- FiveM Project 2026-12-04 (plate fix): also match by vehicle id so a plate change cannot hide an open case
    return MySQL.scalar.await("SELECT id FROM fp_forfeitures WHERE (plate = ? OR vehicle_id = ?) AND status IN ('pending','seized','appealed') LIMIT 1", { plate, vehicleId or -1 })
end
CarValue.activeForfeiture = activeForfeiture

--- nil when the car can be sold, otherwise a reason shown to the player.
---@param opts table? { allowEmergency = bool }
local function getSaleBlock(ref, opts)
    opts = opts or {}
    local pv = vehicleRow(ref)
    if not pv then return 'This is not an owned vehicle.' end
    local balance = MySQL.scalar.await('SELECT balance FROM vehicle_financing WHERE vehicleId = ? LIMIT 1', { pv.id })
    if balance and tonumber(balance) > 0 then
        return 'You must finish paying off this vehicle before you can sell it.'
    end
    if tonumber(pv.state) == 2 then return 'This vehicle is impounded.' end
    local okImp, imp = pcall(MySQL.scalar.await, "SELECT id FROM mdt_impound WHERE vehicleid = ? AND status = 'active' LIMIT 1", { pv.id })
    if okImp and imp then return 'This vehicle is impounded.' end
    if activeForfeiture(pv.plate, pv.id) then return 'This vehicle is under police seizure.' end
    if not opts.allowEmergency and isFleetModel(pv.vehicle) then
        return 'Police vehicles can only be sold back at the Police Fleet desk.'
    end
    return nil
end
exports('GetSaleBlock', getSaleBlock)
CarValue.getSaleBlock = getSaleBlock

exports('GetSeizedSeller', function() return Config.Forfeiture.SeizedSeller end)

-- ---------------------------------------------------------------------------
-- One-time backfill for cars owned before this resource existed:
-- purchase = catalog price (less any finance balance still owed; later payments are added as paid),
-- upgrades = LS Customs price of the performance parts and cosmetic parts saved on the car.
-- ---------------------------------------------------------------------------
local COSMETIC_KEYS = {
    'modSpoilers', 'modFrontBumper', 'modRearBumper', 'modSideSkirt', 'modExhaust', 'modFrame', 'modGrille',
    'modHood', 'modFender', 'modRightFender', 'modRoof', 'modFrontWheels', 'modBackWheels', 'modHorns',
    'modPlateHolder', 'modVanityPlate', 'modTrimA', 'modOrnaments', 'modDashboard', 'modDial', 'modDoorSpeaker',
    'modSeats', 'modSteeringWheel', 'modShifterLeavers', 'modAPlate', 'modSpeakers', 'modTrunk', 'modHydrolic',
    'modEngineBlock', 'modAirFilter', 'modStruts', 'modArchCover', 'modAerials', 'modTrimB', 'modTank', 'modWindows',
}
local PERFORMANCE_KEYS = { modEngine = 11, modBrakes = 12, modTransmission = 13, modSuspension = 15 }

local function modPrice(mod, level)
    local ok, v = pcall(function() return exports.qbx_customs:GetModPrice(mod, level) end)
    return (ok and tonumber(v)) or 0
end

local function estimateUpgrades(props)
    if type(props) ~= 'table' then return 0 end
    local total = 0
    for key, mod in pairs(PERFORMANCE_KEYS) do
        local v = tonumber(props[key])
        if v and v >= 0 then total = total + modPrice(mod, v + 2) end -- qbx_customs level = mod index + 2
    end
    if props.modTurbo == true or props.modTurbo == 1 then total = total + modPrice(18) end
    local cosmetic = modPrice('cosmetic')
    for _, key in ipairs(COSMETIC_KEYS) do
        local v = tonumber(props[key])
        if v and v >= 0 then total = total + cosmetic end
    end
    if props.modXenon == true or props.modXenon == 1 then total = total + cosmetic end
    return math.floor(total)
end

-- FiveM Project 2026-12-04 (collation): compare plates with one collation so startup backfill and plate reconcile do not fail.
local function backfill()
    if MySQL.scalar.await("SELECT v FROM fp_carvalue_meta WHERE k = 'backfill_v1'") then return end
    local rows = MySQL.query.await([[
        SELECT pv.id, pv.plate, pv.vehicle, pv.mods, pv.citizenid, IFNULL(vf.balance, 0) AS balance
        FROM player_vehicles pv
        LEFT JOIN vehicle_financing vf ON vf.vehicleId = pv.id
        LEFT JOIN fp_vehicle_ledger l ON l.plate COLLATE utf8mb4_unicode_ci = pv.plate COLLATE utf8mb4_unicode_ci
        WHERE l.plate IS NULL
    ]]) or {}
    local n = 0
    for _, r in ipairs(rows) do
        local catalog = (VEHICLES[r.vehicle] and tonumber(VEHICLES[r.vehicle].price)) or 0
        local paid = math.max(0, catalog - (tonumber(r.balance) or 0))
        local okProps, props = pcall(json.decode, r.mods or '')
        local upgrades = estimateUpgrades(okProps and props or nil)
        MySQL.insert.await([[
            INSERT IGNORE INTO fp_vehicle_ledger (plate, vehicle_id, model, purchase_paid, upgrades_spent, origin, estimated)
            VALUES (?, ?, ?, ?, ?, 'backfill', 1)
        ]], { r.plate, r.id, r.vehicle, paid, upgrades })
        MySQL.insert.await('INSERT INTO fp_vehicle_spend (plate, vehicle_id, citizenid, kind, amount, note) VALUES (?, ?, ?, ?, ?, ?)',
            { r.plate, r.id, r.citizenid, 'backfill', paid + upgrades, ('catalog %d - owed %d, est. upgrades %d'):format(catalog, tonumber(r.balance) or 0, upgrades) })
        n = n + 1
    end
    MySQL.insert.await("INSERT INTO fp_carvalue_meta (k, v) VALUES ('backfill_v1', ?) ON DUPLICATE KEY UPDATE v = VALUES(v)", { ('%d cars at %s'):format(n, os.date('!%Y-%m-%d %H:%M UTC')) })
    print(('[fp_carvalue] backfilled %d owned cars from catalog price and saved mods'):format(n))
end

-- FiveM Project 2026-12-04 (plate fix): at start, move every ledger row whose car changed plate while
-- this resource was stopped (records are also fixed one by one whenever a car's value is looked up)
local function reconcilePlates()
    local rows = MySQL.query.await('SELECT pv.id FROM fp_vehicle_ledger l JOIN player_vehicles pv ON pv.id = l.vehicle_id WHERE pv.plate COLLATE utf8mb4_unicode_ci <> l.plate COLLATE utf8mb4_unicode_ci') or {}
    for _, r in ipairs(rows) do
        local pv = vehicleRow(r.id)
        if pv then resolveLedger(pv) end
    end
end

MySQL.ready(function()
    for _, q in ipairs(SCHEMA) do MySQL.query.await(q) end
    local ok, err = pcall(backfill)
    if not ok then print('^1[fp_carvalue] backfill failed: ' .. tostring(err) .. '^7') end
    local okRec, errRec = pcall(reconcilePlates)
    if not okRec then print('^1[fp_carvalue] plate reconcile failed: ' .. tostring(errRec) .. '^7') end
    CarValue.ready = true
    TriggerEvent('fp_carvalue:server:ready')
    print('[fp_carvalue] ready')
end)
