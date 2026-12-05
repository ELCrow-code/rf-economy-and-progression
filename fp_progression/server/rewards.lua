--[[
    fp_progression - milestone rewards (server side)
    ================================================

    When a character reaches a level that has a reward in Config.Rewards, they get it ONCE.
    "Once" is remembered in the table fp_progression_claims, so relogging, leveling down by an
    admin and back up, or restarting the script can never pay the same reward twice.
]]

local CREATE_SQL = [[
CREATE TABLE IF NOT EXISTS `fp_progression_claims` (
  `citizenid` VARCHAR(50) NOT NULL,
  `track` VARCHAR(20) NOT NULL,
  `level` INT NOT NULL,
  `claimed_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `track`, `level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
]]

local tableReady = false
local claimCache = {}   -- [citizenid] = { ['TRACK:level'] = true }
local busy = {}         -- [citizenid] = true while we are working on that character

CreateThread(function()
    MySQL.query.await(CREATE_SQL)
    tableReady = true
end)

local function loadClaims(citizenid)
    if claimCache[citizenid] then return claimCache[citizenid] end
    if not tableReady then return {} end -- table is still being created
    local rows = MySQL.query.await('SELECT `track`, `level` FROM `fp_progression_claims` WHERE `citizenid` = ?', { citizenid }) or {}
    local claims = {}
    for _, row in ipairs(rows) do
        claims[row.track .. ':' .. row.level] = true
    end
    claimCache[citizenid] = claims
    return claims
end

---Can this player's pockets hold every item of the reward?
local function canCarryAll(src, reward)
    if not reward.items then return true end
    for _, entry in ipairs(reward.items) do
        local ok, can = pcall(function() return exports.ox_inventory:CanCarryItem(src, entry[1], entry[2]) end)
        if not ok or not can then return false end
    end
    return true
end

local function giveReward(src, player, reward)
    if reward.money and reward.money > 0 then
        player.Functions.AddMoney(Config.RewardAccount or 'bank', reward.money, 'fp_progression level reward')
    end
    if reward.items then
        for _, entry in ipairs(reward.items) do
            exports.ox_inventory:AddItem(src, entry[1], entry[2])
        end
    end
end

---Hand out every reward the character has earned but not received yet (levels 2 up to their level).
local function checkRewards(src)
    if not tableReady or not Config.Enabled then return end
    local player = FP.getPlayer(src)
    if not player or not player.PlayerData then return end
    local citizenid = player.PlayerData.citizenid
    if not citizenid or busy[citizenid] then return end
    busy[citizenid] = true

    local claims = loadClaims(citizenid)
    local waitingForRoom = false

    for _, track in ipairs(Config.TrackOrder) do
        local list = Config.Rewards[track]
        if list then
            local level, _, _, loaded = FP.getLevel(src, track)
            if loaded then
                -- go through the reward levels in order
                local levels = {}
                for rewardLevel in pairs(list) do levels[#levels + 1] = rewardLevel end
                table.sort(levels)

                for _, rewardLevel in ipairs(levels) do
                    local key = track .. ':' .. rewardLevel
                    if rewardLevel <= level and not claims[key] then
                        local reward = list[rewardLevel]
                        if canCarryAll(src, reward) then
                            -- Claim first, give second. INSERT IGNORE changes 1 row only for the very first claim,
                            -- so even if two things race, only one of them pays out.
                            local changed = MySQL.update.await('INSERT IGNORE INTO `fp_progression_claims` (`citizenid`, `track`, `level`) VALUES (?, ?, ?)', { citizenid, track, rewardLevel })
                            claims[key] = true
                            if changed and changed > 0 then
                                giveReward(src, player, reward)
                                FP.sendNotify(src, {
                                    title = Config.ServerName .. ' - Reward',
                                    description = ('%s level %d reward: %s'):format(Config.Tracks[track].label, rewardLevel, reward.label or 'a gift'),
                                    type = 'success',
                                    duration = 9000,
                                    icon = 'gift',
                                })
                            end
                        else
                            waitingForRoom = true
                        end
                    end
                end
            end
        end
    end

    if waitingForRoom then
        FP.notify(src, 'You have a level reward waiting. Make room in your pockets, then level up or log in again to collect it.', 'warning', 9000)
    end

    busy[citizenid] = nil
end

-- A level went up
AddEventHandler('fp_progression:levelUp', function(src)
    CreateThread(function() checkRewards(src) end)
end)

-- A character finished loading in: sd-levels needs a moment to read their XP first.
AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
    local src = player and player.PlayerData and player.PlayerData.source
    if not src then return end
    CreateThread(function()
        Wait(8000)
        checkRewards(src)
    end)
end)

AddEventHandler('playerDropped', function()
    local src = source
    local player = FP.getPlayer(src)
    if player and player.PlayerData and player.PlayerData.citizenid then
        claimCache[player.PlayerData.citizenid] = nil
        busy[player.PlayerData.citizenid] = nil
    end
end)

-- Used by the /progress menu to show which rewards are already collected.
exports('HasClaimed', function(src, track, level)
    local citizenid = FP.getCitizenId(src)
    if not citizenid or not tableReady then return false end
    return loadClaims(citizenid)[tostring(track):upper() .. ':' .. tostring(level)] == true
end)

FP.checkRewards = checkRewards
FP.loadClaims = loadClaims
