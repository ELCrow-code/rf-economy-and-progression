-- =============================================================================
-- fp_finance settings
-- =============================================================================
-- This file is yours to edit. You do not need to touch any other file.
--
-- After you change a number here, save the file and Restart the server
-- (or Restart fp_finance from txAdmin) for the new numbers to take effect.
-- Loans that players already have keep their original payment amounts;
-- only new loans and future rules (credit, repo, warnings) use the new numbers.
--
-- A few Lua tips if this is new to you:
--   true / false  = on / off
--   Numbers have no quotes:    25
--   Words (names) use quotes:  'property'
--   A line starting with -- is a comment and is ignored.
--
-- How financing works, in plain words:
--   1. The player puts a small down payment down now (cash or bank).
--   2. The rest, plus a little interest, is split into equal payments.
--   3. Those payments are taken from their BANK automatically, but only
--      while they are in the city. Time spent offline does not count.
--   4. They can type /loans, /loan, /credit or /bank at any time,
--      or open the Bank app on their phone, to see balances or pay off early.
--   5. Paying on time raises their credit score, which raises their loan
--      limit, so they can finance bigger houses later. That is the
--      progression system.
-- =============================================================================

Config = {}

-- Master switch. Set to false to stop new loans. Existing loans are kept
-- and payments on them are still collected until they are paid off.
Config.Enabled = true

-- Print extra messages to the server console. Leave this false unless
-- you are testing and want to see every payment attempt.
Config.Debug = false

-- ---------------------------------------------------------------------------
-- Payment schedule (playtime, not real-world time)
-- ---------------------------------------------------------------------------

-- Minutes of play between automatic bank payments. 75 is a comfortable
-- "about once a session" pace for after-work play. You can set this
-- anywhere from 60 to 90 (or any other number you like).
Config.PaymentIntervalMinutes = 75

-- How often the script checks for payments, in milliseconds.
-- 60000 = one minute. You almost never need to change this.
Config.CheckEveryMs = 60000

-- ---------------------------------------------------------------------------
-- Default loan terms (used when a loan type below does not override them)
-- ---------------------------------------------------------------------------

-- Down payment as a percent of the sticker price. 10 means 10%.
Config.DownPaymentPercent = 10

-- Interest added on to the financed amount. 5 means 5% (a $1,000
-- remainder becomes $1,050 to repay). This is a one-time add-on, not
-- a monthly APR.
Config.InterestPercent = 5

-- Default number of payments a loan is split into.
Config.Payments = 10

-- Loans cheaper than this cannot be financed; the player just pays in full.
-- Stops tiny "credit farming" loans. Repairs at LS Customs go up to $1,000.
Config.MinPrice = 200

-- Maximum number of active (not yet paid off) loans a character can have.
Config.MaxActiveLoans = 5

-- ---------------------------------------------------------------------------
-- Per-type terms
-- ---------------------------------------------------------------------------
-- Enabled = false turns that type off without touching the others.
-- A type can override DownPaymentPercent, InterestPercent, Payments and MinPrice.
-- ---------------------------------------------------------------------------

Config.Types = {
    -- Houses bought through the property door menu (the "Finance" option).
    -- Your current houses cost $75,000 to $125,000, so this is the big one.
    property = {
        Enabled = true,
        DownPaymentPercent = 10,
        InterestPercent = 5,
        Payments = 16,      -- about 20 hours of play at the 75-minute interval
        MinPrice = 1000,
    },

    -- Repairing a damaged car at LS Customs / Benny's.
    -- The mechanic job itself still uses parts (steel, plastic, etc.),
    -- which is unchanged. This is only for the money charged at LS Customs.
    repair = {
        Enabled = true,
        DownPaymentPercent = 10,
        InterestPercent = 5,
        Payments = 6,
        MinPrice = 200,
    },

    -- Performance upgrades at LS Customs (engine, turbo, brakes, and so on)
    -- when the player cannot pay the full price up front.
    -- These can be $2,500 to $40,000, so financing is often useful.
    upgrade = {
        Enabled = true,
        DownPaymentPercent = 10,
        InterestPercent = 5,
        Payments = 10,
        MinPrice = 500,
    },
}

-- ---------------------------------------------------------------------------
-- Credit score and loan limits  (the progression hook)
-- ---------------------------------------------------------------------------
-- Every character starts with the StartingScore and the BaseLimit.
-- Paying on time raises the score; missing a payment lowers it.
-- The loan limit is:
--     BaseLimit + (score - StartingScore) * LimitPerScorePoint
-- and is then clamped between MinLimit and MaxLimit.
--
-- With the default numbers, a new character can finance Forum Drive
-- ($75,000). Paying on time unlocks Grapeseed, Paleto, Mirror Park
-- and finally Vinewood Hills ($125,000). Putting a bigger down
-- payment is not offered in the menu, but raising DownPaymentPercent
-- here would make the loan itself smaller.
-- ---------------------------------------------------------------------------

