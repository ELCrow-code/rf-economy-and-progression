-- FiveM Project: wine buyer for the vineyard job (client)
local cfg = Config.Wine

local function sell(item, label)
    local ok, count, total = lib.callback.await('fp_jobs:wine:sell', false, item)
    if ok then
        exports.qbx_core:Notify(('Sold %d %s for $%d.'):format(count, label, total), 'success')
    elseif count then
        exports.qbx_core:Notify(count, 'error')
    end
end

FpPedPoint('wine_buyer', cfg.buyerModel, cfg.buyerPed, {
    {
        name = 'fp_wine_sell',
        icon = 'fas fa-wine-bottle',
        label = ('Sell all wine ($%d-%d each)'):format(cfg.prices.wine.min, cfg.prices.wine.max),
        distance = 2.5,
        items = 'wine',
        onSelect = function() sell('wine', 'wine') end,
    },
    {
        name = 'fp_wine_sell_juice',
        icon = 'fas fa-glass-water',
        label = ('Sell all grape juice ($%d-%d each)'):format(cfg.prices.grapejuice.min, cfg.prices.grapejuice.max),
        distance = 2.5,
        items = 'grapejuice',
        onSelect = function() sell('grapejuice', 'grape juice') end,
    },
}, 'WORLD_HUMAN_CLIPBOARD')

CreateThread(function()
    FpBlip(cfg.buyerPed, 93, 27, 'Wine Buyer')
end)
