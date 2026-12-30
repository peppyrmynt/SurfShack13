/datum/unit_test/chappy_puncher_preload/Run()
	// Cover both everyday PDAs and special PDAs that opt out of the normal app list.
	var/list/pda_types = list(
		/obj/item/modular_computer/pda,
		/obj/item/modular_computer/pda/assistant,
		/obj/item/modular_computer/pda/clear,
		/obj/item/modular_computer/pda/syndicate_contract_uplink,
	)
	for(var/pda_type as anything in pda_types)
		var/obj/item/modular_computer/pda/test_pda = allocate(pda_type)
		var/datum/computer_file/program/chappy_puncher/game = locate() in test_pda.stored_files
		TEST_ASSERT_NOTNULL(game, "[pda_type] must preload Slappy Chappy")
		TEST_ASSERT_EQUAL(game.size, 0, "Slappy Chappy must take no PDA storage")
		TEST_ASSERT_EQUAL(game.filedesc, "Slappy Chappy Autoclicker TM", "Every PDA displays the new game title")
		TEST_ASSERT_EQUAL(game.filename, "chappypuncher", "The stable program ID preserves compatibility")

		var/used_storage = test_pda.used_capacity
		TEST_ASSERT(test_pda.remove_file(game), "Slappy Chappy should remain removable")
		TEST_ASSERT_EQUAL(test_pda.used_capacity, used_storage, "Removing the game must not change storage usage")

		var/datum/computer_file/program/chappy_puncher/reinstalled = allocate(/datum/computer_file/program/chappy_puncher)
		TEST_ASSERT(test_pda.store_file(reinstalled), "Slappy Chappy can be reinstalled")
		TEST_ASSERT_EQUAL(test_pda.used_capacity, used_storage, "Reinstalling the game must not consume PDA storage")

/datum/unit_test/chappy_puncher/Run()
	// The save identity is only the canonical authenticated ckey.
	TEST_ASSERT(chappy_puncher_valid_ckey("testaccount"), "Accept a canonical ckey")
	TEST_ASSERT(chappy_puncher_valid_ckey("anotheraccount"), "Accept another independent ckey")
	TEST_ASSERT(!chappy_puncher_valid_ckey("../invalid"), "Reject invalid account paths")
	TEST_ASSERT(!chappy_puncher_valid_ckey("test'; DROP TABLE player;--"), "Reject SQL metacharacters in account identifiers")
	TEST_ASSERT(!chappy_puncher_valid_ckey(list("testaccount")), "Reject malformed identities")

	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile/test_critical)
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

	// Only live processing ticks advance production. No timestamp is persisted.
	TEST_ASSERT(profile.produce(2), "A powered PDA tick produces two seconds of punches")
	TEST_ASSERT_EQUAL(profile.balance, 27, "Production matches the simulated tick")
	profile.produce(10000)
	TEST_ASSERT_EQUAL(profile.balance, 32, "Large tick durations cannot grant offline production")
	var/snapshot = profile.serialize_profile()
	TEST_ASSERT(length(snapshot) <= 4096, "Profile must fit the bounded SQL row")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(snapshot)), "SQL profile snapshot must reload")
	TEST_ASSERT_EQUAL(reloaded.balance, profile.balance, "Balance survives reload without offline gain")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 1, "Upgrade levels survive reload")
	TEST_ASSERT_EQUAL(reloaded.production_remainder, 0, "No offline production remainder survives")
	TEST_ASSERT_EQUAL(reloaded.click_value(SKILL_LEVEL_LEGENDARY), 7, "Legendary gaming adds six manual punches")
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), 1, "Gaming does not multiply automation")
	reloaded.saving = TRUE
	TEST_ASSERT(!reloaded.produce(2), "Cannot mutate a snapshot while it is being saved")
	TEST_ASSERT(!reloaded.punch_chappy(), "Cannot punch while saving")
	reloaded.saving = FALSE
	reloaded.balance = 10000000
	reloaded.produce(2)
	TEST_ASSERT_EQUAL(reloaded.balance, 10000000, "Punches must stay inside the numeric cap")
	reloaded.levels["loader"] = 30
	TEST_ASSERT(!reloaded.buy_upgrade("loader"), "Cannot purchase an upgrade above the level cap")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 30, "Maxed level must stay unchanged")

/datum/unit_test/chappy_puncher_feedback/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT_EQUAL(profile.production_status(1, 0), "no_equipment", "A fresh fleet explains why it cannot produce")
	TEST_ASSERT_EQUAL(profile.production_status(0, 10), "storage", "Storage pauses production regardless of equipment")
	TEST_ASSERT_EQUAL(profile.production_status(0.5, 10), "remote", "Other z-levels explain the reduced output")
	TEST_ASSERT_EQUAL(profile.production_status(1, 10), "active", "An active fleet reports normal output")
	profile.saving = TRUE
	TEST_ASSERT_EQUAL(profile.production_status(1, 10), "saving", "Saving takes priority over normal output")
	profile.saving = FALSE
	profile.balance = 10000000
	TEST_ASSERT_EQUAL(profile.production_status(1, 10), "capacity", "A full balance reports the capacity limit")
	profile.balance = 0
	profile.challenge_id = "bare_fists"
	TEST_ASSERT_EQUAL(profile.production_status(1, 0), "manual_drill", "The manual drill explains its production restriction")
	profile.challenge_id = "low_power"
	TEST_ASSERT_EQUAL(profile.production_status(1, 5), "low_power", "The delamination drill explains reduced output")
	profile.challenge_id = ""
	profile.prestige_rank = 7
	profile.lifetime_earned = 750
	profile.hunt_wins = 2
	profile.levels["loader"] = 1
	profile.levels["mauler"] = 2
	profile.completed_challenges += "bare_fists"
	var/snapshot = profile.serialize_profile()
	var/list/progress = profile.achievement_progress("ten_prestiges")
	TEST_ASSERT_EQUAL(progress["current"], 7, "Prestige progress reads the current rank")
	TEST_ASSERT_EQUAL(progress["target"], 10, "No Life requires ten prestiges")
	progress = profile.achievement_progress("thousand")
	TEST_ASSERT_EQUAL(progress["current"], 750, "Punch progress reads saved lifetime production")
	progress = profile.achievement_progress("bubblegum")
	TEST_ASSERT_EQUAL(progress["current"], 2, "Boss progress reads current shift wins")
	TEST_ASSERT_EQUAL(progress["target"], 4, "The final Lavaland boss requires all four wins")
	progress = profile.achievement_progress("max_equipment")
	TEST_ASSERT_EQUAL(progress["current"], 2, "Equipment progress selects the closest level cap")
	TEST_ASSERT_EQUAL(progress["target"], 3, "The Mauler's cap is three")
	progress = profile.achievement_progress("full_fleet")
	TEST_ASSERT_EQUAL(progress["current"], 2, "Fleet progress counts distinct automated mechs")
	TEST_ASSERT_EQUAL(progress["target"], 7, "All seven automated mech models are required")
	progress = profile.achievement_progress("all_challenges")
	TEST_ASSERT_EQUAL(progress["current"], 1, "Drill progress counts completed certifications")
	TEST_ASSERT_EQUAL(progress["target"], length(profile.challenge_specs), "Drill total follows the actual catalogue")
	for(var/list/entry as anything in profile.achievement_data())
		TEST_ASSERT(entry["id"] != "revenge", "Progress must not reveal the secret fight early")
	TEST_ASSERT_EQUAL(profile.serialize_profile(), snapshot, "Reading UI progress must not modify the persisted profile")

