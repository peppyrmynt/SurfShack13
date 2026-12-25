/datum/unit_test/chappy_puncher
	var/test_save_path

/datum/unit_test/chappy_puncher/Destroy()
	if(test_save_path)
		fdel(test_save_path)
	return ..()

/datum/unit_test/chappy_puncher/Run()
	// Account and slot must both be part of the save identity.
	TEST_ASSERT_NOTEQUAL(chappy_puncher_save_path("testaccount", 1), chappy_puncher_save_path("testaccount", 2), "Slots must be separate")
	TEST_ASSERT_NOTEQUAL(chappy_puncher_save_path("testaccount", 1), chappy_puncher_save_path("anotheraccount", 1), "Accounts must be separate")
	TEST_ASSERT_NULL(chappy_puncher_save_path("../invalid", 1), "Reject invalid account paths")
	TEST_ASSERT_NULL(chappy_puncher_save_path("testaccount", 1.5), "Reject invalid slots")
	TEST_ASSERT_EQUAL(chappy_puncher_save_path("testaccount", 1), "data/player_saves/t/testaccount/crate_tycoon_1.sav", "Existing prototype saves must remain accessible")

	test_save_path = "data/chappy_puncher_test_[random_nukecode()].sav"
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile, test_save_path)
	TEST_ASSERT(profile.loaded, "New save should be playable")
	TEST_ASSERT_EQUAL(profile.balance, 0, "Fresh profile has no punches")
	TEST_ASSERT_EQUAL(profile.click_value(), 1, "Fresh profile earns one punch per click")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 0, "Fresh profile has no automation")
	TEST_ASSERT(profile.punch_chappy(), "A click should earn one punch")
	TEST_ASSERT_EQUAL(profile.balance, 1, "Exactly one punch should have been earned")
	TEST_ASSERT(!profile.punch_chappy(), "Repeated click within cooldown should be rejected")
	TEST_ASSERT_EQUAL(profile.balance, 1, "Exactly one punch should have been earned")

	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.buy_upgrade("fake_upgrade"), "Unknown upgrades must be rejected")
	TEST_ASSERT(!profile.buy_upgrade(list("loader")), "Malformed upgrade IDs must be rejected")
	TEST_ASSERT(!profile.buy_upgrade("loader"), "Purchases require sufficient punches")

	profile.balance = 100
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("loader"), "Player should be able to buy their first Ripley rig")
	TEST_ASSERT_EQUAL(profile.balance, 25, "Purchase must deduct the correct cost")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 1, "A Ripley rig produces one punch per second")
	TEST_ASSERT_EQUAL(profile.upgrade_cost("loader"), 300, "The next level should cost more")

	// Cross a timestamp digit boundary and only count time once.
	profile.last_update = "1799999990"
	profile.accrue("1800000010")
	TEST_ASSERT_EQUAL(profile.balance, 45, "Elapsed time must be counted once")
	profile.accrue("1800000010")
	TEST_ASSERT_EQUAL(profile.balance, 45, "Elapsed time must be counted once")
	profile.accrue("1800000000")
	TEST_ASSERT_EQUAL(profile.balance, 45, "Clock regressions cannot generate punches")
	profile.accrue("1800100000")
	TEST_ASSERT_EQUAL(profile.balance, 28845, "Idle production is capped at eight hours")

	// Write and reload the real savefile format, as happens at a round restart.
	TEST_ASSERT(profile.save_profile(), "Dirty profile was not saved")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile, test_save_path)
	TEST_ASSERT(reloaded.loaded, "Saved profile did not load")
	TEST_ASSERT_EQUAL(reloaded.balance, profile.balance, "Balance must survive reload")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 1, "Upgrade levels must survive reload")
	TEST_ASSERT_EQUAL(reloaded.last_update, profile.last_update, "Last production time must survive reload")
	reloaded.accrue("1800100005")
	TEST_ASSERT_EQUAL(reloaded.balance, 28850, "Passive earnings must continue from the last checkpoint")

	reloaded.balance = 10000000
	reloaded.accrue("1800100015")
	TEST_ASSERT_EQUAL(reloaded.balance, 10000000, "Punches must stay inside the numeric cap")
	reloaded.levels["loader"] = 30
	TEST_ASSERT(!reloaded.buy_upgrade("loader"), "Cannot purchase an upgrade above the level cap")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 30, "Maxed level must stay unchanged")

