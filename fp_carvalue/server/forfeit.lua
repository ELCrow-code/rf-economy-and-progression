-- FiveM Project 2026-12-04: vehicle forfeiture (police take ownership of a car used in crime).
-- Separate from ordinary impound (ps-mdt / qbx_garages impound lot are untouched).
--   /forfeit [plate] [reportId]        on-duty Sergeant+ requests. The MDT report must carry the
--                                      Vehicle Forfeiture charge against the car's owner AND be linked
--                                      to an MDT case, or the owner must have an active warrant.
--   /forfeitconfirm [id]               a second on-duty officer, or an on-duty Lieutenant+, confirms.
--                                      The owner loses the car; it sits in the seizure garage.
--   /forfeitappeal [id] [text]         the old owner appeals within the appeal window (3 days).
--   /forfeitrule [id] uphold|overturn  on-duty Lieutenant+ rules on an appeal (or ends one early).
--   /forfeitures                       list open forfeitures (police).
-- When the window ends without an appeal (or an appeal is upheld) the car is listed on Larry's lot
-- as an LSPD auction car. The money goes to the police society account. The officers who requested
-- and confirmed the seizure cannot buy it. Every step is written to the MDT audit log.

local F = Config.Forfeiture
local VEHICLES = exports.qbx_core:GetVehiclesByName()

local function notify(src, msg, nType, duration)
    exports.qbx_core:Notify(src, msg, nType or 'inform', duration or 9000)
end

local function charName(player)
    local c = player and player.PlayerData.charinfo
    if not c then return 'Unknown' end
    local name = ('%s %s'):format(c.firstname or '', c.lastname or ''):gsub('^%s+', ''):gsub('%s+$', '')
    return name
end

local function nameByCid(cid)
    if not cid then return 'Unknown' end
    local online = exports.qbx_core:GetPlayerByCitizenId(cid)
    if online then return (charName(online)) end
    local raw = MySQL.scalar.await('SELECT charinfo FROM players WHERE citizenid = ? LIMIT 1', { cid })
    local ok, c = pcall(json.decode, raw or '')
    if ok and type(c) == 'table' then return ('%s %s'):format(c.firstname or '', c.lastname or '') end
    return cid
end

local function audit(actorCid, actorName, action, entityId, details)
    pcall(MySQL.insert.await, 'INSERT INTO mdt_audit_logs (actor_citizenid, actor_name, action, entity_type, entity_id, details) VALUES (?, ?, ?, ?, ?, ?)',
        { actorCid or 'system', actorName or 'System', action, 'vehicle_forfeiture', tostring(entityId), json.encode(details or {}) })
end

local function eachOnDutyCop(fn)
    for src, p in pairs(exports.qbx_core:GetQBPlayers()) do
        local job = p.PlayerData.job
        if job and Config.PoliceJobs[job.name] and job.type == 'leo' and job.onduty then fn(src, p, job) end
    end
end

local function fmt(n) return lib.math.groupdigits(math.floor(tonumber(n) or 0)) end

