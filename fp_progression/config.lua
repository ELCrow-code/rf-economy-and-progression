-- =============================================================================
-- fp_progression settings  (Rank & File)
-- =============================================================================
-- This is the only file you need to edit for XP numbers.
-- After a change: save, then restart fp_progression (existing XP is kept).
--
-- Lua tips:  true / false = on / off.   Numbers have no quotes.   Words use quotes.
--            A line that starts with -- is a comment.
--
-- How it fits together:
--   sd-levels            stores the XP and the levels (its levels.lua defines the curve)
--   fp_progression       (this) decides how much XP each activity is worth, with limits
--   fp_perks             passive perks at certain levels
--   fp_blackmarket_tiers Black Market stock that unlocks at certain levels
-- =============================================================================

Config = {}

-- The server's player-facing name. Used in menus and notifications.
Config.ServerName = 'Rank & File'

-- Master switch. false = nobody earns XP (saved XP is kept).
Config.Enabled = true

-- Print every XP award to the server console (for testing).
Config.Debug = false

-- The chat command that opens the progress menu.
Config.Command = 'progress'

-- ---------------------------------------------------------------------------
-- The four tracks. The keys (WHEELMAN...) must match sd-levels/levels.lua.
-- titles = a nickname that appears once you reach that level (shown in /progress).
-- ---------------------------------------------------------------------------
Config.TrackOrder = { 'WHEELMAN', 'OUTDOORS', 'HUSTLER', 'LAWMAN' }

Config.Tracks = {
    WHEELMAN = {
        label = 'Wheelman',
        icon  = 'car',
        color = 'blue',
        blurb = 'Racing, boosting and chopping cars',
        titles = { [1] = 'Learner', [3] = 'Getaway Driver', [6] = 'Street Pilot', [9] = 'Wheelman', [12] = 'Ace Driver', [15] = 'Legend of the Road' },
    },
    OUTDOORS = {
        label = 'Outdoors',
        icon  = 'mountain',
        color = 'green',
        blurb = 'Mining, panning and hunting',
        titles = { [1] = 'Greenhorn', [3] = 'Prospector', [6] = 'Tracker', [9] = 'Frontiersman', [12] = 'Mountain Master', [15] = 'Trailblazer' },
    },
    HUSTLER = {
        label = 'Hustler',
        icon  = 'mask',
        color = 'red',
        blurb = 'Street crime, heists, dealing and laundering',
        titles = { [1] = 'Nobody', [3] = 'Small-Timer', [6] = 'Operator', [9] = 'Kingpin-in-Waiting', [12] = 'Underboss', [15] = 'Ghost of the City' },
    },
    LAWMAN = {
        label = 'Lawman',
        icon  = 'shield-halved',
        color = 'cyan',
        blurb = 'Patrols, traffic stops, arrests and calls',
        titles = { [1] = 'Rookie', [3] = 'Patrol Officer', [6] = 'Detective', [9] = 'Veteran', [12] = 'Marshal', [15] = 'Badge of Honor' },
    },
}

-- ---------------------------------------------------------------------------
-- Anti-farm limits
-- ---------------------------------------------------------------------------
-- Every XP award is decided on the SERVER. Players cannot give themselves XP.
-- Three layers keep grinding fair:
--   1. cooldown  (per activity)  seconds before the same activity pays again
--   2. soft cap  (per activity)  after "count" full awards in one hour, the rest pay "mult" of normal
--   3. hourly cap (per track)    the most XP one character can earn in one track per hour
-- All three are counted per character, and the one-hour window starts at their first award.

Config.HourlyCap = {
    WHEELMAN = 600,
    OUTDOORS = 500,
    HUSTLER  = 500,
    LAWMAN   = 500,
}

-- Notifications
Config.Notify = {
    xp      = true,   -- little "+12 Outdoors XP" toast (batched so mining does not spam)
    xpEvery = 6,      -- seconds between XP toasts
    levelUp = true,   -- "Level up!" message
    capHit  = true,   -- tell the player once per hour when they hit the hourly cap
}

-- ---------------------------------------------------------------------------
-- XP for each activity
-- ---------------------------------------------------------------------------
-- track      which track gets the XP
-- xp         XP per award
-- who        'any'      anyone
--            'civilian' anyone who is NOT on a police or EMS job
--            'leo'      on-duty police only
-- cooldown   seconds between awards of this activity for one player (0 = none)
-- soft       { count = N, mult = 0.25 }  after N awards in an hour, pay mult of normal
-- xpByKey    optional exact XP for a specific "key" the other script passes in
-- keyMult    optional multiplier for a specific key (e.g. a fence sale pays less)
-- soloMult   for races: multiplier when only one racer was in the race
-- placeMult  for races: multiplier by finishing position
--
-- Names that match fp_leveling actions (cuff, jail, drug_sale...) are fed automatically
-- by one line in fp_leveling. The other names are called by the patched scripts listed
-- in INSTALL.txt.