/datum/unit_test/chappy_puncher_progression
	var/test_save_path

/datum/unit_test/chappy_puncher_progression/Destroy()
	if(test_save_path)
		fdel(test_save_path)
	return ..()

/datum/unit_test/chappy_puncher_progression/Run()
	test_save_path = "data/chappy_puncher_progression_test_[random_nukecode()].sav"
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile, test_save_path)
	// Pin timestamps whenever a test needs an exact balance independent of wall time.
	profile.last_update = "2147483647"
	// Bulk buying uses the full escalating price, not the price of the first level.
	profile.gain(1000)
	TEST_ASSERT(!profile.buy_upgrade("gloves", "999"), "Unknown bulk quantity must be rejected")
	TEST_ASSERT(!profile.buy_upgrade("gloves", list("max")), "Malformed bulk quantity must be rejected")
	TEST_ASSERT(profile.buy_upgrade("gloves", "5"), "Buy as many as affordable, up to five")
	TEST_ASSERT_EQUAL(profile.levels["gloves"], 4, "Only four levels are affordable")
	TEST_ASSERT_EQUAL(profile.balance, 250, "Bulk cost is 25 + 100 + 225 + 400")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("loader", "max"), "Buy max should purchase affordable automation")
	TEST_ASSERT_EQUAL(profile.levels["loader"], 1, "Only one Ripley is affordable")
	TEST_ASSERT_EQUAL(profile.balance, 175, "Correct remaining wallet after purchase")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.prestige(), "Cannot prestige before threshold")
	profile.gain(499000)
	TEST_ASSERT_EQUAL(profile.prestige_reward(), 2, "Prestige reward depends on generated punches, not wallet")
	TEST_ASSERT(profile.prestige(), "Eligible run should prestige")
	TEST_ASSERT_EQUAL(profile.cores, 2, "Prestige awards reactor cores")
	TEST_ASSERT_EQUAL(profile.balance, 0, "Prestige resets wallet")
	TEST_ASSERT_EQUAL(profile.levels["loader"], 0, "Prestige resets automation")
	TEST_ASSERT_EQUAL(profile.lifetime_earned, 500000, "Prestige preserves lifetime stats")
	TEST_ASSERT_EQUAL(profile.prestige_rank, 1, "Prestige increases rank")
	TEST_ASSERT("prestige" in profile.achievements, "Prestige grants achievement")

	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_perk("actuators"), "Buy a permanent upgrade")
	TEST_ASSERT_EQUAL(profile.click_value(), 3, "Actuator perk adds punches")
	TEST_ASSERT_EQUAL(profile.cores, 1, "Perk costs one core at level zero")
	profile.gain(1000)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("loader"), "Build automation in normal run")
	profile.last_update = "2147483647"
	var/normal_balance = profile.balance
	var/normal_earned = profile.run_earned

	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_challenge("invalid"), "Reject an unknown challenge")
	TEST_ASSERT(profile.start_challenge("autopilot"), "Start an independent challenge")
	TEST_ASSERT_EQUAL(profile.balance, 75, "Automation trial has a seed wallet")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "Starting grant is not generated production")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 0, "Normal automation is suspended")
	TEST_ASSERT_EQUAL(profile.click_value(), 0, "Manual actions disabled in automation trial")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.punch_chappy(), "Cannot bypass challenge controls")
	TEST_ASSERT(!profile.buy_perk("logistics"), "No permanent upgrades during challenges")
	TEST_ASSERT(!profile.prestige(), "Cannot prestige in challenge")
	TEST_ASSERT(!profile.finish_challenge(TRUE), "Cannot claim an unfinished trial")
	TEST_ASSERT(profile.buy_upgrade("loader"), "Seed is enough for first automation rig")

	// Reload an active challenge from its actual checkpoint.
	profile.last_update = "2147483647"
	profile.gain(25000)
	TEST_ASSERT(profile.save_profile(), "Save active challenge")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile, test_save_path)
	TEST_ASSERT(reloaded.loaded, "Active challenge save must load")
	TEST_ASSERT_EQUAL(reloaded.challenge_id, "autopilot", "Challenge mode persists")
	TEST_ASSERT_EQUAL(reloaded.run_earned, 25000, "Challenge earnings persist")
	TEST_ASSERT_EQUAL(reloaded.perk_levels["actuators"], 1, "Permanent perks persist")
	TEST_ASSERT_EQUAL(reloaded.balance, 25000, "Challenge wallet persists")
	TEST_ASSERT(reloaded.finish_challenge(TRUE), "Completed challenge can claim reward")
	TEST_ASSERT_EQUAL(reloaded.cores, 3, "Award challenge cores once")
	TEST_ASSERT_EQUAL(reloaded.balance, normal_balance, "Restore normal wallet exactly")
	TEST_ASSERT_EQUAL(reloaded.run_earned, normal_earned, "Restore normal generation stats")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 1, "Restore normal automation")
	TEST_ASSERT_EQUAL(reloaded.click_value(), 3, "Restore permanent output bonuses")
	TEST_ASSERT("challenge" in reloaded.achievements, "Challenge completion unlocks achievement")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(!reloaded.start_challenge("autopilot"), "Completed challenge cannot be farmed")
	TEST_ASSERT(!reloaded.finish_challenge(TRUE), "Cannot claim twice")
	reloaded.last_update = "2147483647"
	TEST_ASSERT(reloaded.start_challenge("bare_fists"), "Start manual-only trial")
	COOLDOWN_RESET(reloaded, action_cooldown)
	reloaded.gain(1000)
	TEST_ASSERT(!reloaded.buy_upgrade("loader"), "No automation in manual-only trial")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Abandon incomplete challenge")
	TEST_ASSERT_EQUAL(reloaded.balance, normal_balance, "Abandon restores normal wallet")
	TEST_ASSERT_EQUAL(reloaded.cores, 3, "No reward for abandoning")

	COOLDOWN_RESET(reloaded, action_cooldown)
	reloaded.last_update = "2147483647"
	TEST_ASSERT(reloaded.start_challenge("low_power"), "Start power-limited trial")
	TEST_ASSERT_EQUAL(reloaded.upgrade_cost("loader"), 150, "Power-limited equipment costs double")
	reloaded.levels["conveyor"] = 1
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), 2, "Power-limited automation produces half")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Return from power-limited trial")
	COOLDOWN_RESET(reloaded, action_cooldown)
	reloaded.last_update = "2147483647"
	TEST_ASSERT(reloaded.start_challenge("limited_taps"), "Start limited-controls trial")
	reloaded.run_clicks = 99
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.punch_chappy(), "Last allowed click succeeds")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(!reloaded.punch_chappy(), "101st click fails server-side")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Return from limited-controls trial")

	// Verify the old save format upgrades in place without losing equipment.
	var/savefile/legacy_file = new(test_save_path)
	var/list/legacy = list("version" = 1, "balance" = 100, "levels" = list("loader" = 2), "last_update" = "1800100000")
	WRITE_FILE(legacy_file["profile"], legacy)
	var/datum/chappy_puncher_profile/migrated = allocate(/datum/chappy_puncher_profile, test_save_path)
	TEST_ASSERT(migrated.loaded, "Version one saves must remain playable")
	TEST_ASSERT_EQUAL(migrated.balance, 100, "Migration retains wallet")
	TEST_ASSERT_EQUAL(migrated.levels["loader"], 2, "Migration retains equipment")
	TEST_ASSERT_EQUAL(migrated.run_earned, 475, "Migration reconstructs known historical earnings")
	TEST_ASSERT(migrated.dirty, "Migrated profile should be checkpointed")
