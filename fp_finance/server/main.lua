--[[
    fp_finance - server side
    ========================

    Shared loan system for houses (qbx_properties) and LS Customs
    repairs / upgrades (qbx_customs). Dealership car loans stay in
    qbx_vehicleshop; this script lists them in /loans and can auto-pay
    them from the bank when they come due.

    Other resources can offer financing by calling:
        local offer = exports.fp_finance:GetOffer(src, 'repair', price, 'Label')
        local loanId, err = exports.fp_finance:CreateLoan(src, {
            type = 'repair',          -- must be a key in Config.Types
            label = 'LS Customs repair',
            price = 800,
            reference = 'ABC123',     -- optional, used to block duplicates
            metadata = { plate = 'ABC123' },
        })
    CreateLoan takes the down payment (cash, then bank) and returns the
    new loan id. The caller is responsible for handing over the item
    (repairing the car, granting the house, etc.) when this succeeds.
]]

local CREATE_LOANS = [[
CREATE TABLE IF NOT EXISTS `fp_loans` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `citizenid` VARCHAR(50) NOT NULL,
  `loan_type` VARCHAR(32) NOT NULL,
  `reference_id` VARCHAR(64) DEFAULT NULL,
  `label` VARCHAR(128) NOT NULL,
  `principal` INT NOT NULL,
  `interest` INT NOT NULL DEFAULT 0,
  `balance` INT NOT NULL,
  `payment_amount` INT NOT NULL,
  `payments_left` INT NOT NULL,
  `payments_total` INT NOT NULL,
  `down_payment` INT NOT NULL,
  `interval_minutes` INT NOT NULL,
  `play_minutes` INT NOT NULL DEFAULT 0,
  `missed_payments` INT NOT NULL DEFAULT 0,
  `status` VARCHAR(24) NOT NULL DEFAULT 'active',
  `metadata` LONGTEXT DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_fp_loans_citizen_status` (`citizenid`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
]]

local CREATE_CREDIT = [[
CREATE TABLE IF NOT EXISTS `fp_credit` (
  `citizenid` VARCHAR(50) NOT NULL,
  `score` INT NOT NULL DEFAULT 600,
  `on_time_payments` INT NOT NULL DEFAULT 0,
  `missed_payments` INT NOT NULL DEFAULT 0,
  `loans_paid` INT NOT NULL DEFAULT 0,
  `lifetime_borrowed` INT NOT NULL DEFAULT 0,
  `lifetime_repaid` INT NOT NULL DEFAULT 0,
  PRIMARY KEY (`citizenid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
]]

-- src -> { citizenid = string, started = os.time() }
local sessions = {}
-- src -> { [vehicleId] = os.time() } last overdue warning, to avoid spam
local vehicleWarnAt = {}
local forcedCarMiss = {} -- FiveM Project: vehicleIds an admin forced overdue

local MOD_LABELS = {
    repair = 'repair',
    cosmetic = 'cosmetic upgrade',
    colors = 'paint job',
    [11] = 'engine upgrade',
    [12] = 'brakes upgrade',
    [13] = 'transmission upgrade',
    [15] = 'suspension upgrade',
    [18] = 'turbo upgrade',
}

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function dbg(...)
    if Config.Debug then
        print('[fp_finance]', ...)
    end
end

local function notify(src, message, nType, duration)
    if not src or src < 1 then return end
    exports.qbx_core:Notify(src, message, nType or 'inform', duration or 8000)
end

local function getPlayer(src)
    src = tonumber(src)
    if not src or src < 1 then return nil end
    return exports.qbx_core:GetPlayer(src)
end

local function money(n)
    n = math.floor(math.abs(tonumber(n) or 0))
    local s = tostring(n)
    local k
    while true do
        s, k = s:gsub('^(-?%d+)(%d%d%d)', '%1,%2')
        if k == 0 then break end
    end
    return '$' .. s
end

local function clamp(n, lo, hi)
    n = tonumber(n) or 0
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function typeCfg(loanType)
    local t = Config.Types and Config.Types[loanType]
    if not t then return nil end
    return {
        Enabled = t.Enabled ~= false,
        DownPaymentPercent = tonumber(t.DownPaymentPercent) or tonumber(Config.DownPaymentPercent) or 10,
        InterestPercent = tonumber(t.InterestPercent) or tonumber(Config.InterestPercent) or 5,
        Payments = tonumber(t.Payments) or tonumber(Config.Payments) or 10,
        MinPrice = tonumber(t.MinPrice) or tonumber(Config.MinPrice) or 0,
        Interval = tonumber(Config.PaymentIntervalMinutes) or 75,
    }
end

local function sessionMinutes(src)
    local s = sessions[src]
    if not s then return 0 end
    return math.floor((os.time() - s.started) / 60)
end

---------------------------------------------------------------------------
-- Credit
---------------------------------------------------------------------------

local function getCredit(citizenid)
    local row = MySQL.single.await('SELECT * FROM fp_credit WHERE citizenid = ?', { citizenid })
    if not row then
        local starting = tonumber(Config.Credit.StartingScore) or 600
        MySQL.insert.await('INSERT INTO fp_credit (citizenid, score) VALUES (?, ?)', { citizenid, starting })
        row = {
            citizenid = citizenid,
            score = starting,
            on_time_payments = 0,
            missed_payments = 0,
            loans_paid = 0,
            lifetime_borrowed = 0,
            lifetime_repaid = 0,
        }
    end
    return row
end

local function limitForScore(score)
    local c = Config.Credit
    local starting = tonumber(c.StartingScore) or 600
    local base = tonumber(c.BaseLimit) or 75000
    local per = tonumber(c.LimitPerScorePoint) or 200
    local limit = base + ((tonumber(score) or starting) - starting) * per
    return math.floor(clamp(limit, tonumber(c.MinLimit) or 0, tonumber(c.MaxLimit) or 200000))
end

local function outstanding(citizenid)
    local sum = MySQL.scalar.await(
        'SELECT COALESCE(SUM(balance), 0) FROM fp_loans WHERE citizenid = ? AND status = ?',
        { citizenid, 'active' }
    )
    return tonumber(sum) or 0
end

local function activeCount(citizenid)
    local n = MySQL.scalar.await(
        'SELECT COUNT(*) FROM fp_loans WHERE citizenid = ? AND status = ?',
        { citizenid, 'active' }
    )
    return tonumber(n) or 0
end

local function availableCredit(citizenid)
    local credit = getCredit(citizenid)
    return math.max(0, limitForScore(credit.score) - outstanding(citizenid)), credit
end

