-- FiveM Project: vehicle dealer desk at the luxury showroom (client)
local cfg = Config.Dealer

local function isDealer() return FpJob().name == cfg.job end

FpPedPoint('dealer_desk', cfg.deskModel, cfg.deskPed, {
    {
        name = 'fp_dealer_duty',
        icon = 'fas fa-car',
        label = 'Clock in / out (dealer)',
        distance = 2.5,
        canInteract = isDealer,
        onSelect = function() TriggerServerEvent('QBCore:ToggleDuty') end,
    },
    {
        name = 'fp_dealer_boss',
        icon = 'fas fa-briefcase',
        label = 'Boss menu (hire, ranks, funds)',
        distance = 2.5,
        canInteract = function() return isDealer() and FpJob().isboss end,
        onSelect = function() exports.qbx_management:OpenBossMenu('job') end,
    },
    {
        name = 'fp_dealer_info',
        icon = 'fas fa-circle-info',
        label = 'How do I buy a car here?',
        distance = 2.5,
        canInteract = function() return not isDealer() end,
        onSelect = function()
            exports.qbx_core:Notify('Walk up to a display car and press E. If a dealer is on duty, they sell it to you; otherwise you can buy it yourself.', 'inform')
        end,
    },
}, 'WORLD_HUMAN_STAND_IMPATIENT')
