--[[
    fp_perks - client side
    ======================

    The server sends the perks this player has earned. This file puts them into the game:
    GTA character stats, sprint speed and swim speed. Nothing here gives XP or unlocks
    anything; it only follows what the server says.
]]

local current = nil -- the last perk table from the server

local function setStat(name, value)
    local hash = joaat(name)
    StatSetInt(hash, math.floor(value), true)
end

local function applyStats()
    if not current then return end
    for name, value in pairs(current.stats or {}) do
        setStat(name, value)
    end
end

local function applyMovement()
    if not current then return end
    local playerId = PlayerId()
    -- 1.0 is normal speed. The server already limits these to a small bonus.
    SetRunSprintMultiplierForPlayer(playerId, current.sprint or 1.0)
    SetSwimMultiplierForPlayer(playerId, current.swim or 1.0)
end

RegisterNetEvent('fp_perks:client:apply', function(perks)
    if type(perks) ~= 'table' then return end
    current = perks
    applyStats()
    applyMovement()
end)

-- GTA likes to reset these now and then (respawn, vehicle changes), so put them back gently.
CreateThread(function()
    local tick = 0
    while true do
        Wait(5000)
        if current then
            applyMovement()
            tick = tick + 1
            if tick % 6 == 0 then -- about every 30 seconds
                applyStats()
            end
        end
    end
end)

-- Ask the server for our perks when this script starts or when we finish loading in.
CreateThread(function()
    Wait(3000)
    if LocalPlayer.state.isLoggedIn then
        TriggerServerEvent('fp_perks:server:request')
    end
end)

RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
    Wait(2000)
    TriggerServerEvent('fp_perks:server:request')
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    local playerId = PlayerId()
    SetRunSprintMultiplierForPlayer(playerId, 1.0)
    SetSwimMultiplierForPlayer(playerId, 1.0)
end)