/datum/unit_test/chappy_puncher_progression/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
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
	profile.gain(1999000)
	TEST_ASSERT_EQUAL(profile.prestige_reward(), 2, "Prestige reward depends on generated punches, not wallet")
	TEST_ASSERT(profile.prestige(), "Eligible run should prestige")
	TEST_ASSERT_EQUAL(profile.cores, 2, "Prestige awards Super Matter Cores")
	TEST_ASSERT_EQUAL(profile.balance, 0, "Prestige resets wallet")
	TEST_ASSERT_EQUAL(profile.levels["loader"], 1, "Prestige starts with a single Ripley")
	TEST_ASSERT_EQUAL(profile.levels["gloves"], 0, "Other equipment resets on prestige")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "The free Ripley gives no generated punches")
	TEST_ASSERT_EQUAL(profile.lifetime_earned, 2000000, "Prestige preserves lifetime stats")
	TEST_ASSERT_EQUAL(profile.prestige_rank, 1, "Prestige increases rank")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 100, "One prestige earns exactly 100 Doubloons even when it yields two cores")
	profile.pending_prestiges = 0
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 0, "Clearing pending rewards prevents repeated settlement")
	TEST_ASSERT("prestige" in profile.achievements, "Prestige grants achievement")

	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_perk("actuators"), "Buy a permanent upgrade")
	TEST_ASSERT_EQUAL(profile.click_value(), 3, "Actuator perk adds punches")
	TEST_ASSERT_EQUAL(profile.cores, 1, "Perk costs one core at level zero")
	profile.gain(1000)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("loader"), "Build automation in normal run")
	var/normal_balance = profile.balance
	var/normal_earned = profile.run_earned

	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_challenge("invalid"), "Reject an unknown challenge")
	TEST_ASSERT(profile.start_challenge("autopilot"), "Start an independent challenge")
	TEST_ASSERT_EQUAL(profile.balance, 475, "Automation trial funds a Ripley and Clarke")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "Starting grant is not generated production")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 0, "Normal automation is suspended")
	TEST_ASSERT_EQUAL(profile.click_value(), 0, "Manual actions disabled in automation trial")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.punch_chappy(), "Cannot bypass challenge controls")
	TEST_ASSERT(!profile.buy_perk("logistics"), "No permanent upgrades during challenges")
	TEST_ASSERT(!profile.prestige(), "Cannot prestige in challenge")
	TEST_ASSERT(!profile.finish_challenge(TRUE), "Cannot claim an unfinished trial")
	TEST_ASSERT(profile.buy_upgrade("loader"), "Seed is enough for first automation rig")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("conveyor"), "Silicon crew can fund the second model immediately")
	TEST_ASSERT_EQUAL(profile.balance, 0, "The two starter mechs use the grant exactly")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "Spending the drill grant does not count as production")

	// Reload an active challenge from its actual checkpoint.
	profile.gain(25000)
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Active challenge SQL snapshot must load")
	TEST_ASSERT_EQUAL(reloaded.click_value(SKILL_LEVEL_LEGENDARY), 0, "Gaming cannot bypass disabled manual controls")
	TEST_ASSERT_EQUAL(reloaded.challenge_id, "autopilot", "Challenge mode persists")
	TEST_ASSERT_EQUAL(reloaded.run_earned, 25000, "Challenge earnings persist")
	TEST_ASSERT_EQUAL(reloaded.perk_levels["actuators"], 1, "Permanent perks persist")
	TEST_ASSERT_EQUAL(reloaded.balance, 25000, "Challenge wallet persists")
	TEST_ASSERT(reloaded.finish_challenge(TRUE), "Completed challenge can claim reward")
	TEST_ASSERT_EQUAL(reloaded.cores, 3, "Award challenge cores once")
	TEST_ASSERT_EQUAL(reloaded.balance, normal_balance, "Restore normal wallet exactly")
	TEST_ASSERT_EQUAL(reloaded.run_earned, normal_earned, "Restore normal generation stats")
	TEST_ASSERT_EQUAL(reloaded.levels["loader"], 2, "Restore both the starter and the purchased Ripley")
	TEST_ASSERT_EQUAL(reloaded.click_value(), 3, "Restore permanent output bonuses")
	TEST_ASSERT("challenge" in reloaded.achievements, "Challenge completion unlocks achievement")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(!reloaded.start_challenge("autopilot"), "Completed challenge cannot be farmed")
	TEST_ASSERT(!reloaded.finish_challenge(TRUE), "Cannot claim twice")
	TEST_ASSERT(reloaded.start_challenge("bare_fists"), "Start manual-only trial")
	TEST_ASSERT_EQUAL(reloaded.click_value(SKILL_LEVEL_LEGENDARY), 1, "Gaming bonus cannot bypass challenge restrictions")
	COOLDOWN_RESET(reloaded, action_cooldown)
	reloaded.gain(1000)
	TEST_ASSERT(!reloaded.buy_upgrade("loader"), "No automation in manual-only trial")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Abandon incomplete challenge")
	TEST_ASSERT_EQUAL(reloaded.balance, normal_balance, "Abandon restores normal wallet")
	TEST_ASSERT_EQUAL(reloaded.cores, 3, "No reward for abandoning")

	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.start_challenge("low_power"), "Start power-limited trial")
	TEST_ASSERT_EQUAL(reloaded.upgrade_cost("loader"), 150, "Power-limited equipment costs double")
	TEST_ASSERT_EQUAL(reloaded.levels["fabricator"], 1, "The delamination drill has a loaner Gygax")
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), 10, "The loaner runs at half output")
	reloaded.levels["conveyor"] = 1
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), 12, "Power-limited automation halves the total, rounded down")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Return from power-limited trial")
	TEST_ASSERT_EQUAL(reloaded.levels["fabricator"], 0, "Loaned mechs stay in the drill")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.start_challenge("limited_taps"), "Start limited-controls trial")
	reloaded.run_clicks = 99
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.punch_chappy(), "Last allowed click succeeds")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(!reloaded.punch_chappy(), "101st click fails server-side")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(reloaded.finish_challenge(FALSE), "Return from limited-controls trial")

	// Verify the old save format upgrades in place without losing equipment.
	var/list/legacy = list("version" = 1, "balance" = 100, "levels" = list("loader" = 2), "last_update" = "1800100000")
	var/datum/chappy_puncher_profile/migrated = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(migrated.load_saved_data(legacy), "Version one saves must remain playable")
	TEST_ASSERT_EQUAL(migrated.balance, 100, "Migration retains wallet")
	TEST_ASSERT_EQUAL(migrated.levels["loader"], 2, "Migration retains equipment")
	TEST_ASSERT_EQUAL(migrated.run_earned, 475, "Migration reconstructs known historical earnings")
	TEST_ASSERT(migrated.dirty, "Migrated profile should be checkpointed")

/datum/unit_test/chappy_puncher_prestige_threshold/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT_EQUAL(profile.prestige_target_millions(), 1, "First core requires one million punches")
	profile.gain(999999)
	TEST_ASSERT(!profile.prestige(), "One punch short of first prestige")
	profile.gain(1)
	TEST_ASSERT(profile.prestige(), "One million generated punches enables prestige")
	TEST_ASSERT_EQUAL(profile.prestige_target_millions(), 2, "Second prestige requires two million punches")
	COOLDOWN_RESET(profile, action_cooldown)
	profile.gain(1999999)
	TEST_ASSERT(!profile.prestige(), "One punch short of second prestige")
	profile.gain(1)
	TEST_ASSERT(profile.prestige(), "Two million generated punches enables second prestige")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 200, "Two prestiges have two pending rewards")
	TEST_ASSERT_EQUAL(profile.prestige_target_millions(), 3, "Third prestige requires three million punches")

	profile.prestige_rank = 99
	profile.run_earned_millions = 99
	profile.run_earned = 999999
	profile.balance = 0
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.prestige(), "Precisely one punch short of 100 million")
	profile.gain(1)
	TEST_ASSERT_EQUAL(profile.run_earned_millions, 100, "100 million is represented exactly")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Large totals persist")
	TEST_ASSERT_EQUAL(reloaded.run_earned_millions, 100, "Large totals reload exactly")
	TEST_ASSERT(reloaded.prestige(), "Final rank is attainable")
	TEST_ASSERT_EQUAL(reloaded.prestige_rank, 100, "Final prestige rank")
	TEST_ASSERT(!reloaded.prestige(), "Prestige remains capped at rank 100")

/datum/unit_test/chappy_puncher_manual_limit/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.manual_clicks_this_round = 4999
	TEST_ASSERT_EQUAL(profile.manual_clicks_remaining(), 1, "One manual punch remains")
	TEST_ASSERT(profile.punch_chappy(), "Final allowed manual click succeeds")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.punch_chappy(), "Manual clicks are limited server-side")
	profile.reset_run(0)
	TEST_ASSERT(!profile.punch_chappy(), "Resetting a run doesn't reset the shift limit")
	TEST_ASSERT(profile.start_challenge("bare_fists"), "Can still enter a challenge")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.punch_chappy(), "Challenge cannot bypass the shift limit")
	TEST_ASSERT(profile.finish_challenge(FALSE), "Return to normal training")
	COOLDOWN_RESET(profile, action_cooldown)
	profile.gain(1000000)
	TEST_ASSERT(profile.prestige(), "Prestige is available after the manual budget runs out")
	TEST_ASSERT_EQUAL(profile.balance, 0, "The starter mech cannot be cashed out")
	TEST_ASSERT_EQUAL(profile.manual_clicks_remaining(), 0, "Prestige does not reset the shift limit")
	TEST_ASSERT(profile.produce(2), "The free Ripley can restart a run after all clicks are spent")
	TEST_ASSERT_EQUAL(profile.balance, 2, "Only live production accrues after prestige")

