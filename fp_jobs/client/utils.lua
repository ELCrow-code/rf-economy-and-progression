-- FiveM Project: shared client helpers for fp_jobs
FpPeds = {}

---Spawn a frozen, invincible NPC snapped to the ground and add ox_target options to it.
---@param key string
---@param model number
---@param coords vector4
---@param options table
---@param scenario string?
---@param exactZ boolean?  -- if true, skip the ground probe (needed for underground interiors)
function FpSpawnPed(key, model, coords, options, scenario, exactZ)
    if FpPeds[key] and DoesEntityExist(FpPeds[key]) then return FpPeds[key] end
    lib.requestModel(model, 10000)
    local x, y, z = coords.x, coords.y, coords.z
    RequestCollisionAtCoord(x, y, z)
    -- FiveM Project: exactZ avoids GetGroundZFor_3dCoord snapping an underground
    -- ped (the judge in the courthouse) onto the street ~70 m above.
    if exactZ then
        z = z - 1.0
    else
        local found, groundZ = GetGroundZFor_3dCoord(x, y, z + 1.0, false)
        if found and math.abs(groundZ - z) < 3.0 then z = groundZ else z = z - 1.0 end
    end
    local ped = CreatePed(4, model, x, y, z, coords.w, false, true)
    SetModelAsNoLongerNeeded(model)
    SetEntityInvincible(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    FreezeEntityPosition(ped, true)
    if scenario then TaskStartScenarioInPlace(ped, scenario, 0, true) end
    exports.ox_target:addLocalEntity(ped, options)
    FpPeds[key] = ped
    return ped
end

---Spawn the ped only while the player is within 80 m (keeps entities low).
---@param key string
---@param model number
---@param coords vector4
---@param options table
---@param scenario string?
---@param exactZ boolean?
function FpPedPoint(key, model, coords, options, scenario, exactZ)
    lib.points.new({
        coords = coords.xyz,
        distance = 80.0,
        onEnter = function()
            FpSpawnPed(key, model, coords, options, scenario, exactZ)
        end,
        onExit = function()
            local ped = FpPeds[key]
            if ped and DoesEntityExist(ped) then
                exports.ox_target:removeLocalEntity(ped)
                DeletePed(ped)
            end
            FpPeds[key] = nil
        end,
    })
end

function FpJob()
    return QBX.PlayerData and QBX.PlayerData.job or {}
end

function FpBlip(coords, sprite, colour, label)
    local blip = AddBlipForCoord(coords.x, coords.y, coords.z)
    SetBlipSprite(blip, sprite)
    SetBlipColour(blip, colour)
    SetBlipScale(blip, 0.7)
    SetBlipAsShortRange(blip, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(label)
    EndTextCommandSetBlipName(blip)
    return blip
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, ped in pairs(FpPeds) do
        if DoesEntityExist(ped) then DeletePed(ped) end
    end
end)
