--[[
    fp_leveling - server side
    =========================

    Players earn XP for doing their job (police / EMS) or gang work
    (robberies, drug sales, labs, laundering). When they have enough
    XP they are promoted one grade. The script never demotes, and by
    default it will not auto-promote someone into the boss rank.

    Job XP and gang XP are tracked separately, per character.

    Other resources award XP by calling:
        exports.fp_leveling:Award(src, 'actionName')
        exports.fp_leveling:Award(src, 'actionName', 'unique-key')
    The unique key, if given, is awarded only once (e.g. once per
    dispatch call). Amounts, cooldowns and rank ladders live in config.lua.
]]

local CREATE_SQL = [[
CREATE TABLE IF NOT EXISTS `fp_leveling` (
  `citizenid` VARCHAR(50) NOT NULL,
  `track_type` VARCHAR(10) NOT NULL,
  `track_name` VARCHAR(50) NOT NULL,
  `xp` INT NOT NULL DEFAULT 0,
  `xp_at_grade` INT NOT NULL DEFAULT 0,
  `last_grade` INT NOT NULL DEFAULT 0,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `track_type`, `track_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
]]

-- cache[citizenid] = { job = { [name] = row }, gang = { [name] = row } }
local cache = {}
local cooldowns = {}      -- [citizenid][action] = os.time() when it can fire again
local uniqueAwarded = {}  -- [citizenid][key] = true
local promoting = {}      -- [src] = true while we are auto-promoting (skip manual-change handler)

-- Which track (job or gang) each action writes to, and who is allowed to earn it.
-- 'leo' / 'ems' go to the player's current job. 'criminal' goes to their gang.
local ACTIONS = {
    dispatch        = { track = 'job',  who = 'leo' },
    ai_call         = { track = 'job',  who = 'leo' },
    ai_takedown     = { track = 'job',  who = 'leo' },
    cuff            = { track = 'job',  who = 'leo' },
    jail            = { track = 'job',  who = 'leo' },
    heal            = { track = 'job',  who = 'ems' },
    revive          = { track = 'job',  who = 'ems' },
    store_register  = { track = 'gang', who = 'criminal' },
    store_safe      = { track = 'gang', who = 'criminal' },
    bank_open       = { track = 'gang', who = 'criminal' },
    bank_locker     = { track = 'gang', who = 'criminal' },
    jewelry_hack    = { track = 'gang', who = 'criminal' },
    jewelry_cabinet = { track = 'gang', who = 'criminal' },
    house_loot      = { track = 'gang', who = 'criminal' },
    house_pickup    = { track = 'gang', who = 'criminal' },
    truck_loot      = { track = 'gang', who = 'criminal' },
    drug_sale       = { track = 'gang', who = 'criminal' },
    drug_delivery   = { track = 'gang', who = 'criminal' },
    launder         = { track = 'gang', who = 'criminal' },
    drug_lab        = { track = 'gang', who = 'criminal' },
}

local ACTION_LABELS = {
    dispatch        = 'answering a dispatch call',
    ai_call         = 'clearing an AI criminal call',
    ai_takedown     = 'detaining an AI criminal',
    cuff            = 'cuffing a suspect',
    jail            = 'sending a suspect to jail',
    heal            = 'treating wounds',
    revive          = 'reviving a patient',
    store_register  = 'cracking a store register',
    store_safe      = 'cracking a store safe',
    bank_open       = 'opening a bank vault',
    bank_locker     = 'looting a bank locker',
    jewelry_hack    = 'hacking a jewelry store door',
    jewelry_cabinet = 'looting a jewelry cabinet',
    house_loot      = 'looting a house',
    house_pickup    = 'picking up a house-robbery item',
    truck_loot      = 'looting a bank truck',
    drug_sale       = 'selling drugs',
    drug_delivery   = 'completing a drug delivery',
    launder         = 'laundering money',
    drug_lab        = 'working a drug lab',
}

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function debug(...)
    if Config.Debug then
        print('^5[fp_leveling]^7', ...)
    end
end

local function notify(src, message, nType, duration)
    if not src or src < 1 then return end
    exports.qbx_core:Notify(src, message, nType or 'inform', duration or 7000)
end

local function getPlayer(src)
    if not src or src < 1 then return nil end
    return exports.qbx_core:GetPlayer(src)
end

local function jobEnabled(name)
    return name and Config.JobsEnabled[name] == true
end

local function gangEnabled(name)
    return name and name ~= 'none' and Config.GangsEnabled[name] == true
end

-- How much XP is needed to leave `grade` for the next one.
local function xpNeeded(trackType, name, grade)
    local ladders = Config.XPNeeded or {}
    local ladder = ladders[name]
    if not ladder then
        if trackType == 'job' then
            local job = exports.qbx_core:GetJob(name)
            if job and job.type == 'leo' then
                ladder = ladders.police
            elseif job and job.type == 'ems' then
                ladder = ladders.ambulance
            end
        elseif trackType == 'gang' then
            ladder = ladders.gang
        end
    end
    ladder = ladder or ladders.default
    if not ladder then return nil end
    return ladder[grade] or ladder[tostring(grade)]
end

local function groupInfo(trackType, name)
    if trackType == 'job' then
        return exports.qbx_core:GetJob(name)
    end
    return exports.qbx_core:GetGang(name)
end

-- Is the next grade the boss rank, and are we allowed to auto-promote into it?
local function canPromoteTo(group, nextGrade)
    if not group or not group.grades then return false, nil, 'none' end
    local nextDef = group.grades[nextGrade] or group.grades[tostring(nextGrade)]
    if not nextDef then return false, nil, 'none' end
    if nextDef.isboss and not Config.AllowBossPromotion then
        return false, nextDef, 'boss'
    end
    return true, nextDef, nil
end

---------------------------------------------------------------------------
-- Database + cache
---------------------------------------------------------------------------

local function saveRow(citizenid, trackType, trackName, row)
    if not citizenid or not row then return end
    MySQL.prepare.await([[
        INSERT INTO fp_leveling (citizenid, track_type, track_name, xp, xp_at_grade, last_grade)
        VALUES (?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE
            xp = VALUES(xp),
            xp_at_grade = VALUES(xp_at_grade),
            last_grade = VALUES(last_grade)
    ]], { citizenid, trackType, trackName, row.xp, row.xp_at_grade, row.last_grade })
end

local function loadCitizen(citizenid)
    if not citizenid then return end
    if cache[citizenid] then return cache[citizenid] end
    local data = { job = {}, gang = {} }
    local rows = MySQL.query.await(
        'SELECT track_type, track_name, xp, xp_at_grade, last_grade FROM fp_leveling WHERE citizenid = ?',
        { citizenid }
    )
    if rows then
        for i = 1, #rows do
            local r = rows[i]
            local bucket = (r.track_type == 'gang') and data.gang or data.job
            bucket[r.track_name] = {
                xp = tonumber(r.xp) or 0,
                xp_at_grade = tonumber(r.xp_at_grade) or 0,
                last_grade = tonumber(r.last_grade) or 0,
            }
        end
    end
    cache[citizenid] = data
    return data
end

local function getRow(citizenid, trackType, trackName, currentGrade)
    local data = loadCitizen(citizenid)
    local bucket = data[trackType]
    if not bucket[trackName] then
        bucket[trackName] = {
            xp = 0,
            xp_at_grade = 0,
            last_grade = currentGrade or 0,
        }
    end
    return bucket[trackName]
end

-- If a boss (or /setjob) changed their grade, start counting XP from the new grade.
-- Our own auto-promotions set `promoting[src]` so they skip this.
local function syncManualGrade(citizenid, trackType, trackName, currentGrade, src)
    if src and promoting[src] then return end
    currentGrade = tonumber(currentGrade) or 0
    local row = getRow(citizenid, trackType, trackName, currentGrade)
    if row.last_grade ~= currentGrade then
        debug(('manual grade change %s %s %s: %s -> %s, progress resets'):format(
            citizenid, trackType, trackName, row.last_grade, currentGrade))
        row.last_grade = currentGrade
        row.xp_at_grade = row.xp
        saveRow(citizenid, trackType, trackName, row)
    end
end

local function syncPlayer(player)
    if not player or not player.PlayerData then return end
    local pd = player.PlayerData
    loadCitizen(pd.citizenid)
    if pd.job and pd.job.name and pd.job.name ~= 'unemployed' then
        syncManualGrade(pd.citizenid, 'job', pd.job.name, pd.job.grade and pd.job.grade.level or 0, pd.source)
    end
    if pd.gang and pd.gang.name and pd.gang.name ~= 'none' then
        syncManualGrade(pd.citizenid, 'gang', pd.gang.name, pd.gang.grade and pd.gang.grade.level or 0, pd.source)
    end
end

---------------------------------------------------------------------------
-- Promotion
---------------------------------------------------------------------------

local function tryPromote(src, player, trackType, trackName, row)
    local group = groupInfo(trackType, trackName)
    if not group then return 0 end

    local promoted = 0
    for _ = 1, 5 do
        local current = row.last_grade
        local needed = xpNeeded(trackType, trackName, current)
        if not needed or needed <= 0 then break end
        local progress = row.xp - row.xp_at_grade
        if progress < needed then break end

        local nextGrade = current + 1
        local allowed, nextDef = canPromoteTo(group, nextGrade)
        if not allowed then break end

        promoting[src] = true
        local ok
        if trackType == 'job' then
            local wasOnDuty = player.PlayerData.job and player.PlayerData.job.onduty
            ok = player.Functions.SetJob(trackName, nextGrade)
            player = getPlayer(src) or player
            if ok and wasOnDuty ~= nil then
                player.Functions.SetJobDuty(wasOnDuty)
            end
        else
            ok = player.Functions.SetGang(trackName, nextGrade)
            player = getPlayer(src) or player
        end
        promoting[src] = nil

        if not ok then
            print(('^1[fp_leveling]^7 Failed to promote %s %s %s to grade %s'):format(
                player.PlayerData.citizenid, trackType, trackName, nextGrade))
            break
        end

        row.xp_at_grade = row.xp_at_grade + needed
        row.last_grade = nextGrade
        promoted = promoted + 1

        local gradeName = (nextDef and nextDef.name) or ('Grade ' .. nextGrade)
        local groupLabel = group.label or trackName
        local cash = tonumber(Config.PromotionCash) or 0
        if cash > 0 then
            player.Functions.AddMoney(
                Config.PromotionCashAccount or 'bank',
                cash,
                'fp_leveling: promotion to ' .. gradeName
            )
            notify(src, ('Promoted! You are now %s (%s). You received $%d.'):format(gradeName, groupLabel, cash), 'success', 10000)
        else
            notify(src, ('Promoted! You are now %s (%s).'):format(gradeName, groupLabel), 'success', 10000)
        end
        print(('[fp_leveling] %s (%s) promoted to %s %s (grade %s)'):format(
            GetPlayerName(src), player.PlayerData.citizenid, groupLabel, gradeName, nextGrade))
    end

    if promoted > 0 then
        saveRow(player.PlayerData.citizenid, trackType, trackName, row)
    end
    return promoted
end

---------------------------------------------------------------------------
-- Award XP (exported)
---------------------------------------------------------------------------

---Give a player XP for a named action.
---@param src number player server id
---@param action string key from Config.XP (e.g. 'jail', 'revive')
---@param uniqueKey? string if set, this action+key is only awarded once
---@return boolean awarded
local function Award(src, action, uniqueKey)
    if not Config.Enabled then return false end
    src = tonumber(src)
    if not src or src < 1 then return false end
    if type(action) ~= 'string' then return false end
    -- FiveM Project: progression - also feed this action to fp_progression (it has its own limits; any error is ignored) [rf:fpleveling-mirror]
    pcall(function() exports.fp_progression:Award(src, action, { unique = uniqueKey }) end)

    local def = ACTIONS[action]
    local amount = tonumber(Config.XP and Config.XP[action]) or 0
    if not def or amount <= 0 then
        debug('ignored action', action)
        return false
    end

    local player = getPlayer(src)
    if not player or not player.PlayerData then return false end
    local pd = player.PlayerData
    local citizenid = pd.citizenid
    if not citizenid then return false end

    -- Unique keys (e.g. one award per dispatch call) are remembered per character.
    if uniqueKey and uniqueKey ~= '' then
        uniqueAwarded[citizenid] = uniqueAwarded[citizenid] or {}
        if uniqueAwarded[citizenid][action .. ':' .. tostring(uniqueKey)] then
            debug('already awarded unique', citizenid, uniqueKey)
            return false
        end
    end

    -- Short cooldown per action type.
    local wait = tonumber(Config.Cooldowns and Config.Cooldowns[action]) or 0
    if wait > 0 then
        cooldowns[citizenid] = cooldowns[citizenid] or {}
        local readyAt = cooldowns[citizenid][action] or 0
        if os.time() < readyAt then
            debug('cooldown', citizenid, action)
            return false
        end
    end

    local trackType = def.track
    local trackName, currentGrade

    if def.who == 'leo' or def.who == 'ems' then
        local job = pd.job
        if not job or not jobEnabled(job.name) then return false end
        if job.type ~= def.who then return false end
        if Config.RequireDuty and not job.onduty then
            debug('not on duty', citizenid, action)
            return false
        end
        trackName = job.name
        currentGrade = tonumber(job.grade and job.grade.level) or 0
    elseif def.who == 'criminal' then
        -- Criminal XP ranks a gang up. Cops and EMS don't earn it on the side.
        if pd.job and (pd.job.type == 'leo' or pd.job.type == 'ems') then
            return false
        end
        local gang = pd.gang
        if not gang or not gangEnabled(gang.name) then
            debug('no eligible gang', citizenid, action)
            return false
        end
        trackName = gang.name
        currentGrade = tonumber(gang.grade and gang.grade.level) or 0
    else
        return false
    end

    loadCitizen(citizenid)
    syncManualGrade(citizenid, trackType, trackName, currentGrade, src)
    local row = getRow(citizenid, trackType, trackName, currentGrade)

    row.xp = row.xp + amount
    if wait > 0 then
        cooldowns[citizenid][action] = os.time() + wait
    end
    if uniqueKey and uniqueKey ~= '' then
        uniqueAwarded[citizenid][action .. ':' .. tostring(uniqueKey)] = true
    end
    saveRow(citizenid, trackType, trackName, row)

    debug(('+%d XP (%s) for %s %s %s, total %d'):format(amount, action, citizenid, trackType, trackName, row.xp))

    if Config.NotifyOnXP then
        local label = ACTION_LABELS[action] or action
        notify(src, ('+%d XP for %s.'):format(amount, label), 'inform', 4000)
    end

    tryPromote(src, player, trackType, trackName, row)
    return true
end

exports('Award', Award)

---------------------------------------------------------------------------
-- /xp and /givexp
---------------------------------------------------------------------------

local function describeTrack(player, trackType, trackName, grade)
    local row = getRow(player.PlayerData.citizenid, trackType, trackName, grade)
    -- If they somehow have a stored last_grade that doesn't match (and we
    -- just synced), progress is already measured from xp_at_grade.
    local progress = math.max(0, row.xp - row.xp_at_grade)
    local group = groupInfo(trackType, trackName)
    local label = (group and group.label) or trackName
    local gradeName = trackName
    if group and group.grades then
        local def = group.grades[grade] or group.grades[tostring(grade)]
        if def and def.name then gradeName = def.name end
    end

    local needed = xpNeeded(trackType, trackName, grade)
    local nextGrade = grade + 1
    local allowed, nextDef = canPromoteTo(group, nextGrade)
    local lines = {}
    lines[#lines + 1] = ('%s — %s (grade %s)'):format(label, gradeName, grade)
    lines[#lines + 1] = ('Total XP earned: %d'):format(row.xp)

    if not needed or needed <= 0 then
        lines[#lines + 1] = 'There is no higher rank set for this.'
    elseif not group or not (group.grades[nextGrade] or group.grades[tostring(nextGrade)]) then
        lines[#lines + 1] = 'You are at the highest rank.'
    elseif not allowed then
        local bossName = nextDef and nextDef.name or 'the boss rank'
        lines[#lines + 1] = ('XP toward next auto-promote: %d / %d'):format(progress, needed)
        lines[#lines + 1] = ('The script will not auto-promote you to %s. A boss can promote you by hand.'):format(bossName)
    else
        local nextName = nextDef and nextDef.name or ('grade ' .. nextGrade)
        lines[#lines + 1] = ('XP toward %s: %d / %d'):format(nextName, progress, needed)
        local left = math.max(0, needed - progress)
        if left == 0 then
            lines[#lines + 1] = 'You have enough XP to be promoted.'
        else
            lines[#lines + 1] = ('%d XP to go.'):format(left)
        end
    end
    return table.concat(lines, '\n')
end

lib.addCommand('xp', {
    help = 'Show your job and gang XP, and how much you need for the next rank',
}, function(source)
    local player = getPlayer(source)
    if not player then return end
    if not Config.Enabled then
        notify(source, 'The XP system is currently turned off.', 'error')
        return
    end

    syncPlayer(player)
    local pd = player.PlayerData
    local blocks = {}

    if pd.job and pd.job.name and pd.job.name ~= 'unemployed' and jobEnabled(pd.job.name) then
        blocks[#blocks + 1] = describeTrack(player, 'job', pd.job.name, tonumber(pd.job.grade and pd.job.grade.level) or 0)
    elseif pd.job and pd.job.name == 'unemployed' then
        blocks[#blocks + 1] = 'Your job is Civilian, which has no ranks.'
    elseif pd.job and pd.job.name then
        blocks[#blocks + 1] = ('%s is not using the XP system.'):format(pd.job.label or pd.job.name)
    end

    if pd.gang and gangEnabled(pd.gang.name) then
        blocks[#blocks + 1] = describeTrack(player, 'gang', pd.gang.name, tonumber(pd.gang.grade and pd.gang.grade.level) or 0)
    elseif not pd.gang or pd.gang.name == 'none' then
        -- Cops and EMS don't need this hint; it's for civilians who would
        -- otherwise wonder why robberies aren't giving them XP.
        local jobType = pd.job and pd.job.type
        if jobType ~= 'leo' and jobType ~= 'ems' then
            blocks[#blocks + 1] = 'You are not in a gang, so criminal work (robberies, drug sales) does not earn rank XP. Join a gang to start ranking up from that.'
        end
    end

    lib.notify(source, {
        title = 'Your XP',
        description = table.concat(blocks, '\n\n'),
        type = 'inform',
        duration = 12000,
        position = 'top',
    })
end)

lib.addCommand('givexp', {
    help = 'Give a player XP for testing (admin). /givexp [id] [amount] [job or gang]',
    params = {
        { name = 'id',     type = 'playerId', help = 'Player server ID' },
        { name = 'amount', type = 'number',   help = 'How much XP to give' },
        { name = 'track',  type = 'string',   help = 'job or gang (default: job)', optional = true },
    },
    restricted = 'group.admin',
}, function(source, args)
    if not Config.Enabled then
        if source > 0 then notify(source, 'The XP system is currently turned off.', 'error') end
        return
    end

    local targetSrc = tonumber(args.id)
    local amount = math.floor(tonumber(args.amount) or 0)
    local trackType = (args.track and args.track:lower()) or 'job'
    if trackType ~= 'job' and trackType ~= 'gang' then
        if source > 0 then notify(source, 'Track must be "job" or "gang".', 'error') end
        return
    end
    if not targetSrc or amount < 1 then
        if source > 0 then notify(source, 'Usage: /givexp [id] [amount] [job or gang]', 'error') end
        return
    end
    if amount > 10000 then amount = 10000 end

    local player = getPlayer(targetSrc)
    if not player then
        if source > 0 then notify(source, 'That player is not online.', 'error') end
        return
    end

    local pd = player.PlayerData
    local trackName, currentGrade, who
    if trackType == 'job' then
        if not pd.job or pd.job.name == 'unemployed' or not jobEnabled(pd.job.name) then
            if source > 0 then notify(source, 'That player has no XP-enabled job. Try /givexp [id] [amount] gang.', 'error') end
            return
        end
        trackName = pd.job.name
        currentGrade = tonumber(pd.job.grade and pd.job.grade.level) or 0
        who = pd.job.label or trackName
    else
        if not pd.gang or not gangEnabled(pd.gang.name) then
            if source > 0 then notify(source, 'That player is not in an XP-enabled gang.', 'error') end
            return
        end
        trackName = pd.gang.name
        currentGrade = tonumber(pd.gang.grade and pd.gang.grade.level) or 0
        who = pd.gang.label or trackName
    end

    loadCitizen(pd.citizenid)
    syncManualGrade(pd.citizenid, trackType, trackName, currentGrade, targetSrc)
    local row = getRow(pd.citizenid, trackType, trackName, currentGrade)
    row.xp = row.xp + amount
    saveRow(pd.citizenid, trackType, trackName, row)
    tryPromote(targetSrc, player, trackType, trackName, row)

    notify(targetSrc, ('An admin gave you %d XP toward %s.'):format(amount, who), 'success')
    if source > 0 then
        notify(source, ('Gave %d XP to %s (%s) for %s.'):format(amount, GetPlayerName(targetSrc), pd.citizenid, who), 'success')
    end
    print(('[fp_leveling] admin %s gave %d XP to %s (%s) %s %s'):format(
        source > 0 and GetPlayerName(source) or 'console', amount, GetPlayerName(targetSrc), pd.citizenid, trackType, trackName))
end)

---------------------------------------------------------------------------
-- Events: load on join, notice manual job/gang changes, tidy on drop
---------------------------------------------------------------------------

AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
    syncPlayer(player)
end)

AddEventHandler('QBCore:Server:OnJobUpdate', function(src, job)
    local player = getPlayer(src)
    if not player or not job then return end
    if job.name and job.name ~= 'unemployed' then
        syncManualGrade(player.PlayerData.citizenid, 'job', job.name, job.grade and job.grade.level or 0, src)
    end
end)

AddEventHandler('QBCore:Server:OnGangUpdate', function(src, gang)
    local player = getPlayer(src)
    if not player or not gang then return end
    if gang.name and gang.name ~= 'none' then
        syncManualGrade(player.PlayerData.citizenid, 'gang', gang.name, gang.grade and gang.grade.level or 0, src)
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    local player = getPlayer(src)
    if player and player.PlayerData then
        -- Rows are saved on every award; just free memory.
        cache[player.PlayerData.citizenid] = nil
        cooldowns[player.PlayerData.citizenid] = nil
        -- Keep uniqueAwarded so reconnecting can't re-claim the same dispatch call.
    end
    promoting[src] = nil
end)

AddEventHandler('onResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    CreateThread(function()
        MySQL.query.await(CREATE_SQL)
        local players = exports.qbx_core:GetQBPlayers()
        if players then
            for _, player in pairs(players) do
                syncPlayer(player)
            end
        end
        print('[fp_leveling] Ready. Players earn XP for police, EMS and gang work. Type /xp in game.')
    end)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    -- Best-effort flush (rows are already saved on award / promote).
end)