/datum/unit_test/chappy_puncher_automation_location/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.levels["loader"] = 1
	TEST_ASSERT(profile.produce(2, 1), "Full-speed production on station/Lavaland")
	TEST_ASSERT_EQUAL(profile.balance, 2, "Full output")
	TEST_ASSERT(profile.produce(2, 0.5), "Half-speed production away from station/Lavaland")
	TEST_ASSERT_EQUAL(profile.balance, 3, "Half output")
	TEST_ASSERT(!profile.produce(10, 0), "Storage prevents passive production")
	TEST_ASSERT_EQUAL(profile.balance, 3, "No production while inside a locker")
	TEST_ASSERT(!profile.produce(1, 0.5), "Fractional half-speed production waits for another tick")
	TEST_ASSERT(profile.produce(1, 0.5), "Half punches accumulate without rounding up")
	TEST_ASSERT_EQUAL(profile.balance, 4, "Exactly one punch for two half-speed seconds")
	TEST_ASSERT(profile.produce(2, 1), "Full production resumes after leaving storage")
	TEST_ASSERT_EQUAL(profile.balance, 6, "No catch-up production")

	// Use actual map traits, regardless of station map or z-level numbering.
	var/list/station_levels = SSmapping.levels_by_trait(ZTRAIT_STATION)
	for(var/z_level in station_levels)
		TEST_ASSERT_EQUAL(chappy_puncher_z_multiplier(z_level), 1, "Every station z-level has full production")
	for(var/z_level in SSmapping.levels_by_trait(ZTRAIT_LAVA_RUINS))
		TEST_ASSERT_EQUAL(chappy_puncher_z_multiplier(z_level), 1, "Every Lavaland z-level has full production")
	for(var/z_level in SSmapping.levels_by_trait(ZTRAIT_CENTCOM))
		TEST_ASSERT_EQUAL(chappy_puncher_z_multiplier(z_level), 0.5, "CentCom has half production")
	var/obj/structure/closet/locker = allocate(/obj/structure/closet)
	var/mob/living/carbon/human/player = allocate(/mob/living/carbon/human/consistent)
	player.forceMove(locker)
	TEST_ASSERT_EQUAL(chappy_puncher_production_multiplier(player), 0, "Being inside a locker stops automation")
	player.forceMove(get_turf(locker))
	TEST_ASSERT(chappy_puncher_production_multiplier(player) > 0, "Leaving a locker resumes automation")

/// Runtime database test; writes only a synthetic account in the disposable CI database.
/datum/unit_test/chappy_puncher_database
	var/test_ckey
	var/owns_test_account = FALSE

/datum/unit_test/chappy_puncher_database/Run()
	if(!(CONFIG_GET(string/feedback_database) in list("tg_ci", "tg_ci_prefixed")))
		return
	TEST_ASSERT(SSdbcore.IsConnected(), "CI database must be available")
	test_ckey = "chappytest[random_nukecode()][random_nukecode()]"
	var/datum/db_query/query = SSdbcore.NewQuery(
		"INSERT INTO [format_table_name("player")] (ckey, firstseen, lastseen, ip, computerid, metacoins) VALUES (:ckey, NOW(), NOW(), 0, '0', 0)",
		list("ckey" = test_ckey),
	)
	owns_test_account = query.Execute()
	qdel(query)
	TEST_ASSERT(owns_test_account, "Create isolated CI wallet")

	// Run assertions in a helper so early assertion failures still clean up.
	check_database_profiles()

	SSmodular_computers.chappy_manual_clicks -= test_ckey
	SSmodular_computers.chappy_puncher_profiles -= test_ckey

	// Only remove the exact synthetic account that this test inserted.
	query = SSdbcore.NewQuery(
		"DELETE FROM [format_table_name("chappy_puncher")] WHERE ckey = :ckey",
		list("ckey" = test_ckey),
	)
	query.Execute()
	qdel(query)
	query = SSdbcore.NewQuery(
		"DELETE FROM [format_table_name("player")] WHERE ckey = :ckey",
		list("ckey" = test_ckey),
	)
	query.Execute()
	qdel(query)

/datum/unit_test/chappy_puncher_database/proc/check_database_profiles()
	var/datum/chappy_puncher_profile/first = allocate(/datum/chappy_puncher_profile)
	first.account_ckey = test_ckey
	TEST_ASSERT(first.load_database(), "Create a database-backed profile")
	var/datum/chappy_puncher_profile/stale = allocate(/datum/chappy_puncher_profile)
	stale.account_ckey = test_ckey
	TEST_ASSERT(stale.load_database(), "Load the same revision into a second profile")

	TEST_ASSERT(GLOB.round_id, "CI has an initialized database round")
	first.gain(1000000)
	TEST_ASSERT(first.prestige(), "Prestige checkpoints without crediting the account")
	TEST_ASSERT_EQUAL(first.pending_doubloons(), 100, "Prestige reward is pending")
	TEST_ASSERT_EQUAL(first.pending_prestiges, 1, "The pending reward is recorded separately from rank")
	TEST_ASSERT_EQUAL(first.pending_round_id, GLOB.round_id, "Reward is bound to the server round")
	stale.gain(1000000)
	stale.prestige()
	TEST_ASSERT(!stale.loaded, "A stale revision must be rejected, not overwrite or pay again")
	TEST_ASSERT(stale.load_database(), "Reload the authoritative database profile")
	TEST_ASSERT_EQUAL(stale.prestige_rank, 1, "No duplicate prestige was committed")
	TEST_ASSERT_EQUAL(stale.pending_prestiges, 1, "The existing reward remains pending")

	COOLDOWN_RESET(first, action_cooldown)
	first.gain(2000000)
	TEST_ASSERT(first.prestige(), "Multiple prestiges can accumulate in one round")
	TEST_ASSERT_EQUAL(first.pending_doubloons(), 200, "Both same-round rewards are pending")

	// The same account opens the same profile, regardless of its current character.
	SSmodular_computers.chappy_puncher_profiles[test_ckey] = first
	var/datum/chappy_puncher_profile/shared = SSmodular_computers.get_chappy_puncher_profile(test_ckey)
	TEST_ASSERT_EQUAL(shared, first, "One shared account profile")
	TEST_ASSERT_EQUAL(shared.prestige_rank, 2, "Character changes cannot reset prestige")
	TEST_ASSERT_EQUAL(read_wallet(), 0, "The actual account wallet remains unchanged during the round")

	// Exercise the atomic settlement used exclusively by the round-end callback.
	var/revision = first.db_revision
	TEST_ASSERT(!settle_chappy_puncher_prestige(test_ckey, "0", 2, revision), "A different round cannot release rewards")
	TEST_ASSERT(!settle_chappy_puncher_prestige(test_ckey, GLOB.round_id, 1, revision), "Stale pending count cannot release rewards")
	TEST_ASSERT(!settle_chappy_puncher_prestige(test_ckey, GLOB.round_id, 2, revision - 1), "Stale revision cannot release rewards")
	TEST_ASSERT(settle_chappy_puncher_prestige(test_ckey, GLOB.round_id, 2, revision), "Round-end settlement pays both prestiges")
	TEST_ASSERT_EQUAL(read_wallet(), 200, "Exactly 100 Doubloons per prestige")
	TEST_ASSERT(!settle_chappy_puncher_prestige(test_ckey, GLOB.round_id, 2, revision), "Repeated payout cannot credit twice")
	TEST_ASSERT(first.load_database(), "Reload settled profile")
	TEST_ASSERT_EQUAL(first.prestige_rank, 2, "Settlement preserves the game prestige rank")
	TEST_ASSERT_EQUAL(first.pending_doubloons(), 0, "No pending reward after settlement")
	TEST_ASSERT_NULL(first.pending_round_id, "Pending round clears only at settlement")

	SSmodular_computers.chappy_manual_clicks[test_ckey] = 4999
	COOLDOWN_RESET(first, action_cooldown)
	TEST_ASSERT(first.punch_chappy(), "The final manual click is accepted")
	COOLDOWN_RESET(first, action_cooldown)
	shared = SSmodular_computers.get_chappy_puncher_profile(test_ckey)
	TEST_ASSERT(!shared.punch_chappy(), "Reopening the shared account cannot bypass the shift limit")
	SSmodular_computers.chappy_manual_clicks -= test_ckey