local function setScore(citizenid, score)
    local c = Config.Credit
    score = math.floor(clamp(score, tonumber(c.MinScore) or 300, tonumber(c.MaxScore) or 850))
    MySQL.update.await('UPDATE fp_credit SET score = ? WHERE citizenid = ?', { score, citizenid })
    return score
end

local function bumpCredit(citizenid, scoreDelta, field, fieldDelta)
    local credit = getCredit(citizenid)
    local newScore = setScore(citizenid, (tonumber(credit.score) or 600) + (scoreDelta or 0))
    if field and fieldDelta then
        MySQL.update.await(('UPDATE fp_credit SET `%s` = `%s` + ? WHERE citizenid = ?'):format(field, field), { fieldDelta, citizenid })
    end
    return newScore
end

-- FiveM Project: bad credit raises the down payment.
-- Every full Config.Credit.DownPaymentPenalty.PerPoints below StartingScore
-- adds ExtraPercent to the down payment, capped at MaxDownPercent.
local function downPercentForScore(score, basePercent)
    basePercent = tonumber(basePercent) or tonumber(Config.DownPaymentPercent) or 10
    local c = Config.Credit or {}
    local pen = c.DownPaymentPenalty or {}
    if pen.Enabled == false then return basePercent end
    local starting = tonumber(c.StartingScore) or 600
    local per = tonumber(pen.PerPoints) or 100
    local extra = tonumber(pen.ExtraPercent) or 10
    local maxPct = tonumber(pen.MaxDownPercent) or 50
    local drop = starting - (tonumber(score) or starting)
    if drop <= 0 or per <= 0 then return basePercent end
    local steps = math.floor(drop / per)
    return math.min(math.max(basePercent, maxPct), basePercent + steps * extra)
end

local function downPercentFor(citizenid, basePercent)
    if type(citizenid) ~= 'string' then return tonumber(basePercent) or 10 end
    local credit = getCredit(citizenid)
    return downPercentForScore(credit and credit.score, basePercent)
end

local function creditBand(score)
    score = tonumber(score) or 600
    if score >= 750 then return 'Excellent' end
    if score >= 650 then return 'Good' end
    if score >= 500 then return 'Fair' end
    return 'Poor'
end

---------------------------------------------------------------------------
-- Offer math
---------------------------------------------------------------------------

---@return table
local function makeOffer(src, loanType, price, label)
    local result = { ok = false, reason = 'Financing is not available right now.' }
    if not Config.Enabled then
        result.reason = 'Financing is turned off right now.'
        return result
    end

    local t = typeCfg(loanType)
    if not t or not t.Enabled then
        result.reason = 'This kind of financing is turned off.'
        return result
    end

    price = math.floor(tonumber(price) or 0)
    if price <= 0 then
        result.reason = 'This has no price, so it cannot be financed.'
        return result
    end
    if price < t.MinPrice then
        result.reason = ('Financing is only offered for $%s or more. This costs %s.'):format(
            money(t.MinPrice):gsub('%$', ''), money(price)
        )
        return result
    end

    local player = getPlayer(src)
    if not player or not player.PlayerData or not player.PlayerData.citizenid then
        result.reason = 'Player not found.'
        return result
    end
    local citizenid = player.PlayerData.citizenid

    local maxActive = tonumber(Config.MaxActiveLoans) or 5
    if activeCount(citizenid) >= maxActive then
        result.reason = ('You already have %s active loans. Pay one off first.'):format(maxActive)
        return result
    end

    local downPct = downPercentFor(citizenid, t.DownPaymentPercent) -- FiveM Project: credit-based
    local down = math.floor(price * (downPct / 100))
    if down < 0 then down = 0 end
    if down >= price then down = math.max(0, price - 1) end
    local financed = price - down
    local interest = math.floor(financed * (t.InterestPercent / 100))
    local total = financed + interest
    local payments = math.max(1, t.Payments)
    local payment = math.ceil(total / payments)
    if payment < 1 then payment = 1 end

    local avail, credit = availableCredit(citizenid)
    local limit = limitForScore(credit.score)

    result.loanType = loanType
    result.label = label or 'Loan'
    result.price = price
    result.down = down
    result.financed = financed
    result.interest = interest
    result.total = total
    result.payments = payments
    result.payment = payment
    result.interval = t.Interval
    result.score = credit.score
    result.limit = limit
    result.available = avail
    result.interestPercent = t.InterestPercent
    result.downPercent = downPct

    if total > avail then
        result.reason = ('This loan would be %s, but your available credit is %s (score %s, limit %s). Pay on time to raise your limit, or pay off an existing loan.'):format(
            money(total), money(avail), tostring(credit.score), money(limit)
        )
        return result
    end

    local cash = player.Functions.GetMoney('cash') or 0
    local bank = player.Functions.GetMoney('bank') or 0
    if (cash + bank) < down then
        result.reason = ('You need a %s down payment (cash or bank) and you have %s.'):format(money(down), money(cash + bank))
        return result
    end

    result.ok = true
    result.reason = nil
    result.text = table.concat({
        ('%s  —  %s'):format(result.label, money(price)),
        '',
        ('Down payment (%s%%%s), due now:  %s'):format(tostring(downPct), (downPct > t.DownPaymentPercent) and ', raised for low credit' or '', money(down)),
        ('Amount financed:              %s'):format(money(financed)),
        ('Interest (%s%%):                %s'):format(tostring(t.InterestPercent), money(interest)),
        ('Total to repay:               %s'):format(money(total)),
        '',
        ('Then %s payments of %s, taken from your bank automatically every %s minutes you are in the city.'):format(
            tostring(payments), money(payment), tostring(t.Interval)
        ),
        '',
        ('Your credit: %s (%s). Limit %s, available %s.'):format(
            tostring(credit.score), creditBand(credit.score), money(limit), money(avail)
        ),
        'Type /loans at any time to see your balance or pay off early.',
    }, '\n')
    return result
end

---------------------------------------------------------------------------
-- Money
---------------------------------------------------------------------------

