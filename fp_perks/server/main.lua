--[[
    fp_perks - server side
    ======================

    Works out which perks each player has from their fp_progression levels, tells their
    game (the client file) to apply them, and sets their ox_inventory carry weight.

    Exports:
        exports.fp_perks:GetUnlocks('WHEELMAN')  -> { { level, label, desc }, ... }   (used by /progress)
        exports.fp_perks:GetEffective(src)       -> { stats = {...}, sprint = 1.0, swim = 1.0, carry = grams }
]]

local TRACKS = { 'WHEELMAN', 'OUTDOORS', 'HUSTLER', 'LAWMAN' }

local carryApplied = {}   -- [src] = extra grams we already gave them
local lastPush = {}       -- [src] = os.time() of the last push (throttle)

local function debugPrint(...)
    if Config.Debug then print('^5[fp_perks]^7', ...) end
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

-- FiveM Project: turn dynyx-gym workout scores into GTA stats, and combine
-- them with perk values so neither overwrites the other.
local function gymSkillPoints(src)
    if GetResourceState('dynyx-gym') ~= 'started' then return 0, 0 end
    local ok, skills = pcall(function()
        return exports['dynyx-gym']:GetGymSkills(src)
    end)
    if not ok or type(skills) ~= 'table' then return 0, 0 end
    return tonumber(skills.Stamina) or 0, tonumber(skills.Strength) or 0
end

local function mapGymStat(points)
    local cfg = Config.Gym or {}
    local scale = cfg.PointScale or 1.0
    local cap = cfg.MappedMax or 60
    return clamp(math.floor((tonumber(points) or 0) * scale), 0, cap)
end

local function combineStat(perkValue, gymPoints)
    local mapped = mapGymStat(gymPoints)
    local cfg = Config.Gym or {}
    local bonusScale = cfg.PerkBonusScale or 0.5
    local bonusMax = cfg.PerkBonusMax or 30
    local combinedMax = cfg.CombinedMax or 100
    local bonus = clamp(math.floor(mapped * bonusScale), 0, bonusMax)
    return clamp(math.max((perkValue or 0) + bonus, mapped), 0, combinedMax)
end

---------------------------------------------------------------------------
-- Which perks does this player have?
---------------------------------------------------------------------------

local function getLevel(src, track)
    local ok, level, _, _, loaded = pcall(function()
        return exports.fp_progression:GetLevel(src, track)
    end)
    if not ok then return 1, false end
    return level or 1, loaded == true
end

local function computeEffective(src)
    local result = { stats = {}, sprint = 1.0, swim = 1.0, carry = 0 }
    local allLoaded = true

    for _, track in ipairs(TRACKS) do
        local level, loaded = getLevel(src, track)
        if not loaded then allLoaded = false end

        local carryThisTrack = 0
        for _, perk in ipairs(Config.Perks[track] or {}) do
            if perk.level <= level then
                for statName, value in pairs(perk.stats or {}) do
                    -- the highest value wins (a later perk replaces an earlier one)
                    result.stats[statName] = math.max(result.stats[statName] or 0, clamp(value, 0, 100))
                end
                if perk.sprint then result.sprint = math.max(result.sprint, perk.sprint) end
                if perk.swim then result.swim = math.max(result.swim, perk.swim) end
                if perk.carry then carryThisTrack = math.max(carryThisTrack, perk.carry) end
            end
        end
        result.carry = result.carry + carryThisTrack
    end

    -- FiveM Project: fold gym stamina / strength into the same stats the
    -- client will apply, so a later perk refresh cannot wipe gym gains
    -- and a gym update cannot wipe Outdoors / Lawman perks.
    local gymStamina, gymStrength = gymSkillPoints(src)
    local perkStamina = result.stats.MP0_STAMINA or 0
    local perkStrength = result.stats.MP0_STRENGTH or 0
    if perkStamina > 0 or gymStamina > 0 then
        result.stats.MP0_STAMINA = combineStat(perkStamina, gymStamina)
    end
    if perkStrength > 0 or gymStrength > 0 then
        result.stats.MP0_STRENGTH = combineStat(perkStrength, gymStrength)
    end

    result.sprint = math.min(result.sprint, Config.Limits.sprintMax)
    result.swim = math.min(result.swim, Config.Limits.swimMax)
    result.carry = math.min(result.carry, Config.Limits.carryMax)
    return result, allLoaded
end

---------------------------------------------------------------------------
-- Applying them
---------------------------------------------------------------------------

local function applyCarryWeight(src, extra)
    if (carryApplied[src] or 0) == extra then return end
    -- Never touch a player who has no bonus and never had one: leave ox_inventory alone.
    if extra == 0 and not carryApplied[src] then return end

    local ok = pcall(function()
        exports.ox_inventory:SetMaxWeight(src, Config.BaseCarryWeight + extra)
    end)
    if ok then
        carryApplied[src] = extra
        debugPrint(('carry weight for %s is now base + %d g'):format(src, extra))
    end
end

local function push(src)
    if not Config.Enabled or not GetPlayerName(src) then return end
    local effective = computeEffective(src)
    TriggerClientEvent('fp_perks:client:apply', src, effective)
    applyCarryWeight(src, effective.carry)
end

-- After logging in, XP and the inventory need a few seconds before perks can be applied.
local function pushWhenReady(src)
    CreateThread(function()
        for _ = 1, 40 do
            Wait(1500)
            if not GetPlayerName(src) then return end
            local _, allLoaded = computeEffective(src)
            if allLoaded then
                Wait(1500) -- let ox_inventory finish building the inventory too
                push(src)
                return
            end
        end
    end)
end

AddEventHandler('fp_progression:levelChanged', function(src, track, newLevel, oldLevel)
    if not Config.Enabled then return end
    push(src)

    -- Tell them if they just unlocked a perk
    if newLevel > oldLevel then
        for _, perk in ipairs(Config.Perks[track] or {}) do
            if perk.level > oldLevel and perk.level <= newLevel then
                TriggerClientEvent('ox_lib:notify', src, {
                    title = 'Rank & File - Perk unlocked',
                    description = ('%s: %s'):format(perk.label, perk.desc or ''),
                    type = 'success',
                    duration = 9000,
                    icon = 'bolt',
                })
            end
        end
    end
end)

AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
    local src = player and player.PlayerData and player.PlayerData.source
    if src then pushWhenReady(src) end
end)

-- The client asks again if only the client side restarted
RegisterNetEvent('fp_perks:server:request', function()
    local src = source
    local now = os.time()
    if lastPush[src] and now - lastPush[src] < 5 then return end
    lastPush[src] = now
    pushWhenReady(src)
end)

AddEventHandler('playerDropped', function()
    local src = source
    carryApplied[src] = nil
    lastPush[src] = nil
end)

AddEventHandler('onResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    CreateThread(function()
        Wait(5000)
        for _, playerId in ipairs(GetPlayers()) do
            pushWhenReady(tonumber(playerId))
        end
    end)
end)

---------------------------------------------------------------------------
-- Exports
---------------------------------------------------------------------------

exports('GetUnlocks', function(track)
    local out = {}
    for _, perk in ipairs(Config.Perks[tostring(track):upper()] or {}) do
        out[#out + 1] = { level = perk.level, label = perk.label, desc = perk.desc }
    end
    return out
end)

exports('GetEffective', function(src)
    return (computeEffective(src))
end)

-- FiveM Project: called by dynyx-gym after a workout so gym gains apply
-- immediately and are merged with the current perk values.
exports('Refresh', function(src)
    src = tonumber(src)
    if src then push(src) end
end)