/datum/unit_test/chappy_puncher_database/proc/read_wallet()
	var/datum/db_query/query = SSdbcore.NewQuery(
		"SELECT metacoins FROM [format_table_name("player")] WHERE ckey = :ckey",
		list("ckey" = test_ckey),
	)
	var/coins = -1
	if(query.Execute() && query.NextRow())
		coins = text2num("[query.item[1]]")
	qdel(query)
	return coins

/datum/unit_test/chappy_puncher_overclock/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile/test_critical)
	profile.levels["loader"] = 2
	profile.overclock_charge = 99
	TEST_ASSERT(!profile.activate_overclock(), "Overclock needs 100 accepted punches")
	TEST_ASSERT(profile.punch_chappy(), "Charge overclock with an accepted punch")
	TEST_ASSERT_EQUAL(profile.overclock_charge, 100, "Charge reaches the cap")
	TEST_ASSERT(!profile.punch_chappy(), "Rejected clicks do not charge overclock")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.activate_overclock(), "Charged normal-mode overclock activates")
	TEST_ASSERT_EQUAL(profile.overclock_charge, 0, "Activation consumes charge")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 2, "Base automation stays unchanged")
	TEST_ASSERT_EQUAL(profile.automation_rate(), 3, "Overclock boosts automation by 50 percent")
	TEST_ASSERT(profile.produce(2, 0.5), "Overclock obeys off-station production penalty")
	TEST_ASSERT_EQUAL(profile.balance, 4, "Two seconds at half power produce three punches")
	TEST_ASSERT(!profile.produce(2, 0), "Locker still blocks all automation")
	TEST_ASSERT_EQUAL(profile.balance, 4, "Locker produces nothing")
	profile.overclock_charge = 100
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.activate_overclock(), "Cannot bypass recharge cooldown")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Overclock profile saves normally")
	TEST_ASSERT_EQUAL(reloaded.overclock_charge, 0, "Charge does not carry to a new round")
	TEST_ASSERT_EQUAL(reloaded.automation_rate(), 2, "No timed boost persists")
	TEST_ASSERT("overclocked" in reloaded.achievements, "Bounded achievement persists")
	COOLDOWN_RESET(profile, overclock_active)
	TEST_ASSERT_EQUAL(profile.automation_rate(), 2, "Boost expires")
	TEST_ASSERT(profile.start_challenge("cargo_embargo"), "New cargo drill starts")
	TEST_ASSERT_EQUAL(profile.balance, 75, "Cargo drill starts with enough punches for a Ripley")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("loader"), "Cargo drill permits Ripley")
	TEST_ASSERT_EQUAL(profile.balance, 0, "The allowed purchase consumes the seed wallet")
	// Test the restriction with enough punches to afford a Gygax, rather
	// than rejecting the purchase simply because the wallet is empty.
	profile.gain(2000)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.buy_upgrade("fabricator"), "Combat exosuits are blocked during cargo embargo")
	TEST_ASSERT_EQUAL(profile.balance, 2000, "Rejected requisition does not deduct punches")
	TEST_ASSERT(!profile.punch_chappy(), "Rejected requisitions still enforce the action cooldown")
	COOLDOWN_RESET(profile, action_cooldown)
	COOLDOWN_RESET(profile, overclock_cooldown)
	TEST_ASSERT_EQUAL(profile.overclock_charge, 100, "Overclock charge remains available entering the drill")
	TEST_ASSERT(!profile.activate_overclock(), "Drills cannot overclock even with a full charge")
	profile.overclock_charge = 10
	TEST_ASSERT(profile.punch_chappy(), "Cargo drill permits manual punches")
	TEST_ASSERT_EQUAL(profile.overclock_charge, 10, "Drill punches cannot charge overclock")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.finish_challenge(TRUE), "Cannot claim before goal")
	profile.gain(75000)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.finish_challenge(TRUE), "Complete the cargo drill")
	TEST_ASSERT_EQUAL(profile.cores, 3, "One-time drill core reward")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 0, "Drills do not pay Doubloons")
	TEST_ASSERT_EQUAL(profile.levels["loader"], 2, "Normal equipment restored")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_challenge("cargo_embargo"), "Cannot farm the drill reward")

/datum/unit_test/chappy_puncher_retrofits/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT_EQUAL(profile.chassis_rate("loader", 4), 4, "No early retrofit")
	TEST_ASSERT_EQUAL(profile.chassis_rate("loader", 5), 10, "First retrofit doubles Ripley output")
	TEST_ASSERT_EQUAL(profile.chassis_rate("conveyor", 10), 150, "Second retrofit triples Clarke output")
	TEST_ASSERT_EQUAL(profile.chassis_rate("conveyor", 15), 300, "Third retrofit quadruples Clarke output")
	TEST_ASSERT_EQUAL(profile.chassis_rate("loader", 30), 120, "Industrial output is capped at four times base")
	TEST_ASSERT_EQUAL(profile.chassis_rate("fabricator", 15), 300, "Combat models have no industrial bonus")
	profile.levels["loader"] = 4
	profile.levels["conveyor"] = 9
	profile.prestige_rank = 3
	profile.perk_levels["copilot"] = 2
	profile.gain(100000)
	var/before = profile.passive_rate()
	var/preview
	for(var/list/entry as anything in profile.upgrade_data())
		if(entry["id"] == "conveyor")
			preview = entry["next_gain"]
	TEST_ASSERT(profile.buy_upgrade("conveyor"), "Buy the tenth Clarke")
	TEST_ASSERT_EQUAL(profile.passive_rate() - before, preview, "The advisor includes retrofits, rank, perks and rounding")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "An existing profile derives retrofits from equipment")
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), profile.passive_rate(), "A reload cannot stack retrofits")