Config.Activities = {

    -- ===================== WHEELMAN =====================
    -- XS-Boosting contract done. The tier name picks the line. keyMult.fence = sold to the fence (cheap route).
    boost_street    = { track = 'WHEELMAN', xp = 40,  who = 'any', cooldown = 0, keyMult = { fence = 0.4 } },
    boost_clean     = { track = 'WHEELMAN', xp = 70,  who = 'any', cooldown = 0, keyMult = { fence = 0.4 } },
    boost_exotic    = { track = 'WHEELMAN', xp = 110, who = 'any', cooldown = 0, keyMult = { fence = 0.4 } },
    boost_blacklist = { track = 'WHEELMAN', xp = 160, who = 'any', cooldown = 0, keyMult = { fence = 0.4 } },
    boost_default   = { track = 'WHEELMAN', xp = 40,  who = 'any', cooldown = 0, keyMult = { fence = 0.4 } },
    boost_heist     = { track = 'WHEELMAN', xp = 250, who = 'any', cooldown = 0 },

    -- nek_chopshop job finished (owner and partner both get it)
    chop_job        = { track = 'WHEELMAN', xp = 60,  who = 'any', cooldown = 60 },

    -- cw-racingapp finish. Racing alone pays a quarter. Winners get a bonus.
    race_finish     = { track = 'WHEELMAN', xp = 30, who = 'any', cooldown = 90, soloMult = 0.25,
                        placeMult = { [1] = 1.5, [2] = 1.25, [3] = 1.1 }, soft = { count = 8, mult = 0.25 } },
    race_drift      = { track = 'WHEELMAN', xp = 25, who = 'any', cooldown = 90, soloMult = 0.25,
                        placeMult = { [1] = 1.5, [2] = 1.25, [3] = 1.1 }, soft = { count = 8, mult = 0.25 } },

    -- ===================== OUTDOORS =====================
    -- jim-mining
    mine            = { track = 'OUTDOORS', xp = 4, who = 'any', cooldown = 3, soft = { count = 60, mult = 0.25 } },
    mine_crack      = { track = 'OUTDOORS', xp = 4, who = 'any', cooldown = 3, soft = { count = 40, mult = 0.25 } },
    mine_wash       = { track = 'OUTDOORS', xp = 8, who = 'any', cooldown = 5, soft = { count = 30, mult = 0.25 } },
    mine_pan        = { track = 'OUTDOORS', xp = 5, who = 'any', cooldown = 5, soft = { count = 30, mult = 0.25 } },
    -- xrb-hunting skinned an animal. The hunting script passes a bigger multiplier for bigger animals.
    hunt_skin       = { track = 'OUTDOORS', xp = 12, who = 'any', cooldown = 8, soft = { count = 25, mult = 0.25 } },

    -- ===================== HUSTLER =====================
    -- These names come from fp_leveling (qbx_drugs, qbx_storerobbery, qbx_bankrobbery...). Cops do not earn them.
    drug_sale       = { track = 'HUSTLER', xp = 4,  who = 'civilian', cooldown = 8,  soft = { count = 30, mult = 0.25 } },
    drug_delivery   = { track = 'HUSTLER', xp = 25, who = 'civilian', cooldown = 30 },
    drug_lab        = { track = 'HUSTLER', xp = 8,  who = 'civilian', cooldown = 15, soft = { count = 30, mult = 0.25 } },
    launder         = { track = 'HUSTLER', xp = 12, who = 'civilian', cooldown = 30 },
    store_register  = { track = 'HUSTLER', xp = 15, who = 'civilian', cooldown = 20 },
    store_safe      = { track = 'HUSTLER', xp = 30, who = 'civilian', cooldown = 30 },
    bank_open       = { track = 'HUSTLER', xp = 50, who = 'civilian', cooldown = 60 },
    bank_locker     = { track = 'HUSTLER', xp = 25, who = 'civilian', cooldown = 20 },
    jewelry_hack    = { track = 'HUSTLER', xp = 20, who = 'civilian', cooldown = 30 },
    jewelry_cabinet = { track = 'HUSTLER', xp = 15, who = 'civilian', cooldown = 15 },
    house_loot      = { track = 'HUSTLER', xp = 10, who = 'civilian', cooldown = 10, soft = { count = 30, mult = 0.25 } },
    house_pickup    = { track = 'HUSTLER', xp = 6,  who = 'civilian', cooldown = 10, soft = { count = 30, mult = 0.25 } },
    truck_loot      = { track = 'HUSTLER', xp = 50, who = 'civilian', cooldown = 60 },
    -- XS-AirDrops: you cracked a supply crate open
    airdrop_crack   = { track = 'HUSTLER', xp = 60, who = 'civilian', cooldown = 120 },

    -- ===================== LAWMAN (on duty only) =====================
    -- From fp_leveling: dispatch / ai_call / ai_takedown / cuff / jail
    dispatch        = { track = 'LAWMAN', xp = 8,  who = 'leo', cooldown = 30 },
    ai_call         = { track = 'LAWMAN', xp = 15, who = 'leo', cooldown = 10 },
    ai_takedown     = { track = 'LAWMAN', xp = 20, who = 'leo', cooldown = 10 },
    cuff            = { track = 'LAWMAN', xp = 15, who = 'leo', cooldown = 30, soft = { count = 20, mult = 0.25 } },
    jail            = { track = 'LAWMAN', xp = 30, who = 'leo', cooldown = 30 },
    -- fp_trafficstop. The key is the reason the stop paid out.
    trafficstop     = { track = 'LAWMAN', xp = 10, who = 'leo', cooldown = 10, soft = { count = 20, mult = 0.25 },
                        xpByKey = {
                            citation = 12, arrest = 25, ['contraband seized'] = 15,
                            ['armed suspect down'] = 25, ['armed suspect subdued'] = 20,
                            ['foot chase'] = 15, pursuit = 20,
                        } },

    -- ===================== PHONE EVENTS (fp_phoneevents) =====================
    -- FiveM Project: 2026-12-03. Paid once per world event, only after the player reached the event.
    -- Gang members who responded to the gang phone alert (counts toward HUSTLER).
    event_gang      = { track = 'HUSTLER',  xp = 20, who = 'civilian', cooldown = 30, soft = { count = 10, mult = 0.25 } },
    -- Reporters who chased a world event after the news tip (counts toward OUTDOORS, storm-chaser style).
    event_press     = { track = 'OUTDOORS', xp = 20, who = 'civilian', cooldown = 30, soft = { count = 10, mult = 0.25 } },
}

