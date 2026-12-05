-- =============================================================================
-- fp_leveling settings
-- =============================================================================
-- This file is yours to edit. You do not need to touch any other file.
--
-- After you change a number here, save the file and Restart the server
-- (or Restart fp_leveling from txAdmin) for the new numbers to take effect.
-- Existing XP that players have already earned is kept; only future awards
-- and the amounts needed for the next rank use the new numbers.
--
-- A few Lua tips if this is new to you:
--   true / false  = on / off
--   Numbers have no quotes:    25
--   Words (names) use quotes:  'police'
--   A line starting with -- is a comment and is ignored.
-- =============================================================================

Config = {}

-- Master switch. Set to false to freeze the system: nobody earns XP and
-- nobody is auto-promoted. Saved XP is not deleted.
Config.Enabled = true

-- Print extra messages to the server console. Leave this false unless
-- you are testing and want to see every XP award.
Config.Debug = false

-- ---------------------------------------------------------------------------
-- Promotions
-- ---------------------------------------------------------------------------

-- If false (recommended), the script will promote people up to the rank
-- JUST BELOW the boss. For police that's Lieutenant, not Chief. For gangs
-- that's Shot Caller, not Boss. A boss (or you, with /setjob) can still
-- promote someone to the top rank by hand.
--
-- Set this to true if you also want the script to promote people into
-- the boss rank automatically.
Config.AllowBossPromotion = false

-- Cash paid to a player when they get auto-promoted. 0 means no cash.
-- The number is dollars. They still get the promotion if this is 0.
Config.PromotionCash = 0

-- Where that cash goes: 'bank' or 'cash'.
Config.PromotionCashAccount = 'bank'

-- Show a small on-screen message every time someone earns XP.
-- Promotions always show a message, even if this is false.
-- Turn this on if you want people to see "+15 XP" after every action.
Config.NotifyOnXP = false

-- Police and EMS must be on duty to earn job XP. (Gang XP is not
-- affected, gangs have no duty clock.)
Config.RequireDuty = true

-- ---------------------------------------------------------------------------
-- Which jobs and gangs use this system
-- ---------------------------------------------------------------------------
-- true  = this job/gang earns XP and can be auto-promoted
-- false = no XP and no auto-promotions (saved XP is kept)
--
-- A job or gang that is not listed here is treated as off.
-- Police-type jobs (police, bcso, sasp) share the same police actions.
-- ---------------------------------------------------------------------------

Config.JobsEnabled = {
    police    = true,
    bcso      = true,
    sasp      = true,
    ambulance = true,
}

Config.GangsEnabled = {
    ballas   = true,
    families = true,
    cartel   = true,
    triads   = true,
    vagos    = true,
    lostmc   = true,
}

-- ---------------------------------------------------------------------------
-- XP given for each action
-- ---------------------------------------------------------------------------
-- Raise a number to make that action rank people up faster.
-- Set a number to 0 to turn that action off (it will give no XP).
--
-- These are casual, after-work amounts: a Recruit can make Officer in
-- a short session, and later ranks take a bit more work.
-- ---------------------------------------------------------------------------

Config.XP = {
    -- Police (also BCSO and SASP)
    dispatch      = 15,  -- answering a dispatch call (once per call)
    ai_call       = 25,  -- clearing an AI criminal call (everyone who responded)
    ai_takedown   = 30,  -- detaining an AI criminal
    cuff          = 20,  -- cuffing a player
    jail          = 40,  -- sending a player to jail

    -- EMS
    heal          = 15,  -- treating wounds with a bandage
    revive        = 35,  -- reviving a downed player

    -- Criminal / gang (only awarded if the player is in a gang)
    store_register   = 15,  -- cracking a store register
    store_safe       = 30,  -- cracking a store safe
    bank_open        = 40,  -- opening a bank vault
    bank_locker      = 25,  -- looting a bank locker
    jewelry_hack     = 20,  -- hacking the jewelry store door
    jewelry_cabinet  = 15,  -- looting a jewelry cabinet
    house_loot       = 12,  -- looting a point in a house robbery
    house_pickup     = 10,  -- picking up an item in a house robbery
    truck_loot       = 50,  -- looting a bank truck
    drug_sale        =  8,  -- selling drugs on a street corner
    drug_delivery    = 25,  -- completing a drug delivery
    launder          = 15,  -- laundering dirty money
    drug_lab         = 12,  -- cooking or processing at a drug lab
}

-- ---------------------------------------------------------------------------
-- How long a player must wait (in seconds) before the SAME action can
-- give them XP again. This stops someone from farming one button.
-- ---------------------------------------------------------------------------

Config.Cooldowns = {
    dispatch         = 30,
    ai_call          = 10,
    ai_takedown      = 10,
    cuff             = 30,
    jail             = 30,
    heal             = 15,
    revive           = 15,
    store_register   = 20,
    store_safe       = 30,
    bank_open        = 60,
    bank_locker      = 20,
    jewelry_hack     = 30,
    jewelry_cabinet  = 15,
    house_loot       = 10,
    house_pickup     = 10,
    truck_loot       = 60,
    drug_sale        =  8,
    drug_delivery    = 30,
    launder          = 30,
    drug_lab         = 15,
}

-- ---------------------------------------------------------------------------
-- How much XP is needed to go from this grade to the next one
-- ---------------------------------------------------------------------------
-- The number next to a grade is the XP you need WHILE AT that grade.
--
-- Example for police:
--   A Recruit  (grade 0) needs 100 XP to become Officer.
--   An Officer (grade 1) needs 250 XP to become Sergeant.
--   Those 250 are counted starting from when they became Officer.
--   If a boss promotes them by hand, their progress starts fresh
--   at the new rank (their old XP total is kept, it just doesn't
--   dump them up another rank for free).
--
-- If a job or gang does not have its own list below, the script uses:
--   - the "police" list for any police-type job (bcso, sasp, ...)
--   - the "ambulance" list for EMS
--   - the "gang" list for any gang
--   - "default" if none of those apply
--
-- You can copy a block and rename it (e.g. ballas = { ... }) to give
-- one gang its own ladder.
-- ---------------------------------------------------------------------------

Config.XPNeeded = {
    default = {
        [0] = 100,
        [1] = 250,
        [2] = 450,
        [3] = 750,
        [4] = 1200,
    },

    -- Police: Recruit -> Officer -> Sergeant -> Lieutenant -> Chief
    police = {
        [0] = 100,   -- Recruit     -> Officer
        [1] = 250,   -- Officer     -> Sergeant
        [2] = 450,   -- Sergeant    -> Lieutenant
        [3] = 750,   -- Lieutenant  -> Chief  (only if AllowBossPromotion is true)
    },

    -- EMS: Recruit -> Paramedic -> Doctor -> Surgeon -> Chief
    ambulance = {
        [0] = 100,   -- Recruit    -> Paramedic
        [1] = 250,   -- Paramedic  -> Doctor
        [2] = 450,   -- Doctor     -> Surgeon
        [3] = 750,   -- Surgeon    -> Chief  (only if AllowBossPromotion is true)
    },

    -- Gangs: Recruit -> Enforcer -> Shot Caller -> Boss
    gang = {
        [0] = 100,   -- Recruit      -> Enforcer
        [1] = 300,   -- Enforcer     -> Shot Caller
        [2] = 700,   -- Shot Caller  -> Boss  (only if AllowBossPromotion is true)
    },
}
