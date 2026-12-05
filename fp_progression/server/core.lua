--[[
    fp_progression - core (server side)
    ===================================

    This file decides who gets how much XP, and enforces the anti-farm limits.
    The XP itself is stored by sd-levels (one row per character).

    Other scripts use these exports (all server side):

        exports.fp_progression:Award(src, 'activity_name', opts)
            Give XP for a named activity from config.lua. Cooldowns, soft caps and
            the hourly cap are applied. opts is optional:
                key    = 'fence'   picks xpByKey / keyMult in the config
                mult   = 1.5       extra multiplier
                racers = 4, place = 1   (races only)
                unique = 'abc'     this activity+unique value pays only once per character
            Returns the XP given (0 if nothing).

        exports.fp_progression:AddXP(src, 'WHEELMAN', 25, 'reason', ignoreCaps)
            Give a plain amount of XP in one track (hourly cap still applies unless ignoreCaps).

        exports.fp_progression:GetLevel(src, 'WHEELMAN')   -> level, xp, percentIntoLevel, loaded
        exports.fp_progression:GetXP(src, 'WHEELMAN')      -> xp
        exports.fp_progression:HasLevel(src, 'HUSTLER', 5) -> true / false
        exports.fp_progression:GetAllLevels(src)           -> { WHEELMAN = {level=, xp=, percent=}, ... }
        exports.fp_progression:GetTitle(src, 'WHEELMAN')   -> 'Getaway Driver'
        exports.fp_progression:GetTracks()                 -> { 'WHEELMAN', ... }
        exports.fp_progression:GetCurve(track)             -> { 100, 160, ... } (XP needed per level)

    Events other resources can listen to (server side):
        fp_progression:levelChanged  (src, track, newLevel, oldLevel)   any change, up or down
        fp_progression:levelUp       (src, track, newLevel, oldLevel)   only going up
]]

local SD_LEVELS = 'sd-levels'

local curves = {}          -- [TRACK] = { xpPerLevel list }

-- per character memory (cleared when they leave, except what is noted)
local cooldowns   = {}     -- [citizenid][activity] = os.time() when it can pay again
local softCounts  = {}     -- [citizenid][activity] = { since = t, count = n }
local hourly      = {}     -- [citizenid][track]    = { since = t, xp = n, told = bool }
local uniqueSeen  = {}     -- [citizenid]['activity:key'] = os.time()
local pendingToast = {}    -- [src][track] = xp waiting to be shown

local function debugPrint(...)
    if Config.Debug then
        print('^5[fp_progression]^7', ...)
    end
end

---------------------------------------------------------------------------
-- Level curve (read from sd-levels/levels.lua so there is one place to edit)
---------------------------------------------------------------------------

local function loadCurves()
    local text = LoadResourceFile(SD_LEVELS, 'levels.lua')
    local ok, data = false, nil
    if text then
        local chunk = load(text, '@' .. SD_LEVELS .. '/levels.lua')
        if chunk then
            ok, data = pcall(chunk)
        end
    end

    if not ok or type(data) ~= 'table' then
        print('^1[fp_progression] Could not read sd-levels/levels.lua. Is sd-levels installed?^7')
        data = {}
    end

    for _, track in ipairs(Config.TrackOrder) do
        local def = data[track]
        if def and type(def.xpPerLevel) == 'table' and #def.xpPerLevel > 0 then
            curves[track] = def.xpPerLevel
        else
            print(('^1[fp_progression] Track %s is missing from sd-levels/levels.lua^7'):format(track))
            curves[track] = { 100 } -- safe fallback so nothing errors
        end
    end
end

local function normalizeTrack(track)
    if type(track) ~= 'string' then return nil end
    track = track:upper()
    if Config.Tracks[track] then return track end
    return nil
end

---Work out level information from a total XP number.
---Same rule sd-levels uses: you are level N while XP is below the sum of the first N entries.
---@return number level
---@return number xpIntoLevel
---@return number|nil xpNeeded   nil when the track is maxed
local function levelFromXP(track, xp)
    local list = curves[track] or { 100 }
    local total = 0
    for level, needed in ipairs(list) do
        if xp < total + needed then
            return level, xp - total, needed
        end
        total = total + needed
    end
    return #list, 0, nil
end

local function maxLevel(track)
    return #(curves[track] or { 100 })
end

