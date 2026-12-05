-- FiveM Project: job and gang XP, one row per character + job or gang
CREATE TABLE IF NOT EXISTS `fp_leveling` (
  `citizenid` VARCHAR(50) NOT NULL,
  `track_type` VARCHAR(10) NOT NULL,
  `track_name` VARCHAR(50) NOT NULL,
  `xp` INT NOT NULL DEFAULT 0,
  `xp_at_grade` INT NOT NULL DEFAULT 0,
  `last_grade` INT NOT NULL DEFAULT 0,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `track_type`, `track_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
