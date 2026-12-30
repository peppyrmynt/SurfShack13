-- Run offline against a backed-up 5.30 database.
-- Create one bounded profile per ckey. Never modify player/admin/ban tables.
-- For prefixed databases add the configured prefix to the table names.
CREATE TABLE `chappy_puncher_account_new` (
  `ckey` VARCHAR(32) NOT NULL,
  `profile_data` VARCHAR(4096) NOT NULL,
  `revision` INT UNSIGNED NOT NULL DEFAULT 0,
  `pending_prestiges` SMALLINT UNSIGNED NOT NULL DEFAULT 0,
  `pending_round_id` INT UNSIGNED DEFAULT NULL,
  PRIMARY KEY (`ckey`),
  KEY `chappy_pending_round` (`pending_round_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

INSERT INTO `chappy_puncher_account_new` (ckey, profile_data, pending_prestiges, pending_round_id)
SELECT best.ckey, best.profile_data, pending.total_pending, pending.latest_round
FROM (
  SELECT ckey, profile_data,
    ROW_NUMBER() OVER (
      PARTITION BY ckey
      ORDER BY earned_rank DESC,
        CASE WHEN JSON_VALID(profile_data)
          THEN CAST(JSON_UNQUOTE(JSON_EXTRACT(profile_data, '$.lifetime_earned')) AS UNSIGNED)
          ELSE 0 END DESC,
        character_slot ASC
    ) AS row_number_for_account
  FROM `chappy_puncher`
) AS best
JOIN (
  SELECT ckey,
    SUM(CASE WHEN pending_round_id IS NOT NULL AND earned_rank > paid_rank
      THEN earned_rank - paid_rank ELSE 0 END) AS total_pending,
    MAX(CASE WHEN pending_round_id IS NOT NULL AND earned_rank > paid_rank
      THEN pending_round_id ELSE NULL END) AS latest_round
  FROM `chappy_puncher`
  GROUP BY ckey
) AS pending ON pending.ckey = best.ckey
WHERE best.row_number_for_account = 1;

-- Atomic rename: preserve the old rows for rollback/verification.
RENAME TABLE `chappy_puncher` TO `chappy_puncher_slot_backup`,
  `chappy_puncher_account_new` TO `chappy_puncher`;

INSERT INTO `schema_revision` (major, minor) VALUES (5, 31);
