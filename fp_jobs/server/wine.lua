-- FiveM Project: wine buyer for the vineyard job (server). Anyone can sell; vineyard workers make the wine.
local cfg = Config.Wine
local last = {}

lib.callback.register('fp_jobs:wine:sell', function(src, item)
    local price = cfg.prices[item]
    if not price then return false end
    local player = exports.qbx_core:GetPlayer(src)
    if not player then return false end
    local ped = GetPlayerPed(src)
    if #(GetEntityCoords(ped) - cfg.buyerPed.xyz) > 5.0 then return false, 'Get closer to the buyer.' end
    local now = os.time()
    if last[src] and now - last[src] < 3 then return false end
    last[src] = now
    local count = exports.ox_inventory:GetItemCount(src, item)
    if count < 1 then return false, 'You have none to sell.' end
    if not exports.ox_inventory:RemoveItem(src, item, count) then return false end
    local total = 0
    for _ = 1, count do total = total + math.random(price.min, price.max) end
    player.Functions.AddMoney('cash', total, 'vineyard-sale')
    return true, count, total
end)

AddEventHandler('playerDropped', function() last[source] = nil end)
