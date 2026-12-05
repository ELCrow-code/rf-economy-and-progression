-- =============================================================================
-- fp_perks settings  (Rank & File)
-- =============================================================================
-- Perks are small, passive and meant to be fun, not game-breaking.
-- Every perk line says what it SETS the new total to at that level. A higher level
-- replaces the lower one for the same effect (it does not stack on top).
-- After a change: save, then restart fp_perks.
--
-- Effects you can use in a perk:
--   stats  = { MP0_STAMINA = 40 }   GTA's own character skills, 0 to 100
--            names: MP0_STAMINA  MP0_STRENGTH  MP0_LUNG_CAPACITY
--                   MP0_SHOOTING_ABILITY  MP0_DRIVING_ABILITY  MP0_STEALTH_ABILITY
--   sprint = 1.03                   run speed multiplier (1.0 = normal). Keep it small.
--   swim   = 1.05                   swim speed multiplier
--   carry  = 2000                   extra carry weight in GRAMS (2000 = 2 kg) from this track
-- Carry weight from the four tracks is added together.
-- =============================================================================

Config = {}

Config.Enabled = true

-- ox_inventory's normal weight limit in grams. Must match the inventory:weight setting
-- (ox_inventory default 30000 = 30 kg). The perk bonus is added on top of this.
Config.BaseCarryWeight = GetConvarInt and GetConvarInt('inventory:weight', 30000) or 30000

-- Safety limits so a typo in a perk can never make anyone a superhero.
Config.Limits = {
    sprintMax = 1.10,
    swimMax   = 1.10,
    carryMax  = 12000, -- most extra grams anyone can get in total
}

-- FiveM Project: Muscle Beach gym skills (dynyx-gym metadata gymSkills)
-- are combined with perk stats so either one can improve your physique.
-- Outdoors / Lawman perk values are never reduced.
--   mapped  = gym points * PointScale, capped at MappedMax (what gym alone gives)
--   bonus   = min(PerkBonusMax, mapped * PerkBonusScale) added on top of perks
--   final   = min(CombinedMax, max(perk + bonus, mapped))
Config.Gym = {
    PointScale = 1.0,     -- 1 gym point -> 1 GTA skill point before caps
    MappedMax = 60,       -- gym alone will not exceed this (Outdoors 14 is 70)
    PerkBonusScale = 0.5, -- half the mapped gym value is added on top of perks
    PerkBonusMax = 30,    -- most extra points gym can add on top of a perk
    CombinedMax = 100,    -- GTA stats cap at 100
}

Config.Debug = false

Config.Perks = {

    WHEELMAN = {
        { level = 2,  label = "Driver's Instinct", desc = 'Driving skill 20: a little more control on bikes and in tight turns.', stats = { MP0_DRIVING_ABILITY = 20 } },
        { level = 4,  label = 'Trunk Rat',         desc = '+1 kg carry weight.',                                                  carry = 1000 },
        { level = 6,  label = 'Steady Hands',      desc = 'Driving skill 45.',                                                    stats = { MP0_DRIVING_ABILITY = 45 } },
        { level = 9,  label = 'Road Sense',        desc = 'Driving skill 70.',                                                    stats = { MP0_DRIVING_ABILITY = 70 } },
        { level = 11, label = 'Tool Roll',         desc = '+2 kg carry weight in total.',                                         carry = 2000 },
        { level = 13, label = 'Ace Handling',      desc = 'Driving skill 90.',                                                    stats = { MP0_DRIVING_ABILITY = 90 } },
    },

    OUTDOORS = {
        { level = 2,  label = 'Fresh Air',         desc = 'Stamina 20: you can sprint a bit longer.',                             stats = { MP0_STAMINA = 20 } },
        { level = 4,  label = 'Pack Mule',         desc = '+2 kg carry weight.',                                                  carry = 2000 },
        { level = 6,  label = 'Trail Legs',        desc = 'Stamina 40, lung capacity 30, and 3% faster running.',                 stats = { MP0_STAMINA = 40, MP0_LUNG_CAPACITY = 30 }, sprint = 1.03 },
        { level = 8,  label = 'Steady Breathing',  desc = 'Lung capacity 55: hold your breath longer underwater.',                stats = { MP0_LUNG_CAPACITY = 55 } },
        { level = 10, label = 'Strong Back',       desc = '+4 kg carry weight in total.',                                         carry = 4000 },
        { level = 12, label = 'Strong Swimmer',    desc = 'Lung capacity 80 and 5% faster swimming.',                             stats = { MP0_LUNG_CAPACITY = 80 }, swim = 1.05 },
        { level = 14, label = 'Second Wind',       desc = 'Stamina 70 and 5% faster running.',                                    stats = { MP0_STAMINA = 70 }, sprint = 1.05 },
    },

    HUSTLER = {
        { level = 2,  label = 'Light Steps',       desc = 'Stealth skill 20: you are a bit quieter when sneaking.',               stats = { MP0_STEALTH_ABILITY = 20 } },
        { level = 4,  label = 'Deep Pockets',      desc = '+1 kg carry weight.',                                                  carry = 1000 },
        { level = 7,  label = 'Quiet Hands',       desc = 'Stealth skill 50.',                                                    stats = { MP0_STEALTH_ABILITY = 50 } },
        { level = 10, label = 'Lined Jacket',      desc = '+3 kg carry weight in total.',                                         carry = 3000 },
        { level = 13, label = 'Shadow',            desc = 'Stealth skill 80.',                                                    stats = { MP0_STEALTH_ABILITY = 80 } },
    },

    LAWMAN = {
        { level = 2,  label = 'Range Time',        desc = 'Shooting skill 20.',                                                   stats = { MP0_SHOOTING_ABILITY = 20 } },
        { level = 4,  label = 'Academy Fit',       desc = 'Strength 20.',                                                         stats = { MP0_STRENGTH = 20 } },
        { level = 6,  label = 'Duty Belt',         desc = '+1 kg carry weight.',                                                  carry = 1000 },
        { level = 8,  label = 'Steady Aim',        desc = 'Shooting skill 45.',                                                   stats = { MP0_SHOOTING_ABILITY = 45 } },
        { level = 10, label = 'Veteran Build',     desc = 'Strength 45 and stamina 30.',                                          stats = { MP0_STRENGTH = 45, MP0_STAMINA = 30 } },
        { level = 12, label = 'Marksman',          desc = 'Shooting skill 70.',                                                   stats = { MP0_SHOOTING_ABILITY = 70 } },
        { level = 14, label = 'Duty Belt II',      desc = '+2 kg carry weight in total and strength 65.',                         carry = 2000, stats = { MP0_STRENGTH = 65 } },
    },
}
