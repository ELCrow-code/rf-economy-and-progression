-- FiveM Project: fp_progression - remembers which level rewards a character already received,
-- so a reward can never be given twice. XP itself lives in sd-levels' table (players_xp).
-- The resource also creates this table by itself on start, so running this file is optional.
CREATE TABLE IF NOT EXISTS `fp_progression_claims` (
  `citizenid` VARCHAR(50) NOT NULL,
  `track` VARCHAR(20) NOT NULL,
  `level` INT NOT NULL,
  `claimed_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `track`, `level`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
