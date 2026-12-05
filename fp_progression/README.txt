fp_progression (Rank & File) - FiveM Project
============================================
Four progression tracks built on sd-levels: WHEELMAN, OUTDOORS, HUSTLER, LAWMAN (levels 1-15).
Players type /progress to see their levels, titles, and the next unlock.

Everything that earns XP is decided on the SERVER. Clients cannot give themselves XP.

Exports (server)
  exports.fp_progression:AddXP(src, track, amount, reason, ignoreCap)
  exports.fp_progression:Award(src, activity, opts)      -- opts: key, unique, mult, racers, place
  exports.fp_progression:GetLevel(src, track)            -- level, xp, percent, loaded
  exports.fp_progression:GetXP / HasLevel / GetAllLevels / GetTitle / GetTracks / GetCurve
Events (server): fp_progression:levelChanged, fp_progression:levelUp
Client export:   exports.fp_progression:OpenMenu()

Anti-farm (all per character, in memory)
  1. cooldown per activity   2. soft cap (after N awards in an hour the rest pay 25%)
  3. hourly cap per track (Wheelman 600, others 500)   4. unique keys (same call/contract paid once)
  Caps reset when fp_progression restarts.

Where to change things: config.lua (XP per activity, caps, titles, milestone rewards).
Milestone rewards (once per character): levels 3, 5, 10, 15 pay bank money and starter items.

Admin (console, or ace fp_progression.admin)
  progressinfo <id>
  progressgive <id> <track> <xp>
  progressset <id> <track> <level>     (test levels do NOT pay milestone rewards)

Tables: fp_progression_claims (created automatically, never dropped). Level XP lives in sd-levels' players_xp.
