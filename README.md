# Rank & File: economy, loans and progression

Shared loan system (houses, car repairs, property sales), car value tracking and police forfeiture, the XP / level / perk systems, and custom job pieces including the hotdog stand job.

Part of the Rank & File ("The Nest") FiveM server, built on Qbox. Lua 5.4 resources using ox_lib, ox_inventory, ox_target, oxmysql and qbx_core.

| Resource | What it does | Commands | Depends on |
|---|---|---|---|
| `fp_finance` | Shared loan system for houses, LS Customs repairs and upgrades, plus a /loans menu | `/bank`, `/carloanmiss`, `/carloanpay`, `/credit`, `/loan`, `/loanmiss`, `/loanpay`, `/loans` | `ox_lib`, `oxmysql`, `qbx_core` |
| `fp_carvalue` | Tracks what players paid for each car and its upgrades (dealer buyback value), sells personal police cars, and handles police vehicle forfeiture | `/forfeit`, `/forfeitappeal`, `/forfeitconfirm`, `/forfeitrule`, `/forfeitures` | `ox_lib`, `oxmysql`, `qbx_core`, `qbx_garages` |
| `fp_progression` | Rank & File: one progression system (Wheelman, Outdoors, Hustler, Lawman) built on sd-levels | `/progressgive`, `/progressinfo`, `/progressset` | `ox_lib`, `oxmysql`, `qbx_core`, `sd-levels` |
| `fp_leveling` | Players earn XP for police, EMS and gang work, and are promoted automatically | `/givexp`, `/xp` | `ox_lib`, `oxmysql`, `qbx_core` |
| `fp_perks` | Rank & File: modest level-gated perks (GTA skill stats, sprint and swim speed, carry weight) | - | `fp_progression`, `ox_inventory`, `ox_lib`, `qbx_core` |
| `fp_jobs` | Custom jobs: hotdog stand (push, or load into a pickup / van / flatbed), courthouse law desk, car dealer desk, vineyard wine buyer | `/unloadstand`, `/adminunloadstand` | `ox_lib`, `ox_inventory`, `ox_target`, `qbx_core` |

## Install

1. Copy the resource folder(s) you want into your server's `resources/` directory.
2. Import any `*.sql` file inside a resource into your database (see that resource's README or `HOW_TO_EDIT.txt`).
3. Add `ensure <resource>` to `server.cfg` after its dependencies (ox_lib, oxmysql, qbx_core and the others listed above).
4. Each resource keeps its tunable numbers in `config.lua`. Edit that, then `restart <resource>`.

## What is not included

No Rockstar / GTA files, no third-party scripts, no downloaded packs, no `server.cfg`, no secrets. Webhooks, passwords and IDs are read from server convars or config at runtime and are not stored here. Sample names in UI previews are made up.

Built by ElCrow (Dominic Gil) with AI assistance.
