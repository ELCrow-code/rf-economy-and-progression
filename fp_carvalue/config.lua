-- FiveM Project 2026-12-04: fp_carvalue settings. Restart fp_carvalue after editing.
Config = {}

Config.Debug = false

-- ---------------------------------------------------------------------------
-- 1. Car value (Larry's dealer buyback, suggested price on listings and /transfervehicle)
-- value = (PurchasePercent x money actually paid for the car
--          + UpgradePercent x money paid at LS Customs for performance/cosmetic work)
--         x condition
-- condition = average of saved engine and body health (0-1000) / 1000, never below MinCondition.
-- Repairs are recorded for history but never add value.
-- ---------------------------------------------------------------------------
Config.Value = {
    PurchasePercent = 0.90,
    UpgradePercent = 1.00,
    MinCondition = 0.25,
    -- Cars with no purchase on record (casino prizes, boosting rewards, admin spawns made after
    -- this resource was installed) fall back to the old Larry's rule: this share of catalog price.
    UnrecordedCatalogPercent = 0.50,
}

-- Jobs that count as police for the fleet desk, personal police cars and forfeiture
Config.PoliceJobs = { police = true, bcso = true, sasp = true }

-- ---------------------------------------------------------------------------
-- 2. Police Fleet desk (option on the Mission Row car garage spots, see fp_spoteditor /spots)
-- ---------------------------------------------------------------------------
Config.Fleet = {
    Station = 'mrpd',        -- fp_spoteditor station id where the desk is offered
    Reach = 3.0,             -- metres past the garage spot box a player may stand
    Garage = 'police',       -- qbx_garages garage the bought car is stored in (Mission Row back lot)
    SellBack = true,         -- officers may sell a personal police car back here (same value formula)

    -- When an officer leaves the force the car is LOCKED, not bought back: personal police cars can
    -- only be taken out by an on-duty LSPD/BCSO/SASP officer, and cannot be sold at Larry's or with
    -- /transfervehicle. If they are hired again the car works again.

    -- model = minimum grade (0 Recruit, 1 Officer, 2 Sergeant, 3 Lieutenant, 4 Chief). Price = catalog
    -- price in qbx_core/shared/vehicles.lua. This is the lineup the free garage used to hand out.
    Catalog = {
        police = {
            police = 0, police2 = 0, policeb = 0, policet = 0,
            onx_polscout = 1, police3 = 1, police5 = 1,
            elusnon = 2, police4 = 2, fbi = 2, polgauntlet = 2, polimpaler5 = 2,
            elusnon2 = 3, fbi2 = 3, poldominator10 = 3, polcoquette4 = 3,
            riot = 4,
            policeold1 = 0, policeold2 = 0, polgreenwood = 1, polfaction2 = 2, -- FiveM Project 2026-12-04 (policecars): older + newer GTA police cars
        },
        bcso = {
            sheriff = 0, sheriff2 = 0, pranger = 0, policeb = 0, policet = 0, -- FiveM Project 2026-12-04 (policecars): policet added (the free van is gone)
            policeold1 = 0, policeold2 = 0, polgreenwood = 1, polfaction2 = 2,
            onx_polscout = 1, polcaracara = 1, poldorado = 1,
            elusnon = 2, fbi2 = 2, polterminus = 2,
            elusnon2 = 3, fbi = 3, police4 = 3,
            riot = 4,
        },
        sasp = {
            police3 = 0, policeb = 0, policet = 0,
            onx_polscout = 1, polgauntlet = 1, polimpaler6 = 1,
            elusnon = 2, police4 = 2, fbi = 2,
            elusnon2 = 3, poldominator10 = 3, polcoquette4 = 3,
            riot = 4,
            policeold1 = 0, policeold2 = 0, polgreenwood = 1, polfaction2 = 2,
        },
    },

    -- FiveM Project 2026-12-04 (policecars): cop DLC cars that need a newer GTA game build than this server enforces (sv_enforceGameBuild 3258,
    -- Bottom Dollar Bounties). They stay listed so officers can see them, but cannot be bought until the build is raised
    -- to 3407 (Agents of Sabotage) or higher, because the model would not load. Remove a line here after raising the build.
    Unavailable = { polcaracara = true, polterminus = true, polcoquette4 = true, polfaction2 = true },

    Labels = {
        police = 'Stanier Cruiser', police2 = 'Buffalo Cruiser', police3 = 'Interceptor', police4 = 'Unmarked Stanier',
        police5 = 'Stanier LE Cruiser', policeb = 'Police Bike', policet = 'Transport Van',
        onx_polscout = 'Vapid Scout Interceptor 2025', elusnon = 'Annis Elegy WB Pursuit', elusnon2 = 'Annis Elegy WB Pursuit II',
        fbi = 'Unmarked Buffalo', fbi2 = 'Unmarked Granger SUV', polgauntlet = 'Gauntlet Interceptor',
        polimpaler5 = 'Impaler SZ Cruiser', polimpaler6 = 'Impaler LX Cruiser', poldominator10 = 'Dominator FX Interceptor',
        polcoquette4 = 'Coquette D10 Pursuit', riot = 'Armored Riot Van (SWAT)', sheriff = 'Sheriff Stanier',
        sheriff2 = 'Sheriff Granger SUV', pranger = 'Park Ranger Granger', polcaracara = 'Caracara Pursuit Truck',
        poldorado = 'Dorado Cruiser', polterminus = 'Terminus Patrol',
        policeold1 = 'Police Rancher', policeold2 = 'Police Roadcruiser', polgreenwood = 'Greenwood Cruiser', polfaction2 = 'Outreach Faction',
    },

    -- Other models treated as police-only (cannot be sold at Larry's / transferred, on-duty spawn only)
    ExtraModels = { polmav = true },

    -- Department livery (mod slot 48) saved on the bought car, same as the free garage
    LiveryModByJob = {
        onx_polscout = { police = 0, bcso = 2, sasp = 4 },
    },
}

-- ---------------------------------------------------------------------------
-- 3. Forfeiture (police take ownership of a criminal's car). Separate from ordinary impound.
-- ---------------------------------------------------------------------------
Config.Forfeiture = {
    MinGrade = 2,                 -- Sergeant+ (on duty) can request
    ConfirmGrade = 3,             -- a second on-duty officer confirms, or a Lieutenant+ (may confirm their own)
    RequestExpiryMinutes = 30,    -- unconfirmed requests expire
    AppealDays = 3,               -- seizure garage hold before the car goes to auction
    NearDistance = 10.0,          -- if the car is out on the map the officer must be this close to it

    -- The MDT report must carry one of these charges against the car's owner, and the report must be
    -- linked to an MDT case or carry an active warrant for the owner.
    ChargeCode = 'P.C. 99001',
    ChargeLabel = 'Vehicle Forfeiture - Vehicle Used in a Felony',
    ExtraChargeLabels = {},       -- other penal code labels that also allow forfeiture

    SeizedSeller = 'LSPD_SEIZED', -- seller id on Larry's lot for police auction cars
    Society = 'police',           -- Renewed-Banking account that gets auction money
    MinAuctionPrice = 1000,
    LotCapacity = 25,             -- Larry's lot spots (qbx_vehiclesales config/client.lua vehicleSpots)
    ReturnGarage = 'motelgarage', -- overturned seizures go back here if the old garage is unknown
    CheckEveryMinutes = 10,
}
