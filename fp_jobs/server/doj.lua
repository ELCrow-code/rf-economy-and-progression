-- FiveM Project: judge / lawyer tools (server). Light on purpose: duty, lawyer pass, inmate list, bail, judge sentence/release.
-- Jail is xt-prison: jail time is in minutes, stored in the player state bag "jailTime".
local cfg = Config.Law
local LAW_JOBS = { judge = true, lawyer = true }
local passCooldown = {}

local function getPlayer(src) return exports.qbx_core:GetPlayer(src) end

local function lawJob(src, needDuty)
    local player = getPlayer(src)
    if not player then return end
    local job = player.PlayerData.job
    if not LAW_JOBS[job.name] then return end
    if needDuty and not job.onduty then return end
    return job.name, player
end

local function charName(player)
    local c = player.PlayerData.charinfo
    return ('%s %s'):format(c.firstname, c.lastname)
end

local function jailMinutes(src)
    local state = Player(src).state
    return state and tonumber(state.jailTime) or 0
end

local function bailFor(minutes)
    return math.max(cfg.minBail, minutes * cfg.bailPerMinute)
end

local function release(target)
    if GetResourceState('xt-prison') ~= 'started' then return false end
    local ok = lib.callback.await('xt-prison:client:exitJail', target, true)
    return ok and true or false
end

lib.callback.register('fp_jobs:law:pass', function(src)
    local jobName = lawJob(src, true)
    if not jobName then return false, 'Clock in as a lawyer or judge first.' end
    if exports.ox_inventory:GetItemCount(src, 'lawyerpass') > 0 then return false, 'You already have a pass.' end
    local now = os.time()
    if passCooldown[src] and now - passCooldown[src] < 60 then return false, 'Wait a minute.' end
    passCooldown[src] = now
    exports.qbx_idcard:CreateMetaLicense(src, 'lawyerpass')
    return true
end)

lib.callback.register('fp_jobs:law:inmates', function(src)
    if not lawJob(src, true) then return false end
    local list = {}
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        local minutes = jailMinutes(id)
        local player = minutes > 0 and getPlayer(id)
        if player then
            list[#list + 1] = { id = id, name = charName(player), minutes = minutes, bail = bailFor(minutes) }
        end
    end
    table.sort(list, function(a, b) return a.minutes > b.minutes end)
    return list
end)

-- lawyer (or judge) offers bail to an inmate; the inmate pays from their bank and is released
lib.addCommand('postbail', {
    help = 'Lawyer/judge: offer bail to a jailed player (they pay, you earn a fee)',
    params = { { name = 'id', type = 'playerId', help = 'Inmate server ID' } },
}, function(src, args)
    local jobName, lawyer = lawJob(src, true)
    if not jobName then return exports.qbx_core:Notify(src, 'Clock in as a lawyer or judge first.', 'error') end
    local target = args.id
    if target == src then return exports.qbx_core:Notify(src, 'You cannot bail yourself out.', 'error') end
    local inmate = getPlayer(target)
    local minutes = jailMinutes(target)
    if not inmate or minutes <= 0 then return exports.qbx_core:Notify(src, 'That person is not in jail.', 'error') end
    local bail = bailFor(minutes)
    exports.qbx_core:Notify(src, ('Bail offer of $%d sent to %s.'):format(bail, charName(inmate)), 'inform')
    local accepted = lib.callback.await('fp_jobs:law:bailOffer', target, charName(lawyer), bail, minutes)
    if not accepted then return exports.qbx_core:Notify(src, 'They turned the bail offer down.', 'error') end
    if jailMinutes(target) <= 0 then return end
    if not inmate.Functions.RemoveMoney('bank', bail, 'bail-posted') then
        exports.qbx_core:Notify(target, ('You need $%d in the bank for bail.'):format(bail), 'error')
        return exports.qbx_core:Notify(src, 'They cannot afford the bail.', 'error')
    end
    if not release(target) then
        inmate.Functions.AddMoney('bank', bail, 'bail-refund')
        return exports.qbx_core:Notify(src, 'The jail would not release them; bail refunded.', 'error')
    end
    local fee = math.floor(bail * cfg.lawyerFeePercent / 100)
    lawyer.Functions.AddMoney('bank', fee, 'bail-fee')
    exports.qbx_core:Notify(src, ('Bail posted. You earned a $%d fee.'):format(fee), 'success')
    exports.qbx_core:Notify(target, 'Bail posted. You are free to go.', 'success')
end)

-- judge: change an inmate's remaining time
lib.addCommand('sentence', {
    help = 'Judge: set a jailed player\'s remaining time in minutes',
    params = {
        { name = 'id', type = 'playerId', help = 'Inmate server ID' },
        { name = 'minutes', type = 'number', help = 'New remaining minutes (1-120)' },
    },
}, function(src, args)
    local jobName = lawJob(src, true)
    if jobName ~= 'judge' then return exports.qbx_core:Notify(src, 'Only an on-duty judge can do that.', 'error') end
    local minutes = math.floor(tonumber(args.minutes) or 0)
    if minutes < 1 or minutes > 120 then return exports.qbx_core:Notify(src, 'Use 1 to 120 minutes.', 'error') end
    if jailMinutes(args.id) <= 0 then return exports.qbx_core:Notify(src, 'That person is not in jail.', 'error') end
    exports['xt-prison']:SetJailTime(args.id, minutes)
    exports.qbx_core:Notify(src, ('Sentence set to %d minutes.'):format(minutes), 'success')
    exports.qbx_core:Notify(args.id, ('A judge set your remaining sentence to %d minutes.'):format(minutes), 'inform')
end)

-- judge: release an inmate
lib.addCommand('release', {
    help = 'Judge: release a jailed player',
    params = { { name = 'id', type = 'playerId', help = 'Inmate server ID' } },
}, function(src, args)
    local jobName = lawJob(src, true)
    if jobName ~= 'judge' then return exports.qbx_core:Notify(src, 'Only an on-duty judge can do that.', 'error') end
    if jailMinutes(args.id) <= 0 then return exports.qbx_core:Notify(src, 'That person is not in jail.', 'error') end
    if release(args.id) then
        exports.qbx_core:Notify(src, 'Released.', 'success')
    else
        exports.qbx_core:Notify(src, 'The jail would not release them.', 'error')
    end
end)

AddEventHandler('playerDropped', function() passCooldown[source] = nil end)