---XP at which a level starts.
local function xpForLevel(track, level)
    local list = curves[track] or { 100 }
    local total = 0
    for i = 1, math.min(level - 1, #list) do
        total = total + list[i]
    end
    return total
end

---------------------------------------------------------------------------
-- Player helpers
---------------------------------------------------------------------------

local function getPlayer(src)
    src = tonumber(src)
    if not src or src < 1 then return nil end
    return exports.qbx_core:GetPlayer(src)
end

local function getCitizenId(src)
    local player = getPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid or nil
end

local function sdLoaded(src)
    local ok, loaded = pcall(function() return exports[SD_LEVELS]:IsPlayerLoaded(src) end)
    return ok and loaded == true
end

local function getXP(src, track)
    local ok, xp = pcall(function() return exports[SD_LEVELS]:GetPlayerXP(src, track) end)
    return ok and tonumber(xp) or 0
end

---@return number level
---@return number xp
---@return number percent   0-100 progress inside the current level (100 when maxed)
---@return boolean loaded   false if sd-levels has not read this player yet (level shows as 1)
local function getLevel(src, track)
    track = normalizeTrack(track)
    if not track then return 1, 0, 0, false end
    local xp = getXP(src, track)
    local level, into, needed = levelFromXP(track, xp)
    local percent = needed and math.floor((into / needed) * 100) or 100
    return level, xp, percent, sdLoaded(src)
end

local function titleFor(track, level)
    local def = Config.Tracks[track]
    if not def or not def.titles then return nil end
    local best, bestLevel = nil, -1
    for needLevel, title in pairs(def.titles) do
        if needLevel <= level and needLevel > bestLevel then
            best, bestLevel = title, needLevel
        end
    end
    return best
end

-- ox_lib shows the message on the player's screen (same thing lib.notify does on the server)
local function sendNotify(src, data)
    TriggerClientEvent('ox_lib:notify', src, data)
end

local function notify(src, description, nType, duration)
    sendNotify(src, {
        title = Config.ServerName,
        description = description,
        type = nType or 'inform',
        duration = duration or 5000,
    })
end

---------------------------------------------------------------------------
-- Rules: who can earn what
---------------------------------------------------------------------------

local function isAllowed(player, who)
    if who == 'any' or not who then return true end
    local job = player.PlayerData.job
    if who == 'leo' then
        return job ~= nil and job.type == 'leo' and job.onduty == true
    end
    if who == 'civilian' then
        return not (job and (job.type == 'leo' or job.type == 'ems'))
    end
    return false
end

---------------------------------------------------------------------------
-- Giving XP
---------------------------------------------------------------------------

local function queueToast(src, track, amount)
    if not Config.Notify.xp then return end
    pendingToast[src] = pendingToast[src] or {}
    pendingToast[src][track] = (pendingToast[src][track] or 0) + amount
end

-- One notification every few seconds instead of one per swing of a pickaxe.
CreateThread(function()
    while true do
        Wait(math.max(2, Config.Notify.xpEvery or 6) * 1000)
        for src, tracks in pairs(pendingToast) do
            local parts = {}
            for _, track in ipairs(Config.TrackOrder) do
                if tracks[track] and tracks[track] > 0 then
                    parts[#parts + 1] = ('+%d %s XP'):format(tracks[track], Config.Tracks[track].label)
                end
            end
            pendingToast[src] = nil
            if #parts > 0 and GetPlayerName(src) then
                sendNotify(src, {
                    title = Config.ServerName,
                    description = table.concat(parts, '   '),
                    type = 'inform',
                    duration = 2500,
                    icon = 'chart-line',
                })
            end
        end
    end
end)

---Take as much XP as the hourly cap allows.
---@return number allowed
local function applyHourlyCap(src, citizenid, track, amount)
    local cap = Config.HourlyCap and Config.HourlyCap[track]
    if not cap then return amount end

    local now = os.time()
    hourly[citizenid] = hourly[citizenid] or {}
    local window = hourly[citizenid][track]
    if not window or now - window.since >= 3600 then
        window = { since = now, xp = 0, told = false }
        hourly[citizenid][track] = window
    end

    local room = cap - window.xp
    if room <= 0 then
        if Config.Notify.capHit and not window.told then
            window.told = true
            local minutes = math.max(1, math.ceil((3600 - (now - window.since)) / 60))
            notify(src, ('You have hit the hourly %s XP limit. It resets in about %d min.'):format(Config.Tracks[track].label, minutes), 'warning', 7000)
        end
        return 0
    end

    local allowed = math.min(amount, room)
    window.xp = window.xp + allowed
    return allowed
end

---Give XP in one track.
---@param src number
---@param track string
---@param amount number
---@param reason? string
---@param ignoreCaps? boolean
---@return number given
local function AddXP(src, track, amount, reason, ignoreCaps)
    if not Config.Enabled then return 0 end
    track = normalizeTrack(track)
    amount = math.floor(tonumber(amount) or 0)
    if not track or amount <= 0 then return 0 end

    local player = getPlayer(src)
    if not player or not player.PlayerData then return 0 end
    local citizenid = player.PlayerData.citizenid
    if not citizenid then return 0 end

    local given = amount
    if not ignoreCaps then
        given = applyHourlyCap(src, citizenid, track, amount)
    end
    if given <= 0 then return 0 end

    local ok = pcall(function() exports[SD_LEVELS]:IncreasePlayerXP(src, track, given) end)
    if not ok then
        print('^1[fp_progression] sd-levels is not running, XP was not saved^7')
        return 0
    end

    debugPrint(('+%d %s XP for %s (%s)'):format(given, track, citizenid, reason or 'AddXP'))
    queueToast(src, track, given)
    return given
end

---Give XP for a named activity from config.lua.
---@param src number
---@param activity string
---@param opts? table
---@return number given
local function Award(src, activity, opts)
    if not Config.Enabled then return 0 end
    src = tonumber(src)
    if not src or src < 1 or type(activity) ~= 'string' then return 0 end
    opts = type(opts) == 'table' and opts or {}

    local def = Config.Activities[activity]
    -- A boosting tier we have no line for (a tier added later) falls back to the default boost line.
    if not def and activity:sub(1, 6) == 'boost_' then
        def = Config.Activities.boost_default
    end
    if not def then
        debugPrint('unknown activity', activity)
        return 0
    end

    local player = getPlayer(src)
    if not player or not player.PlayerData then return 0 end
    local citizenid = player.PlayerData.citizenid
    if not citizenid then return 0 end

    if not isAllowed(player, def.who) then
        debugPrint('not allowed', citizenid, activity)
        return 0
    end

    local now = os.time()

    -- "Once only" keys, for example one dispatch call.
    local uniqueName
    if opts.unique ~= nil and opts.unique ~= '' then
        uniqueName = activity .. ':' .. tostring(opts.unique)
        uniqueSeen[citizenid] = uniqueSeen[citizenid] or {}
        if uniqueSeen[citizenid][uniqueName] then
            debugPrint('unique already used', uniqueName)
            return 0
        end
    end

    -- Cooldown
    local wait = tonumber(def.cooldown) or 0
    if wait > 0 then
        cooldowns[citizenid] = cooldowns[citizenid] or {}
        if now < (cooldowns[citizenid][activity] or 0) then
            debugPrint('cooldown', citizenid, activity)
            return 0
        end
    end

    -- How much XP before limits
    local amount = tonumber(def.xp) or 0
    if opts.key ~= nil and def.xpByKey and def.xpByKey[opts.key] then
        amount = tonumber(def.xpByKey[opts.key]) or amount
    end
    if opts.key ~= nil and def.keyMult and def.keyMult[opts.key] then
        amount = amount * def.keyMult[opts.key]
    end
    if opts.mult then
        amount = amount * (tonumber(opts.mult) or 1)
    end
    if def.soloMult and tonumber(opts.racers) and tonumber(opts.racers) <= 1 then
        amount = amount * def.soloMult
    end
    if def.placeMult and tonumber(opts.place) and def.placeMult[tonumber(opts.place)] then
        amount = amount * def.placeMult[tonumber(opts.place)]
    end

    -- Soft cap: after "count" full awards in an hour, the rest pay less.
    local soft = def.soft
    local window
    if soft then
        softCounts[citizenid] = softCounts[citizenid] or {}
        window = softCounts[citizenid][activity]
        if not window or now - window.since >= 3600 then
            window = { since = now, count = 0 }
            softCounts[citizenid][activity] = window
        end
        if window.count >= (soft.count or 0) then
            amount = amount * (soft.mult or 0)
        end
    end

    amount = math.floor(amount + 0.5)
    if amount <= 0 then return 0 end

    local given = AddXP(src, def.track, amount, activity, false)
    if given <= 0 then return 0 end

    -- Only count the award once XP really went out (a capped player keeps their cooldown clean).
    if wait > 0 then cooldowns[citizenid][activity] = now + wait end
    if window then window.count = window.count + 1 end
    if uniqueName then uniqueSeen[citizenid][uniqueName] = now end
    return given
end

exports('AddXP', AddXP)
exports('Award', Award)

---------------------------------------------------------------------------
-- Read-only exports
---------------------------------------------------------------------------

exports('GetLevel', function(src, track)
    return getLevel(src, track)
end)

exports('GetXP', function(src, track)
    track = normalizeTrack(track)
    if not track then return 0 end
    return getXP(src, track)
end)

exports('HasLevel', function(src, track, level)
    local current = getLevel(src, track)
    return current >= (tonumber(level) or 1)
end)

exports('GetAllLevels', function(src)
    local out = {}
    for _, track in ipairs(Config.TrackOrder) do
        local level, xp, percent = getLevel(src, track)
        out[track] = { level = level, xp = xp, percent = percent }
    end
    return out
end)

exports('GetTitle', function(src, track)
    track = normalizeTrack(track)
    if not track then return nil end
    return titleFor(track, (getLevel(src, track)))
end)

exports('GetTracks', function()
    return Config.TrackOrder
end)

exports('GetCurve', function(track)
    track = normalizeTrack(track)
    return track and curves[track] or nil
end)

---------------------------------------------------------------------------
-- Level changes (sd-levels tells us whenever any XP number changes)
---------------------------------------------------------------------------

AddEventHandler('sd-levels:server:xpChanged', function(playerId, track, oldXP, newXP)
    track = normalizeTrack(track)
    if not track then return end

    local oldLevel = levelFromXP(track, tonumber(oldXP) or 0)
    local newLevel = levelFromXP(track, tonumber(newXP) or 0)
    if newLevel == oldLevel then return end

    TriggerEvent('fp_progression:levelChanged', playerId, track, newLevel, oldLevel)

    if newLevel > oldLevel then
        TriggerEvent('fp_progression:levelUp', playerId, track, newLevel, oldLevel)
        if Config.Notify.levelUp then
            local title = titleFor(track, newLevel)
            local text = ('%s level %d!'):format(Config.Tracks[track].label, newLevel)
            if title and titleFor(track, oldLevel) ~= title then
                text = text .. (' You are now a "%s".'):format(title)
            end
            sendNotify(playerId, {
                title = Config.ServerName .. ' - Level up',
                description = text,
                type = 'success',
                duration = 8000,
                icon = Config.Tracks[track].icon,
            })
        end
    end
end)

---------------------------------------------------------------------------
-- Tidy up
---------------------------------------------------------------------------

AddEventHandler('playerDropped', function()
    local src = source
    pendingToast[src] = nil
    -- Cooldowns, caps and unique keys are kept on purpose: leaving and coming back
    -- must not reset the hourly limit. They are small and cleared by the sweep below.
end)

-- Once in a while, forget old entries so the tables stay small.
CreateThread(function()
    while true do
        Wait(10 * 60 * 1000)
        local now = os.time()
        for citizenid, list in pairs(cooldowns) do
            for activity, readyAt in pairs(list) do
                if readyAt < now then list[activity] = nil end
            end
            if next(list) == nil then cooldowns[citizenid] = nil end
        end
        for citizenid, list in pairs(softCounts) do
            for activity, window in pairs(list) do
                if now - window.since >= 3600 then list[activity] = nil end
            end
            if next(list) == nil then softCounts[citizenid] = nil end
        end
        for citizenid, list in pairs(hourly) do
            for track, window in pairs(list) do
                if now - window.since >= 3600 then list[track] = nil end
            end
            if next(list) == nil then hourly[citizenid] = nil end
        end
        for citizenid, list in pairs(uniqueSeen) do
            for key, seenAt in pairs(list) do
                if now - seenAt >= 6 * 3600 then list[key] = nil end
            end
            if next(list) == nil then uniqueSeen[citizenid] = nil end
        end
    end
end)

---------------------------------------------------------------------------
-- Shared with the other fp_progression server files
---------------------------------------------------------------------------

FP = {
    normalizeTrack = normalizeTrack,
    levelFromXP    = levelFromXP,
    maxLevel       = maxLevel,
    xpForLevel     = xpForLevel,
    getLevel       = getLevel,
    getPlayer      = getPlayer,
    getCitizenId   = getCitizenId,
    titleFor       = titleFor,
    notify         = notify,
    sendNotify     = sendNotify,
    AddXP          = AddXP,
    curves         = curves,
}

CreateThread(function()
    -- sd-levels must be running before we read its file
    local waited = 0
    while GetResourceState(SD_LEVELS) ~= 'started' and waited < 30 do
        Wait(1000)
        waited = waited + 1
    end
    loadCurves()
    print(('^2[fp_progression] %s progression ready. Tracks: %s^7'):format(Config.ServerName, table.concat(Config.TrackOrder, ', ')))
end)

-- Load curves right away too, so exports used during start-up work.
loadCurves()
