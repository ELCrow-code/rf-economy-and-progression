-- FiveM Project 2026-12-04: owner menu for selling / transferring a property.
-- Opened from the property door menu in qbx_properties (Sell / Transfer Property).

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

local function notify(msg, kind)
    exports.qbx_core:Notify(msg, kind or 'inform', 8000)
end

local function sellToBank(propertyId, info)
    local lines = {
        ('Sticker price %s. The bank pays **%s%%** = **%s**.'):format(fmt(info.price), tostring(info.pct), fmt(info.payout)),
    }
    if info.loan then
        lines[#lines + 1] = info.loan .. '.'
        if info.net >= 0 then
            lines[#lines + 1] = ('The loan is paid off from the sale and **%s** goes to your bank.'):format(fmt(info.net))
        else
            lines[#lines + 1] = ('The sale does not cover the loan. You must pay the **%s** difference from your cash or bank.'):format(fmt(-info.net))
        end
    else
        lines[#lines + 1] = 'There is no loan, so you keep the whole amount.'
    end
    lines[#lines + 1] = 'All furniture is removed and the property goes back on the market. Empty your stash and garage first. This cannot be undone.'
    local alert = lib.alertDialog({
        header = ('Sell %s to the bank?'):format(info.name),
        content = table.concat(lines, '\n\n'),
        centered = true,
        cancel = true,
        labels = { confirm = 'Sell it', cancel = 'Cancel' },
    })
    if alert == 'confirm' then
        TriggerServerEvent('fp_finance:server:sellPropertyBank', propertyId)
    end
end

local function offerToPlayer(propertyId, info)
    local nearby = lib.callback.await('fp_finance:server:propNearby', false)
    if not nearby or #nearby == 0 then
        notify('Nobody is close enough. Stand next to the person.', 'error')
        return
    end
    local input = lib.inputDialog(('Hand over %s'):format(info.name), {
        { type = 'select', label = 'Nearby person', options = nearby, required = true },
        { type = 'number', label = 'Price they pay you ($0 = free transfer)', default = 0, min = 0, required = true },
        { type = 'checkbox', label = info.loan and ('I understand my loan (%s) moves to them'):format(info.loan) or 'I understand this gives them the property', required = true },
    })
    if not input or not input[3] then return end
    TriggerServerEvent('fp_finance:server:offerPropertyTransfer', propertyId, input[1], input[2] or 0)
end

exports('PropertyOwnerMenu', function(propertyId, propertyName)
    local info = lib.callback.await('fp_finance:server:propSaleInfo', false, propertyId)
    if not info or not info.ok then
        notify((info and info.reason) or 'You cannot sell this property.', 'error')
        return
    end
    local options = {
        {
            title = 'Sell to the bank',
            description = ('The bank pays %s%% (%s)%s'):format(tostring(info.pct), fmt(info.payout), info.loan and (' minus your loan. ' .. info.loan) or ''),
            icon = 'building-columns',
            onSelect = function() sellToBank(propertyId, info) end,
        },
    }
    if info.canPlayerSale then
        options[#options + 1] = {
            title = 'Sell / transfer to a nearby player',
            description = info.loan and ('Your loan moves to them. ' .. info.loan) or 'They must accept. Set any price, or $0 to gift it.',
            icon = 'handshake',
            onSelect = function() offerToPlayer(propertyId, info) end,
        }
    end
    lib.registerContext({
        id = 'fp_finance_property_owner',
        title = propertyName or info.name,
        options = options,
    })
    lib.showContext('fp_finance_property_owner')
end)

RegisterNetEvent('fp_finance:client:propOffer', function(offerId, text)
    local alert = lib.alertDialog({
        header = 'Property offer',
        content = text,
        centered = true,
        cancel = true,
        labels = { confirm = 'Accept', cancel = 'Decline' },
    })
    TriggerServerEvent('fp_finance:server:propOfferReply', offerId, alert == 'confirm')
end)
