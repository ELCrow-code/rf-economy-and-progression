--[[
    fp_progression - the /progress menu (client side, ox_lib context menus)

    Main menu:   one row per track with a progress bar, level, title and the next unlock.
    Track menu:  every perk, Black Market unlock, reward and title with a lock or check mark.
]]

local MAIN_ID = 'rankfile_progress'

local function shortNumber(n)
    return tostring(math.floor(tonumber(n) or 0))
end

local function openTrackMenu(info, serverName)
    local options = {}

    options[#options + 1] = {
        title = ('%s - level %d of %d'):format(info.label, info.level, info.maxLevel),
        description = info.needed
            and ('%s XP into this level (%s needed). Total %s XP.'):format(shortNumber(info.into), shortNumber(info.needed), shortNumber(info.xp))
            or ('Max level reached. Total %s XP.'):format(shortNumber(info.xp)),
        icon = info.icon,
        progress = info.percent,
        colorScheme = info.color,
        readOnly = true,
    }

    local kindIcon = { perk = 'bolt', market = 'bag-shopping', reward = 'gift', title = 'award' }
    local kindName = { perk = 'Perk', market = 'Black Market', reward = 'Reward', title = 'Title' }

    for _, item in ipairs(info.unlocks) do
        local unlocked = item.level <= info.level
        local label = ('Level %d - %s'):format(item.level, item.label)
        local desc = kindName[item.kind] or ''
        if item.desc and item.desc ~= '' then
            desc = desc .. ': ' .. item.desc
        end
        if item.kind == 'reward' and unlocked then
            desc = desc .. (item.claimed and ' (collected)' or ' (waiting - make room in your pockets)')
        end
        options[#options + 1] = {
            title = label,
            description = desc,
            icon = unlocked and 'check' or 'lock',
            iconColor = unlocked and '#4ade80' or '#9ca3af',
            readOnly = true,
            metadata = { { label = 'Type', value = kindName[item.kind] or '' } },
        }
    end

    lib.registerContext({
        id = MAIN_ID .. '_' .. info.track,
        title = ('%s - %s'):format(serverName, info.label),
        menu = MAIN_ID,
        options = options,
    })
    lib.showContext(MAIN_ID .. '_' .. info.track)
end

local function openMainMenu()
    local profile = lib.callback.await('fp_progression:getProfile', false)
    if not profile then
        lib.notify({ title = 'Rank & File', description = 'Your progress is not ready yet. Try again in a moment.', type = 'error' })
        return
    end

    local options = {}
    for _, info in ipairs(profile.tracks) do
        local lines = {}
        if info.title then lines[#lines + 1] = ('"%s"'):format(info.title) end
        if info.needed then
            lines[#lines + 1] = ('%s / %s XP to level %d'):format(shortNumber(info.into), shortNumber(info.needed), info.level + 1)
        else
            lines[#lines + 1] = 'Max level'
        end
        if info.nextUnlock then
            lines[#lines + 1] = ('Next: %s (level %d)'):format(info.nextUnlock.label, info.nextUnlock.level)
        end
        if not info.loaded then
            lines[#lines + 1] = 'Still loading your progress...'
        end

        options[#options + 1] = {
            title = ('%s - Level %d'):format(info.label, info.level),
            description = table.concat(lines, '\n'),
            icon = info.icon,
            progress = info.percent,
            colorScheme = info.color,
            arrow = true,
            onSelect = function()
                openTrackMenu(info, profile.server)
            end,
        }
    end

    if profile.others and #profile.others > 0 then
        local metadata = {}
        for _, row in ipairs(profile.others) do
            metadata[#metadata + 1] = { label = row.label, value = row.value }
        end
        options[#options + 1] = {
            title = 'Other ladders',
            description = 'Reputation kept by individual jobs (read only)',
            icon = 'ranking-star',
            readOnly = true,
            metadata = metadata,
        }
    end

    lib.registerContext({
        id = MAIN_ID,
        title = ('%s - Progress'):format(profile.server),
        options = options,
    })
    lib.showContext(MAIN_ID)
end

RegisterCommand(Config.Command, function()
    openMainMenu()
end, false)

-- Show up in the chat command list
TriggerEvent('chat:addSuggestion', '/' .. Config.Command, 'Open your Rank & File progress: levels, perks and unlocks')

exports('OpenMenu', openMainMenu)
