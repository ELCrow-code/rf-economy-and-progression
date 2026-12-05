fp_perks (Rank & File) - FiveM Project
======================================
Small, level-gated bonuses. Edit config.lua to change any of them.
Types: GTA stats (Driving, Stamina, Lung, Stealth, Shooting, Strength), sprint/swim speed (capped at +10%),
and extra carry weight (grams, capped at +12 kg total).
Each perk SETS a total for its track (no stacking inside one track). Carry bonuses add up across tracks.

Perk list
  WHEELMAN  L2 Driving 20 | L4 +1kg | L6 Driving 45 | L9 Driving 70 | L11 +2kg | L13 Driving 90
  OUTDOORS  L2 Stamina 20 | L4 +2kg | L6 Stamina 40, Lung 30, sprint +3% | L8 Lung 55 | L10 +4kg
            L12 Lung 80, swim +5% | L14 Stamina 70, sprint +5%
  HUSTLER   L2 Stealth 20 | L4 +1kg | L7 Stealth 50 | L10 +3kg | L13 Stealth 80
  LAWMAN    L2 Shooting 20 | L4 Strength 20 | L6 +1kg | L8 Shooting 45 | L10 Strength 45, Stamina 30
            L12 Shooting 70 | L14 +2kg, Strength 65
  Max total carry bonus about 11 kg.

Exports (server): GetUnlocks(track), GetEffective(src)
Notes: carry weight uses exports.ox_inventory:SetMaxWeight with base = convar inventory:weight (default 30000).