/datum/unit_test/chappy_puncher_hunts/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(!profile.start_hunt(), "A hunt requires automation")
	profile.levels["conveyor"] = 1
	profile.gain(1000000)
	profile.manual_clicks_this_round = 4993
	TEST_ASSERT(!profile.start_hunt(), "Cannot start without enough manual punches to crack every plate")
	profile.manual_clicks_this_round = 0
	TEST_ASSERT(profile.start_hunt(), "Begin with the Goliath")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_hunt(), "An active hunt cannot reset its timer")
	TEST_ASSERT(!profile.start_challenge("low_power"), "Drills and hunts cannot overlap")
	TEST_ASSERT(!profile.prestige(), "Cannot swap equipment runs mid-hunt")
	TEST_ASSERT(profile.produce(2), "An armored target does not stop ordinary training")
	TEST_ASSERT_EQUAL(profile.hunt_health, 250, "Automation cannot break armor")
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_LEGENDARY), "A manual hit cracks armor")
	TEST_ASSERT(!profile.punch_chappy(), "Reject rapid duplicate manual hits")
	TEST_ASSERT_EQUAL(profile.hunt_armor, 7, "Only one armor point per accepted click, regardless of Gaming")
	for(var/hit in 1 to 7)
		COOLDOWN_RESET(profile, action_cooldown)
		TEST_ASSERT(profile.punch_chappy(), "Break the rest of the armor")
	TEST_ASSERT(!profile.produce(2, 0), "Lockers block hunt damage")
	TEST_ASSERT_EQUAL(profile.hunt_health, 250, "No damage in storage")
	TEST_ASSERT(profile.produce(2, 0.5), "Apply the location penalty")
	TEST_ASSERT_EQUAL(profile.hunt_health, 245, "Two seconds of half-rate Clarke damage")
	profile.balance = 9999999
	profile.produce(2)
	TEST_ASSERT_EQUAL(profile.hunt_health, 244, "Damage cannot exceed the amount credited at the cap")
	profile.balance = 0
	profile.levels["marauder"] = 6
	profile.produce(2)
	TEST_ASSERT_EQUAL(profile.hunt_wins, 1, "The first victory counts once")
	TEST_ASSERT_EQUAL(profile.click_value(), 2, "Each clear adds one flat punch")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 0, "Hunts do not mint Doubloons")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_hunt(), "Start the Ash Drake hunt")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.retreat(), "Retreat for free")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_hunt(), "Retry the same hunt after retreat")
	profile.hunt_timer = world.time
	profile.hunt_armor = 0
	profile.produce(2)
	TEST_ASSERT_EQUAL(profile.hunt_wins, 1, "An expired hunt cannot pay out")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("bare_fists"), "An expired hunt does not block drills")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT_EQUAL(profile.click_value(), 1, "Hunt bonuses do not affect certification")
	TEST_ASSERT(!profile.start_hunt(), "No hunts inside a drill")
	TEST_ASSERT(profile.finish_challenge(FALSE), "Restore the main run")
	for(var/target_index in 2 to length(profile.hunt_specs))
		var/list/target = profile.hunt_specs[target_index]
		COOLDOWN_RESET(profile, action_cooldown)
		TEST_ASSERT(profile.start_hunt(), "Start the next hunt")
		for(var/stage in 1 to target["stages"])
			TEST_ASSERT_EQUAL(profile.hunt_stage, stage, "Large hits cannot skip an armor phase")
			TEST_ASSERT_EQUAL(profile.hunt_armor, target["armor"], "Restore armor between stages")
			for(var/hit in 1 to target["armor"])
				COOLDOWN_RESET(profile, action_cooldown)
				TEST_ASSERT(profile.punch_chappy(), "Manual input breaks each plate")
			if(target["id"] == "revenge")
				TEST_ASSERT(profile.produce(2), "Mechs damage Chappy after the last plate breaks")
				var/exposed_health = profile.hunt_health
				COOLDOWN_RESET(profile, action_cooldown)
				TEST_ASSERT(profile.punch_chappy(), "Extra punches trigger a counter")
				TEST_ASSERT_EQUAL(profile.hunt_health, exposed_health + 10000, "Chappy heals from mistimed punches")
			var/ticks_needed = ceil(profile.hunt_health / (profile.passive_rate() * 2))
			for(var/tick in 1 to ticks_needed)
				profile.produce(2)
		TEST_ASSERT_EQUAL(profile.hunt_wins, target_index, "Award one win per encounter")
		TEST_ASSERT_EQUAL(("bubblegum" in profile.achievements), target_index >= 4, "Total Ash-Walker Death requires exactly the four Lavaland bosses")
		TEST_ASSERT_EQUAL(("revenge" in profile.achievements), target_index == 5, "The bonus fight awards its own medal")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_hunt(), "Chappy can only be defeated once per shift")
	TEST_ASSERT_EQUAL(profile.click_value(), 5, "All four hunt bonuses are additive")
	TEST_ASSERT_EQUAL(profile.cores, 0, "Hunts give no currency")
	TEST_ASSERT(profile.prestige(), "A completed hunt no longer blocks prestige")
	TEST_ASSERT_EQUAL(profile.hunt_wins, 5, "Prestige cannot farm hunts")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 100, "Only the prestige pays Doubloons")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	var/snapshot = profile.serialize_profile()
	TEST_ASSERT(length(snapshot) <= 4096, "Hunt medals fit in the existing snapshot")
	TEST_ASSERT(reloaded.load_saved_data(json_decode(snapshot)), "Reload after a hunt")
	TEST_ASSERT_EQUAL(reloaded.hunt_wins, 0, "The next shift resets the hunt bonus")
	TEST_ASSERT("colossus" in reloaded.achievements, "The Colossus medal persists")
	TEST_ASSERT("bubblegum" in reloaded.achievements, "The Lavaland medal persists")
	TEST_ASSERT("revenge" in reloaded.achievements, "The revenge medal persists")

/datum/unit_test/chappy_puncher_performance/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	// Shared quotes must match individual transactions even for restricted
	// equipment, partial purchases, discounts, and level caps.
	for(var/mode in list("", "bare_fists", "autopilot", "low_power", "cargo_embargo", "syndicate_test"))
		profile.challenge_id = mode
		profile.perk_levels["logistics"] = 3
		profile.levels["loader"] = 4
		profile.levels["marauder"] = 6
		for(var/wallet in list(0, 75, 1000, 100000, 10000000))
			profile.balance = wallet
			for(var/list/entry as anything in profile.upgrade_data())
				var/id = entry["id"]
				var/list/one = profile.upgrade_quote(id, 1)
				var/list/five = profile.upgrade_quote(id, 5)
				var/list/all_levels = profile.upgrade_quote(id, profile.max_upgrade_level(id))
				TEST_ASSERT_EQUAL(entry["one"]["count"], one["count"], "Single quote count matches")
				TEST_ASSERT_EQUAL(entry["one"]["total"], one["total"], "Single quote cost matches")
				TEST_ASSERT_EQUAL(entry["five"]["count"], five["count"], "Five quote count matches")
				TEST_ASSERT_EQUAL(entry["five"]["total"], five["total"], "Five quote cost matches")
				TEST_ASSERT_EQUAL(entry["max"]["count"], all_levels["count"], "Max quote count matches")
				TEST_ASSERT_EQUAL(entry["max"]["total"], all_levels["total"], "Max quote cost matches")
	profile.challenge_id = ""
	profile.reset_run(0)
	profile.dirty = FALSE
	TEST_ASSERT(!profile.checkpoint_ready(), "Clean profiles never need periodic SQL updates")
	TEST_ASSERT(profile.punch_chappy(), "Accepted punch earns normally")
	TEST_ASSERT("first_punch" in profile.achievements, "Earning path still unlocks click milestones")
	TEST_ASSERT(profile.checkpoint_ready(), "Dirty profile is due")
	COOLDOWN_START(profile, checkpoint_due, 1 MINUTES)
	TEST_ASSERT(!profile.checkpoint_ready(), "Checkpoint interval coalesces writes")
	COOLDOWN_RESET(profile, checkpoint_due)
	profile.saving = TRUE
	TEST_ASSERT(!profile.checkpoint_ready(), "An in-flight save cannot be queued twice")
	profile.saving = FALSE
	profile.loaded = FALSE
	TEST_ASSERT(!profile.checkpoint_ready(), "An unloaded snapshot cannot be written")
	profile.loaded = TRUE
	TEST_ASSERT(profile.checkpoint_ready(), "Due loaded snapshot can be queued again")
	profile.balance = 10000000
	profile.dirty = FALSE
	TEST_ASSERT(!profile.produce(2), "A capped wallet skips passive production")
	TEST_ASSERT(!profile.dirty, "Capped production must not schedule a write")

/datum/unit_test/chappy_puncher_pwr_game/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile/test_critical)
	var/mob/living/carbon/human/player = allocate(/mob/living/carbon/human/consistent)
	var/obj/item/organ/stomach/belly = player.get_organ_slot(ORGAN_SLOT_STOMACH)
	TEST_ASSERT_NOTNULL(belly, "The test pilot needs a stomach")
	TEST_ASSERT_EQUAL(profile.pwr_game_bonus(player), 0, "No bonus without Pwr Game")
	belly.reagents.add_reagent(/datum/reagent/consumable/pwr_game, 5)
	TEST_ASSERT_EQUAL(profile.pwr_game_bonus(player), 1, "Drinking Pwr Game grants one extra punch")
	belly.reagents.add_reagent(/datum/reagent/consumable/pwr_game, 10)
	TEST_ASSERT_EQUAL(profile.pwr_game_bonus(player), 1, "More Pwr Game cannot stack the bonus")
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_NONE, player), "Manual punch with Pwr Game succeeds")
	TEST_ASSERT_EQUAL(profile.balance, 2, "One base punch and one beverage bonus")
	TEST_ASSERT_EQUAL(profile.manual_clicks_remaining(), 4999, "The bonus still consumes exactly one manual click")
	TEST_ASSERT_EQUAL(profile.overclock_charge, 1, "The bonus cannot charge overclock twice")
	TEST_ASSERT(!profile.punch_chappy(SKILL_LEVEL_NONE, player), "The drink does not bypass the click cooldown")
	TEST_ASSERT_EQUAL(profile.click_value(SKILL_LEVEL_LEGENDARY, profile.pwr_game_bonus(player)), 8, "The bonus stacks additively with Gaming")
	profile.levels["loader"] = 1
	TEST_ASSERT_EQUAL(profile.passive_rate(), 1, "Pwr Game does not affect automated production")
	profile.challenge_id = "bare_fists"
	TEST_ASSERT_EQUAL(profile.pwr_game_bonus(player), 0, "Certification drills ignore external bonuses")
	TEST_ASSERT_EQUAL(profile.click_value(SKILL_LEVEL_NONE, 1), 1, "A drill cannot receive the drink bonus")
	profile.challenge_id = ""
	belly.reagents.remove_reagent(/datum/reagent/consumable/pwr_game, 15)
	TEST_ASSERT_EQUAL(profile.pwr_game_bonus(player), 0, "The bonus expires when the drink is gone")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	belly.reagents.add_reagent(/datum/reagent/consumable/pwr_game, 5)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Profile still loads normally")
	TEST_ASSERT_EQUAL(reloaded.click_value(), 1, "The drink bonus is never saved in the profile")

