-- FiveM Project 2026-12-04: sell or transfer owned properties.
--   * Sell to the bank: owner gets Config.PropertySale.BankBuybackPercent of the sticker price, minus any
--     remaining loan on the property. The property goes back on the market.
--   * Sell / transfer to a nearby player: the receiver must accept. If the property has a loan, the loan
--     (balance and payment schedule) moves to the receiver. The price is optional (0 = free transfer).
-- Ownership changes go through qbx_properties:TransferOwnership. Loans live in fp_loans (reference_id = property id).

local offers = {}      -- [offerId] = offer
local targetOffer = {} -- [targetSrc] = offerId
local busy = {}        -- [propertyId] = true while a sale is being processed
local nextOfferId = 0

local function PS()
    return Config.PropertySale or {}
end

local function notify(src, message, nType, duration)
    if not src or src < 1 then return end
    exports.qbx_core:Notify(src, message, nType or 'inform', duration or 9000)
end

local function fmt(n)
    n = math.floor(math.abs(tonumber(n) or 0))
    local s = tostring(n)
    local k
    while true do
        s, k = s:gsub('^(-?%d+)(%d%d%d)', '%1,%2')
        if k == 0 then break end
    end
    return '$' .. s
end

local function getPlayer(src)
    src = tonumber(src)
    if not src or src < 1 then return nil end
    return exports.qbx_core:GetPlayer(src)
end

local function fullName(player)
    local ci = player and player.PlayerData and player.PlayerData.charinfo
    if ci then return ('%s %s'):format(ci.firstname or '', ci.lastname or '') end
    return 'Someone'
end

local function enabled()
    return PS().Enabled ~= false
end

local function minPrice()
    return tonumber(PS().MinPropertyPrice) or 1000
end

local function getProperty(propertyId)
    return MySQL.single.await(
        'SELECT id, owner, price, property_name, coords, rent_interval, garage FROM properties WHERE id = ?',
        { propertyId }
    )
end

local function within(src, coords, dist)
    if type(coords) == 'string' then coords = json.decode(coords) end
    if not coords then return false end
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return false end
    local pos = GetEntityCoords(ped)
    return #(pos - vec3(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)) <= dist
end

local function pedDistance(a, b)
    local pa, pb = GetPlayerPed(a), GetPlayerPed(b)
    if not pa or pa == 0 or not pb or pb == 0 then return 9999.0 end
    return #(GetEntityCoords(pa) - GetEntityCoords(pb))
end

local function findLoan(propertyId, citizenid)
    return MySQL.single.await(
        'SELECT * FROM fp_loans WHERE loan_type = ? AND reference_id = ? AND citizenid = ? AND status = ? LIMIT 1',
        { 'property', tostring(propertyId), citizenid, 'active' }
    )
end

