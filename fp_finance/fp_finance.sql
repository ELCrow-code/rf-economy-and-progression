-- FiveM Project: financing
-- Loan records and a per-character credit score. Safe to run more than once.

CREATE TABLE IF NOT EXISTS `fp_loans` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `citizenid` VARCHAR(50) NOT NULL,
  `loan_type` VARCHAR(32) NOT NULL,
  `reference_id` VARCHAR(64) DEFAULT NULL,
  `label` VARCHAR(128) NOT NULL,
  `principal` INT NOT NULL,
  `interest` INT NOT NULL DEFAULT 0,
  `balance` INT NOT NULL,
  `payment_amount` INT NOT NULL,
  `payments_left` INT NOT NULL,
  `payments_total` INT NOT NULL,
  `down_payment` INT NOT NULL,
  `interval_minutes` INT NOT NULL,
  `play_minutes` INT NOT NULL DEFAULT 0,
  `missed_payments` INT NOT NULL DEFAULT 0,
  `status` VARCHAR(24) NOT NULL DEFAULT 'active',
  `metadata` LONGTEXT DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_fp_loans_citizen_status` (`citizenid`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `fp_credit` (
  `citizenid` VARCHAR(50) NOT NULL,
  `score` INT NOT NULL DEFAULT 600,
  `on_time_payments` INT NOT NULL DEFAULT 0,
  `missed_payments` INT NOT NULL DEFAULT 0,
  `loans_paid` INT NOT NULL DEFAULT 0,
  `lifetime_borrowed` INT NOT NULL DEFAULT 0,
  `lifetime_repaid` INT NOT NULL DEFAULT 0,
  PRIMARY KEY (`citizenid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
