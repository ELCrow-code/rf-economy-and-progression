--[[
    fp_finance - client side
    ========================
    /loans (and /loan, /credit, /bank) opens a menu of every loan this
    character has, including dealership car loans, and lets the player
    pay an installment or pay the loan off in full.

    Those commands are registered on the SERVER (see server/main.lua)
    because ox_lib's lib.addCommand only exists on the server. The
    server then tells this script to open the menu. House and LS Customs
    "Finance it" prompts live in those other resources and talk to the
    server callbacks registered in server/main.lua.

    The Bank app on the phone (npwd_fp_bank) shows the same information
    and uses the same server callbacks.
]]

local function money(n)
    n = math.floor(math.abs(tonumber(n) or 0))
    local s = tostring(n)
    local k
    while true do
        s, k = s:gsub('^(-?%d+)(%d%d%d)', '%1,%2')
        if k == 0 then break end
    end
    return '$' .. s
end

local function minutesLabel(mins)
    mins = tonumber(mins) or 0
    if mins < 1 then return 'due now' end
    if mins == 1 then return '1 minute of play' end
    if mins < 60 then return ('%s minutes of play'):format(tostring(mins)) end
    local hours = math.floor(mins / 60)
    local rem = mins % 60
    if rem == 0 then
        if hours == 1 then return '1 hour of play' end
        return ('%s hours of play'):format(tostring(hours))
    end
    return ('%sh %sm of play'):format(tostring(hours), tostring(rem))
end

local function payLoan(kind, id, full, label)
    local data = lib.callback.await('fp_finance:server:pay', false, kind, id, full)
    if not data or not data.ok then
        exports.qbx_core:Notify((data and data.reason) or ('Could not pay %s.'):format(label or 'that loan'), 'error')
    end
    -- Re-open the menu with fresh numbers after a payment (or a failure,
    -- so they can try the other option).
    Wait(200)
    OpenLoansMenu()
end

local function openLoanDetail(loan, isAdmin)
    local payAmt = math.min(loan.payment or 0, loan.balance or 0)
    local options = {
        {
            title = ('Pay installment  (%s)'):format(money(payAmt)),
            description = 'Taken from your bank right now. Resets the next due timer.',
            icon = 'credit-card',
            disabled = payAmt <= 0,
            onSelect = function()
                payLoan(loan.source, loan.id, false, loan.label)
            end,
        },
        {
            title = ('Pay off in full  (%s)'):format(money(loan.balance or 0)),
            description = 'Clears the loan completely. Taken from your bank.',
            icon = 'check',
            disabled = (loan.balance or 0) <= 0,
            onSelect = function()
                payLoan(loan.source, loan.id, true, loan.label)
            end,
        },
    }

    -- FiveM Project: admin buttons so loan ids never need typing
    if isAdmin and loan.id then
        options[#options + 1] = {
            title = ('Copy loan id  (%s)'):format(tostring(loan.id)),
            description = 'Admin: copies the id for /loanmiss, /loanpay, /carloanmiss or /carloanpay.',
            icon = 'copy',
            onSelect = function()
                lib.setClipboard(tostring(loan.id))
                exports.qbx_core:Notify(('Loan id %s copied.'):format(tostring(loan.id)), 'success')
            end,
        }
        local missCmd = (loan.source == 'vehicle') and 'carloanmiss' or 'loanmiss'
        local payCmd = (loan.source == 'vehicle') and 'carloanpay' or 'loanpay'
        do
            options[#options + 1] = {
                title = (loan.source == 'vehicle') and 'Admin: force overdue (repossess)' or 'Admin: force a missed payment',
                description = ('Runs /%s %s for you.'):format(missCmd, tostring(loan.id)),
                icon = 'triangle-exclamation',
                onSelect = function()
                    ExecuteCommand(('%s %s'):format(missCmd, tostring(loan.id)))
                    Wait(500)
                    OpenLoansMenu()
                end,
            }
            options[#options + 1] = {
                title = 'Admin: force the next payment now',
                description = ('Runs /%s %s for you.'):format(payCmd, tostring(loan.id)),
                icon = 'forward',
                onSelect = function()
                    ExecuteCommand(('%s %s'):format(payCmd, tostring(loan.id)))
                    Wait(500)
                    OpenLoansMenu()
                end,
            }
        end
    end

    if loan.source == 'vehicle' then
        options[#options + 1] = {
            title = 'Pay at the PDM desk instead',
            description = 'The original dealership finance menu is still at the PDM office, in the showroom.',
            icon = 'shop',
            disabled = true,
        }
    end

    lib.registerContext({
        id = 'fp_finance_loan_detail',
        title = loan.label,
        menu = 'fp_finance_loans',
        options = options,
    })
    lib.showContext('fp_finance_loan_detail')
