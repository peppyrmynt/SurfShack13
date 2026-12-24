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