/datum/unit_test/chappy_puncher_prison_vendor/Run()
	// Verify the real mapped vendor inventories on each station under CI.
	for(var/obj/machinery/vending/sustenance/vendor in GLOB.vending_machines_to_restock)
		var/in_perma = vendor.type == /obj/machinery/vending/sustenance && istype(get_area(vendor), /area/station/security/prison)
		var/datum/data/vending_product/pda_record
		for(var/datum/data/vending_product/record as anything in vendor.product_records)
			if(record.product_path == /obj/item/modular_computer/pda/clear)
				pda_record = record
				break
		if(!in_perma)
			TEST_ASSERT_NULL(pda_record, "Other sustenance vendors do not stock prison PDAs")
			continue
		TEST_ASSERT_NOTNULL(pda_record, "Permanent brig's Sustenance Vendor stocks clear PDAs")
		TEST_ASSERT_EQUAL(pda_record.max_amount, 6, "Stock enough PDAs for the prison wing")
		vendor.reset_prices(vendor.product_records, vendor.coin_records)
		var/list/records = vendor.collect_records_for_static_data(list(pda_record), list(), FALSE)
		TEST_ASSERT_EQUAL(records[1]["price"], 0, "The PDA remains free after an economy refresh")
		var/obj/item/card/id/advanced/prisoner/card = allocate(/obj/item/card/id/advanced/prisoner)
		TEST_ASSERT(vendor.proceed_payment(card, null, pda_record, vendor.default_price, FALSE), "A prisoner needs no credits for a PDA")
		TEST_ASSERT(!vendor.proceed_payment(null, null, pda_record, 0, FALSE), "Free PDAs still require a prisoner ID")

/datum/unit_test/chappy_puncher_mauler/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.balance = 9000000
	TEST_ASSERT(profile.buy_upgrade("mauler"), "Buy the first Syndicate Mauler")
	TEST_ASSERT_EQUAL(profile.balance, 8000000, "The first Mauler costs a million punches")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 6500, "Mauler produces 6,500 punches per second")
	TEST_ASSERT_EQUAL(profile.upgrade_cost("mauler"), 4000000, "The second Mauler costs four million")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("mauler", "max"), "Buy only affordable Maulers")
	TEST_ASSERT_EQUAL(profile.levels["mauler"], 2, "The third Mauler is not yet affordable")
	TEST_ASSERT_EQUAL(profile.balance, 4000000, "Bulk purchase uses escalating costs")
	profile.balance = 9000000
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.buy_upgrade("mauler", "max"), "The third Mauler fits under the wallet cap")
	TEST_ASSERT_EQUAL(profile.levels["mauler"], 3, "The final Mauler can be purchased")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.buy_upgrade("mauler"), "Mauler level cap is enforced")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "New Mauler levels persist")
	TEST_ASSERT_EQUAL(reloaded.passive_rate(), 19500, "Reload preserves Mauler output")
	var/list/old_save = json_decode(profile.serialize_profile())
	var/list/old_levels = old_save["levels"]
	old_levels -= "mauler"
	TEST_ASSERT(reloaded.load_saved_data(old_save), "Older snapshots without Mauler remain compatible")
	TEST_ASSERT_EQUAL(reloaded.levels["mauler"], 0, "Existing accounts start with no Maulers")

/datum/unit_test/chappy_puncher_syndicate_test/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.balance = 12345
	profile.levels["mauler"] = 1
	TEST_ASSERT(profile.start_challenge("syndicate_test"), "Syndicate combat-only drill starts")
	TEST_ASSERT_EQUAL(profile.levels["mauler"], 0, "Normal Mauler is suspended")
	TEST_ASSERT_EQUAL(profile.passive_rate(), 20, "The loaner Gygax keeps the drill playable without manual inputs")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "Loaner does not count as generated punches")
	profile.balance = 1000000
	for(var/id in list("gloves", "loader", "conveyor"))
		COOLDOWN_RESET(profile, action_cooldown)
		TEST_ASSERT(!profile.buy_upgrade(id), "Industrial gear is restricted")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.finish_challenge(TRUE), "No reward before target")
	TEST_ASSERT(profile.buy_upgrade("mauler"), "The challenge permits combat mechs")
	TEST_ASSERT_EQUAL(profile.run_earned, 0, "Spending punches cannot count towards victory")
	profile.gain(250000)
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "The active drill and suspended normal fleet persist")
	TEST_ASSERT(reloaded.finish_challenge(TRUE), "The drill may be claimed at its goal")
	TEST_ASSERT_EQUAL(reloaded.cores, 4, "One-time reward is four Super Matter Cores")
	TEST_ASSERT_EQUAL(reloaded.pending_doubloons(), 0, "Challenge rewards do not grant Doubloons")
	TEST_ASSERT_EQUAL(reloaded.balance, 12345, "Original wallet returns")
	TEST_ASSERT_EQUAL(reloaded.levels["mauler"], 1, "Original Mauler is restored")
	TEST_ASSERT_EQUAL(reloaded.levels["fabricator"], 0, "The loaner cannot be carried into normal training")
	COOLDOWN_RESET(reloaded, action_cooldown)
	TEST_ASSERT(!reloaded.start_challenge("syndicate_test"), "Cannot repeat a completed drill")

/datum/unit_test/chappy_puncher_achievement_milestones/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT_EQUAL(profile.achievement_specs["ten_prestiges"]["name"], "No Life", "Prestige milestone display name")
	TEST_ASSERT_EQUAL(profile.achievement_specs["bubblegum"]["name"], "Total Ash-Walker Death", "Lavaland milestone display name")
	TEST_ASSERT_EQUAL(profile.achievement_specs["all_challenges"]["name"], "Surf Shack: The Movie", "Challenge milestone display name")

	profile.prestige_rank = 9
	profile.refresh_achievements()
	TEST_ASSERT(!("ten_prestiges" in profile.achievements), "Nine prestiges do not unlock No Life")
	profile.run_earned_millions = 10
	TEST_ASSERT(profile.prestige(), "Complete the tenth prestige")
	TEST_ASSERT("ten_prestiges" in profile.achievements, "Ten prestiges unlock No Life")

	// Simulate a player who completed every drill except the Syndicate field test.
	for(var/id in profile.challenge_specs)
		if(id != "syndicate_test")
			profile.completed_challenges += id
	profile.refresh_achievements()
	TEST_ASSERT(!("all_challenges" in profile.achievements), "One incomplete challenge prevents Surf Shack: The Movie")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("syndicate_test"), "Enter the final unfinished drill")
	profile.gain(profile.challenge_specs["syndicate_test"]["goal"])
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.finish_challenge(TRUE), "Complete every challenge")
	TEST_ASSERT("all_challenges" in profile.achievements, "All drills unlock Surf Shack: The Movie")

	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Reload milestone achievements")
	TEST_ASSERT("ten_prestiges" in reloaded.achievements, "No Life persists under the existing save key")
	TEST_ASSERT("all_challenges" in reloaded.achievements, "Surf Shack: The Movie persists under the existing save key")


/// Deterministic critical outcomes for tests; the actual game always rolls on the server.
/datum/chappy_puncher_profile/test_critical
	var/force_critical = FALSE
	var/critical_rolls = 0

/datum/chappy_puncher_profile/test_critical/roll_critical_punch(mob/player)
	critical_rolls++
	return force_critical