Config.Credit = {
    StartingScore = 600,
    MinScore = 300,
    MaxScore = 850,

    -- Starting loan limit, in dollars. $75,000 lets a new player
    -- finance Forum Drive (the cheapest house currently for sale).
    BaseLimit = 75000,
    MinLimit = 15000,
    MaxLimit = 200000,

    -- How many extra dollars of limit each credit-score point is worth.
    -- At 600: $75,000. At 700: $95,000. At 800: $115,000. At 850: $125,000.
    LimitPerScorePoint = 200,

    -- Score changes. These are points, not dollars.
    OnTimeBonus = 8,     -- added after a successful automatic or manual payment
    MissedPenalty = 15,  -- taken off after a missed automatic payment
    PaidOffBonus = 25,   -- added when a loan is paid off in full
    RepoPenalty = 100,   -- FiveM Project: taken off when a house or car is repossessed

    -- FiveM Project: bad credit means a bigger down payment.
    -- Every full 100 points below StartingScore adds ExtraPercent to the
    -- down payment on houses, LS Customs and dealership car loans.
    -- With these numbers: 600+ normal, 500-599 +10%, 400-499 +20%, 300-399 +30%.
    DownPaymentPenalty = {
        Enabled = true,
        PerPoints = 100,
        ExtraPercent = 10,
        MaxDownPercent = 50,
    },
}

-- ---------------------------------------------------------------------------
-- Missed payments and repossession
-- ---------------------------------------------------------------------------
-- A "miss" is when an automatic payment is due and the player's bank
-- does not have enough money. They get a warning. Consecutive misses
-- are counted; a successful payment resets the count to 0.
--
-- Repossession is OFF for repairs and upgrades (you cannot un-repair a
-- car). For houses, after enough consecutive misses the property goes
-- back on the market. Set Enabled to false to turn ALL repossession off.
-- ---------------------------------------------------------------------------

Config.Repossession = {
    Enabled = true,

    -- Consecutive missed payments before a house can be repossessed.
    -- 6 misses at a 75-minute interval is 7.5 hours of play with no
    -- successful payment, so there is plenty of warning.
    MissedBeforeRepo = 6,

    -- Which loan types can actually be taken back.
    Types = {
        property = true,
        repair = false,
        upgrade = false,
    },
}

-- ---------------------------------------------------------------------------
-- Car-shop loans  (qbx_vehicleshop, already on your server)
-- ---------------------------------------------------------------------------
-- The dealership already has its own finance system (10% down, up to 24
-- payments, paid at the PDM finance desk). This script does not replace
-- that. It only:
--   * lists those car loans in the /loans menu so they can be paid there
--   * optionally auto-pays them from the bank when they come due, so a
--     player who has the money is not repo'd just because they forgot
--     to walk to the desk
--
-- PaymentIntervalHours MUST match the number in
-- qbx_vehicleshop/config/server.lua  (finance.paymentInterval).
-- That number is hours of PLAY, not real-world hours.
-- ---------------------------------------------------------------------------

Config.VehicleShop = {
    -- Show dealership loans in /loans and let players pay them there.
    ShowInLoansMenu = true,

    -- Take the payment from the bank automatically when it is due.
    -- If the bank is short, the dealership's own reminder / repo rules
    -- still apply. Set to false to go back to "pay only at the desk".
    AutoPay = true,

    -- Must match qbx_vehicleshop config/server.lua finance.paymentInterval.
    PaymentIntervalHours = 24,

    -- Auto-pay when this many minutes of play are left on the dealership
    -- timer (or when the timer has already run out). 30 = try to pay
    -- half an hour of play before the car would be repossessed.
    AutoPayWhenMinutesLeft = 30,
}

-- ---------------------------------------------------------------------------
-- Leveling XP
-- ---------------------------------------------------------------------------
-- fp_leveling only awards XP to people in a police, EMS or gang job,
-- so tying loan payments to it would skip most civilians. Credit score
-- is the progression system instead. This switch is left here in case
-- you later expand fp_leveling; leave it false.
-- ---------------------------------------------------------------------------

Config.AwardLevelingXP = false

-- ---------------------------------------------------------------------------
-- FiveM Project: selling and transferring houses
-- ---------------------------------------------------------------------------
-- Owners open the property door menu (the "View Property" prompt outside) and pick
-- "Sell / Transfer Property".
--   * Sell to the bank: pays BankBuybackPercent of the sticker price, minus any loan left on the house.
--     If the loan is bigger than the payout, the owner must cover the difference.
--   * Sell / transfer to a nearby player: the other player must accept. If the house has a loan, the loan
--     (balance and payment schedule) moves to them. Price is optional ($0 = free transfer).
-- Starter apartments (price under MinPropertyPrice) and rentals cannot be sold.
-- The stash inside and any cars in the house garage must be emptied first.
-- Missed-payment warnings and repossession are in Config.Repossession above.
-- ---------------------------------------------------------------------------
Config.PropertySale = {
    Enabled = true,
    BankBuybackPercent = 60,         -- percent of the sticker price the bank pays
    MinPropertyPrice = 1000,         -- cheaper properties (starter apartments) cannot be sold
    AllowPlayerSale = true,          -- sell / transfer to another player
    PlayerPriceMaxMultiplier = 3,    -- max price between players = this x sticker price
    MaxDistanceBetweenPlayers = 6.0, -- metres
    MaxDistanceFromProperty = 12.0,  -- metres from the front door
    OfferTimeoutSeconds = 60,
}
