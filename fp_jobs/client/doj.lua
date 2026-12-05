-- FiveM Project: judge / lawyer desk (client)
local cfg = Config.Law

lib.callback.register('fp_jobs:law:bailOffer', function(lawyerName, bail, minutes)
    local answer = lib.alertDialog({
        header = 'Bail offer',
        content = ('%s can get you out now. Bail is $%d from your bank (%d minutes left).'):format(lawyerName, bail, minutes),
        centered = true,
        cancel = true,
        labels = { confirm = 'Pay bail', cancel = 'No thanks' },
    })
    return answer == 'confirm'
end)

local function showInmates()
    local list = lib.callback.await('fp_jobs:law:inmates', false)
    if not list then return exports.qbx_core:Notify('Clock in first.', 'error') end
    local options = {}
    for _, row in ipairs(list) do
        options[#options + 1] = {
            title = ('%s (ID %d)'):format(row.name, row.id),
            description = ('%d minutes left, bail $%d. Use /postbail %d'):format(row.minutes, row.bail, row.id),
            icon = 'user-lock',
        }
    end
    if #options == 0 then
        options[1] = { title = 'Nobody is in jail right now', icon = 'circle-check', disabled = true }
    end
    lib.registerContext({ id = 'fp_law_inmates', title = 'Inmates online', options = options })
    lib.showContext('fp_law_inmates')
end

-- FiveM Project: lawyer outside the courthouse entrance; judge inside near the bench.
local function lawyerOnDuty()
    local job = FpJob()
    return job.name == 'lawyer' and job.onduty
end

local function judgeOnDuty()
    local job = FpJob()
    return job.name == 'judge' and job.onduty
end

FpPedPoint('law_lawyer', cfg.lawyerModel, cfg.lawyerPed, {
    {
        name = 'fp_law_duty',
        icon = 'fas fa-scale-balanced',
        label = 'Clock in / out (law firm)',
        distance = 2.5,
        canInteract = function()
            local job = FpJob()
            return job.name == 'lawyer'
        end,
        onSelect = function() TriggerServerEvent('QBCore:ToggleDuty') end,
    },
    {
        name = 'fp_law_pass',
        icon = 'fas fa-id-card',
        label = 'Get a Lawyer Pass',
        distance = 2.5,
        canInteract = lawyerOnDuty,
        onSelect = function()
            local ok, err = lib.callback.await('fp_jobs:law:pass', false)
            if ok then exports.qbx_core:Notify('Lawyer Pass issued.', 'success') else exports.qbx_core:Notify(err or 'No pass.', 'error') end
        end,
    },
    {
        name = 'fp_law_inmates',
        icon = 'fas fa-user-lock',
        label = 'Who is in jail?',
        distance = 2.5,
        canInteract = lawyerOnDuty,
        onSelect = showInmates,
    },
    {
        name = 'fp_law_boss',
        icon = 'fas fa-briefcase',
        label = 'Boss menu (hire, ranks, funds)',
        distance = 2.5,
        canInteract = function()
            local job = FpJob()
            return job.name == 'lawyer' and job.isboss
        end,
        onSelect = function() exports.qbx_management:OpenBossMenu('job') end,
    },
}, 'WORLD_HUMAN_CLIPBOARD')

-- exactZ: this ped is underground; a ground-Z probe can snap onto the street 70 m above.
FpPedPoint('law_judge', cfg.judgeModel, cfg.judgePed, {
    {
        name = 'fp_judge_duty',
        icon = 'fas fa-scale-balanced',
        label = 'Clock in / out (judiciary)',
        distance = 2.5,
        canInteract = function()
            local job = FpJob()
            return job.name == 'judge'
        end,
        onSelect = function() TriggerServerEvent('QBCore:ToggleDuty') end,
    },
    {
        name = 'fp_judge_inmates',
        icon = 'fas fa-user-lock',
        label = 'Who is in jail?',
        distance = 2.5,
        canInteract = judgeOnDuty,
        onSelect = showInmates,
    },
    {
        name = 'fp_judge_boss',
        icon = 'fas fa-briefcase',
        label = 'Boss menu (hire, ranks, funds)',
        distance = 2.5,
        canInteract = function()
            local job = FpJob()
            return job.name == 'judge' and job.isboss
        end,
        onSelect = function() exports.qbx_management:OpenBossMenu('job') end,
    },
}, 'WORLD_HUMAN_CLIPBOARD', true)