/datum/unit_test/chappy_puncher_critical/Run()
	var/datum/chappy_puncher_profile/test_critical/profile = allocate(/datum/chappy_puncher_profile/test_critical)
	TEST_ASSERT(profile.punch_chappy(), "Normal punch accepted")
	TEST_ASSERT_EQUAL(profile.balance, 1, "Noncritical punch gives base points")
	TEST_ASSERT_EQUAL(profile.critical_rolls, 1, "Roll once per accepted punch")
	profile.force_critical = TRUE
	TEST_ASSERT(!profile.punch_chappy(), "Critical cannot bypass the ten-per-second limit")
	TEST_ASSERT_EQUAL(profile.critical_rolls, 1, "Rejected punch never rolls")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_LEGENDARY), "Critical punch with Gaming bonus accepted")
	TEST_ASSERT_EQUAL(profile.balance, 15, "Critical doubles all seven manual points")
	TEST_ASSERT_EQUAL(profile.critical_points, 14, "Popup shows the actual critical value")
	TEST_ASSERT(!COOLDOWN_FINISHED(profile, critical_popup), "A new critical starts a short popup")
	TEST_ASSERT_EQUAL(profile.run_earned, 15, "Critical points count towards progression")
	TEST_ASSERT_EQUAL(profile.lifetime_earned, 15, "Critical points count towards lifetime earnings")
	TEST_ASSERT_EQUAL(profile.run_clicks, 2, "Critical still counts as one click")
	TEST_ASSERT_EQUAL(profile.lifetime_clicks, 2, "Critical still counts as one lifetime click")
	TEST_ASSERT_EQUAL(profile.manual_clicks_remaining(), 4998, "Critical uses one manual click")
	TEST_ASSERT_EQUAL(profile.overclock_charge, 2, "Critical does not double overclock charge")

	profile.levels["loader"] = 1
	TEST_ASSERT(profile.produce(2), "Automation continues normally")
	TEST_ASSERT_EQUAL(profile.balance, 17, "Automated punches cannot crit")
	TEST_ASSERT_EQUAL(profile.critical_rolls, 2, "Automation never rolls for criticals")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_hunt(), "Start a Lavaland encounter")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.punch_chappy(), "Critical punch against armor is accepted")
	TEST_ASSERT_EQUAL(profile.hunt_armor, 7, "Critical still breaks only one armor plate")

	profile.balance = 9999999
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.punch_chappy(), "Critical at the balance limit credits only available room")
	TEST_ASSERT_EQUAL(profile.balance, 10000000, "Critical cannot overflow the wallet")
	TEST_ASSERT_EQUAL(profile.critical_points, 1, "Popup respects the credit cap")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.punch_chappy(), "Full wallet rejects manual input")
	TEST_ASSERT_EQUAL(profile.critical_rolls, 4, "Full wallet rejects the critical roll")

	COOLDOWN_RESET(profile, hunt_timer)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("bare_fists"), "Enter a manual challenge")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_LEGENDARY), "Critical is an intrinsic manual mechanic in drills")
	TEST_ASSERT_EQUAL(profile.balance, 2, "Drill critical doubles base points but ignores Gaming")

	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Critical earnings survive save and load")
	TEST_ASSERT_EQUAL(reloaded.balance, 2, "Only credited points are saved, no critical state")

/datum/unit_test/chappy_puncher_pilot_bonuses/Run()
	var/datum/chappy_puncher_profile/test_critical/profile = allocate(/datum/chappy_puncher_profile/test_critical)
	var/mob/living/carbon/human/player = allocate(/mob/living/carbon/human/consistent)
	var/obj/item/clothing/gloves/boxing/gloves = allocate(/obj/item/clothing/gloves/boxing)
	TEST_ASSERT_EQUAL(profile.critical_chance(player), 5, "Base critical chance is five percent")
	TEST_ASSERT(!profile.boxing_bonus(player), "Unequipped gloves grant no bonus")
	ADD_TRAIT(player, TRAIT_GAMER, TRAIT_SOURCE_UNIT_TESTS)
	TEST_ASSERT_EQUAL(profile.critical_chance(player), 7, "Gamer adds two percentage points")
	TEST_ASSERT(player.equip_to_slot_if_possible(gloves, ITEM_SLOT_GLOVES), "Pilot equips boxing gloves")
	TEST_ASSERT(profile.boxing_bonus(player), "Equipped boxing gloves count")
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_NONE, player), "Punch while wearing gloves")
	TEST_ASSERT_EQUAL(profile.balance, 2, "Gloves add one to a normal click")
	profile.force_critical = TRUE
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.punch_chappy(SKILL_LEVEL_NONE, player), "Critical with gloves")
	TEST_ASSERT_EQUAL(profile.balance, 6, "Critical doubles the glove bonus")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("bare_fists"), "Start a drill")
	TEST_ASSERT_EQUAL(profile.critical_chance(player), 5, "Drills ignore the Gamer quirk")
	TEST_ASSERT(!profile.boxing_bonus(player), "Drills ignore worn equipment")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.finish_challenge(FALSE), "Exit drill")
	player.dropItemToGround(gloves)
	REMOVE_TRAIT(player, TRAIT_GAMER, TRAIT_SOURCE_UNIT_TESTS)
	TEST_ASSERT(!profile.boxing_bonus(player), "Glove bonus ends on removal")
	TEST_ASSERT_EQUAL(profile.critical_chance(player), 5, "Critical chance follows the pilot")

/datum/unit_test/chappy_puncher_anomaly/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.levels["loader"] = 2
	profile.anomaly_countdown = 2
	TEST_ASSERT(!profile.claim_anomaly(1), "Cannot claim before an anomaly")
	TEST_ASSERT(!profile.produce(2, 0), "No progress in storage")
	TEST_ASSERT_EQUAL(profile.anomaly_countdown, 2, "Blocked automation cannot spawn anomalies")
	TEST_ASSERT(profile.produce(2), "Advance the live countdown")
	TEST_ASSERT_EQUAL(COOLDOWN_TIMELEFT(profile, anomaly_window), 10 SECONDS, "Collection window lasts ten seconds")
	TEST_ASSERT_EQUAL(profile.anomaly_reward(1), 60, "Offer thirty seconds of automation")
	TEST_ASSERT(!profile.claim_anomaly(0), "Moving to a locker blocks collection")
	TEST_ASSERT(!profile.claim_anomaly(10), "Invalid production multiplier rejected")
	TEST_ASSERT(profile.claim_anomaly(0.5), "Claim away from station")
	TEST_ASSERT_EQUAL(profile.balance, 34, "Location halves the anomaly reward")
	TEST_ASSERT_EQUAL(profile.shift_punches, 34, "Count actual earnings once")
	TEST_ASSERT(!profile.claim_anomaly(1), "Second PDA cannot claim the same anomaly")
	profile.anomaly_countdown = 2
	COOLDOWN_START(profile, overclock_active, 30 SECONDS)
	profile.produce(2)
	TEST_ASSERT_EQUAL(profile.anomaly_reward(1), 90, "Overclock applies to the current rate")
	profile.balance = 9999999
	TEST_ASSERT_EQUAL(profile.anomaly_reward(1), 1, "Clamp the displayed award to the wallet")
	TEST_ASSERT(profile.claim_anomaly(1), "Claim up to the wallet cap")
	TEST_ASSERT_EQUAL(profile.balance, 10000000, "No overflow from an anomaly")
	COOLDOWN_START(profile, anomaly_window, 10 SECONDS)
	TEST_ASSERT(profile.start_challenge("autopilot"), "Enter a drill with an active anomaly")
	TEST_ASSERT(COOLDOWN_FINISHED(profile, anomaly_window), "Offers expire on run changes")
	profile.levels["loader"] = 1
	profile.anomaly_countdown = 2
	profile.produce(2)
	TEST_ASSERT_EQUAL(profile.anomaly_countdown, 2, "Drills never advance the countdown")
	COOLDOWN_RESET(profile, action_cooldown)
	profile.finish_challenge(FALSE)
	profile.balance = 0
	profile.produce(2)
	profile.anomaly_window = world.time
	TEST_ASSERT(!profile.claim_anomaly(1), "Expired anomalies pay nothing")
	COOLDOWN_START(profile, anomaly_window, 10 SECONDS)
	TEST_ASSERT(profile.load_saved_data(json_decode(profile.serialize_profile())), "Normal earnings reload")
	TEST_ASSERT(!profile.claim_anomaly(1), "Reloading an authoritative snapshot closes old offers")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Reload in a new shift")
	TEST_ASSERT(!reloaded.claim_anomaly(1), "No anomaly persisted into a new shift")
	TEST_ASSERT_EQUAL(reloaded.shift_punches, 0, "No previous shift score carries over")