local function chargeLabels()
    local labels = { F.ChargeLabel }
    for _, l in ipairs(F.ExtraChargeLabels or {}) do labels[#labels + 1] = l end
    return labels
end

local function getRow(id)
    return MySQL.single.await('SELECT * FROM fp_forfeitures WHERE id = ?', { id })
end

local function occupied(veh)
    for seat = -1, 6 do
        local ped = GetPedInVehicleSeat(veh, seat)
        if ped ~= 0 and IsPedAPlayer(ped) then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- /forfeit
-- ---------------------------------------------------------------------------
lib.addCommand('forfeit', {
    help = 'Request vehicle forfeiture (Sergeant+, needs an MDT report with the Vehicle Forfeiture charge)',
    params = {
        { name = 'plate', type = 'string', help = 'Plate of the vehicle' },
        { name = 'report', type = 'number', help = 'MDT report ID' },
        { name = 'reason', type = 'longString', help = 'Short reason', optional = true },
    },
}, function(src, args)
    local job, player = CarValue.onDutyCop(src)
    if not job then return notify(src, 'Only on-duty LSPD, BCSO or SASP officers can do this.', 'error') end
    if job.grade.level < F.MinGrade then return notify(src, 'Forfeiture needs a Sergeant or higher.', 'error') end
    local plate = CarValue.trim(args.plate and args.plate:upper())
    local reportId = math.tointeger(tonumber(args.report))
    if not plate or not reportId then return notify(src, 'Usage: /forfeit [plate] [reportId] [reason]', 'error') end

    local pv = CarValue.vehicleRow(plate)
    if not pv or not pv.citizenid then return notify(src, 'No player owns a vehicle with that plate.', 'error') end
    if pv.citizenid == player.PlayerData.citizenid then return notify(src, 'You cannot seize your own vehicle.', 'error') end
    -- FiveM Project 2026-12-04 (plate fix): also matched by vehicle id
    if CarValue.activeForfeiture(pv.plate, pv.id) then return notify(src, 'That vehicle already has an open forfeiture.', 'error') end

    -- the MDT report must charge the owner with vehicle forfeiture
    local labels = chargeLabels()
    local placeholders = ('?,'):rep(#labels):sub(1, -2)
    local params = { reportId, pv.citizenid }
    for _, l in ipairs(labels) do params[#params + 1] = l end
    local hasCharge = MySQL.scalar.await(('SELECT 1 FROM mdt_reports_charges WHERE reportid = ? AND citizenid = ? AND charge IN (%s) LIMIT 1'):format(placeholders), params)
    if not hasCharge then
        return notify(src, ('MDT report %d has no "%s" charge against the owner of %s.'):format(reportId, F.ChargeLabel, pv.plate), 'error', 12000)
    end
    -- and be part of a case, or the owner must have an active warrant
    local caseId = MySQL.scalar.await('SELECT case_id FROM mdt_case_reports WHERE report_id = ? LIMIT 1', { reportId })
    local warrantId = MySQL.scalar.await('SELECT id FROM mdt_reports_warrants WHERE citizenid = ? AND expirydate > NOW() ORDER BY (reportid = ?) DESC LIMIT 1', { pv.citizenid, reportId })
    if not caseId and not warrantId then
        return notify(src, 'Link the report to an MDT case, or issue a warrant for the owner, before requesting forfeiture.', 'error', 12000)
    end

    -- the car is either not out, or the officer is standing by it and nobody is inside
    local veh = CarValue.plateOnMap(pv.plate)
    if veh then
        local dist = #(GetEntityCoords(GetPlayerPed(src)) - GetEntityCoords(veh))
        if dist > F.NearDistance then return notify(src, 'The vehicle is out. Stand next to it to request forfeiture.', 'error') end
        if occupied(veh) then return notify(src, 'Get everyone out of the vehicle first.', 'error') end
    end

    local reason = args.reason and tostring(args.reason):sub(1, 250) or nil
    local id = MySQL.insert.await([[
        INSERT INTO fp_forfeitures (plate, vehicle_id, model, owner_citizenid, owner_name, report_id, case_id, warrant_id, reason,
            requested_by, requested_by_name, requested_at, status)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending')
    ]], { pv.plate, pv.id, pv.vehicle, pv.citizenid, nameByCid(pv.citizenid), reportId, caseId, warrantId, reason,
        player.PlayerData.citizenid, charName(player), os.time() })

    audit(player.PlayerData.citizenid, charName(player), 'vehicle_forfeiture_requested', id,
        { plate = pv.plate, model = pv.vehicle, owner = pv.citizenid, report = reportId, case = caseId, warrant = warrantId, reason = reason })
    notify(src, ('Forfeiture #%d requested for %s. A second officer or a Lieutenant+ must /forfeitconfirm %d within %d minutes.'):format(id, pv.plate, id, F.RequestExpiryMinutes), 'success', 12000)
    eachOnDutyCop(function(copSrc)
        if copSrc ~= src then
            notify(copSrc, ('Forfeiture #%d: %s requests seizure of %s (report %d). /forfeitconfirm %d'):format(id, charName(player), pv.plate, reportId, id), 'inform', 12000)
        end
    end)
end)

-- ---------------------------------------------------------------------------
-- /forfeitconfirm
-- ---------------------------------------------------------------------------
local confirming = {}

lib.addCommand('forfeitconfirm', {
    help = 'Confirm a vehicle forfeiture request (second officer, or Lieutenant+)',
    params = { { name = 'id', type = 'number', help = 'Forfeiture ID' } },
}, function(src, args)
    local job, player = CarValue.onDutyCop(src)
    if not job then return notify(src, 'Only on-duty LSPD, BCSO or SASP officers can do this.', 'error') end
    local id = math.tointeger(tonumber(args.id))
    if not id or confirming[id] then return end
    local row = getRow(id)
    if not row or row.status ~= 'pending' then return notify(src, 'No pending forfeiture with that ID.', 'error') end
    local cid = player.PlayerData.citizenid
    if row.requested_by == cid and job.grade.level < F.ConfirmGrade then
        return notify(src, 'A second officer, or a Lieutenant or higher, has to confirm.', 'error')
    end
    if row.owner_citizenid == cid then return notify(src, 'You cannot confirm a seizure of your own vehicle.', 'error') end
    if os.time() - (tonumber(row.requested_at) or 0) > F.RequestExpiryMinutes * 60 then
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'expired' WHERE id = ?", { id })
        return notify(src, 'That request expired. Request it again.', 'error')
    end

    confirming[id] = true
    local pv = CarValue.vehicleRow(tonumber(row.vehicle_id) or row.plate)
    -- FiveM Project 2026-12-04 (plate fix): matched by vehicle id, so a plate change since the request does not void it
    if not pv or pv.citizenid ~= row.owner_citizenid then
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'void', ruling_note = 'owner or vehicle changed before confirm' WHERE id = ?", { id })
        confirming[id] = nil
        return notify(src, 'The vehicle changed hands or no longer exists. Request voided.', 'error')
    end

    local veh = CarValue.plateOnMap(pv.plate)
    if veh then
        if occupied(veh) then
            confirming[id] = nil
            return notify(src, 'Someone is in the vehicle. Get them out first.', 'error')
        end
    end
    local value = CarValue.getValue(pv.id, veh) or 0
    local balance = tonumber(MySQL.scalar.await('SELECT balance FROM vehicle_financing WHERE vehicleId = ? LIMIT 1', { pv.id })) or 0
    if veh then DeleteEntity(veh) end

    pcall(MySQL.update.await, [[
        UPDATE mdt_impound SET status = 'released', released_at = NOW(), released_by_citizenid = ?, released_by_name = ?, override_reason = ?
        WHERE vehicleid = ? AND status = 'active'
    ]], { cid, charName(player), ('Converted to vehicle forfeiture #%d'):format(id), pv.id })

    MySQL.update.await("UPDATE player_vehicles SET citizenid = NULL, license = NULL, state = 2, garage = 'police_seizure' WHERE id = ?", { pv.id })
    local appealUntil = os.time() + F.AppealDays * 86400
    -- FiveM Project 2026-12-04 (plate fix): keep the case's plate current
    MySQL.update.await([[
        UPDATE fp_forfeitures SET status = 'seized', confirmed_by = ?, confirmed_by_name = ?, confirmed_at = ?, appeal_until = ?,
            finance_balance = ?, value_at_seizure = ?, orig_garage = ?, plate = ?
        WHERE id = ?
    ]], { cid, charName(player), os.time(), appealUntil, balance, value, pv.garage, pv.plate, id })
    confirming[id] = nil

    audit(cid, charName(player), 'vehicle_forfeiture_confirmed', id, {
        plate = pv.plate, model = pv.vehicle, owner = row.owner_citizenid, requested_by = row.requested_by,
        report = row.report_id, value = value, finance_balance_written_off_at_auction = balance,
        appeal_until = os.date('!%Y-%m-%d %H:%M UTC', appealUntil),
    })
    notify(src, ('Forfeiture #%d confirmed. %s is in the seizure garage. Appeal window: %d days.'):format(id, pv.plate, F.AppealDays), 'success', 12000)
    if row.requested_by ~= cid then
        local req = exports.qbx_core:GetPlayerByCitizenId(row.requested_by)
        if req then notify(req.PlayerData.source, ('Forfeiture #%d (%s) was confirmed by %s.'):format(id, pv.plate, charName(player)), 'success') end
    end
    local owner = exports.qbx_core:GetPlayerByCitizenId(row.owner_citizenid)
    if owner then
        notify(owner.PlayerData.source, ('Your vehicle %s was seized by police (forfeiture #%d, MDT report %s). You have %d days to appeal: /forfeitappeal %d [your reason]'):format(
            pv.plate, id, tostring(row.report_id), F.AppealDays, id), 'error', 20000)
    end
end)

-- ---------------------------------------------------------------------------
-- /forfeitappeal and /forfeitrule
-- ---------------------------------------------------------------------------
lib.addCommand('forfeitappeal', {
    help = 'Appeal the police seizure of your vehicle',
    params = {
        { name = 'id', type = 'number', help = 'Forfeiture ID' },
        { name = 'text', type = 'longString', help = 'Why the seizure is wrong' },
    },
}, function(src, args)
    local player = exports.qbx_core:GetPlayer(src)
    local id = math.tointeger(tonumber(args.id))
    local row = id and getRow(id)
    if not player or not row or row.owner_citizenid ~= player.PlayerData.citizenid then
        return notify(src, 'No seizure of your vehicle with that ID.', 'error')
    end
    if row.status ~= 'seized' then return notify(src, 'That seizure cannot be appealed now (status: ' .. tostring(row.status) .. ').', 'error') end
    if os.time() > (tonumber(row.appeal_until) or 0) then return notify(src, 'The appeal window has closed.', 'error') end
    local text = tostring(args.text or ''):sub(1, 500)
    MySQL.update.await("UPDATE fp_forfeitures SET status = 'appealed', appeal_text = ? WHERE id = ?", { text, id })
    audit(player.PlayerData.citizenid, charName(player), 'vehicle_forfeiture_appealed', id, { plate = row.plate, text = text })
    notify(src, ('Appeal filed for %s. A Lieutenant or higher will rule on it; the car stays in the seizure garage until then.'):format(row.plate), 'success', 12000)
    eachOnDutyCop(function(copSrc, _, job)
        if job.grade.level >= F.ConfirmGrade then
            notify(copSrc, ('Forfeiture #%d (%s) was appealed. /forfeitrule %d uphold|overturn [note]'):format(id, row.plate, id), 'inform', 12000)
        end
    end)
end)

local listForAuction -- defined below

lib.addCommand('forfeitrule', {
    help = 'Rule on a seized vehicle (Lieutenant+): uphold sends it to auction now, overturn returns it',
    params = {
        { name = 'id', type = 'number', help = 'Forfeiture ID' },
        { name = 'ruling', type = 'string', help = 'uphold or overturn' },
        { name = 'note', type = 'longString', help = 'Note', optional = true },
    },
}, function(src, args)
    local job, player = CarValue.onDutyCop(src)
    if not job or job.grade.level < F.ConfirmGrade then return notify(src, 'Only an on-duty Lieutenant or higher can rule.', 'error') end
    local id = math.tointeger(tonumber(args.id))
    local row = id and getRow(id)
    if not row or (row.status ~= 'seized' and row.status ~= 'appealed') then return notify(src, 'No seized vehicle with that ID.', 'error') end
    local ruling = tostring(args.ruling or ''):lower()
    local note = args.note and tostring(args.note):sub(1, 250) or nil
    local cid = player.PlayerData.citizenid

    if ruling == 'overturn' then
        local license = MySQL.scalar.await('SELECT license FROM players WHERE citizenid = ? LIMIT 1', { row.owner_citizenid })
        local garage = row.orig_garage
        if not garage or garage == '' or garage == 'police_seizure' then garage = F.ReturnGarage end
        local n = MySQL.update.await('UPDATE player_vehicles SET citizenid = ?, license = ?, state = 1, garage = ? WHERE id = ? AND citizenid IS NULL',
            { row.owner_citizenid, license, garage, row.vehicle_id })
        if not n or n < 1 then return notify(src, 'Could not restore that vehicle (it is no longer in the seizure garage).', 'error') end
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'overturned', ruled_by = ?, ruling_note = ? WHERE id = ?", { cid, note, id })
        audit(cid, charName(player), 'vehicle_forfeiture_overturned', id, { plate = row.plate, returned_to = row.owner_citizenid, garage = garage, note = note })
        notify(src, ('Overturned. %s returned to its owner (%s garage).'):format(row.plate, garage), 'success')
        local owner = exports.qbx_core:GetPlayerByCitizenId(row.owner_citizenid)
        if owner then notify(owner.PlayerData.source, ('Your appeal was granted. %s is back in your %s garage.'):format(row.plate, garage), 'success', 15000) end
    elseif ruling == 'uphold' then
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'seized', appeal_until = ?, ruled_by = ?, ruling_note = ? WHERE id = ?", { os.time(), cid, note, id })
        audit(cid, charName(player), 'vehicle_forfeiture_upheld', id, { plate = row.plate, note = note })
        local ok, msg = listForAuction(getRow(id))
        notify(src, ok and ('Upheld. %s is listed at Larry\'s as a police auction car.'):format(row.plate)
            or ('Upheld. It will be listed when Larry\'s lot has room (%s).'):format(msg or 'waiting'), 'success')
        local owner = exports.qbx_core:GetPlayerByCitizenId(row.owner_citizenid)
        if owner then notify(owner.PlayerData.source, ('The seizure of %s was upheld.'):format(row.plate), 'error', 15000) end
    else
        notify(src, 'Ruling must be uphold or overturn.', 'error')
    end
end)

-- ---------------------------------------------------------------------------
-- /forfeitures (list)
-- ---------------------------------------------------------------------------
lib.addCommand('forfeitures', { help = 'List open vehicle forfeitures (police)' }, function(src)
    local job = CarValue.onDutyCop(src)
    if not job then return notify(src, 'Only on-duty officers can view forfeitures.', 'error') end
    local rows = MySQL.query.await([[
        SELECT id, plate, model, owner_name, report_id, requested_by_name, confirmed_by_name, status, appeal_until, value_at_seizure, finance_balance
        FROM fp_forfeitures WHERE status IN ('pending','seized','appealed','listed') ORDER BY id DESC LIMIT 40
    ]]) or {}
    for _, r in ipairs(rows) do
        r.label = (VEHICLES[r.model] and VEHICLES[r.model].name) or r.model
        r.appeal_left = r.appeal_until and math.max(0, (tonumber(r.appeal_until) or 0) - os.time()) or nil
    end
    TriggerClientEvent('fp_carvalue:client:forfeitures', src, rows)
end)

-- ---------------------------------------------------------------------------
-- Auction on Larry's lot
-- ---------------------------------------------------------------------------
function listForAuction(row)
    if not row or row.status ~= 'seized' then return false, 'not seized' end
    local used = tonumber(MySQL.scalar.await('SELECT COUNT(*) FROM occasion_vehicles')) or 0
    if used >= F.LotCapacity then return false, 'lot full' end
    local pv = MySQL.single.await('SELECT id, plate, vehicle, mods, citizenid FROM player_vehicles WHERE id = ? LIMIT 1', { row.vehicle_id })
    if not pv or pv.citizenid then
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'void', ruling_note = 'vehicle missing at auction time' WHERE id = ?", { row.id })
        return false, 'vehicle missing'
    end
    local price = math.max(F.MinAuctionPrice, tonumber(row.value_at_seizure) or 0)
    local occasionId = ('PD%04d'):format(row.id % 10000)
    local label = (VEHICLES[pv.vehicle] and VEHICLES[pv.vehicle].name) or pv.vehicle
    MySQL.insert.await('INSERT INTO occasion_vehicles (seller, price, description, plate, model, mods, occasionid) VALUES (?, ?, ?, ?, ?, ?, ?)', {
        F.SeizedSeller, price, ('LSPD auction: %s seized under forfeiture #%d. Sold as-is; proceeds go to the police department.'):format(label, row.id),
        pv.plate, pv.vehicle, pv.mods, occasionId,
    })
    -- finance balance owed to the dealership is written off here (vehicle_financing cascades); it was recorded at seizure
    MySQL.update.await('DELETE FROM player_vehicles WHERE id = ?', { pv.id })
    CarValue.forget(pv.plate)
    -- FiveM Project 2026-12-04 (plate fix): keep the case's plate current so the auction sale matches
    MySQL.update.await("UPDATE fp_forfeitures SET status = 'listed', occasion_id = ?, sale_price = ?, plate = ? WHERE id = ?", { occasionId, price, pv.plate, row.id })
    TriggerClientEvent('qb-occasion:client:refreshVehicles', -1)
    audit('system', 'Police Auction', 'vehicle_forfeiture_listed', row.id, { plate = pv.plate, price = price, occasion = occasionId, finance_written_off = row.finance_balance })
    print(('[fp_carvalue] forfeiture #%d: %s listed at Larry\'s for %d'):format(row.id, pv.plate, price))
    return true
end

--- Called by qbx_vehiclesales before a seized car is sold. The seizing officers may not buy it.
exports('CanBuySeized', function(plate, citizenid)
    local row = MySQL.single.await("SELECT requested_by, confirmed_by, owner_citizenid FROM fp_forfeitures WHERE plate = ? AND status = 'listed' ORDER BY id DESC LIMIT 1", { plate })
    if not row then return true end
    if citizenid == row.requested_by or citizenid == row.confirmed_by then
        return false, 'Officers who seized this vehicle cannot buy it.'
    end
    return true
end)

--- Called by qbx_vehiclesales after a seized car is bought: pays the police society account.
exports('OnSeizedSold', function(plate, price, buyerCid)
    price = math.floor(tonumber(price) or 0)
    local row = MySQL.single.await("SELECT id FROM fp_forfeitures WHERE plate = ? AND status = 'listed' ORDER BY id DESC LIMIT 1", { plate })
    local paid = false
    if price > 0 and GetResourceState('Renewed-Banking') == 'started' then
        paid = pcall(function() exports['Renewed-Banking']:addAccountMoney(F.Society, price) end)
    end
    if row then
        MySQL.update.await("UPDATE fp_forfeitures SET status = 'sold', sale_price = ? WHERE id = ?", { price, row.id })
    end
    audit(buyerCid, nameByCid(buyerCid), 'vehicle_forfeiture_sold', row and row.id or plate, { plate = plate, price = price, society = F.Society, society_paid = paid })
    if not paid then print(('^1[fp_carvalue] could not pay %d to society %s for seized %s^7'):format(price, F.Society, tostring(plate))) end
    return paid
end)

-- ---------------------------------------------------------------------------
-- Penal code + timer
-- ---------------------------------------------------------------------------
local function tick()
    local cutoff = os.time() - F.RequestExpiryMinutes * 60
    MySQL.update.await("UPDATE fp_forfeitures SET status = 'expired' WHERE status = 'pending' AND requested_at < ?", { cutoff })
    local due = MySQL.query.await("SELECT * FROM fp_forfeitures WHERE status = 'seized' AND appeal_until <= ? ORDER BY id", { os.time() }) or {}
    for _, row in ipairs(due) do
        local ok, msg = listForAuction(row)
        if not ok and msg == 'lot full' then break end
    end
end

AddEventHandler('fp_carvalue:server:ready', function()
    local ok = pcall(MySQL.insert.await, [[
        INSERT IGNORE INTO mdt_penal_codes (code, label, charge_class, months, fine, color, description, category)
        VALUES (?, ?, 'felony', 0, 0, 'red', ?, 'Vehicle Forfeiture')
    ]], { F.ChargeCode, F.ChargeLabel, 'Adds civil forfeiture of a vehicle used in a felony. A Sergeant+ then runs /forfeit [plate] [reportId]; a second officer or a Lieutenant+ confirms. The report must be linked to a case or the owner must have an active warrant.' })
    if not ok then print('^3[fp_carvalue] could not add the forfeiture penal code (is ps-mdt installed?)^7') end
    CreateThread(function()
        while true do
            local okTick, err = pcall(tick)
            if not okTick then print('^1[fp_carvalue] forfeiture tick: ' .. tostring(err) .. '^7') end
            Wait(F.CheckEveryMinutes * 60000)
        end
    end)
end)