end

function OpenLoansMenu()
    local data = lib.callback.await('fp_finance:server:getMenu', false)
    if not data then
        exports.qbx_core:Notify('Could not load your loans.', 'error')
        return
    end

    local options = {
        {
            title = ('Bank  %s    ·    Cash  %s'):format(money(data.bank or 0), money(data.cash or 0)),
            description = 'Loan payments are taken from your bank. You can also open the Bank app on your phone.',
            icon = 'wallet',
            disabled = true,
        },
        {
            title = ('Credit score  %s  (%s)'):format(tostring(data.score), data.band),
            description = ('Loan limit %s  ·  available %s  ·  currently borrowed %s\nOn-time payments %s  ·  loans paid off %s'):format(
                money(data.limit), money(data.available), money(data.outstanding),
                tostring(data.onTime), tostring(data.loansPaid)
            ),
            icon = 'star',
            disabled = true,
        },
    }

    if not data.loans or #data.loans == 0 then
        if not data.vehicles or #data.vehicles == 0 then
            options[#options + 1] = {
                title = 'No active loans',
                description = 'Finance a house from its door menu, or finance a repair / upgrade at LS Customs when you cannot pay in full.',
                icon = 'circle-info',
                disabled = true,
            }
        end
    end

    local function addLoanOption(loan, tag)
        local missed = ''
        if (loan.missed or 0) > 0 then
            missed = ('  ·  %s missed'):format(tostring(loan.missed))
        end
        -- FiveM Project: show loan ids to admins for /loanmiss and /loanpay
        local idTag = ''
        if data.isAdmin and loan.id then
            idTag = ('  ·  loan id %s'):format(tostring(loan.id))
        end
        options[#options + 1] = {
            title = loan.label,
            description = ('%s  ·  %s left  ·  %s%s%s\nNext payment of %s in %s'):format(
                tag,
                money(loan.balance),
                (loan.paymentsLeft == 1) and '1 payment left' or (tostring(loan.paymentsLeft) .. ' payments left'),
                missed,
                idTag,
                money(math.min(loan.payment, loan.balance)),
                minutesLabel(loan.untilDue)
            ),
            icon = (loan.source == 'vehicle') and 'car' or ((loan.loanType == 'property') and 'house' or 'wrench'),
            arrow = true,
            onSelect = function()
                openLoanDetail(loan, data.isAdmin)
            end,
        }
    end

    for i = 1, #(data.loans or {}) do
        addLoanOption(data.loans[i], 'Finance loan')
    end
    for i = 1, #(data.vehicles or {}) do
        addLoanOption(data.vehicles[i], 'Dealership loan')
    end

    lib.registerContext({
        id = 'fp_finance_loans',
        title = 'Your Loans',
        options = options,
    })
    lib.showContext('fp_finance_loans')
end

-- FiveM Project: the server commands /loans, /loan, /credit and /bank
-- trigger this event. Do not register those command names here as well,
-- or the menu would open twice.
RegisterNetEvent('fp_finance:client:openLoans', function()
    OpenLoansMenu()
end)