local function charge(player, amount, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    local cash = player.PlayerData.money.cash or 0
    local bank = player.PlayerData.money.bank or 0
    if cash + bank < amount then return false end
    local fromCash = math.min(cash, amount)
    local fromBank = amount - fromCash
    if fromCash > 0 and not player.Functions.RemoveMoney('cash', fromCash, reason) then return false end
    if fromBank > 0 and not player.Functions.RemoveMoney('bank', fromBank, reason) then
        if fromCash > 0 then player.Functions.AddMoney('cash', fromCash, reason .. '-refund') end
        return false
    end
    return true
end

local function canAfford(player, amount)
    return ((player.PlayerData.money.cash or 0) + (player.PlayerData.money.bank or 0)) >= amount
end

-- Returns a reason string if the owner still has things that would be lost or stranded.
local function stashBlocker(property, citizenid)
    -- Per-owner house stash (ox_inventory). The new owner would get a different, empty stash.
    local name = ('qbx_properties_%s'):format(property.property_name)
    local row = MySQL.scalar.await('SELECT data FROM ox_inventory WHERE owner = ? AND name = ?', { citizenid, name })
    if row and row ~= '' and row ~= '[]' and row ~= '{}' and row ~= 'null' then
        local ok, decoded = pcall(json.decode, row)
        if (not ok) or (type(decoded) == 'table' and next(decoded) ~= nil) then
            return 'Empty the stash inside the property before selling or transferring it.'
        end
    end
    if property.garage then
        local gname = 'property_' .. (string.gsub(string.lower(property.property_name), ' ', '_'))
        local count = MySQL.scalar.await('SELECT COUNT(*) FROM player_vehicles WHERE garage = ? AND state = 1', { gname }) or 0
        if count > 0 then
            return 'Take your vehicles out of the property garage before selling or transferring it.'
        end
    end
    return nil
end

local function decorationBlocker(propertyId)
    if GetResourceState('fp_housing') ~= 'started' then return nil end
    local decs = MySQL.query.await('SELECT id FROM properties_decorations WHERE property_id = ?', { propertyId }) or {}
    for i = 1, #decs do
        local ok, allowed, reason = pcall(function()
            return exports.fp_housing:CanRemoveDecoration(decs[i].id)
        end)
        if ok and allowed == false then
            return (reason or 'Empty your storage boxes first.') .. ' (Selling to the bank removes all furniture.)'
        end
    end
    return nil
end

local function doTransfer(propertyId, fromCid, toCid, clearDecor)
    local ok, res = pcall(function()
        return exports.qbx_properties:TransferOwnership(propertyId, fromCid, toCid, clearDecor)
    end)
    return ok and res == true
end

-- Common checks for the owner. Returns property, loan, errorString
local function ownerChecks(src, propertyId)
    if not enabled() then return nil, nil, 'Property sales are turned off.' end
    local player = getPlayer(src)
    if not player then return nil, nil, 'Not loaded.' end
    propertyId = tonumber(propertyId)
    if not propertyId then return nil, nil, 'Invalid property.' end
    local property = getProperty(propertyId)
    if not property then return nil, nil, 'Property not found.' end
    local cid = player.PlayerData.citizenid
    if property.owner ~= cid then return nil, nil, 'You do not own this property.' end
    if property.rent_interval then return nil, nil, 'Rentals cannot be sold. Use Stop Renting instead.' end
    if (tonumber(property.price) or 0) < minPrice() then return nil, nil, 'Starter apartments cannot be sold or transferred.' end
    if not within(src, property.coords, tonumber(PS().MaxDistanceFromProperty) or 12.0) then
        return nil, nil, 'Go to the front door of the property first.'
    end
    return property, findLoan(propertyId, cid), nil
end

local function bankQuote(property, loan)
    local pct = tonumber(PS().BankBuybackPercent) or 60
    local payout = math.floor((tonumber(property.price) or 0) * pct / 100)
    local balance = loan and (tonumber(loan.balance) or 0) or 0
    return payout, balance, payout - balance, pct
end

local function loanText(loan)
    if not loan then return nil end
    return ('Loan balance %s (%s payments of %s left)'):format(
        fmt(loan.balance), tostring(loan.payments_left), fmt(loan.payment_amount)
    )
end

lib.callback.register('fp_finance:server:propSaleInfo', function(source, propertyId)
    local property, loan, err = ownerChecks(source, propertyId)
    if not property then return { ok = false, reason = err } end
    local payout, balance, net, pct = bankQuote(property, loan)
    return {
        ok = true,
        name = property.property_name,
        price = tonumber(property.price) or 0,
        pct = pct,
        payout = payout,
        balance = balance,
        net = net,
        loan = loanText(loan),
        canPlayerSale = PS().AllowPlayerSale ~= false,
    }
end)

lib.callback.register('fp_finance:server:propNearby', function(source)
    local list = {}
    local maxDist = tonumber(PS().MaxDistanceBetweenPlayers) or 6.0
    local players = exports.qbx_core:GetQBPlayers() or {}
    for _, p in pairs(players) do
        local src = p and p.PlayerData and p.PlayerData.source
        if src and src ~= source and pedDistance(source, src) <= maxDist then
            list[#list + 1] = { value = src, label = ('%s (ID %s)'):format(fullName(p), tostring(src)) }
        end
    end
    return list
end)

---------------------------------------------------------------------------
-- Sell to the bank
---------------------------------------------------------------------------

local function sellToBank(src, propertyId)
    local property, loan, err = ownerChecks(src, propertyId)
    if not property then notify(src, err, 'error') return end
    local player = getPlayer(src)
    local cid = player.PlayerData.citizenid

    local why = stashBlocker(property, cid) or decorationBlocker(property.id)
    if why then notify(src, why, 'error', 10000) return end

    local payout, balance, net = bankQuote(property, loan)
    local shortfall = net < 0 and -net or 0
    if shortfall > 0 and not canAfford(player, shortfall) then
        notify(src, ('The sale (%s) does not cover your loan (%s). You would need %s more, in cash or bank, to sell.'):format(fmt(payout), fmt(balance), fmt(shortfall)), 'error', 12000)
        return
    end
    if shortfall > 0 and not charge(player, shortfall, 'property-sale-loan-shortfall') then
        notify(src, 'Could not take the loan shortfall.', 'error')
        return
    end

    if not doTransfer(property.id, cid, nil, true) then
        if shortfall > 0 then player.Functions.AddMoney('bank', shortfall, 'property-sale-refund') end
        notify(src, 'The sale failed. Nothing was charged.', 'error')
        return
    end

    if loan then
        MySQL.update.await('UPDATE fp_loans SET status = ?, balance = 0, payments_left = 0 WHERE id = ?', { 'sold', loan.id })
    end
    if net > 0 then
        player.Functions.AddMoney('bank', net, 'property-sale-' .. tostring(property.id))
    end

    local msg = ('You sold %s to the bank for %s.'):format(property.property_name, fmt(payout))
    if loan then msg = msg .. (' Your loan of %s was paid off from the sale.'):format(fmt(balance)) end
    if net > 0 then msg = msg .. (' %s was deposited in your bank.'):format(fmt(net)) end
    if shortfall > 0 then msg = msg .. (' You covered the %s difference.'):format(fmt(shortfall)) end
    notify(src, msg, 'success', 14000)
    print(('[fp_finance] %s sold property %s to the bank for %s (loan %s, net %s)'):format(cid, tostring(property.id), tostring(payout), tostring(balance), tostring(net)))
end

RegisterNetEvent('fp_finance:server:sellPropertyBank', function(propertyId)
    local src = source
    propertyId = tonumber(propertyId)
    if not propertyId or busy[propertyId] then return end
    busy[propertyId] = true
    local ok, e = pcall(sellToBank, src, propertyId)
    busy[propertyId] = nil
    if not ok then
        print('[fp_finance] sellToBank error: ' .. tostring(e))
        notify(src, 'Something went wrong with the sale.', 'error')
    end
end)

---------------------------------------------------------------------------
-- Sell / transfer to a player
---------------------------------------------------------------------------

local function dropOffer(offerId)
    local o = offers[offerId]
    if not o then return end
    offers[offerId] = nil
    if targetOffer[o.target] == offerId then targetOffer[o.target] = nil end
end

local function loanForReceiver(loan, receiver)
    if not loan then return true end
    local limit = tonumber(Config.MaxActiveLoans) or 5
    local count = MySQL.scalar.await('SELECT COUNT(*) FROM fp_loans WHERE citizenid = ? AND status = ?', { receiver.PlayerData.citizenid, 'active' }) or 0
    if count >= limit then return false, 'They already have the maximum number of active loans.' end
    if (tonumber(loan.missed_payments) or 0) > 0 then
        return false, 'Catch up on your missed loan payments before transferring this property.'
    end
    return true
end

local function offerText(seller, property, price, loan)
    local lines = {
        ('**%s** wants to hand you **%s**.'):format(fullName(seller), property.property_name),
        ('Price you pay: **%s**'):format(price > 0 and fmt(price) or 'free'),
    }
    if loan then
        lines[#lines + 1] = ('You also take over their loan: balance **%s**, **%s** payments of **%s** left, taken from your bank about every %s minutes of play. Too many missed payments means the property is repossessed.'):format(
            fmt(loan.balance), tostring(loan.payments_left), fmt(loan.payment_amount), tostring(loan.interval_minutes)
        )
    else
        lines[#lines + 1] = 'There is no loan on this property.'
    end
    lines[#lines + 1] = 'The previous owner\'s keys are removed. Furniture and storage boxes stay with the house.'
    return table.concat(lines, '\n\n')
end

RegisterNetEvent('fp_finance:server:offerPropertyTransfer', function(propertyId, targetSrc, price)
    local src = source
    if PS().AllowPlayerSale == false then return end
    targetSrc = tonumber(targetSrc)
    local property, loan, err = ownerChecks(src, propertyId)
    if not property then notify(src, err, 'error') return end
    local seller = getPlayer(src)
    local receiver = getPlayer(targetSrc)
    if not receiver or targetSrc == src then notify(src, 'That person is not available.', 'error') return end
    if pedDistance(src, targetSrc) > (tonumber(PS().MaxDistanceBetweenPlayers) or 6.0) then
        notify(src, 'They are too far away.', 'error')
        return
    end
    if targetOffer[targetSrc] then notify(src, 'They already have an offer waiting.', 'error') return end

    price = math.floor(tonumber(price) or 0)
    local maxPrice = math.floor((tonumber(property.price) or 0) * (tonumber(PS().PlayerPriceMaxMultiplier) or 3))
    if price < 0 or price > maxPrice then
        notify(src, ('The price must be between $0 and %s.'):format(fmt(maxPrice)), 'error')
        return
    end

    local why = stashBlocker(property, seller.PlayerData.citizenid)
    if why then notify(src, why, 'error', 10000) return end
    local okLoan, loanErr = loanForReceiver(loan, receiver)
    if not okLoan then notify(src, loanErr, 'error', 10000) return end
    if price > 0 and not canAfford(receiver, price) then
        notify(src, 'They cannot afford that price.', 'error')
        return
    end

    nextOfferId = nextOfferId + 1
    local offerId = nextOfferId
    local timeout = tonumber(PS().OfferTimeoutSeconds) or 60
    offers[offerId] = {
        id = offerId,
        seller = src,
        sellerCid = seller.PlayerData.citizenid,
        target = targetSrc,
        propertyId = property.id,
        price = price,
        loanId = loan and loan.id or nil,
        loanBalance = loan and loan.balance or nil,
        expires = os.time() + timeout,
    }
    targetOffer[targetSrc] = offerId

    TriggerClientEvent('fp_finance:client:propOffer', targetSrc, offerId, offerText(seller, property, price, loan))
    notify(src, ('Offer sent to %s. Waiting for them to accept.'):format(fullName(receiver)), 'inform')

    SetTimeout(timeout * 1000 + 1000, function()
        if offers[offerId] then
            dropOffer(offerId)
            notify(src, 'Your property offer expired.', 'inform')
        end
    end)
end)

local function completeTransfer(offer)
    local seller = getPlayer(offer.seller)
    local receiver = getPlayer(offer.target)
    if not seller or seller.PlayerData.citizenid ~= offer.sellerCid then return false, 'The seller is no longer available.' end
    if not receiver then return false, 'Receiver not available.' end

    local property, loan, err = ownerChecks(offer.seller, offer.propertyId)
    if not property then return false, err end
    if pedDistance(offer.seller, offer.target) > (tonumber(PS().MaxDistanceBetweenPlayers) or 6.0) + 2.0 then
        return false, 'You moved too far apart.'
    end
    if (loan and loan.id) ~= offer.loanId or (loan and tonumber(loan.balance)) ~= (offer.loanBalance and tonumber(offer.loanBalance)) then
        return false, 'The loan changed since the offer was made. Please start a new offer.'
    end
    local why = stashBlocker(property, offer.sellerCid)
    if why then return false, why end
    local okLoan, loanErr = loanForReceiver(loan, receiver)
    if not okLoan then return false, loanErr end

    local price = offer.price
    if price > 0 and not charge(receiver, price, 'property-purchase-' .. tostring(property.id)) then
        return false, 'You cannot afford that price.'
    end

    local newCid = receiver.PlayerData.citizenid
    if not doTransfer(property.id, offer.sellerCid, newCid, false) then
        if price > 0 then receiver.Functions.AddMoney('bank', price, 'property-purchase-refund') end
        return false, 'The transfer failed. Nothing was charged.'
    end

    if loan then
        MySQL.update.await('UPDATE fp_loans SET citizenid = ? WHERE id = ? AND status = ?', { newCid, loan.id, 'active' })
        MySQL.update.await(
            'INSERT INTO fp_credit (citizenid) VALUES (?) ON DUPLICATE KEY UPDATE citizenid = citizenid',
            { newCid }
        )
    end
    if price > 0 then
        seller.Functions.AddMoney('bank', price, 'property-sale-' .. tostring(property.id))
    end

    local sellerMsg = ('You handed over %s to %s.'):format(property.property_name, fullName(receiver))
    if price > 0 then sellerMsg = sellerMsg .. (' %s was deposited in your bank.'):format(fmt(price)) end
    if loan then sellerMsg = sellerMsg .. (' The loan of %s moved to them.'):format(fmt(loan.balance)) end
    notify(offer.seller, sellerMsg, 'success', 12000)

    local recvMsg = ('You now own %s.'):format(property.property_name)
    if loan then recvMsg = recvMsg .. ' You took over its loan. Type /loans to see it.' end
    notify(offer.target, recvMsg, 'success', 12000)
    print(('[fp_finance] property %s transferred %s -> %s for %s (loan %s)'):format(tostring(property.id), offer.sellerCid, newCid, tostring(price), loan and tostring(loan.id) or 'none'))
    return true
end

RegisterNetEvent('fp_finance:server:propOfferReply', function(offerId, accepted)
    local src = source
    local offer = offers[tonumber(offerId)]
    if not offer or offer.target ~= src then return end
    dropOffer(offer.id)
    if not accepted then
        notify(offer.seller, 'They declined your property offer.', 'inform')
        return
    end
    if os.time() > offer.expires then
        notify(src, 'That offer has expired.', 'error')
        return
    end
    if busy[offer.propertyId] then return end
    busy[offer.propertyId] = true
    local ok, done, reason = pcall(completeTransfer, offer)
    busy[offer.propertyId] = nil
    if not ok then
        print('[fp_finance] transfer error: ' .. tostring(done))
        notify(src, 'Something went wrong with the transfer.', 'error')
        notify(offer.seller, 'Something went wrong with the transfer.', 'error')
    elseif not done then
        notify(src, reason or 'The transfer failed.', 'error', 10000)
        notify(offer.seller, reason or 'The transfer failed.', 'error', 10000)
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    for id, o in pairs(offers) do
        if o.seller == src or o.target == src then dropOffer(id) end
    end
end)