/datum/unit_test/chappy_puncher_leaderboard/Run()
	var/list/profiles = list()
	for(var/key in list("delta", "bravo", "alpha", "charlie", "echo"))
		var/datum/chappy_puncher_profile/pilot = allocate(/datum/chappy_puncher_profile)
		pilot.account_ckey = key
		profiles[key] = pilot
	TEST_ASSERT_EQUAL(length(chappy_puncher_leaderboard(profiles)), 0, "No leaderboard for idle players")
	var/datum/chappy_puncher_profile/first = profiles["alpha"]
	first.gain(10000000)
	first.reset_run(75)
	first.gain(9000001)
	var/datum/chappy_puncher_profile/second = profiles["bravo"]
	second.gain(9999999)
	var/datum/chappy_puncher_profile/third = profiles["charlie"]
	third.gain(9999999)
	var/datum/chappy_puncher_profile/fourth = profiles["delta"]
	fourth.gain(100)
	var/list/results = chappy_puncher_leaderboard(profiles)
	TEST_ASSERT_EQUAL(length(results), 3, "Only the top three players appear")
	TEST_ASSERT_EQUAL(results[1], "1. alpha — 19000001 punches", "Count across runs without rounding or seed grants")
	TEST_ASSERT_EQUAL(results[2], "2. bravo — 9999999 punches", "Break ties by ckey")
	TEST_ASSERT_EQUAL(results[3], "3. charlie — 9999999 punches", "Keep both tied pilots")
	TEST_ASSERT_EQUAL(first.pending_doubloons(), 0, "Rankings never grant Doubloons")

/datum/chappy_puncher_profile/test_expedition
	var/successful_trip = TRUE

/datum/chappy_puncher_profile/test_expedition/mining_success()
	return successful_trip

/datum/unit_test/chappy_puncher_expedition/Run()
	var/datum/chappy_puncher_profile/test_expedition/profile = allocate(/datum/chappy_puncher_profile/test_expedition)
	profile.levels["loader"] = 1
	profile.levels["gloves"] = 1
	TEST_ASSERT(!profile.start_mining(list("loader")), "Reject malformed mining selections")
	TEST_ASSERT(!profile.start_mining("gloves"), "Manual upgrades cannot mine")
	TEST_ASSERT(!profile.start_mining("mauler"), "Cannot send an unowned mech")
	TEST_ASSERT(profile.start_mining("loader"), "Dispatch an owned Ripley")
	TEST_ASSERT_EQUAL(profile.fleet_rate(), 0, "A lone mining mech stops producing")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.start_mining("loader"), "Only one expedition per account")
	profile.produce(5, 0)
	TEST_ASSERT_EQUAL(profile.mining_seconds, 60, "Lockers suspend mining")
	for(var/tick in 1 to 12)
		profile.produce(5, 0.5)
	TEST_ASSERT_EQUAL(profile.balance, 60, "Double the actual half-speed output forgone")
	TEST_ASSERT_EQUAL(profile.fleet_rate(), 1, "The mech returns to work")
	TEST_ASSERT_NULL(profile.mining_id, "No second payout after returning")
	profile.successful_trip = FALSE
	profile.levels["loader"] = 5
	TEST_ASSERT(profile.start_mining("loader"), "A second trip can fail")
	TEST_ASSERT_EQUAL(profile.fleet_rate(), 8, "Only one of five retrofitted units leaves")
	for(var/tick in 1 to 12)
		profile.produce(5)
	TEST_ASSERT_EQUAL(profile.balance, 540, "Failed trips grant only the working fleet's production")
	TEST_ASSERT_EQUAL(profile.fleet_rate(), 10, "Failure never destroys the dispatched mech")

/datum/unit_test/chappy_puncher_arcade_events/Run()
	var/datum/chappy_puncher_profile/test_critical/profile = allocate(/datum/chappy_puncher_profile/test_critical)
	profile.levels["loader"] = 4
	TEST_ASSERT(!profile.claim_peel(), "No bonus without a live peel")
	COOLDOWN_START(profile, peel_window, 10 SECONDS)
	TEST_ASSERT(profile.claim_peel(), "Claim the clown boost")
	TEST_ASSERT(!profile.claim_peel(), "A peel cannot be claimed twice")
	TEST_ASSERT_EQUAL(profile.automation_rate(), 5, "Clown boost adds 25 percent")
	COOLDOWN_START(profile, golden_window, 10 SECONDS)
	TEST_ASSERT_EQUAL(profile.click_value(), 3, "Golden Chappy triples manual rewards")
	TEST_ASSERT(profile.punch_chappy(), "Land a golden punch")
	TEST_ASSERT_EQUAL(profile.balance, 3, "Manual points tripled once")
	TEST_ASSERT(!profile.punch_chappy(), "Golden Chappy respects the click limit")
	COOLDOWN_RESET(profile, action_cooldown)
	profile.force_critical = TRUE
	TEST_ASSERT(profile.punch_chappy(), "Golden critical accepted")
	TEST_ASSERT_EQUAL(profile.balance, 9, "Critical doubles the tripled value")
	TEST_ASSERT_EQUAL(profile.automation_rate(), 5, "Golden punches do not multiply automation")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_mining("loader"), "Mining can run during normal training")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("bare_fists"), "Enter a drill")
	TEST_ASSERT_NULL(profile.mining_id, "A drill cancels mining")
	TEST_ASSERT_EQUAL(profile.click_value(), 1, "No golden bonus in a drill")
	TEST_ASSERT(COOLDOWN_FINISHED(profile, clown_boost), "No clown boost carries into drills")
	TEST_ASSERT(!profile.start_mining("loader"), "Drills block mining")

/datum/unit_test/chappy_puncher_takeover/Run()
	var/obj/item/modular_computer/pda/test_pda = allocate(/obj/item/modular_computer/pda)
	var/datum/computer_file/program/chappy_puncher/game = locate() in test_pda.stored_files
	TEST_ASSERT(!game.syndicate_edition(), "Normal PDAs hide the secret drill")
	test_pda.emag_act(forced = TRUE)
	TEST_ASSERT(game.syndicate_edition(), "The installed app detects the PDA firmware change")

	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	var/snapshot = profile.serialize_profile()
	TEST_ASSERT(!profile.play_takeover("Spoof ID"), "Commands need an active simulation")
	TEST_ASSERT(profile.play_takeover("start"), "Start the simulation")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.play_takeover("start"), "Cannot extend a running simulation")
	TEST_ASSERT(!profile.play_takeover(list("invalid")), "Reject malformed commands")
	TEST_ASSERT(profile.play_takeover(profile.takeover_prompt), "Match a prompt")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.play_takeover(pick(profile.takeover_commands - profile.takeover_prompt)), "Process a wrong command")
	TEST_ASSERT_EQUAL(profile.takeover_hits, 0, "A mistake breaks the streak")
	COOLDOWN_RESET(profile, takeover_timer)
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.play_takeover(profile.takeover_prompt), "Late commands cannot count")
	TEST_ASSERT(profile.play_takeover("start"), "Restart after timeout")
	var/list/drill = profile.takeover_data()
	for(var/order_index in 1 to drill["goal"])
		COOLDOWN_RESET(profile, action_cooldown)
		TEST_ASSERT(profile.play_takeover(profile.takeover_prompt), "Accept the next order")
	TEST_ASSERT_EQUAL(profile.takeover_hits, drill["goal"], "Award the shift badge")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(!profile.play_takeover("start"), "Keep the badge for this shift")
	TEST_ASSERT_EQUAL(profile.serialize_profile(), snapshot, "Secret drill cannot change persistent rewards")
	TEST_ASSERT_EQUAL(profile.pending_doubloons(), 0, "No additional payout")

/datum/unit_test/chappy_puncher_hangar/Run()
	var/datum/chappy_puncher_profile/profile = allocate(/datum/chappy_puncher_profile)
	profile.balance = 75
	TEST_ASSERT(profile.buy_upgrade("loader"), "Buy the first Ripley")
	TEST_ASSERT("loader" in profile.discovered_mechs, "Record a purchased chassis")
	COOLDOWN_RESET(profile, action_cooldown)
	TEST_ASSERT(profile.start_challenge("low_power"), "Pause the normal fleet")
	var/list/legacy = json_decode(profile.serialize_profile())
	legacy["hangar"] = list("gloves", "invalid")
	var/datum/chappy_puncher_profile/reloaded = allocate(/datum/chappy_puncher_profile)
	TEST_ASSERT(reloaded.load_saved_data(legacy), "Recover both fleets")
	TEST_ASSERT_EQUAL(length(reloaded.discovered_mechs), 2, "Only valid chassis can appear")
	TEST_ASSERT("loader" in reloaded.discovered_mechs, "Paused Ripley recovered")
	TEST_ASSERT("fabricator" in reloaded.discovered_mechs, "Drill Gygax recovered")
	profile.reset_run(0)
	TEST_ASSERT(reloaded.load_saved_data(json_decode(profile.serialize_profile())), "Reload after a reset")
	TEST_ASSERT("fabricator" in reloaded.discovered_mechs, "Remember a chassis absent from both fleets")