-- ---------------------------------------------------------------------------
-- Milestone rewards (given ONCE per character, remembered in the database)
-- ---------------------------------------------------------------------------
-- money = bank deposit.  items = { { 'item_name', amount }, ... }.
-- If the pockets are full the reward waits until the next level-up or login.

Config.RewardAccount = 'bank'

Config.Rewards = {
    WHEELMAN = {
        [3]  = { label = 'Repair kit',                       items = { { 'repairkit', 1 } } },
        [5]  = { label = '$1,000 and two repair kits',       money = 1000, items = { { 'repairkit', 2 } } },
        [10] = { label = '$2,500 and two advanced repair kits', money = 2500, items = { { 'advancedrepairkit', 2 } } },
        [15] = { label = '$5,000 - Legend of the Road',      money = 5000 },
    },
    OUTDOORS = {
        [3]  = { label = 'Trail snacks',                     items = { { 'sandwich', 3 }, { 'water', 3 } } },
        [5]  = { label = '$1,000 and trail snacks',          money = 1000, items = { { 'sandwich', 5 }, { 'water', 5 } } },
        [10] = { label = '$2,500',                           money = 2500 },
        [15] = { label = '$5,000 - Trailblazer',             money = 5000 },
    },
    HUSTLER = {
        [3]  = { label = 'Three lockpicks',                  items = { { 'lockpick', 3 } } },
        [5]  = { label = '$1,000',                           money = 1000 },
        [10] = { label = '$2,500 and two advanced lockpicks', money = 2500, items = { { 'advancedlockpick', 2 } } },
        [15] = { label = '$5,000 - Ghost of the City',       money = 5000 },
    },
    LAWMAN = {
        [3]  = { label = 'First aid supplies',               items = { { 'bandage', 3 } } },
        [5]  = { label = '$1,000 and first aid kits',        money = 1000, items = { { 'ifaks', 3 } } },
        [10] = { label = '$2,500',                           money = 2500 },
        [15] = { label = '$5,000 - Badge of Honor',          money = 5000 },
    },
}

-- ---------------------------------------------------------------------------
-- Admin
-- ---------------------------------------------------------------------------
-- Needs this ace permission (server.cfg has: add_ace group.admin fp_progression.admin allow)
Config.AdminAce = 'fp_progression.admin'
-- Admin commands (console or in game):  progressgive  progressset  progressinfo
Config.AdminCommands = true
