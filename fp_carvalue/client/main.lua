-- FiveM Project 2026-12-04: Police Fleet desk menu and forfeiture list.

local function money(n) return '$' .. lib.math.groupdigits(math.floor(tonumber(n) or 0)) end

local GRADE_NAMES = { [0] = 'Recruit', 'Officer', 'Sergeant', 'Lieutenant', 'Chief' }

local openFleet

local function result(ok, msg)
    exports.qbx_core:Notify(msg or (ok and 'Done.' or 'Failed.'), ok and 'success' or 'error', 9000)
end

openFleet = function(stationId)
    local data = lib.callback.await('fp_carvalue:fleet:open', false, stationId)
    if not data or not data.ok then
        return exports.qbx_core:Notify(data and data.reason or 'The fleet desk is unavailable.', 'error')
    end

    local buyOptions = {}
    for _, v in ipairs(data.catalog) do
        buyOptions[#buyOptions + 1] = {
            title = ('%s  -  %s'):format(v.label, money(v.price)),
            -- FiveM Project 2026-12-04 (policecars): every car shows its price and the rank it needs
            description = ('Price %s | Rank: %s or higher%s | %s'):format(
                money(v.price),
                GRADE_NAMES[v.minGrade] or ('grade ' .. v.minGrade),
                v.unavailable and ' | NOT AVAILABLE: needs a newer GTA game build' or (v.locked and ' | Your rank is too low' or ' | You can buy this'),
                v.model),
            icon = v.model == 'policeb' and 'motorcycle' or 'car',
            disabled = v.locked or v.unavailable,
            onSelect = function()
                local ok = lib.alertDialog({
                    header = 'Buy ' .. v.label,
                    content = ('Pay %s (cash first, then bank). The car is yours, stored in the Police garage at the Mission Row back lot, and only usable while you are on duty. You own it personally: look after it. If a player steals it, it is gone (no replacement, no insurance).'):format(money(v.price)),
                    centered = true,
                    cancel = true,
                })
                if ok ~= 'confirm' then return end
                result(lib.callback.await('fp_carvalue:fleet:buy', false, stationId, v.model))
            end,
        }
    end
    lib.registerContext({ id = 'fp_fleet_buy', title = 'Police Fleet - buy', menu = 'fp_fleet_main', options = buyOptions })

    local ownedOptions = {}
    for _, car in ipairs(data.owned) do
        local stateText = car.state == 1 and 'In garage' or (car.state == 0 and 'Out' or 'Impounded')
        ownedOptions[#ownedOptions + 1] = {
            title = ('%s (%s)'):format(car.label, car.plate),
            description = ('%s | sell-back value %s%s'):format(stateText, money(car.value), car.block and (' | ' .. car.block) or ''),
            icon = 'car-side',
            disabled = not data.sellBack or car.block ~= nil or car.state ~= 1,
            onSelect = function()
                local ok = lib.alertDialog({
                    header = 'Sell back ' .. car.label,
                    content = ('The department buys %s back for %s (to your bank). This cannot be undone.'):format(car.plate, money(car.value)),
                    centered = true,
                    cancel = true,
                })
                if ok ~= 'confirm' then return end
                result(lib.callback.await('fp_carvalue:fleet:sellBack', false, stationId, car.id))
            end,
        }
    end
    if #ownedOptions == 0 then
        ownedOptions[1] = { title = 'You do not own a police car yet', disabled = true }
    end
    lib.registerContext({ id = 'fp_fleet_owned', title = 'Police Fleet - my cars', menu = 'fp_fleet_main', options = ownedOptions })

    lib.registerContext({
        id = 'fp_fleet_main',
        title = 'Police Fleet desk',
        options = {
            { title = 'Buy a police car', description = 'Rank-gated department lineup at catalog price', icon = 'cart-shopping', menu = 'fp_fleet_buy' },
            { title = 'My police cars', description = 'Take them out at the Police garage (back lot) while on duty', icon = 'warehouse', menu = 'fp_fleet_owned' },
        },
    })
    lib.showContext('fp_fleet_main')
end

AddEventHandler('fp_carvalue:client:openFleet', function(stationId)
    openFleet(stationId)
end)

RegisterNetEvent('fp_carvalue:client:forfeitures', function(rows)
    local options = {}
    for _, r in ipairs(rows or {}) do
        local extra = ''
        if r.appeal_left and (r.status == 'seized') then
            extra = (' | appeal window %dh left'):format(math.ceil(r.appeal_left / 3600))
        end
        options[#options + 1] = {
            title = ('#%d %s - %s [%s]'):format(r.id, r.plate, r.label or r.model or '?', r.status),
            description = ('Owner %s | report %s | by %s%s | value %s%s'):format(
                r.owner_name or '?', tostring(r.report_id), r.requested_by_name or '?',
                r.confirmed_by_name and (', confirmed ' .. r.confirmed_by_name) or '',
                money(r.value_at_seizure), extra),
            icon = 'gavel',
        }
    end
    if #options == 0 then options[1] = { title = 'No open forfeitures', disabled = true } end
    lib.registerContext({ id = 'fp_forfeitures', title = 'Vehicle forfeitures', options = options })
    lib.showContext('fp_forfeitures')
end)
