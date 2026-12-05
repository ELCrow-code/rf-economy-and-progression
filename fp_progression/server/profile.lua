--[[
    fp_progression - profile for the /progress menu + admin commands (server side)
]]

-- Ask another resource for a list of things that unlock at levels.
-- It must return a list like { { level = 3, label = 'Steady Hands', desc = '...' }, ... }.
-- If that resource is not running we just skip it.
local function unlocksFrom(resource, track)
    if GetResourceState(resource) ~= 'started' then return {} end
    local ok, list = pcall(function() return exports[resource]:GetUnlocks(track) end)
    if ok and type(list) == 'table' then return list end
    return {}
end

local function buildTrack(src, track)
    local def = Config.Tracks[track]
    local level, xp, percent, loaded = FP.getLevel(src, track)
    local maxLevel = FP.maxLevel(track)
    local _, into, needed = FP.levelFromXP(track, xp)

    -- everything that unlocks on this track, in one list
    local unlocks = {}

    for _, item in ipairs(unlocksFrom('fp_perks', track)) do
        unlocks[#unlocks + 1] = { level = item.level, kind = 'perk', label = item.label, desc = item.desc }
    end
    for _, item in ipairs(unlocksFrom('fp_blackmarket_tiers', track)) do
        unlocks[#unlocks + 1] = { level = item.level, kind = 'market', label = item.label, desc = item.desc }
    end
    local citizenid = FP.getCitizenId(src)
    local claims = citizenid and FP.loadClaims(citizenid) or {}
    local rewards = Config.Rewards[track] or {}
    for rewardLevel, reward in pairs(rewards) do
        unlocks[#unlocks + 1] = {
            level = rewardLevel, kind = 'reward', label = 'Reward: ' .. (reward.label or 'gift'),
            claimed = claims[track .. ':' .. rewardLevel] == true,
        }
    end
    for titleLevel, title in pairs(def.titles or {}) do
        if titleLevel > 1 then
            unlocks[#unlocks + 1] = { level = titleLevel, kind = 'title', label = ('Title: %s'):format(title) }
        end
    end

    table.sort(unlocks, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return (a.label or '') < (b.label or '')
    end)

    -- next thing coming up
    local nextUnlock
    for _, item in ipairs(unlocks) do
        if item.level > level then
            nextUnlock = item
            break
        end
    end

    return {
        track = track,
        label = def.label,
        icon = def.icon,
        color = def.color,
        blurb = def.blurb,
        level = level,
        maxLevel = maxLevel,
        xp = xp,
        into = into,
        needed = needed,        -- nil when maxed
        percent = percent,
        title = FP.titleFor(track, level),
        loaded = loaded,
        unlocks = unlocks,
        nextUnlock = nextUnlock,
    }
end

lib.callback.register('fp_progression:getProfile', function(src)
    local tracks = {}
    for _, track in ipairs(Config.TrackOrder) do
        tracks[#tracks + 1] = buildTrack(src, track)
    end

    -- Read-only look at the other ladders on the server (skipped if the script is off)
    local others = {}
    if GetResourceState('XS-Boosting') == 'started' then
        local ok, rep = pcall(function() return exports['XS-Boosting']:GetRep(src) end)
        if ok and rep then others[#others + 1] = { label = 'Boosting rep', value = tostring(rep) } end
    end
    if GetResourceState('nek_chopshop') == 'started' then
        local citizenid = FP.getCitizenId(src)
        if citizenid then
            local ok, rep = pcall(function() return exports.nek_chopshop:GetReputation(citizenid) end)
            if ok and type(rep) == 'table' then
                others[#others + 1] = { label = 'Chop shop rep', value = ('Level %s (%s XP)'):format(rep.level or 0, rep.xp or 0) }
            end
        end
    end

    return { server = Config.ServerName, tracks = tracks, others = others }
end)

---------------------------------------------------------------------------
-- Admin commands
---------------------------------------------------------------------------
-- Run from the server console (no slash) or in game with the ace permission.
--   progressinfo <id>                     show a player's levels
--   progressgive <id> <track> <xp>        add XP (ignores the hourly cap)
--   progressset  <id> <track> <level>     jump a track to a level (for testing; no rewards are paid)

local function isAdmin(src)
    if src == 0 then return true end -- server console
    return IsPlayerAceAllowed(src, Config.AdminAce)
end

local function reply(src, text)
    if src == 0 then
        print('[fp_progression] ' .. text)
    else
        FP.notify(src, text, 'inform', 7000)
    end
end

if Config.AdminCommands then
    RegisterCommand('progressinfo', function(src, args)
        if not isAdmin(src) then return end
        local target = tonumber(args[1])
        if not target or not FP.getPlayer(target) then return reply(src, 'Usage: progressinfo <player id>') end
        local parts = {}
        for _, track in ipairs(Config.TrackOrder) do
            local level, xp = FP.getLevel(target, track)
            parts[#parts + 1] = ('%s L%d (%d XP)'):format(Config.Tracks[track].label, level, xp)
        end
        reply(src, ('Player %d: %s'):format(target, table.concat(parts, ', ')))
    end, false)

    RegisterCommand('progressgive', function(src, args)
        if not isAdmin(src) then return end
        local target, track, amount = tonumber(args[1]), FP.normalizeTrack(args[2]), tonumber(args[3])
        if not target or not track or not amount or amount <= 0 or not FP.getPlayer(target) then
            return reply(src, 'Usage: progressgive <player id> <wheelman|outdoors|hustler|lawman> <xp>')
        end
        local given = FP.AddXP(target, track, amount, 'admin ' .. tostring(src), true)
        reply(src, ('Gave %d %s XP to player %d.'):format(given, track, target))
    end, false)

    RegisterCommand('progressset', function(src, args)
        if not isAdmin(src) then return end
        local target, track, level = tonumber(args[1]), FP.normalizeTrack(args[2]), tonumber(args[3])
        if not target or not track or not level or not FP.getPlayer(target) then
            return reply(src, 'Usage: progressset <player id> <wheelman|outdoors|hustler|lawman> <level 1-' .. (track and FP.maxLevel(track) or 15) .. '>')
        end
        level = math.max(1, math.min(math.floor(level), FP.maxLevel(track)))

        -- Mark the rewards up to that level as already received, so test levels do not pay out.
        local citizenid = FP.getCitizenId(target)
        if citizenid then
            local claims = FP.loadClaims(citizenid)
            for rewardLevel in pairs(Config.Rewards[track] or {}) do
                if rewardLevel <= level then
                    MySQL.update.await('INSERT IGNORE INTO `fp_progression_claims` (`citizenid`, `track`, `level`) VALUES (?, ?, ?)', { citizenid, track, rewardLevel })
                    claims[track .. ':' .. rewardLevel] = true
                end
            end
        end

        exports['sd-levels']:SetPlayerXP(target, track, FP.xpForLevel(track, level))
        reply(src, ('Set player %d %s to level %d.'):format(target, track, level))
    end, false)
end