local function takeCashThenBank(player, amount, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    local cash = player.Functions.GetMoney('cash') or 0
    if cash >= amount then
        return player.Functions.RemoveMoney('cash', amount, reason) == true
    end
    local bank = player.Functions.GetMoney('bank') or 0
    if bank >= amount then
        return player.Functions.RemoveMoney('bank', amount, reason) == true
    end
    if cash > 0 and (cash + bank) >= amount then
        if player.Functions.RemoveMoney('cash', cash, reason) then
            local rest = amount - cash
            if player.Functions.RemoveMoney('bank', rest, reason) then
                return true
            end
            -- refund cash if bank half failed (should be rare)
            player.Functions.AddMoney('cash', cash, reason .. '-refund')
        end
    end
    return false
end

local function takeBank(player, amount, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    local bank = player.Functions.GetMoney('bank') or 0
    if bank < amount then return false end
    return player.Functions.RemoveMoney('bank', amount, reason) == true
end

---------------------------------------------------------------------------
-- Create / save loans
---------------------------------------------------------------------------

local function insertLoan(citizenid, offer, reference, metadata)
    local id = MySQL.insert.await([[
        INSERT INTO fp_loans
            (citizenid, loan_type, reference_id, label, principal, interest, balance,
             payment_amount, payments_left, payments_total, down_payment,
             interval_minutes, play_minutes, missed_payments, status, metadata)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, 'active', ?)
    ]], {
        citizenid,
        offer.loanType,
        reference,
        offer.label,
        offer.financed,
        offer.interest,
        offer.total,
        offer.payment,
        offer.payments,
        offer.payments,
        offer.down,
        offer.interval,
        metadata and json.encode(metadata) or nil,
    })
    MySQL.update.await(
        'UPDATE fp_credit SET lifetime_borrowed = lifetime_borrowed + ? WHERE citizenid = ?',
        { offer.total, citizenid }
    )
    return id
end

---@param src number
---@param data table
---@return number|false, string?
local function createLoan(src, data)
    if type(data) ~= 'table' then return false, 'invalid' end
    local loanType = data.type or data.loanType
    local price = data.price
    local label = data.label or 'Loan'
    local offer = makeOffer(src, loanType, price, label)
    if not offer.ok then
        return false, offer.reason or 'not eligible'
    end

    local player = getPlayer(src)
    local citizenid = player.PlayerData.citizenid
    local reference = data.reference and tostring(data.reference) or nil

    if reference then
        local existing = MySQL.scalar.await(
            'SELECT id FROM fp_loans WHERE citizenid = ? AND loan_type = ? AND reference_id = ? AND status = ? LIMIT 1',
            { citizenid, loanType, reference, 'active' }
        )
        if existing then
            return false, 'You already have an active loan on this.'
        end
    end

    if not takeCashThenBank(player, offer.down, 'fp-finance-down-payment') then
        return false, ('You need a %s down payment (cash or bank).'):format(money(offer.down))
    end

    local id = insertLoan(citizenid, offer, reference, data.metadata)
    if not id then
        player.Functions.AddMoney('bank', offer.down, 'fp-finance-down-refund')
        return false, 'Could not save the loan. You have been refunded.'
    end

    dbg('created loan', id, citizenid, loanType, offer.total)
    return id, nil, offer
end

---------------------------------------------------------------------------
-- Payments, misses, repo
---------------------------------------------------------------------------

local function loadLoan(id, citizenid)
    if citizenid then
        return MySQL.single.await('SELECT * FROM fp_loans WHERE id = ? AND citizenid = ?', { id, citizenid })
    end
    return MySQL.single.await('SELECT * FROM fp_loans WHERE id = ?', { id })
end

local function revokeProperty(propertyId)
    if GetResourceState('qbx_properties') ~= 'started' then
        MySQL.update.await('UPDATE properties SET owner = ?, keyholders = JSON_OBJECT() WHERE id = ?', { nil, propertyId })
        return true
    end
    local ok, success = pcall(function()
        return exports.qbx_properties:RevokeOwnership(propertyId)
    end)
    if ok and success then return true end
    MySQL.update.await('UPDATE properties SET owner = ?, keyholders = JSON_OBJECT() WHERE id = ?', { nil, propertyId })
    return true
end

local function grantProperty(propertyId, citizenid)
    if GetResourceState('qbx_properties') == 'started' then
        local ok, success, err = pcall(function()
            return exports.qbx_properties:GrantOwnership(propertyId, citizenid)
        end)
        if ok and success then return true end
        if ok and not success then
            dbg('GrantOwnership refused', err)
            return false, err or 'owned'
        end
    end
    local updated = MySQL.update.await(
        'UPDATE properties SET owner = ? WHERE id = ? AND owner IS NULL',
        { citizenid, propertyId }
    )
    return updated and updated > 0, 'owned'
end

local function repossess(src, loan)
    local repo = Config.Repossession
    if not repo or not repo.Enabled then return false end
    if not repo.Types or not repo.Types[loan.loan_type] then return false end
    if (tonumber(loan.missed_payments) or 0) < (tonumber(repo.MissedBeforeRepo) or 6) then
        return false
    end

    if loan.loan_type == 'property' and loan.reference_id then
        revokeProperty(tonumber(loan.reference_id) or loan.reference_id)
    end

    MySQL.update.await(
        'UPDATE fp_loans SET status = ? WHERE id = ?',
        { 'repossessed', loan.id }
    )
    -- FiveM Project: repossession is an extra big credit hit on top of the misses
    bumpCredit(loan.citizenid, -(tonumber(Config.Credit.RepoPenalty) or 100))
    notify(src, ('Your loan on %s was closed and the property has been repossessed after too many missed payments.'):format(loan.label), 'error', 12000)
    dbg('repossessed', loan.id, loan.label)
    return true
end

local function onPaidOff(src, citizenid, loan, paidAmount)
    MySQL.update.await('UPDATE fp_loans SET balance = 0, payments_left = 0, status = ?, play_minutes = 0 WHERE id = ?', { 'paid', loan.id })
    MySQL.update.await(
        'UPDATE fp_credit SET lifetime_repaid = lifetime_repaid + ?, loans_paid = loans_paid + 1 WHERE citizenid = ?',
        { paidAmount, citizenid }
    )
    local newScore = bumpCredit(citizenid, tonumber(Config.Credit.PaidOffBonus) or 25)
    notify(src, ('You paid off %s! Your credit score is now %s (%s). Loan limit: %s.'):format(
        loan.label, tostring(newScore), creditBand(newScore), money(limitForScore(newScore))
    ), 'success', 12000)
    dbg('paid off', loan.id, citizenid)
end

-- FiveM Project: shared miss path used by the automatic payment timer
-- and by the admin /loanmiss test command.
local function recordMissedPayment(src, loan, amount)
    local missed = (tonumber(loan.missed_payments) or 0) + 1
    MySQL.update.await('UPDATE fp_loans SET missed_payments = ?, play_minutes = 0 WHERE id = ?', { missed, loan.id })
    bumpCredit(loan.citizenid, -(tonumber(Config.Credit.MissedPenalty) or 15), 'missed_payments', 1)
    local repoAt = (Config.Repossession and tonumber(Config.Repossession.MissedBeforeRepo)) or 6
    amount = tonumber(amount)
    if not amount or amount <= 0 then
        local balance = tonumber(loan.balance) or 0
        amount = math.min(tonumber(loan.payment_amount) or balance, balance)
    end
    if src and src > 0 then
        notify(src, ('Could not take your %s payment for %s from your bank. Missed payment %s of %s.'):format(
            money(amount), loan.label, tostring(missed), tostring(repoAt)
        ), 'error', 11000)
    end
    loan.missed_payments = missed
    repossess(src, loan)
    return missed, repoAt
end

---@param auto boolean  true = installment taken by the timer
---@param full boolean  true = pay the remaining balance
---@return boolean, string?
local function collectPayment(src, loan, auto, full)
    local player = getPlayer(src)
    if not player then return false, 'not online' end
    if loan.status ~= 'active' then return false, 'not active' end

    local balance = tonumber(loan.balance) or 0
    if balance <= 0 then
        onPaidOff(src, player.PlayerData.citizenid, loan, 0)
        return true
    end

    local amount
    if full then
        amount = balance
    else
        amount = math.min(tonumber(loan.payment_amount) or balance, balance)
    end
    if amount <= 0 then return false, 'nothing due' end

    local reason = full and 'fp-finance-payoff' or 'fp-finance-payment'
    if not takeBank(player, amount, reason) then
        if auto then
            recordMissedPayment(src, loan, amount)
        end
        return false, 'not enough bank'
    end

    -- FiveM Project 2026-12-04: a paid upgrade/repair loan installment is money put into that car (fp_carvalue ledger)
    if loan.loan_type == 'upgrade' or loan.loan_type == 'repair' then
        local meta = loan.metadata
        if type(meta) == 'string' then
            local okMeta, decoded = pcall(json.decode, meta)
            meta = okMeta and decoded or nil
        end
        local plate = type(meta) == 'table' and meta.plate or nil
        if plate then
            local fn = loan.loan_type == 'upgrade' and 'AddUpgrade' or 'AddRepair'
            pcall(function() exports.fp_carvalue[fn](exports.fp_carvalue, plate, amount, player.PlayerData.citizenid, 'customs loan payment') end)
        end
    end

    local newBalance = balance - amount
    local left = (tonumber(loan.payments_left) or 1) - 1
    if left < 0 then left = 0 end
    if full or newBalance <= 0 then
        onPaidOff(src, player.PlayerData.citizenid, loan, amount)
        return true
    end

    MySQL.update.await(
        'UPDATE fp_loans SET balance = ?, payments_left = ?, missed_payments = 0, play_minutes = 0 WHERE id = ?',
        { newBalance, left, loan.id }
    )
    MySQL.update.await(
        'UPDATE fp_credit SET lifetime_repaid = lifetime_repaid + ? WHERE citizenid = ?',
        { amount, player.PlayerData.citizenid }
    )
    local newScore = bumpCredit(player.PlayerData.citizenid, tonumber(Config.Credit.OnTimeBonus) or 8, 'on_time_payments', 1)
    if auto then
        notify(src, ('Paid %s toward %s from your bank. %s left (%s payments). Credit score: %s.'):format(
            money(amount), loan.label, money(newBalance), tostring(left), tostring(newScore)
        ), 'success', 9000)
    else
        notify(src, ('Paid %s toward %s. %s left.'):format(money(amount), loan.label, money(newBalance)), 'success', 8000)
    end
    return true
end

---------------------------------------------------------------------------
-- Vehicle-shop loans (qbx_vehicleshop)
---------------------------------------------------------------------------

local function fetchVehicleLoans(citizenid)
    if not (Config.VehicleShop and Config.VehicleShop.ShowInLoansMenu) then
        return {}
    end
    local rows = MySQL.query.await([[
        SELECT vf.vehicleId, vf.balance, vf.paymentamount, vf.paymentsleft, vf.financetime,
               pv.plate, pv.vehicle
        FROM vehicle_financing AS vf
        INNER JOIN player_vehicles AS pv ON pv.id = vf.vehicleId
        WHERE pv.citizenid = ? AND vf.balance > 0
    ]], { citizenid })
    return rows or {}
end

local function payVehicleLoan(src, vehicleId, full)
    local player = getPlayer(src)
    if not player then return false, 'not online' end
    local citizenid = player.PlayerData.citizenid
    local veh = MySQL.single.await([[
        SELECT vf.vehicleId, vf.balance, vf.paymentamount, vf.paymentsleft, vf.financetime,
               pv.plate, pv.vehicle, pv.citizenid
        FROM vehicle_financing AS vf
        INNER JOIN player_vehicles AS pv ON pv.id = vf.vehicleId
        WHERE vf.vehicleId = ? AND pv.citizenid = ? AND vf.balance > 0
        LIMIT 1
    ]], { vehicleId, citizenid })
    if not veh then return false, 'Loan not found.' end

    local balance = tonumber(veh.balance) or 0
    local amount
    if full then
        amount = balance
    else
        amount = math.min(tonumber(veh.paymentamount) or balance, balance)
    end
    if amount <= 0 then return false, 'Nothing is due.' end

    forcedCarMiss[vehicleId] = nil -- FiveM Project
    local reason = full and 'vehicle-finance-payment-full' or 'vehicle-finance-payment'
    if not takeBank(player, amount, reason) then
        return false, ('You need %s in your bank.'):format(money(amount))
    end

    local label = ('%s (%s)'):format(veh.vehicle or 'vehicle', veh.plate or '?')
    -- FiveM Project 2026-12-04: dealership loan payments count toward the price paid (fp_carvalue ledger)
    pcall(function() exports.fp_carvalue:AddPurchase(vehicleId, amount, citizenid, 'dealer loan payment') end)
    local newBalance = balance - amount
    if full or newBalance <= 0 then
        MySQL.query.await('DELETE FROM vehicle_financing WHERE vehicleId = ?', { vehicleId })
        notify(src, ('You paid off the dealership loan on %s!'):format(label), 'success', 10000)
        return true
    end

    local left = (tonumber(veh.paymentsleft) or 1) - 1
    if left < 1 then left = 1 end
    local newPayment = math.floor(newBalance / left)
    if newPayment < 1 then newPayment = newBalance end
    local hours = (Config.VehicleShop and tonumber(Config.VehicleShop.PaymentIntervalHours)) or 24
    local timer = (hours * 60) + sessionMinutes(src)
    MySQL.update.await(
        'UPDATE vehicle_financing SET balance = ?, paymentamount = ?, paymentsleft = ?, financetime = ? WHERE vehicleId = ?',
        { newBalance, newPayment, left, timer, vehicleId }
    )
    notify(src, ('Paid %s toward %s. %s left (%s payments).'):format(money(amount), label, money(newBalance), tostring(left)), 'success', 8000)
    return true
end

local function autoPayVehicleLoans(src)
    if not (Config.VehicleShop and Config.VehicleShop.AutoPay) then return end
    local player = getPlayer(src)
    if not player then return end
    local citizenid = player.PlayerData.citizenid
    local threshold = tonumber(Config.VehicleShop.AutoPayWhenMinutesLeft) or 30
    local played = sessionMinutes(src)
    local rows = fetchVehicleLoans(citizenid)
    for i = 1, #rows do
        local v = rows[i]
        local timeLeft = (tonumber(v.financetime) or 0) - played
        if forcedCarMiss[v.vehicleId] then
            -- FiveM Project: admin /carloanmiss, leave it overdue so the dealership repossesses it
        elseif timeLeft <= threshold then
            local ok, err = payVehicleLoan(src, v.vehicleId, false)
            if ok then
                dbg('auto-paid vehicle', v.vehicleId, v.plate)
            else
                dbg('auto-pay vehicle failed', v.vehicleId, err)
                if timeLeft <= 0 then
                    local now = os.time()
                    vehicleWarnAt[src] = vehicleWarnAt[src] or {}
                    if now - (vehicleWarnAt[src][v.vehicleId] or 0) >= 600 then
                        vehicleWarnAt[src][v.vehicleId] = now
                        notify(src, ('Your dealership payment on %s (%s) is overdue and there is not enough in your bank. Pay it from /loans or at the PDM finance desk to avoid repossession.'):format(
                            v.vehicle or 'your car', v.plate or '?'
                        ), 'error', 12000)
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Playtime timer
---------------------------------------------------------------------------

local function addSession(src, citizenid)
    sessions[src] = { citizenid = citizenid, started = os.time() }
end

local function processPlayMinute(src)
    local session = sessions[src]
    if not session then return end
    local player = getPlayer(src)
    if not player or player.PlayerData.citizenid ~= session.citizenid then
        return
    end

    local loans = MySQL.query.await(
        'SELECT * FROM fp_loans WHERE citizenid = ? AND status = ?',
        { session.citizenid, 'active' }
    ) or {}

    for i = 1, #loans do
        local loan = loans[i]
        local minutes = (tonumber(loan.play_minutes) or 0) + 1
        local interval = tonumber(loan.interval_minutes) or tonumber(Config.PaymentIntervalMinutes) or 75
        if minutes >= interval then
            -- collectPayment resets play_minutes on success or miss
            collectPayment(src, loan, true, false)
        else
            MySQL.update.await('UPDATE fp_loans SET play_minutes = ? WHERE id = ?', { minutes, loan.id })
        end
    end

    autoPayVehicleLoans(src)
end

CreateThread(function()
    MySQL.query.await(CREATE_LOANS)
    MySQL.query.await(CREATE_CREDIT)
    print('[fp_finance] Ready')

    -- Catch anyone already on the server if this resource is started mid-session.
    local players = exports.qbx_core:GetQBPlayers()
    if players then
        for _, player in pairs(players) do
            if player and player.PlayerData and player.PlayerData.citizenid then
                local src = player.PlayerData.source
                if src then
                    addSession(src, player.PlayerData.citizenid)
                end
            end
        end
    end

    local waitMs = tonumber(Config.CheckEveryMs) or 60000
    while true do
        Wait(waitMs)
        for src in pairs(sessions) do
            processPlayMinute(src)
        end
    end
end)

RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    local player = getPlayer(src)
    if player and player.PlayerData then
        addSession(src, player.PlayerData.citizenid)
    end
end)

AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
    sessions[src] = nil
    vehicleWarnAt[src] = nil
end)

AddEventHandler('playerDropped', function()
    sessions[source] = nil
    vehicleWarnAt[source] = nil
end)

---------------------------------------------------------------------------
-- Property finance
---------------------------------------------------------------------------

local function getSaleProperty(propertyId)
    return MySQL.single.await(
        'SELECT id, owner, price, property_name, coords, rent_interval, keyholders, garage FROM properties WHERE id = ?',
        { propertyId }
    )
end

local function nearProperty(src, property)
    if not property or not property.coords then return false end
    local coords = property.coords
    if type(coords) == 'string' then
        coords = json.decode(coords)
    end
    if not coords then return false end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return false end
    local pos = GetEntityCoords(ped)
    local dest = vec3(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
    return #(pos - dest) <= 8.0
end

lib.callback.register('fp_finance:server:offerProperty', function(source, propertyId)
    propertyId = tonumber(propertyId)
    if not propertyId then return { ok = false, reason = 'Invalid property.' } end
    local property = getSaleProperty(propertyId)
    if not property then return { ok = false, reason = 'Property not found.' } end
    if property.owner then return { ok = false, reason = 'This property is already owned.' } end
    if property.rent_interval then return { ok = false, reason = 'This property is a rental, not a purchase.' } end
    if not nearProperty(source, property) then return { ok = false, reason = 'You are too far away.' } end
    local price = tonumber(property.price) or 0
    if price <= 0 then return { ok = false, reason = 'This property is free and does not need financing.' } end
    return makeOffer(source, 'property', price, property.property_name)
end)

RegisterNetEvent('fp_finance:server:financeProperty', function(propertyId)
    local src = source
    propertyId = tonumber(propertyId)
    if not propertyId then return end
    local player = getPlayer(src)
    if not player then return end
    local property = getSaleProperty(propertyId)
    if not property or property.owner or property.rent_interval then
        notify(src, 'This property cannot be financed.', 'error')
        return
    end
    if not nearProperty(src, property) then
        notify(src, 'You are too far away.', 'error')
        return
    end
    local price = tonumber(property.price) or 0
    local offer = makeOffer(src, 'property', price, property.property_name)
    if not offer.ok then
        notify(src, offer.reason or 'You cannot finance this property.', 'error')
        return
    end

    local existing = MySQL.scalar.await(
        'SELECT id FROM fp_loans WHERE loan_type = ? AND reference_id = ? AND status = ? LIMIT 1',
        { 'property', tostring(propertyId), 'active' }
    )
    if existing then
        notify(src, 'This property is already being financed.', 'error')
        return
    end

    local loanId, err = createLoan(src, {
        type = 'property',
        label = property.property_name,
        price = price,
        reference = tostring(propertyId),
        metadata = { propertyId = propertyId },
    })
    if not loanId then
        notify(src, err or 'Could not finance this property.', 'error')
        return
    end

    local granted = grantProperty(propertyId, player.PlayerData.citizenid)
    if not granted then
        -- Refund the down payment and cancel the loan; someone else got there first.
        MySQL.update.await('UPDATE fp_loans SET status = ? WHERE id = ?', { 'cancelled', loanId })
        player.Functions.AddMoney('bank', offer.down, 'fp-finance-property-refund')
        notify(src, 'The property was no longer available. Your down payment has been refunded to your bank.', 'error')
        return
    end

    notify(src, ('You financed %s. Down payment %s received. %s payments of %s will come from your bank every %s minutes of play. Type /loans for details.'):format(
        property.property_name, money(offer.down), tostring(offer.payments), money(offer.payment), tostring(offer.interval)
    ), 'success', 14000)
end)

---------------------------------------------------------------------------
-- LS Customs repairs and upgrades
---------------------------------------------------------------------------

local function customsPrice(src, kind, mod, level)
    if kind == 'repair' then
        local ped = GetPlayerPed(src)
        local veh = ped and GetVehiclePedIsIn(ped, false) or 0
        if veh == 0 then return nil, 'You need to be in a vehicle.' end
        local body = GetVehicleBodyHealth(veh) or 1000.0
        local price = math.ceil(1000 - body)
        local plate = (GetVehicleNumberPlateText(veh) or ''):gsub('%s+$', '')
        local label = plate ~= '' and ('LS Customs repair — %s'):format(plate) or 'LS Customs repair'
        return price, label, plate
    end

    local price
    if GetResourceState('qbx_customs') == 'started' then
        local ok, value = pcall(function()
            return exports.qbx_customs:GetModPrice(mod, level)
        end)
        if ok and type(value) == 'number' then
            price = value
        end
    end
    if type(price) ~= 'number' then
        return nil, 'Could not look up that upgrade price.'
    end
    price = math.floor(price)
    local ped = GetPlayerPed(src)
    local veh = ped and GetVehiclePedIsIn(ped, false) or 0
    local plate = ''
    if veh ~= 0 then
        plate = (GetVehicleNumberPlateText(veh) or ''):gsub('%s+$', '')
    end
    local what = MOD_LABELS[mod] or 'upgrade'
    local label = plate ~= '' and ('LS Customs %s — %s'):format(what, plate) or ('LS Customs %s'):format(what)
    return price, label, plate
end

lib.callback.register('fp_finance:server:offerCustoms', function(source, kind, mod, level)
    if kind ~= 'repair' and kind ~= 'upgrade' then
        return { ok = false, reason = 'Invalid request.' }
    end
    local price, labelOrErr = customsPrice(source, kind, mod, level)
    if not price then
        return { ok = false, reason = labelOrErr or 'Could not price this.' }
    end
    return makeOffer(source, kind, price, labelOrErr)
end)

lib.callback.register('fp_finance:server:financeCustoms', function(source, kind, mod, level)
    if kind ~= 'repair' and kind ~= 'upgrade' then
        return { ok = false, reason = 'Invalid request.' }
    end
    local price, labelOrErr, plate = customsPrice(source, kind, mod, level)
    if not price then
        return { ok = false, reason = labelOrErr or 'Could not price this.' }
    end
    local loanId, err, offer = createLoan(source, {
        type = kind,
        label = labelOrErr,
        price = price,
        reference = nil, -- multiple repairs over time are allowed
        metadata = { plate = plate, mod = mod, level = level },
    })
    if not loanId then
        return { ok = false, reason = err or 'Could not finance this.' }
    end
    -- FiveM Project 2026-12-04: the customs down payment is money put into the car (upgrades add value, repairs do not)
    if plate and offer and tonumber(offer.down) and tonumber(offer.down) > 0 then
        local fn = kind == 'upgrade' and 'AddUpgrade' or 'AddRepair'
        pcall(function() exports.fp_carvalue[fn](exports.fp_carvalue, plate, tonumber(offer.down), nil, 'customs loan down payment') end)
    end
    notify(source, ('Financed %s. Down payment %s received. %s payments of %s every %s minutes of play. Type /loans for details.'):format(
        labelOrErr, money(offer.down), tostring(offer.payments), money(offer.payment), tostring(offer.interval)
    ), 'success', 12000)
    return { ok = true, loanId = loanId }
end)

---------------------------------------------------------------------------
-- /loans data and payments
---------------------------------------------------------------------------

lib.callback.register('fp_finance:server:getMenu', function(source)
    local player = getPlayer(source)
    if not player then return nil end
    local citizenid = player.PlayerData.citizenid
    local avail, credit = availableCredit(citizenid)
    local limit = limitForScore(credit.score)
    local loans = MySQL.query.await(
        'SELECT * FROM fp_loans WHERE citizenid = ? AND status = ? ORDER BY id ASC',
        { citizenid, 'active' }
    ) or {}

    local list = {}
    for i = 1, #loans do
        local l = loans[i]
        local interval = tonumber(l.interval_minutes) or 75
        local played = tonumber(l.play_minutes) or 0
        local untilDue = math.max(0, interval - played)
        list[#list + 1] = {
            source = 'fp',
            id = l.id,
            label = l.label,
            loanType = l.loan_type,
            balance = tonumber(l.balance) or 0,
            payment = tonumber(l.payment_amount) or 0,
            paymentsLeft = tonumber(l.payments_left) or 0,
            paymentsTotal = tonumber(l.payments_total) or 0,
            missed = tonumber(l.missed_payments) or 0,
            untilDue = untilDue,
            interval = interval,
        }
    end

    local vehicles = {}
    local playedSession = sessionMinutes(source)
    if Config.VehicleShop and Config.VehicleShop.ShowInLoansMenu then
        local rows = fetchVehicleLoans(citizenid)
        for i = 1, #rows do
            local v = rows[i]
            vehicles[#vehicles + 1] = {
                source = 'vehicle',
                id = v.vehicleId,
                label = ('%s (%s)'):format(v.vehicle or 'Vehicle', v.plate or '?'),
                loanType = 'vehicle',
                balance = tonumber(v.balance) or 0,
                payment = tonumber(v.paymentamount) or 0,
                paymentsLeft = tonumber(v.paymentsleft) or 0,
                paymentsTotal = tonumber(v.paymentsleft) or 0,
                missed = 0,
                untilDue = math.max(0, (tonumber(v.financetime) or 0) - playedSession),
                interval = ((Config.VehicleShop and tonumber(Config.VehicleShop.PaymentIntervalHours)) or 24) * 60,
            }
        end
    end

    local ci = player.PlayerData.charinfo or {}
    local firstname = ci.firstname or ''
    local lastname = ci.lastname or ''
    local fullName = (firstname .. ' ' .. lastname):gsub('^%s+', ''):gsub('%s+$', '')

    return {
        score = credit.score,
        band = creditBand(credit.score),
        limit = limit,
        available = avail,
        outstanding = outstanding(citizenid),
        onTime = tonumber(credit.on_time_payments) or 0,
        loansPaid = tonumber(credit.loans_paid) or 0,
        cash = player.Functions.GetMoney('cash') or 0,
        bank = player.Functions.GetMoney('bank') or 0,
        name = fullName,
        loans = list,
        vehicles = vehicles,
        -- FiveM Project: /loans shows loan ids to admins so they can use /loanmiss and /loanpay
        isAdmin = (IsPlayerAceAllowed(source, 'admin') or IsPlayerAceAllowed(source, 'command.loanmiss')) == true, -- FiveM Project: 'group.admin' is a principal, not an ace, so the old check was always false
    }
end)

lib.callback.register('fp_finance:server:pay', function(source, kind, id, full)
    id = tonumber(id)
    if not id then return { ok = false, reason = 'Invalid loan.' } end
    local player = getPlayer(source)
    if not player then return { ok = false, reason = 'Player not found.' } end

    if kind == 'vehicle' then
        local ok, err = payVehicleLoan(source, id, full == true)
        return { ok = ok, reason = err }
    end

    local loan = loadLoan(id, player.PlayerData.citizenid)
    if not loan or loan.status ~= 'active' then
        return { ok = false, reason = 'Loan not found.' }
    end
    local ok, err = collectPayment(source, loan, false, full == true)
    return { ok = ok, reason = err }
end)

---------------------------------------------------------------------------
-- /loans and aliases
--
-- lib.addCommand is a SERVER-only ox_lib function (same as /xp in
-- fp_leveling). The first version of this resource called it from the
-- client script, so the command was never registered and /loans did
-- nothing in game. These commands tell the client to open the menu.
---------------------------------------------------------------------------

local function openLoansCommand(source)
    if not source or source < 1 then return end
    TriggerClientEvent('fp_finance:client:openLoans', source)
end

lib.addCommand('loans', {
    help = 'View your loans, credit score and loan limit, and pay early',
}, openLoansCommand)

lib.addCommand('loan', {
    help = 'View your loans and credit (same as /loans)',
}, openLoansCommand)

lib.addCommand('credit', {
    help = 'View your credit score, loan limit and loans (same as /loans)',
}, openLoansCommand)

lib.addCommand('bank', {
    help = 'View your bank, cash, credit score and loans (same as /loans)',
}, openLoansCommand)

---------------------------------------------------------------------------
-- Admin
---------------------------------------------------------------------------

lib.addCommand('setcredit', {
    help = 'Set a player\'s finance credit score (admin). /setcredit [id] [score]',
    restricted = 'group.admin',
    params = {
        { name = 'id', type = 'playerId', help = 'Player server ID' },
        { name = 'score', type = 'number', help = 'Credit score (300-850)' },
    },
}, function(source, args)
    local target = getPlayer(args.id)
    if not target then
        if source > 0 then notify(source, 'Player not found.', 'error') end
        return
    end
    local citizenid = target.PlayerData.citizenid
    getCredit(citizenid)
    local score = setScore(citizenid, args.score)
    local msg = ('Credit score for %s set to %s (%s). Loan limit: %s.'):format(
        target.PlayerData.charinfo and (target.PlayerData.charinfo.firstname .. ' ' .. target.PlayerData.charinfo.lastname) or citizenid,
        tostring(score), creditBand(score), money(limitForScore(score))
    )
    if source > 0 then notify(source, msg, 'success') end
    notify(args.id, ('Your credit score is now %s (%s). Loan limit: %s.'):format(tostring(score), creditBand(score), money(limitForScore(score))), 'success')
    print('[fp_finance]', msg)
end)

-- FiveM Project: admin test commands for missed and forced payments
local function resolveAdminLoan(src, loanId)
    loanId = tonumber(loanId)
    if loanId then
        local loan = loadLoan(loanId)
        if not loan or loan.status ~= 'active' then
            return nil, 'No active loan with that id.'
        end
        return loan
    end
    local player = getPlayer(src)
    if not player then
        return nil, 'Your character is not loaded.'
    end
    local loan = MySQL.single.await(
        'SELECT * FROM fp_loans WHERE citizenid = ? AND status = ? ORDER BY id ASC LIMIT 1',
        { player.PlayerData.citizenid, 'active' }
    )
    if not loan then
        return nil, 'You have no active loans. Pass a loan id from /loans.'
    end
    return loan
end

local function ownerSource(citizenid)
    if type(citizenid) ~= 'string' or citizenid == '' then return nil end
    local ok, ply = pcall(function()
        return exports.qbx_core:GetPlayerByCitizenId(citizenid)
    end)
    if not ok or not ply or not ply.PlayerData then return nil end
    return tonumber(ply.PlayerData.source)
end

lib.addCommand('loanmiss', {
    help = 'Force a missed loan payment now (admin). /loanmiss [loanId]',
    restricted = 'group.admin',
    params = {
        { name = 'loanId', type = 'number', help = 'Loan id from /loans. Leave blank for your first active loan', optional = true },
    },
}, function(source, args)
    if not source or source < 1 then return end
    local loan, err = resolveAdminLoan(source, args and args.loanId)
    if not loan then
        notify(source, err or 'Loan not found.', 'error')
        return
    end
    local ownerSrc = ownerSource(loan.citizenid)
    local missed, repoAt = recordMissedPayment(ownerSrc or 0, loan)
    local ownerNote = ownerSrc and 'The borrower was notified.' or 'The borrower is not online; the miss was still recorded.'
    local msg = ('Forced missed payment on loan #%s (%s): missed %s of %s. %s'):format(
        tostring(loan.id), loan.label, tostring(missed), tostring(repoAt), ownerNote
    )
    notify(source, msg, 'success', 10000)
    print('[fp_finance]', msg, 'by', source)
end)

lib.addCommand('loanpay', {
    help = 'Force the next loan payment now (admin). /loanpay [loanId]',
    restricted = 'group.admin',
    params = {
        { name = 'loanId', type = 'number', help = 'Loan id from /loans. Leave blank for your first active loan', optional = true },
    },
}, function(source, args)
    if not source or source < 1 then return end
    local loan, err = resolveAdminLoan(source, args and args.loanId)
    if not loan then
        notify(source, err or 'Loan not found.', 'error')
        return
    end
    local ownerSrc = ownerSource(loan.citizenid)
    if not ownerSrc then
        notify(source, ('Loan #%s (%s) belongs to a player who is not online, so the payment cannot be taken from their bank.'):format(
            tostring(loan.id), loan.label
        ), 'error', 10000)
        return
    end
    local ok, payErr = collectPayment(ownerSrc, loan, true, false)
    if not ok then
        local msg = ('Could not force the payment on loan #%s (%s): %s'):format(
            tostring(loan.id), loan.label, payErr or 'failed'
        )
        notify(source, msg, 'error', 10000)
        print('[fp_finance]', msg, 'by', source)
        return
    end
    local msg = ('Forced the next payment on loan #%s (%s).'):format(tostring(loan.id), loan.label)
    notify(source, msg, 'success', 10000)
    print('[fp_finance]', msg, 'by', source)
end)

-- FiveM Project: admin test commands for dealership car loans (qbx_vehicleshop)
local function loadCarLoan(vehicleId)
    return MySQL.single.await([[
        SELECT vf.vehicleId, vf.balance, vf.paymentamount, vf.paymentsleft, vf.financetime,
               pv.plate, pv.vehicle, pv.citizenid
        FROM vehicle_financing AS vf
        INNER JOIN player_vehicles AS pv ON pv.id = vf.vehicleId
        WHERE vf.vehicleId = ? AND vf.balance > 0
        LIMIT 1
    ]], { vehicleId })
end

lib.addCommand('carloanmiss', {
    help = 'Force a dealership car payment overdue so it gets repossessed (admin). /carloanmiss [vehicleId]',
    restricted = 'group.admin',
    params = {
        { name = 'vehicleId', type = 'number', help = 'Car loan id from /loans' },
    },
}, function(source, args)
    if not source or source < 1 then return end
    local id = tonumber(args and args.vehicleId)
    local veh = id and loadCarLoan(id)
    if not veh then
        notify(source, 'No active car loan with that id.', 'error')
        return
    end
    forcedCarMiss[id] = true
    MySQL.update.await('UPDATE vehicle_financing SET financetime = 0 WHERE vehicleId = ?', { id })
    local ownerSrc = ownerSource(veh.citizenid)
    if ownerSrc then
        notify(ownerSrc, ('Your dealership payment on %s (%s) is overdue. The car will be repossessed unless you pay it from /loans now.'):format(
            veh.vehicle or 'your car', veh.plate or '?'
        ), 'error', 12000)
    end
    local msg = ('Car loan %s (%s %s) is now overdue. Auto-pay is skipped, and the dealership repossesses it at its next check (every 10 minutes) unless it is paid first.%s'):format(
        tostring(id), veh.vehicle or 'vehicle', veh.plate or '?',
        ownerSrc and '' or ' The owner is offline, so it is repossessed when they next log in.'
    )
    notify(source, msg, 'success', 12000)
    print('[fp_finance]', msg, 'by', source)
end)

lib.addCommand('carloanpay', {
    help = 'Force the next dealership car payment now (admin). /carloanpay [vehicleId]',
    restricted = 'group.admin',
    params = {
        { name = 'vehicleId', type = 'number', help = 'Car loan id from /loans' },
    },
}, function(source, args)
    if not source or source < 1 then return end
    local id = tonumber(args and args.vehicleId)
    local veh = id and loadCarLoan(id)
    if not veh then
        notify(source, 'No active car loan with that id.', 'error')
        return
    end
    local ownerSrc = ownerSource(veh.citizenid)
    if not ownerSrc then
        notify(source, ('The owner of car loan %s is not online, so the payment cannot be taken from their bank.'):format(tostring(id)), 'error', 10000)
        return
    end
    local ok, err = payVehicleLoan(ownerSrc, id, false)
    local msg = ok and ('Forced the next payment on car loan %s (%s).'):format(tostring(id), veh.plate or '?')
        or ('Could not force the payment on car loan %s: %s'):format(tostring(id), err or 'failed')
    notify(source, msg, ok and 'success' or 'error', 10000)
    print('[fp_finance]', msg, 'by', source)
end)

---------------------------------------------------------------------------
-- Exports for other resources
---------------------------------------------------------------------------

-- FiveM Project: credit-based down payments and car repossession credit hits
local function toCitizenid(srcOrCitizenid)
    if type(srcOrCitizenid) == 'number' then
        local player = getPlayer(srcOrCitizenid)
        return player and player.PlayerData.citizenid or nil
    end
    return srcOrCitizenid
end

exports('GetDownPaymentPercent', function(srcOrCitizenid, basePercent)
    return downPercentFor(toCitizenid(srcOrCitizenid), basePercent)
end)

lib.callback.register('fp_finance:server:getDownPercent', function(source, basePercent)
    return downPercentFor(toCitizenid(source), basePercent)
end)

exports('CarRepossessed', function(citizenid, label)
    if type(citizenid) ~= 'string' or citizenid == '' then return end
    local newScore = bumpCredit(citizenid, -(tonumber(Config.Credit.RepoPenalty) or 100))
    local src = ownerSource(citizenid)
    if src then
        notify(src, ('Your car %s was repossessed. Your credit score dropped to %s (%s), so new loans need a bigger down payment.'):format(
            label or '', tostring(newScore), creditBand(newScore)
        ), 'error', 12000)
    end
    print('[fp_finance] car repossessed', citizenid, label, 'score', newScore)
end)

exports('GetOffer', function(src, loanType, price, label)
    return makeOffer(src, loanType, price, label)
end)

exports('CreateLoan', function(src, data)
    return createLoan(src, data)
end)

exports('GetCreditInfo', function(srcOrCitizenid)
    local citizenid = srcOrCitizenid
    if type(srcOrCitizenid) == 'number' then
        local player = getPlayer(srcOrCitizenid)
        if not player then return nil end
        citizenid = player.PlayerData.citizenid
    end
    if type(citizenid) ~= 'string' then return nil end
    local avail, credit = availableCredit(citizenid)
    return {
        score = credit.score,
        band = creditBand(credit.score),
        limit = limitForScore(credit.score),
        available = avail,
        outstanding = outstanding(citizenid),
        onTime = tonumber(credit.on_time_payments) or 0,
        loansPaid = tonumber(credit.loans_paid) or 0,
    }
end)

exports('CanBorrow', function(src, amount)
    local player = getPlayer(src)
    if not player then return false, 0 end
    local avail = availableCredit(player.PlayerData.citizenid)
    amount = tonumber(amount) or 0
    return amount <= avail, avail
end)
