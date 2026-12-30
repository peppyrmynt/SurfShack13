// Keep integer balances within BYOND's exact integer range.
#define CHAPPY_PUNCHER_MAX_BALANCE 10000000
#define CHAPPY_PUNCHER_MAX_LEVEL 30
#define CHAPPY_PUNCHER_SAVE_VERSION 4
#define CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS 100
#define CHAPPY_PUNCHER_MAX_STAT 16000000
#define CHAPPY_PUNCHER_PRESTIGE_TARGET 1000000
#define CHAPPY_PUNCHER_MANUAL_ROUND_LIMIT 5000
#define CHAPPY_PUNCHER_CRITICAL_CHANCE 5
#define CHAPPY_PUNCHER_LAVALAND_BOSSES 4
#define CHAPPY_PUNCHER_ANOMALY_SECONDS 30
#define CHAPPY_PUNCHER_MAX_RANK 100
// Legacy migration may combine up to 255 slots of 100 pending prestiges each.
#define CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES 25500
#define CHAPPY_PUNCHER_MAX_CORES 10000
#define CHAPPY_PUNCHER_OVERCLOCK_CHARGE 100
#define CHAPPY_PUNCHER_HUNT_DURATION (60 SECONDS)
#define CHAPPY_PUNCHER_TAKEOVER_GOAL 6
#define CHAPPY_PUNCHER_RETROFIT_STEP 5
#define CHAPPY_PUNCHER_MAX_RETROFITS 3
/// Bound the number of in-flight periodic SQL checkpoints.
#define CHAPPY_PUNCHER_CHECKPOINT_BATCH 16

/datum/computer_file/program/chappy_puncher
	filename = "chappypuncher"
	filedesc = "Slappy Chappy Autoclicker TM"
	downloader_category = PROGRAM_CATEGORY_GAMES
	extended_desc = "Donksoft presents Slappy Chappy Autoclicker TM, an NT Robotics exosuit training simulator! Pulverize the Chappy training target, order simulated mechs from Supply, and synthesize Super Matter Cores. Training records carry over between shifts."
	program_open_overlay = "arcade"
	program_flags = PROGRAM_ON_NTNET_STORE
	can_run_on_flags = PROGRAM_PDA
	size = 0
	tgui_id = "NtosChappyPuncher"
	program_icon = "robot"

	/// The running profile is bound to the authenticated player, never the ID card.
	var/datum/chappy_puncher_profile/running_profile

/datum/computer_file/program/chappy_puncher/proc/get_profile(mob/user)
	// Never take the account or ownership from the PDA, ID card or TGUI payload.
	if(!isliving(user) || user.stat == DEAD || !user.client || !SSticker.IsRoundInProgress() || !computer?.enabled || !recursive_loc_check(computer, user))
		return
	var/datum/chappy_puncher_profile/profile = SSmodular_computers.get_chappy_puncher_profile(user.client.ckey)
	if(profile?.loaded)
		running_profile = profile
		profile.running_program = src
	return profile

/datum/computer_file/program/chappy_puncher/process_tick(seconds_per_tick)
	// Only the most recently used copy can produce for this account.
	if(!running_profile?.loaded || running_profile.saving || running_profile.balance >= CHAPPY_PUNCHER_MAX_BALANCE || running_profile.running_program != src || !SSticker.IsRoundInProgress() || !computer?.enabled)
		return
	var/client/owner = GLOB.directory[running_profile.account_ckey]
	var/mob/player = owner?.mob
	if(!isliving(player) || player.stat == DEAD || !recursive_loc_check(computer, player))
		return
	if(!COOLDOWN_FINISHED(running_profile, production_cooldown))
		return
	COOLDOWN_START(running_profile, production_cooldown, 2 SECONDS)
	running_profile.produce(seconds_per_tick, chappy_puncher_production_multiplier(player))

/// Check actual world location, including containment inside another object in a locker.
/// Full production only on station and Lavaland z-levels; no production inside closets.
/proc/chappy_puncher_production_multiplier(atom/movable/player)
	if(!player || recursive_loc_check(player, /obj/structure/closet))
		return 0
	var/turf/player_turf = get_turf(player)
	if(!player_turf)
		return 0
	return chappy_puncher_z_multiplier(player_turf.z)

/proc/chappy_puncher_z_multiplier(z_level)
	if(!z_level)
		return 0
	// ZTRAIT_LAVA_RUINS is the actual Lavaland z-level trait, not a turf area check.
	return (is_station_level(z_level) || SSmapping.level_trait(z_level, ZTRAIT_LAVA_RUINS)) ? 1 : 0.5

/datum/computer_file/program/chappy_puncher/kill_program(mob/user)
	if(running_profile?.running_program == src)
		running_profile.running_program = null
	running_profile = null
	return ..()

/datum/computer_file/program/chappy_puncher/proc/syndicate_edition()
	return istype(computer, /obj/item/modular_computer/pda) && (computer.obj_flags & EMAGGED)

/datum/computer_file/program/chappy_puncher/ui_data(mob/user)
	var/list/data = list("available" = FALSE)
	var/datum/chappy_puncher_profile/profile = get_profile(user)
	if(!profile)
		data["message"] = "Use a powered PDA in your possession during a round."
		return data
	if(!profile.loaded)
		data["message"] = profile.loading ? "Loading your training profile..." : "Database unavailable or save could not be loaded. Retrying shortly."
		return data

	var/gaming_level = user.mind?.get_skill_level(/datum/skill/gaming) || SKILL_LEVEL_NONE
	var/pwr_bonus = profile.pwr_game_bonus(user)
	var/boxing_bonus = profile.boxing_bonus(user)
	data["available"] = TRUE
	data["syndicate"] = syndicate_edition()
	if(data["syndicate"])
		data["takeover"] = profile.takeover_data()
	data["balance"] = profile.balance
	if(profile.mining_id)
		data["mining_id"] = profile.mining_id
		data["mining_seconds"] = ceil(profile.mining_seconds)
	if(!COOLDOWN_FINISHED(profile, mining_notice))
		data["mining_result"] = profile.mining_result
	if(!COOLDOWN_FINISHED(profile, golden_window))
		data["golden_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, golden_window) / (1 SECONDS))
	if(!COOLDOWN_FINISHED(profile, peel_window))
		data["peel_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, peel_window) / (1 SECONDS))
	if(!COOLDOWN_FINISHED(profile, clown_boost))
		data["clown_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, clown_boost) / (1 SECONDS))
	if(!COOLDOWN_FINISHED(profile, taunt_window))
		data["taunt"] = data["syndicate"] ? profile.officer_taunt : profile.taunt
	data["balance_cap"] = CHAPPY_PUNCHER_MAX_BALANCE
	data["per_click"] = profile.click_value(gaming_level, pwr_bonus, boxing_bonus)
	data["critical_chance"] = profile.critical_chance(user)
	data["boxing_bonus"] = boxing_bonus
	if(!COOLDOWN_FINISHED(profile, critical_popup))
		data["critical_id"] = profile.critical_popup
		data["critical_points"] = profile.critical_points
	data["pwr_game_bonus"] = pwr_bonus
	data["gaming_level"] = SSskills.level_names[gaming_level]
	data["gaming_bonus"] = profile.gaming_bonus(gaming_level)
	data["saving"] = profile.saving
	data["doubloons_per_prestige"] = CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS
	data["account_doubloons"] = user.client.prefs?.metacoins
	data["pending_doubloons"] = profile.pending_doubloons()
	var/production_multiplier = chappy_puncher_production_multiplier(user)
	var/fleet = profile.fleet_rate()
	var/base_rate = profile.passive_rate(fleet)
	data["production_status"] = profile.production_status(production_multiplier, base_rate)
	data["per_second"] = (profile.saving || profile.balance >= CHAPPY_PUNCHER_MAX_BALANCE) ? 0 : profile.automation_rate(base_rate) * production_multiplier
	data["base_per_second"] = base_rate * production_multiplier
	data["overclock_charge"] = profile.overclock_charge
	data["overclock_charge_target"] = CHAPPY_PUNCHER_OVERCLOCK_CHARGE
	data["overclock_active_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, overclock_active) / 10)
	data["overclock_cooldown_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, overclock_cooldown) / 10)
	data["can_overclock"] = production_multiplier > 0 && profile.can_overclock(base_rate)
	data["production_multiplier"] = production_multiplier
	if(!COOLDOWN_FINISHED(profile, anomaly_window))
		data["anomaly_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, anomaly_window) / (1 SECONDS))
		data["anomaly_reward"] = profile.anomaly_reward(production_multiplier)
	data["hunts"] = profile.hunt_specs
	data["hunt_bonus"] = profile.hunt_bonus()
	data["hunt_wins"] = profile.hunt_wins
	data["hunt_duration"] = CHAPPY_PUNCHER_HUNT_DURATION / (1 SECONDS)
	data["hunt_seconds"] = ceil(COOLDOWN_TIMELEFT(profile, hunt_timer) / (1 SECONDS))
	data["hunt_expired"] = COOLDOWN_STARTED(profile, hunt_timer) && COOLDOWN_FINISHED(profile, hunt_timer)
	data["hunt_stage"] = profile.hunt_stage
	data["hunt_armor"] = profile.hunt_armor
	data["hunt_health"] = profile.hunt_health
	data["can_hunt"] = production_multiplier > 0 && profile.can_start_hunt(base_rate)
	data["upgrades"] = profile.upgrade_data(fleet)
	data["can_punch"] = profile.can_punch()
	data["manual_clicks_remaining"] = profile.manual_clicks_remaining()
	data["manual_click_limit"] = CHAPPY_PUNCHER_MANUAL_ROUND_LIMIT
	data["run_earned"] = profile.run_earned
	data["run_earned_millions"] = profile.run_earned_millions
	if(profile.challenge_id)
		data["normal_earned_millions"] = profile.normal_backup["run_earned_millions"]
		data["normal_earned_remainder"] = profile.normal_backup["run_earned"]
	data["run_clicks"] = profile.run_clicks
	data["lifetime_earned"] = profile.lifetime_earned
	data["lifetime_clicks"] = profile.lifetime_clicks
	data["stat_cap"] = CHAPPY_PUNCHER_MAX_STAT
	data["prestige_rank"] = profile.prestige_rank
	data["prestige_target"] = profile.prestige_target_millions() * CHAPPY_PUNCHER_PRESTIGE_TARGET
	data["prestige_waiting_for_round_end"] = profile.pending_round_id && profile.pending_round_id != GLOB.round_id
	data["prestige_reward"] = profile.prestige_reward()
	data["max_rank"] = CHAPPY_PUNCHER_MAX_RANK
	data["cores"] = profile.cores
	data["perks"] = profile.perk_data()
	data["challenge_id"] = profile.challenge_id
	data["challenges"] = profile.challenge_data()
	data["achievements"] = profile.achievement_data()
	return data

/datum/computer_file/program/chappy_puncher/ui_act(action, list/params, datum/tgui/ui, datum/ui_state/state)
	. = ..()
	if(.)
		return
	if(computer?.active_program != src || ui.user != usr)
		return FALSE

	var/datum/chappy_puncher_profile/profile = get_profile(ui.user)
	if(!profile?.loaded)
		return FALSE
	// Only known button actions can produce the nearby console typing sound.
	var/static/list/sound_actions = list("button_sound", "takeover", "punch", "mine", "peel", "claim_anomaly", "overclock", "start_hunt", "retreat", "buy", "prestige", "buy_perk", "start_challenge", "claim_challenge", "abandon_challenge")
	if(action in sound_actions)
		if(COOLDOWN_FINISHED(profile, typing_cooldown))
			COOLDOWN_START(profile, typing_cooldown, 0.1 SECONDS)
			playsound(computer, SFX_TERMINAL_TYPE, 22.5, FALSE, extrarange = 7 - SOUND_RANGE, use_reverb = FALSE)
	if(profile.saving)
		return FALSE

	switch(action)
		if("takeover")
			return syndicate_edition() && profile.play_takeover(params["command"])
		if("button_sound")
			// Local tab and quantity controls have no server state to refresh.
			return FALSE
		if("punch")
			if(!profile.punch_chappy(ui.user.mind?.get_skill_level(/datum/skill/gaming) || SKILL_LEVEL_NONE, ui.user))
				return FALSE
			profile.train_gaming(ui.user)
			// The bag animation is local. Coalesce rapid punch updates, while
			// ordinary periodic TGUI updates deliver the final balance.
			if(!COOLDOWN_FINISHED(profile, punch_ui_cooldown))
				return FALSE
			COOLDOWN_START(profile, punch_ui_cooldown, 0.3 SECONDS)
			return TRUE
		if("mine")
			return chappy_puncher_production_multiplier(ui.user) > 0 && profile.start_mining(params["upgrade"])
		if("peel")
			if(!chappy_puncher_production_multiplier(ui.user) || !profile.claim_peel())
				return FALSE
			playsound(computer, 'sound/items/bikehorn.ogg', 15, FALSE, extrarange = 7 - SOUND_RANGE, use_reverb = FALSE)
			return TRUE
		if("claim_anomaly")
			return profile.claim_anomaly(chappy_puncher_production_multiplier(ui.user))
		if("overclock")
			return chappy_puncher_production_multiplier(ui.user) > 0 && profile.activate_overclock()
		if("start_hunt")
			return chappy_puncher_production_multiplier(ui.user) > 0 && profile.start_hunt()
		if("retreat")
			return profile.retreat()
		if("buy")
			return profile.buy_upgrade(params["upgrade"], params["quantity"])
		if("prestige")
			var/mob/player = ui.user
			if(!profile.prestige())
				return FALSE
			if(!QDELETED(player))
				player.mind?.adjust_experience(/datum/skill/gaming, 50)
				player.won_game()
			return TRUE
		if("buy_perk")
			return profile.buy_perk(params["perk"])
		if("start_challenge")
			return profile.start_challenge(params["challenge"])
		if("claim_challenge")
			var/mob/player = ui.user
			if(!profile.finish_challenge(TRUE))
				return FALSE
			if(!QDELETED(player))
				player.mind?.adjust_experience(/datum/skill/gaming, 25)
				player.won_game()
			return TRUE
		if("abandon_challenge")
			return profile.finish_challenge(FALSE)

/**
 * One server-owned profile for each authenticated account. All copies of the app
 * resolve to this same profile, so multiple PDAs cannot duplicate production.
 */
/datum/chappy_puncher_profile
	/// Database identity, assigned only by the authenticated profile lookup.
	var/account_ckey
	/// Revision of the last successfully read/written database row.
	var/db_revision = 0
	/// Count of outstanding prestige rewards, independent of the game rank.
	/// Migration can combine pending rewards from several old character slots.
	var/pending_prestiges = 0
	/// Round which earned the outstanding prestige ranks; null when settled.
	var/pending_round_id
	/// Current round prestige count, including during a database outage.
	var/round_prestiges = 0
	/// Shift leaderboard totals stay in memory. Split counts keep single punches exact.
	var/shift_millions = 0
	var/shift_punches = 0
	/// Short-lived UI feedback and anomaly state shared by every PDA for this account.
	var/critical_points = 0
	COOLDOWN_DECLARE(critical_popup)
	/// All arcade events are shared between PDAs and expire without SQL writes.
	var/mining_id
	var/mining_seconds = 0
	var/mining_stake = 0
	var/mining_result
	COOLDOWN_DECLARE(mining_notice)
	var/event_seconds
	COOLDOWN_DECLARE(golden_window)
	COOLDOWN_DECLARE(peel_window)
	COOLDOWN_DECLARE(clown_boost)
	var/taunt
	var/officer_taunt
	/// Standalone simulation. Never enters the certification or reward tables.
	var/static/list/takeover_commands = list("Jam comms", "Spoof ID", "Breach bridge")
	var/takeover_prompt
	var/takeover_hits = 0
	COOLDOWN_DECLARE(takeover_timer)
	COOLDOWN_DECLARE(taunt_window)
	COOLDOWN_DECLARE(taunt_cooldown)
	var/anomaly_countdown
	COOLDOWN_DECLARE(anomaly_window)
	/// Manual limit for isolated, non-database unit-test profiles.
	var/manual_clicks_this_round = 0
	COOLDOWN_DECLARE(typing_cooldown)
	COOLDOWN_DECLARE(punch_ui_cooldown)
	/// Next ordinary checkpoint attempt; prestige and shutdown bypass this timer.
	COOLDOWN_DECLARE(checkpoint_due)
	/// Round-local boost charged by accepted normal-mode punches. Never serialized.
	var/overclock_charge = 0
	COOLDOWN_DECLARE(overclock_active)
	COOLDOWN_DECLARE(overclock_cooldown)
	/// One ordered series of Lavaland hunts per account per shift. Only the medals persist.
	var/hunt_wins = 0
	var/hunt_stage = 0
	var/hunt_armor = 0
	var/hunt_health = 0
	COOLDOWN_DECLARE(hunt_timer)
	var/static/list/hunt_specs = list(
		list("id" = "goliath", "name" = "Goliath", "stages" = 1, "armor" = 8, "health" = 250),
		list("id" = "ash_drake", "name" = "Ash Drake", "stages" = 2, "armor" = 10, "health" = 2000),
		list("id" = "colossus", "name" = "Colossus", "stages" = 3, "armor" = 12, "health" = 15000),
		list("id" = "bubblegum", "name" = "Bubblegum", "stages" = 4, "armor" = 15, "health" = 45000),
		list("id" = "revenge", "name" = "Chappy's Revenge", "stages" = 5, "armor" = 18, "health" = 75000, "counter_heal" = 10000),
	)
	var/loaded = TRUE
	var/loading = FALSE
	var/ever_loaded = FALSE
	var/saving = FALSE
	var/dirty = FALSE
	var/balance = 0
	/// The one running PDA program allowed to generate passive punches.
	var/datum/computer_file/program/chappy_puncher/running_program
	/// Fractional part of online production, never persisted across rounds.
	var/production_remainder = 0
	COOLDOWN_DECLARE(database_retry)
	COOLDOWN_DECLARE(production_cooldown)
	COOLDOWN_DECLARE(gaming_xp_cooldown)
	COOLDOWN_DECLARE(gaming_signal_cooldown)
	var/list/levels = list()
	/// At most one entry per known chassis, retained across run resets.
	var/list/discovered_mechs = list()
	/// Exact run total split into whole millions and a remainder below a million.
	/// BYOND floats cannot count individual punches precisely above 2^24.
	var/run_earned = 0
	var/run_earned_millions = 0
	var/run_clicks = 0
	var/lifetime_earned = 0
	var/lifetime_clicks = 0
	var/prestige_rank = 0
	var/cores = 0
	var/list/perk_levels = list()
	var/list/completed_challenges = list()
	var/list/achievements = list()
	/// The normal run is paused while a challenge is in progress.
	var/challenge_id = ""
	var/list/normal_backup
	COOLDOWN_DECLARE(action_cooldown)

	/// Stable save IDs from the original prototype; only the displayed upgrade names have changed.
	/// Prices and production are always calculated server-side.
	var/static/list/upgrade_specs = list(
		"gloves" = list("name" = "APLU hydraulic manipulators", "base_cost" = 25, "click" = 1, "passive" = 0),
		"loader" = list("name" = "Ripley APLU", "base_cost" = 75, "click" = 0, "passive" = 1, "industrial" = TRUE),
		"conveyor" = list("name" = "Clarke mining exosuit", "base_cost" = 400, "click" = 0, "passive" = 5, "industrial" = TRUE),
		"fabricator" = list("name" = "Gygax light combat exosuit", "base_cost" = 2000, "click" = 0, "passive" = 20),
		"depot" = list("name" = "Durand heavy combat exosuit", "base_cost" = 10000, "click" = 0, "passive" = 100),
		"phazon" = list("name" = "Phazon phase exosuit", "base_cost" = 50000, "click" = 0, "passive" = 500, "max_level" = 12),
		"marauder" = list("name" = "Marauder combat exosuit", "base_cost" = 250000, "click" = 0, "passive" = 2000, "max_level" = 6),
		"mauler" = list("name" = "Syndicate Mauler exosuit", "base_cost" = 1000000, "click" = 0, "passive" = 6500, "max_level" = 3),
	)

	/// Permanent upgrades bought with Super Matter Cores.
	var/static/list/perk_specs = list(
		"actuators" = list("name" = "R&D servo overclock", "description" = "+2 punches per click per level.", "max_level" = 10),
		"copilot" = list("name" = "Posibrain pilot module", "description" = "+20% automation output per level.", "max_level" = 10),
		"logistics" = list("name" = "Cargo requisition discount", "description" = "5% cheaper equipment per level.", "max_level" = 5),
		"launch_kit" = list("name" = "Autolathe starter kit", "description" = "Start future prestiges with 100 punches per level.", "max_level" = 10),
	)
	var/static/list/challenge_specs = list(
		"bare_fists" = list("name" = "Assistant certification", "description" = "Robotics is out of stock. Use manual punches and APLU manipulators only. No automation.", "goal" = 1500, "reward" = 1, "seed" = 0),
		"autopilot" = list("name" = "Silicon crew drill", "description" = "The AI controls the mech bay. Start with 475 punches for a Ripley and a Clarke. No manual punches or manipulators.", "goal" = 25000, "reward" = 2, "seed" = 475),
		"low_power" = list("name" = "Supermatter delamination drill", "description" = "One Gygax survived delamination. Supply prices double and automation runs at half output (minimum one punch/sec).", "goal" = 50000, "reward" = 3, "seed" = 0),
		"cargo_embargo" = list("name" = "Cargo embargo drill", "description" = "Supply can only deliver APLU manipulators, Ripley and Clarke exosuits. Generate 75,000 punches without combat mechs.", "goal" = 75000, "reward" = 3, "seed" = 75),
		"limited_taps" = list("name" = "EMP malfunction drill", "description" = "Your simulator has taken an EMP hit. Only 100 manual punches remain; invest in autonomous exosuits.", "goal" = 10000, "reward" = 2, "seed" = 0),
		"syndicate_test" = list("name" = "Syndicate field test", "description" = "Hijack a Gygax and build a combat-only fleet. Industrial mechs and hydraulic manipulators are unavailable. Generate 250,000 punches.", "goal" = 250000, "reward" = 4, "seed" = 0),
	)
	var/static/list/achievement_specs = list(
		"first_punch" = list("name" = "Robotics 101", "description" = "Punch Chappy once."),
		"hundred_clicks" = list("name" = "Certified Greytider", "description" = "Punch Chappy 100 times."),
		"thousand" = list("name" = "Assistant Of The Month", "description" = "Generate 1,000 punches."),
		"automation" = list("name" = "Robotics Department", "description" = "Buy any automated training rig."),
		"hundred_thousand" = list("name" = "R&D Approved", "description" = "Generate 100,000 punches."),
		"million" = list("name" = "Nanotrasen Combat Ace", "description" = "Generate 1,000,000 punches."),
		"ten_million" = list("name" = "Chappy's Nightmare", "description" = "Generate 10,000,000 punches."),
		"max_equipment" = list("name" = "Techweb Complete", "description" = "Max out any equipment upgrade."),
		"prestige" = list("name" = "Super Matter Rebirth", "description" = "Prestige once."),
		"five_prestiges" = list("name" = "Central Command Commendation", "description" = "Prestige five times."),
		"full_fleet" = list("name" = "Robotics Fleet Commander", "description" = "Own every automated exosuit in one normal run."),
		"ten_prestiges" = list("name" = "No Life", "description" = "Complete 10 prestiges."),
		"overclocked" = list("name" = "Warranty Voided", "description" = "Activate an emergency overclock."),
		"goliath" = list("name" = "Tendril Breaker", "description" = "Defeat the simulated Goliath."),
		"ash_drake" = list("name" = "Fireproof Chassis", "description" = "Defeat the simulated Ash Drake."),
		"colossus" = list("name" = "Judgement Day", "description" = "Defeat the simulated Colossus."),
		"bubblegum" = list("name" = "Total Ash-Walker Death", "description" = "Defeat all four Lavaland bosses in one shift."),
		"revenge" = list("name" = "I Think I've Had Enough Of This Game", "description" = "Defeat Chappy's Revenge after all four Lavaland bosses in one shift."),
		"challenge" = list("name" = "NT Certification", "description" = "Complete a challenge."),
		"all_challenges" = list("name" = "Surf Shack: The Movie", "description" = "Complete every CentCom certification drill."),
	)

/datum/chappy_puncher_profile/New()
	. = ..()
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = 0
	for(var/perk_id in perk_specs)
		perk_levels[perk_id] = 0

/datum/chappy_puncher_profile/proc/max_upgrade_level(upgrade_id)
	var/limit = upgrade_specs[upgrade_id]["max_level"]
	return limit ? limit : CHAPPY_PUNCHER_MAX_LEVEL

/datum/chappy_puncher_profile/proc/can_punch()
	return manual_clicks_remaining() > 0 && challenge_id != "autopilot" && (challenge_id != "limited_taps" || run_clicks < 100)

/// This budget belongs to the authenticated ckey for the entire round, not a PDA,
/// challenge, prestige, or login session.
/datum/chappy_puncher_profile/proc/manual_clicks_remaining()
	var/count = account_ckey ? (SSmodular_computers.chappy_manual_clicks[account_ckey] ? SSmodular_computers.chappy_manual_clicks[account_ckey] : 0) : manual_clicks_this_round
	return max(0, CHAPPY_PUNCHER_MANUAL_ROUND_LIMIT - count)

/datum/chappy_puncher_profile/proc/upgrade_allowed(upgrade_id)
	if(challenge_id == "bare_fists")
		return upgrade_id == "gloves"
	if(challenge_id == "autopilot")
		return upgrade_id != "gloves"
	if(challenge_id == "cargo_embargo")
		return upgrade_id == "gloves" || upgrade_id == "loader" || upgrade_id == "conveyor"
	if(challenge_id == "syndicate_test")
		return upgrade_id == "fabricator" || upgrade_id == "depot" || upgrade_id == "phazon" || upgrade_id == "marauder" || upgrade_id == "mauler"
	return TRUE

/// Gaming contributes to manual punches only; all challenge runs ignore this bonus.
/datum/chappy_puncher_profile/proc/gaming_bonus(gaming_level)
	if(challenge_id)
		return 0
	return clamp(gaming_level, SKILL_LEVEL_NONE, SKILL_LEVEL_LEGENDARY) - SKILL_LEVEL_NONE

/// The bonus belongs to the current living pilot and lasts only while Pwr Game
/// is in their stomach or bloodstream. No additional database fields or timers.
/datum/chappy_puncher_profile/proc/pwr_game_bonus(mob/user)
	if(challenge_id || !isliving(user))
		return 0
	var/mob/living/player = user
	return (player.reagents && player.has_reagent(/datum/reagent/consumable/pwr_game)) ? 1 : 0

/datum/chappy_puncher_profile/proc/boxing_bonus(mob/player)
	return !challenge_id && isliving(player) && istype(player.get_item_by_slot(ITEM_SLOT_GLOVES), /obj/item/clothing/gloves/boxing)

/datum/chappy_puncher_profile/proc/critical_chance(mob/player)
	return CHAPPY_PUNCHER_CRITICAL_CHANCE + ((!challenge_id && player && HAS_TRAIT(player, TRAIT_GAMER)) ? 2 : 0)

/// The optional revenge fight awards a medal only.
/datum/chappy_puncher_profile/proc/hunt_bonus()
	return min(hunt_wins, CHAPPY_PUNCHER_LAVALAND_BOSSES)

/datum/chappy_puncher_profile/proc/click_value(gaming_level = SKILL_LEVEL_NONE, pwr_bonus = 0, boxing_bonus = 0)
	if(!can_punch())
		return 0
	var/value = 1 + levels["gloves"]
	if(!challenge_id)
		value += 2 * perk_levels["actuators"]
		value = round(value * (100 + 5 * prestige_rank) / 100)
		value += hunt_bonus()
		value += boxing_bonus ? 1 : 0
		value += pwr_bonus ? 1 : 0
	value += gaming_bonus(gaming_level)
	if(!challenge_id && !COOLDOWN_FINISHED(src, golden_window))
		value *= 3
	return value

/// Industrial fleets get a free retrofit every five levels, up to four times base output.
/datum/chappy_puncher_profile/proc/retrofit_multiplier(upgrade_id, level)
	if(!upgrade_specs[upgrade_id]["industrial"])
		return 1
	return 1 + min(CHAPPY_PUNCHER_MAX_RETROFITS, round(level / CHAPPY_PUNCHER_RETROFIT_STEP))

/datum/chappy_puncher_profile/proc/chassis_rate(upgrade_id, level)
	var/working = mining_id == upgrade_id ? max(0, level - 1) : level
	return working * upgrade_specs[upgrade_id]["passive"] * retrofit_multiplier(upgrade_id, level)

/datum/chappy_puncher_profile/proc/fleet_rate()
	var/rate = 0
	for(var/upgrade_id in upgrade_specs)
		rate += chassis_rate(upgrade_id, levels[upgrade_id])
	return rate

/// Apply modifiers to the whole fleet so the actual and previewed rates round identically.
/datum/chappy_puncher_profile/proc/passive_rate(rate = null)
	if(challenge_id == "bare_fists")
		return 0
	if(isnull(rate))
		rate = fleet_rate()
	if(challenge_id == "low_power" && rate)
		return max(1, round(rate / 2))
	if(!challenge_id)
		rate = round(rate * (100 + 5 * prestige_rank + 20 * perk_levels["copilot"]) / 100)
	return rate

/// A hunt uses the normal run, with no extra currency, offline time or separate wallet.
/datum/chappy_puncher_profile/proc/can_start_hunt(rate = null)
	if(!loaded || saving || challenge_id || mining_id || hunt_wins >= length(hunt_specs) || !COOLDOWN_FINISHED(src, hunt_timer))
		return FALSE
	var/list/target = hunt_specs[hunt_wins + 1]
	return balance < CHAPPY_PUNCHER_MAX_BALANCE && manual_clicks_remaining() >= target["stages"] * target["armor"] && (isnull(rate) ? passive_rate() : rate) > 0

/datum/chappy_puncher_profile/proc/start_hunt()
	if(!can_start_hunt() || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	var/list/target = hunt_specs[hunt_wins + 1]
	COOLDOWN_RESET(src, anomaly_window)
	hunt_stage = 1
	hunt_armor = target["armor"]
	hunt_health = target["health"]
	COOLDOWN_START(src, hunt_timer, CHAPPY_PUNCHER_HUNT_DURATION)
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	return TRUE

/datum/chappy_puncher_profile/proc/retreat()
	if(!loaded || saving || COOLDOWN_FINISHED(src, hunt_timer) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	COOLDOWN_RESET(src, hunt_timer)
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	return TRUE

/// Only automation actually credited by a live tick damages the exposed target.
/// Excess damage cannot skip the manual armor check on the next stage.
/datum/chappy_puncher_profile/proc/hunt_damage(amount)
	if(challenge_id || COOLDOWN_FINISHED(src, hunt_timer) || hunt_armor || amount <= 0)
		return
	hunt_health = max(0, hunt_health - amount)
	if(hunt_health)
		return
	var/list/target = hunt_specs[hunt_wins + 1]
	if(hunt_stage < target["stages"])
		hunt_stage++
		hunt_armor = target["armor"]
		hunt_health = target["health"]
		return
	COOLDOWN_RESET(src, hunt_timer)
	hunt_wins++
	unlock_achievement(target["id"], TRUE)

/// The boost uses world time only, and cannot generate punches without live PDA ticks.
/datum/chappy_puncher_profile/proc/automation_rate(rate = null)
	if(isnull(rate))
		rate = passive_rate()
	if(!challenge_id && !COOLDOWN_FINISHED(src, overclock_active))
		rate *= 1.5
	if(!challenge_id && !COOLDOWN_FINISHED(src, clown_boost))
		rate *= 1.25
	return rate

/// Read-only explanation of the current production gate, for the PDA display.
/datum/chappy_puncher_profile/proc/production_status(multiplier, base_rate)
	if(saving)
		return "saving"
	if(!multiplier)
		return "storage"
	if(balance >= CHAPPY_PUNCHER_MAX_BALANCE)
		return "capacity"
	if(challenge_id == "bare_fists")
		return "manual_drill"
	if(!base_rate)
		return mining_id ? "mining" : "no_equipment"
	if(multiplier == 0.5)
		return "remote"
	if(challenge_id == "low_power")
		return "low_power"
	if(!challenge_id && !COOLDOWN_FINISHED(src, overclock_active))
		return "overclock"
	return "active"

/datum/chappy_puncher_profile/proc/can_overclock(rate = null)
	return loaded && !saving && !challenge_id && overclock_charge >= CHAPPY_PUNCHER_OVERCLOCK_CHARGE && COOLDOWN_FINISHED(src, overclock_cooldown) && (isnull(rate) ? passive_rate() : rate) > 0 && balance < CHAPPY_PUNCHER_MAX_BALANCE

/datum/chappy_puncher_profile/proc/activate_overclock()
	if(!can_overclock() || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	overclock_charge = 0
	COOLDOWN_START(src, overclock_active, 30 SECONDS)
	COOLDOWN_START(src, overclock_cooldown, 2 MINUTES)
	unlock_achievement("overclocked", TRUE)
	return TRUE

/datum/chappy_puncher_profile/proc/upgrade_cost(upgrade_id, level = null)
	if(isnull(level))
		level = levels[upgrade_id]
	var/cost = upgrade_specs[upgrade_id]["base_cost"] * ((level + 1) ** 2)
	if(challenge_id == "low_power")
		return cost * 2
	if(!challenge_id)
		return max(1, cost - round(cost / 20 * perk_levels["logistics"]))
	return cost

/// Never count a starting grant or punches lost to the wallet cap as generated.
/datum/chappy_puncher_profile/proc/gain(amount)
	var/earned = min(CHAPPY_PUNCHER_MAX_BALANCE - balance, amount)
	if(earned <= 0)
		return FALSE
	balance += earned
	shift_punches += earned
	if(shift_punches >= CHAPPY_PUNCHER_PRESTIGE_TARGET)
		shift_millions += round(shift_punches / CHAPPY_PUNCHER_PRESTIGE_TARGET)
		shift_punches %= CHAPPY_PUNCHER_PRESTIGE_TARGET
	run_earned += earned
	var/millions = round(run_earned / CHAPPY_PUNCHER_PRESTIGE_TARGET)
	run_earned_millions = min(CHAPPY_PUNCHER_MAX_RANK, run_earned_millions + millions)
	run_earned = run_earned_millions >= CHAPPY_PUNCHER_MAX_RANK ? 0 : run_earned % CHAPPY_PUNCHER_PRESTIGE_TARGET
	lifetime_earned = min(CHAPPY_PUNCHER_MAX_STAT, lifetime_earned + earned)
	dirty = TRUE
	refresh_earning_achievements()
	return TRUE

/// Dispatch one owned unit. Its level stays intact for pricing, retrofits and saves.
/datum/chappy_puncher_profile/proc/start_mining(upgrade_id)
	if(!loaded || saving || challenge_id || mining_id || !COOLDOWN_FINISHED(src, hunt_timer) || !COOLDOWN_FINISHED(src, action_cooldown) || balance >= CHAPPY_PUNCHER_MAX_BALANCE)
		return FALSE
	if(!istext(upgrade_id) || !(upgrade_id in upgrade_specs) || !upgrade_specs[upgrade_id]["passive"] || !levels[upgrade_id])
		return FALSE
	mining_id = upgrade_id
	mining_seconds = 60
	mining_stake = 0
	COOLDOWN_RESET(src, mining_notice)
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	return TRUE

/datum/chappy_puncher_profile/proc/mining_success()
	return prob(60)

/// Accumulate only output actually forgone on live ticks, including location penalties.
/datum/chappy_puncher_profile/proc/mining_tick(seconds, multiplier, working_rate)
	var/unit_rate = upgrade_specs[mining_id]["passive"] * retrofit_multiplier(mining_id, levels[mining_id])
	var/full_rate = automation_rate(passive_rate(fleet_rate() + unit_rate))
	mining_stake += (full_rate - working_rate) * multiplier * seconds
	mining_seconds -= seconds
	if(mining_seconds > 0)
		return FALSE
	mining_id = null
	var/award = mining_success() ? min(round(mining_stake * 2), CHAPPY_PUNCHER_MAX_BALANCE - balance) : 0
	mining_stake = 0
	mining_result = award
	COOLDOWN_START(src, mining_notice, 10 SECONDS)
	return award > 0 && gain(award)

/datum/chappy_puncher_profile/proc/claim_peel()
	if(!loaded || saving || challenge_id || COOLDOWN_FINISHED(src, peel_window) || balance >= CHAPPY_PUNCHER_MAX_BALANCE || !passive_rate())
		return FALSE
	COOLDOWN_RESET(src, peel_window)
	COOLDOWN_START(src, clown_boost, 30 SECONDS)
	return TRUE

/datum/chappy_puncher_profile/proc/clear_arcade_events()
	mining_id = null
	mining_seconds = 0
	mining_stake = 0
	COOLDOWN_RESET(src, mining_notice)
	COOLDOWN_RESET(src, golden_window)
	COOLDOWN_RESET(src, peel_window)
	COOLDOWN_RESET(src, clown_boost)
	COOLDOWN_RESET(src, taunt_window)

/// Only actual powered PDA processing ticks generate automatic punches. No wall clock
/// or saved timestamps, and no catch-up on login, reconnection or a new round.
/datum/chappy_puncher_profile/proc/produce(seconds_per_tick, multiplier = 1)
	if(!loaded || saving || balance >= CHAPPY_PUNCHER_MAX_BALANCE || !isnum(seconds_per_tick) || seconds_per_tick <= 0 || (multiplier != 0.5 && multiplier != 1))
		return FALSE
	var/elapsed = min(seconds_per_tick, 5)
	var/rate = automation_rate()
	var/mining_paid = FALSE
	if(mining_id)
		var/away_time = min(elapsed, mining_seconds)
		mining_paid = mining_tick(away_time, multiplier, rate)
		if(away_time < elapsed)
			rate = (rate * away_time + automation_rate() * (elapsed - away_time)) / elapsed
	if(!challenge_id && COOLDOWN_FINISHED(src, hunt_timer))
		if(isnull(event_seconds))
			event_seconds = rand(90, 180)
		event_seconds -= elapsed
		if(event_seconds <= 0)
			event_seconds = rand(90, 180)
			if(can_punch() && prob(25))
				COOLDOWN_START(src, golden_window, 10 SECONDS)
			else if(rate)
				COOLDOWN_START(src, peel_window, 10 SECONDS)
	if(!rate)
		return mining_paid
	var/production = production_remainder + rate * elapsed * multiplier
	var/earned = round(production)
	production_remainder = production - earned
	var/old_balance = balance
	if(!gain(earned))
		return mining_paid
	if(!COOLDOWN_FINISHED(src, hunt_timer))
		hunt_damage(balance - old_balance)
	else if(!challenge_id && balance < CHAPPY_PUNCHER_MAX_BALANCE)
		// Count live automation only. No wall-clock catch-up or per-player timers.
		if(isnull(anomaly_countdown))
			anomaly_countdown = rand(180, 360)
		anomaly_countdown -= min(seconds_per_tick, 5)
		if(anomaly_countdown <= 0)
			COOLDOWN_START(src, anomaly_window, 10 SECONDS)
			anomaly_countdown = rand(180, 360)
	return TRUE

/// Recompute the award from the live fleet and location at collection time.
/datum/chappy_puncher_profile/proc/anomaly_reward(multiplier)
	if(!loaded || saving || challenge_id || !COOLDOWN_FINISHED(src, hunt_timer) || COOLDOWN_FINISHED(src, anomaly_window) || (multiplier != 1 && multiplier != 0.5))
		return 0
	return min(CHAPPY_PUNCHER_MAX_BALANCE - balance, round(automation_rate() * multiplier * CHAPPY_PUNCHER_ANOMALY_SECONDS))

/datum/chappy_puncher_profile/proc/claim_anomaly(multiplier)
	var/award = anomaly_reward(multiplier)
	if(award <= 0)
		return FALSE
	COOLDOWN_RESET(src, anomaly_window)
	return gain(award)

/datum/chappy_puncher_profile/proc/train_gaming(mob/player)
	// Award skill XP only for accepted manual input, not automated production.
	if(COOLDOWN_FINISHED(src, gaming_xp_cooldown))
		COOLDOWN_START(src, gaming_xp_cooldown, 2 SECONDS)
		player.mind?.adjust_experience(/datum/skill/gaming, 1)
	if(COOLDOWN_FINISHED(src, gaming_signal_cooldown))
		COOLDOWN_START(src, gaming_signal_cooldown, 5 SECONDS)
		player.played_game()

/// Only an accepted manual input rolls for a critical, never a production tick.
/datum/chappy_puncher_profile/proc/roll_critical_punch(mob/player)
	return prob(critical_chance(player))

/// Balance changes and cooldowns are shared among all PDAs used by this account.
/datum/chappy_puncher_profile/proc/punch_chappy(gaming_level = SKILL_LEVEL_NONE, mob/player = null)
	if(!loaded || saving || !can_punch() || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.1 SECONDS)
	if(balance >= CHAPPY_PUNCHER_MAX_BALANCE)
		return FALSE
	var/value = click_value(gaming_level, pwr_game_bonus(player), boxing_bonus(player))
	var/critical = roll_critical_punch(player)
	if(critical)
		value *= 2
	if(account_ckey)
		SSmodular_computers.chappy_manual_clicks[account_ckey] = (SSmodular_computers.chappy_manual_clicks[account_ckey] ? SSmodular_computers.chappy_manual_clicks[account_ckey] : 0) + 1
	else
		manual_clicks_this_round++
	run_clicks = min(CHAPPY_PUNCHER_MAX_STAT, run_clicks + 1)
	lifetime_clicks = min(CHAPPY_PUNCHER_MAX_STAT, lifetime_clicks + 1)
	if(!challenge_id)
		overclock_charge = min(CHAPPY_PUNCHER_OVERCLOCK_CHARGE, overclock_charge + 1)
		if(!COOLDOWN_FINISHED(src, hunt_timer))
			if(hunt_armor)
				hunt_armor--
				if(!hunt_armor)
					// Show the switch to automatic damage immediately so the pilot can stop punching.
					COOLDOWN_RESET(src, punch_ui_cooldown)
			else if(hunt_wins == CHAPPY_PUNCHER_LAVALAND_BOSSES)
				// Chappy counters extra punches while exposed. Only the simulated boss heals.
				var/list/target = hunt_specs[hunt_wins + 1]
				hunt_health = min(target["health"], hunt_health + target["counter_heal"])
	var/old_balance = balance
	if(!gain(value))
		return FALSE
	if(COOLDOWN_FINISHED(src, taunt_cooldown) && prob(4))
		officer_taunt = pick("Your uplink receipt is still showing.", "That punch cost you how many telecrystals?", "Dispatch, the operative is fighting a hologram.", "Nice disguise. Shame about the red jumpsuit.")
		taunt = pick("Have you considered doing your actual job?", "The captain is paying you for this?", "I've been hit harder by a maintenance drone.", "I'm reporting you to Personnel.", "Please stop. I have two smaller punching bags.", "Is that all Robotics could afford?")
		COOLDOWN_START(src, taunt_window, 4 SECONDS)
		COOLDOWN_START(src, taunt_cooldown, 30 SECONDS)
	// Intento's punch and the bike horn share the same nearby audio settings.
	if(critical)
		critical_points = balance - old_balance
		COOLDOWN_START(src, critical_popup, 1 SECONDS)
		COOLDOWN_RESET(src, punch_ui_cooldown)
		if(player)
			playsound(player, 'sound/items/intents/Harm.ogg', 15, FALSE, extrarange = 7 - SOUND_RANGE, use_reverb = FALSE)
	return TRUE

/// Quote only affordable levels, using the same routine for display and transactions.
/datum/chappy_puncher_profile/proc/upgrade_quote(upgrade_id, quantity, list/bulk_quotes = null)
	var/count = 0
	var/total = 0
	if(upgrade_allowed(upgrade_id))
		var/level = levels[upgrade_id]
		while(count < quantity && level + count < max_upgrade_level(upgrade_id))
			var/cost = upgrade_cost(upgrade_id, level + count)
			if(cost > balance - total)
				break
			total += cost
			count++
			if(bulk_quotes)
				if(count == 1)
					bulk_quotes["one"] = list("count" = count, "total" = total)
				else if(count == 5)
					bulk_quotes["five"] = list("count" = count, "total" = total)
	var/list/quote = list("count" = count, "total" = total)
	if(bulk_quotes)
		if(!bulk_quotes["one"])
			bulk_quotes["one"] = quote
		if(!bulk_quotes["five"])
			bulk_quotes["five"] = quote
		bulk_quotes["max"] = quote
	return quote

/datum/chappy_puncher_profile/proc/takeover_data()
	var/list/result = list("hits" = takeover_hits, "goal" = CHAPPY_PUNCHER_TAKEOVER_GOAL)
	if(!COOLDOWN_FINISHED(src, takeover_timer))
		result["seconds"] = ceil(COOLDOWN_TIMELEFT(src, takeover_timer) / (1 SECONDS))
		result["prompt"] = takeover_prompt
		result["commands"] = takeover_commands
	else if(takeover_prompt)
		result["expired"] = TRUE
	return result

/datum/chappy_puncher_profile/proc/play_takeover(command)
	if(!loaded || saving || !istext(command) || takeover_hits >= CHAPPY_PUNCHER_TAKEOVER_GOAL || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	if(command == "start")
		if(!COOLDOWN_FINISHED(src, takeover_timer))
			return FALSE
		takeover_hits = 0
		COOLDOWN_START(src, takeover_timer, 20 SECONDS)
	else
		if(COOLDOWN_FINISHED(src, takeover_timer) || !(command in takeover_commands))
			return FALSE
		takeover_hits = command == takeover_prompt ? takeover_hits + 1 : 0
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	if(takeover_hits >= CHAPPY_PUNCHER_TAKEOVER_GOAL)
		COOLDOWN_RESET(src, takeover_timer)
		takeover_prompt = null
	else
		takeover_prompt = pick(takeover_commands - takeover_prompt)
	return TRUE

/datum/chappy_puncher_profile/proc/buy_upgrade(upgrade_id, quantity = null)
	if(!loaded || saving || !istext(upgrade_id) || !(upgrade_id in upgrade_specs) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	var/amount = 1
	if(!isnull(quantity))
		if(!istext(quantity))
			return FALSE
		switch(quantity)
			if("1")
				amount = 1
			if("5")
				amount = 5
			if("max")
				amount = max_upgrade_level(upgrade_id)
			else
				return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	var/list/quote = upgrade_quote(upgrade_id, amount)
	if(!quote["count"])
		return FALSE
	balance -= quote["total"]
	levels[upgrade_id] += quote["count"]
	if(upgrade_specs[upgrade_id]["passive"])
		discovered_mechs |= upgrade_id
	dirty = TRUE
	refresh_achievements()
	return TRUE

/datum/chappy_puncher_profile/proc/upgrade_data(base = null)
	var/list/data = list()
	if(isnull(base))
		base = fleet_rate()
	var/current = passive_rate(base)
	for(var/upgrade_id in upgrade_specs)
		var/list/spec = upgrade_specs[upgrade_id]
		var/level = levels[upgrade_id]
		var/next_gain = 0
		if(spec["passive"] && level < max_upgrade_level(upgrade_id) && upgrade_allowed(upgrade_id))
			var/next_fleet = base - chassis_rate(upgrade_id, level) + chassis_rate(upgrade_id, level + 1)
			next_gain = passive_rate(next_fleet) - current
		var/list/quotes = list()
		upgrade_quote(upgrade_id, max_upgrade_level(upgrade_id), quotes)
		data += list(list(
			"id" = upgrade_id,
			"discovered" = (upgrade_id in discovered_mechs),
			"name" = spec["name"],
			"level" = levels[upgrade_id],
			"max_level" = max_upgrade_level(upgrade_id),
			"cost" = upgrade_cost(upgrade_id),
			"click_bonus" = spec["click"],
			"next_gain" = next_gain,
			"retrofit_multiplier" = retrofit_multiplier(upgrade_id, level),
			"allowed" = upgrade_allowed(upgrade_id),
			"one" = quotes["one"],
			"five" = quotes["five"],
			"max" = quotes["max"],
		))
	return data

/datum/chappy_puncher_profile/proc/snapshot_run()
	return list("balance" = balance, "levels" = levels.Copy(), "run_earned" = run_earned, "run_earned_millions" = run_earned_millions, "run_clicks" = run_clicks)

/datum/chappy_puncher_profile/proc/restore_run(list/run)
	balance = run["balance"]
	levels = run["levels"]
	run_earned = run["run_earned"]
	run_earned_millions = run["run_earned_millions"]
	run_clicks = run["run_clicks"]
	production_remainder = 0
	dirty = TRUE

/datum/chappy_puncher_profile/proc/reset_run(seed)
	clear_arcade_events()
	// End the boost without resetting the account-wide recharge cooldown.
	COOLDOWN_RESET(src, overclock_active)
	COOLDOWN_RESET(src, anomaly_window)
	balance = seed
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = 0
	run_earned = 0
	run_earned_millions = 0
	run_clicks = 0
	production_remainder = 0
	dirty = TRUE

/datum/chappy_puncher_profile/proc/prestige_reward()
	if(challenge_id || !COOLDOWN_FINISHED(src, hunt_timer) || prestige_rank >= CHAPPY_PUNCHER_MAX_RANK || pending_prestiges >= CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES || (account_ckey && (!GLOB.round_id || (pending_round_id && pending_round_id != GLOB.round_id))))
		return 0
	return min(CHAPPY_PUNCHER_MAX_CORES - cores, round(run_earned_millions / prestige_target_millions()))

/datum/chappy_puncher_profile/proc/prestige_target_millions()
	return min(CHAPPY_PUNCHER_MAX_RANK, prestige_rank + 1)

/datum/chappy_puncher_profile/proc/pending_doubloons()
	return pending_prestiges * CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS

/datum/chappy_puncher_profile/proc/prestige()
	if(account_ckey && (!SSdbcore.IsConnected() || SSdbcore.shutting_down))
		return FALSE
	if(!loaded || saving || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	var/reward = prestige_reward()
	if(!reward)
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	cores += reward
	prestige_rank++
	pending_prestiges++
	round_prestiges++
	if(account_ckey)
		pending_round_id = GLOB.round_id
	reset_run(100 * perk_levels["launch_kit"])
	// A pilot who spent their last manual click can still rebuild this shift.
	levels["loader"] = 1
	discovered_mechs |= "loader"
	refresh_achievements()
	save_profile()
	if(account_ckey && !loaded)
		// A conflicting revision must not grant skill experience or count
		// as another prestige. Reload the authoritative saved profile.
		round_prestiges--
		return FALSE
	return TRUE

/datum/chappy_puncher_profile/proc/buy_perk(perk_id)
	if(!loaded || saving || challenge_id || !istext(perk_id) || !(perk_id in perk_specs) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	var/level = perk_levels[perk_id]
	var/cost = level + 1
	if(level >= perk_specs[perk_id]["max_level"] || cores < cost)
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	cores -= cost
	perk_levels[perk_id]++
	dirty = TRUE
	return TRUE

/datum/chappy_puncher_profile/proc/perk_data()
	var/list/data = list()
	for(var/perk_id in perk_specs)
		var/list/spec = perk_specs[perk_id]
		data += list(list("id" = perk_id, "name" = spec["name"], "description" = spec["description"], "max_level" = spec["max_level"], "level" = perk_levels[perk_id], "cost" = perk_levels[perk_id] + 1))
	return data

/datum/chappy_puncher_profile/proc/start_challenge(new_challenge)
	if(!loaded || saving || challenge_id || !COOLDOWN_FINISHED(src, hunt_timer) || !istext(new_challenge) || !(new_challenge in challenge_specs) || (new_challenge in completed_challenges) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	if(cores + challenge_specs[new_challenge]["reward"] > CHAPPY_PUNCHER_MAX_CORES)
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	normal_backup = snapshot_run()
	challenge_id = new_challenge
	reset_run(challenge_specs[challenge_id]["seed"])
	if(challenge_id == "low_power" || challenge_id == "syndicate_test")
		levels["fabricator"] = 1
		discovered_mechs |= "fabricator"
	refresh_achievements()
	return TRUE

/datum/chappy_puncher_profile/proc/finish_challenge(claim_reward)
	if(!loaded || saving || !challenge_id || !normal_backup || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	if(claim_reward)
		var/list/spec = challenge_specs[challenge_id]
		if((!run_earned_millions && run_earned < spec["goal"]) || (challenge_id in completed_challenges) || cores + spec["reward"] > CHAPPY_PUNCHER_MAX_CORES)
			return FALSE
		cores += spec["reward"]
		completed_challenges += challenge_id
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	restore_run(normal_backup)
	normal_backup = null
	challenge_id = ""
	refresh_achievements()
	return TRUE

/datum/chappy_puncher_profile/proc/challenge_data()
	var/list/data = list()
	for(var/id in challenge_specs)
		var/list/spec = challenge_specs[id]
		data += list(list(
			"id" = id,
			"name" = spec["name"],
			"description" = spec["description"],
			"goal" = spec["goal"],
			"reward" = spec["reward"],
			"completed" = (id in completed_challenges),
			"can_start" = (!challenge_id && COOLDOWN_FINISHED(src, hunt_timer) && !(id in completed_challenges) && cores + spec["reward"] <= CHAPPY_PUNCHER_MAX_CORES),
		))
	return data

/datum/chappy_puncher_profile/proc/unlock_achievement(id, condition)
	if(condition && !(id in achievements))
		achievements += id
		dirty = TRUE

/// Called on the hot production path; equipment and rank cannot change here.
/datum/chappy_puncher_profile/proc/refresh_earning_achievements()
	unlock_achievement("first_punch", lifetime_clicks >= 1)
	unlock_achievement("hundred_clicks", lifetime_clicks >= 100)
	unlock_achievement("thousand", lifetime_earned >= 1000)
	unlock_achievement("hundred_thousand", lifetime_earned >= 100000)
	unlock_achievement("million", lifetime_earned >= 1000000)
	unlock_achievement("ten_million", lifetime_earned >= 10000000)

/datum/chappy_puncher_profile/proc/refresh_achievements()
	refresh_earning_achievements()
	unlock_achievement("automation", passive_rate() > 0)
	for(var/id in upgrade_specs)
		if(levels[id] >= max_upgrade_level(id))
			unlock_achievement("max_equipment", TRUE)
			break
	unlock_achievement("prestige", prestige_rank >= 1)
	unlock_achievement("five_prestiges", prestige_rank >= 5)
	unlock_achievement("ten_prestiges", prestige_rank >= 10)
	if(!challenge_id)
		var/full_fleet = TRUE
		for(var/id in upgrade_specs)
			if(upgrade_specs[id]["passive"] && !levels[id])
				full_fleet = FALSE
				break
		unlock_achievement("full_fleet", full_fleet)
	unlock_achievement("challenge", length(completed_challenges) >= 1)
	unlock_achievement("all_challenges", length(completed_challenges) == length(challenge_specs))

/// Derive progress from existing counters; nothing here is saved or affects unlocking.
/datum/chappy_puncher_profile/proc/achievement_progress(id)
	var/current = 0
	var/target = 1
	switch(id)
		if("first_punch", "hundred_clicks")
			current = lifetime_clicks
			target = id == "first_punch" ? 1 : 100
		if("thousand", "hundred_thousand", "million", "ten_million")
			var/static/list/earning_targets = list("thousand" = 1000, "hundred_thousand" = 100000, "million" = 1000000, "ten_million" = 10000000)
			current = lifetime_earned
			target = earning_targets[id]
		if("automation")
			current = passive_rate() > 0
		if("max_equipment")
			// Report the equipment closest to its individual level cap.
			for(var/upgrade_id in upgrade_specs)
				var/level_cap = max_upgrade_level(upgrade_id)
				if(levels[upgrade_id] / level_cap > current / target)
					current = levels[upgrade_id]
					target = level_cap
			if(target == 1 && !current)
				target = max_upgrade_level("gloves")
		if("prestige", "five_prestiges", "ten_prestiges")
			var/static/list/rank_targets = list("prestige" = 1, "five_prestiges" = 5, "ten_prestiges" = 10)
			current = prestige_rank
			target = rank_targets[id]
		if("full_fleet")
			target = 0
			var/list/fleet_levels = levels
			if(challenge_id && normal_backup)
				fleet_levels = normal_backup["levels"]
			for(var/upgrade_id in upgrade_specs)
				if(upgrade_specs[upgrade_id]["passive"])
					target++
					if(fleet_levels[upgrade_id])
						current++
		if("overclocked")
			current = (id in achievements)
		if("goliath", "ash_drake", "colossus", "bubblegum", "revenge")
			var/static/list/hunt_targets = list("goliath" = 1, "ash_drake" = 2, "colossus" = 3, "bubblegum" = 4, "revenge" = 5)
			current = hunt_wins
			target = hunt_targets[id]
		if("challenge", "all_challenges")
			current = length(completed_challenges)
			target = id == "challenge" ? 1 : length(challenge_specs)
	return list("current" = clamp(current, 0, target), "target" = target)

/datum/chappy_puncher_profile/proc/achievement_data()
	var/list/data = list()
	for(var/id in achievement_specs)
		if(id == "revenge" && hunt_wins < CHAPPY_PUNCHER_LAVALAND_BOSSES && !(id in achievements))
			continue
		var/list/spec = achievement_specs[id]
		var/unlocked = (id in achievements)
		var/list/entry = list("id" = id, "name" = spec["name"], "description" = spec["description"], "unlocked" = unlocked)
		if(!unlocked)
			entry["progress"] = achievement_progress(id)
		data += list(entry)
	return data

/// Sanitize both live and suspended run records using the same rules.
/datum/chappy_puncher_profile/proc/sanitize_run(list/run)
	if(!islist(run) || !islist(run["levels"]))
		return
	var/list/saved_levels = run["levels"]
	var/list/clean_levels = list()
	for(var/id in upgrade_specs)
		clean_levels[id] = sanitize_integer(saved_levels[id], 0, max_upgrade_level(id), 0)
	var/earned = sanitize_integer(run["run_earned"], 0, CHAPPY_PUNCHER_MAX_STAT, 0)
	var/millions = min(CHAPPY_PUNCHER_MAX_RANK, sanitize_integer(run["run_earned_millions"], 0, CHAPPY_PUNCHER_MAX_RANK, 0) + round(earned / CHAPPY_PUNCHER_PRESTIGE_TARGET))
	return list(
		"balance" = sanitize_integer(run["balance"], 0, CHAPPY_PUNCHER_MAX_BALANCE, 0),
		"levels" = clean_levels,
		"run_earned" = millions >= CHAPPY_PUNCHER_MAX_RANK ? 0 : earned % CHAPPY_PUNCHER_PRESTIGE_TARGET,
		"run_earned_millions" = millions,
		"run_clicks" = sanitize_integer(run["run_clicks"], 0, CHAPPY_PUNCHER_MAX_STAT, 0),
	)

/// Validate only the versioned, bounded profile fields; ignore unknown JSON keys.
/datum/chappy_puncher_profile/proc/load_saved_data(list/saved_data)
	if(!islist(saved_data) || !(saved_data["version"] in list(1, 2, 3, CHAPPY_PUNCHER_SAVE_VERSION)) || !islist(saved_data["levels"]))
		return FALSE

	challenge_id = ""
	normal_backup = null
	completed_challenges = list()
	achievements = list()
	prestige_rank = 0
	cores = 0
	lifetime_earned = 0
	lifetime_clicks = 0
	for(var/id in perk_specs)
		perk_levels[id] = 0
	var/list/run = sanitize_run(saved_data)
	if(!run)
		return FALSE
	restore_run(run)
	clear_arcade_events()
	COOLDOWN_RESET(src, anomaly_window)
	COOLDOWN_RESET(src, critical_popup)
	dirty = FALSE
	if(saved_data["version"] == 1)
		// Old saves lack production totals. Reconstruct at least the value of
		// owned equipment and the current wallet, rather than resetting them.
		run_earned = balance
		for(var/id in upgrade_specs)
			for(var/level = 1; level <= levels[id]; level++)
				run_earned = min(CHAPPY_PUNCHER_MAX_STAT, run_earned + upgrade_specs[id]["base_cost"] * level ** 2)
		lifetime_earned = run_earned
		run_earned_millions = round(run_earned / CHAPPY_PUNCHER_PRESTIGE_TARGET)
		run_earned %= CHAPPY_PUNCHER_PRESTIGE_TARGET
		dirty = TRUE
		return TRUE

	lifetime_earned = max(min(CHAPPY_PUNCHER_MAX_STAT, run_earned_millions * CHAPPY_PUNCHER_PRESTIGE_TARGET + run_earned), sanitize_integer(saved_data["lifetime_earned"], 0, CHAPPY_PUNCHER_MAX_STAT, 0))
	lifetime_clicks = max(run_clicks, sanitize_integer(saved_data["lifetime_clicks"], 0, CHAPPY_PUNCHER_MAX_STAT, 0))
	prestige_rank = sanitize_integer(saved_data["prestige_rank"], 0, CHAPPY_PUNCHER_MAX_RANK, 0)
	cores = sanitize_integer(saved_data["cores"], 0, CHAPPY_PUNCHER_MAX_CORES, 0)
	var/list/saved_perks = saved_data["perk_levels"]
	if(islist(saved_perks))
		for(var/id in perk_specs)
			perk_levels[id] = sanitize_integer(saved_perks[id], 0, perk_specs[id]["max_level"], 0)
	var/list/saved_challenges = saved_data["completed_challenges"]
	if(islist(saved_challenges))
		for(var/id in challenge_specs)
			if(id in saved_challenges)
				completed_challenges += id
	var/list/saved_achievements = saved_data["achievements"]
	if(islist(saved_achievements))
		for(var/id in achievement_specs)
			if(id in saved_achievements)
				achievements += id
	if(saved_data["challenge_id"])
		if(!istext(saved_data["challenge_id"]) || !(saved_data["challenge_id"] in challenge_specs) || (saved_data["challenge_id"] in completed_challenges))
			return FALSE
		normal_backup = sanitize_run(saved_data["normal_backup"])
		if(!normal_backup)
			return FALSE
		challenge_id = saved_data["challenge_id"]
	// Backfill current and paused fleets from saves predating the hangar.
	var/list/saved_mechs = saved_data["hangar"]
	var/list/paused_levels = normal_backup ? normal_backup["levels"] : null
	discovered_mechs = list()
	for(var/id in upgrade_specs)
		if(!upgrade_specs[id]["passive"])
			continue
		if(levels[id] || (paused_levels && paused_levels[id]) || (islist(saved_mechs) && (id in saved_mechs)) || ("full_fleet" in achievements))
			discovered_mechs += id
	return TRUE

/// The JSON stores one current snapshot, not per-click or per-round history.
/datum/chappy_puncher_profile/proc/serialize_profile()
	var/list/saved_data = snapshot_run()
	saved_data["version"] = CHAPPY_PUNCHER_SAVE_VERSION
	saved_data["lifetime_earned"] = lifetime_earned
	saved_data["lifetime_clicks"] = lifetime_clicks
	saved_data["prestige_rank"] = prestige_rank
	saved_data["cores"] = cores
	saved_data["perk_levels"] = perk_levels
	saved_data["completed_challenges"] = completed_challenges
	saved_data["achievements"] = achievements
	saved_data["hangar"] = discovered_mechs
	saved_data["challenge_id"] = challenge_id
	saved_data["normal_backup"] = normal_backup
	return json_encode(saved_data)

/// Old pre-SQL prototype files are read only if no account database row exists.
/// Prefer the highest rank, then highest lifetime production, and never backpay
/// old prototype ranks. The selected snapshot is stored in the new SQL row.
/datum/chappy_puncher_profile/proc/import_legacy_profile()
	if(!chappy_puncher_valid_ckey(account_ckey))
		return FALSE
	var/directory = "data/player_saves/[account_ckey[1]]/[account_ckey]/"
	var/list/legacy_files = flist(directory)
	if(!length(legacy_files))
		return TRUE
	var/best_snapshot
	var/best_rank = -1
	var/best_lifetime = -1
	var/found_legacy = FALSE
	for(var/slot in 1 to 255)
		var/filename = "crate_tycoon_[slot].sav"
		if(!(filename in legacy_files))
			continue
		var/path = "[directory][filename]"
		found_legacy = TRUE
		try
			var/list/saved_data
			var/savefile/profile_file = new(path)
			READ_FILE(profile_file["profile"], saved_data)
			if(!load_saved_data(saved_data))
				continue
			if(prestige_rank > best_rank || (prestige_rank == best_rank && lifetime_earned > best_lifetime))
				best_snapshot = serialize_profile()
				best_rank = prestige_rank
				best_lifetime = lifetime_earned
		catch(var/exception/error)
			stack_trace("Could not import Slappy Chappy save '[path]': [error]")
	if(!isnull(best_snapshot))
		return load_saved_data(json_decode(best_snapshot))
	return !found_legacy

/// Load a single row. All SQL values, including JSON, are bound parameters.
/// The only interpolated identifiers are fixed table names and the server's prefix.
/datum/chappy_puncher_profile/proc/load_database()
	loading = TRUE
	loaded = FALSE
	COOLDOWN_START(src, database_retry, 10 SECONDS)
	if(!SSdbcore.IsConnected() || SSdbcore.shutting_down)
		loading = FALSE
		return FALSE
	var/datum/db_query/query = SSdbcore.NewQuery(
		"SELECT profile_data, revision, pending_prestiges, pending_round_id FROM [format_table_name("chappy_puncher")] WHERE ckey = :ckey",
		list("ckey" = account_ckey),
	)
	if(!query || !query.Execute())
		qdel(query)
		loading = FALSE
		return FALSE
	if(!query.NextRow())
		qdel(query)
		if(SSdbcore.shutting_down || ever_loaded || !import_legacy_profile())
			loading = FALSE
			return FALSE
		// Do not award real currency retroactively for prototype savefile ranks.
		query = SSdbcore.NewQuery(
			"INSERT INTO [format_table_name("chappy_puncher")] (ckey, profile_data) VALUES (:ckey, :data) ON DUPLICATE KEY UPDATE ckey = ckey",
			list("ckey" = account_ckey, "data" = serialize_profile()),
		)
		if(!query || !query.Execute())
			qdel(query)
			loading = FALSE
			return FALSE
		qdel(query)
		if(SSdbcore.shutting_down)
			loading = FALSE
			return FALSE
		// Re-read even on insert races; never overwrite another server's profile.
		query = SSdbcore.NewQuery(
			"SELECT profile_data, revision, pending_prestiges, pending_round_id FROM [format_table_name("chappy_puncher")] WHERE ckey = :ckey",
			list("ckey" = account_ckey),
		)
		if(!query || !query.Execute() || !query.NextRow())
			qdel(query)
			loading = FALSE
			return FALSE

	try
		var/list/saved_data = json_decode(query.item[1])
		db_revision = text2num("[query.item[2]]")
		pending_prestiges = text2num("[query.item[3]]")
		pending_round_id = query.item[4] ? "[query.item[4]]" : null
		loaded = load_saved_data(saved_data) && isnum(db_revision) && db_revision >= 0 && isnum(pending_prestiges) && pending_prestiges >= 0 && pending_prestiges <= CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES && (!!pending_prestiges == !!pending_round_id)
		if(loaded && pending_round_id == GLOB.round_id)
			round_prestiges = pending_prestiges
	catch(var/exception/error)
		stack_trace("Invalid Slappy Chappy database profile for [account_ckey]: [error]")
		loaded = FALSE
	qdel(query)
	loading = FALSE
	if(loaded)
		ever_loaded = TRUE
		COOLDOWN_START(src, checkpoint_due, rand(1, 12) * 5 SECONDS)
		refresh_achievements()
		// Refresh the very same wallet cache used by the pre-game store.
		var/client/owner = GLOB.directory[account_ckey]
		owner?.prefs?.load_metacoins(account_ckey)
	return loaded

/// Save only dirty profiles. Prestige progress is committed now, but this
/// statement cannot write to the player wallet. The round-end settlement is
/// the only Slappy Chappy code allowed to credit the account.
/datum/chappy_puncher_profile/proc/save_profile(shutdown = FALSE)
	if(!loaded || saving || !dirty || !account_ckey || !SSdbcore.IsConnected() || (!shutdown && SSdbcore.shutting_down))
		return FALSE
	saving = TRUE
	COOLDOWN_START(src, checkpoint_due, 1 MINUTES)
	if(pending_prestiges < 0 || pending_prestiges > CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES || prestige_rank > CHAPPY_PUNCHER_MAX_RANK || (!!pending_prestiges != !!pending_round_id))
		saving = FALSE
		stack_trace("Invalid Slappy Chappy pending prestige for [account_ckey]")
		return FALSE
	var/snapshot = serialize_profile()
	if(length(snapshot) > 4096)
		saving = FALSE
		stack_trace("Slappy Chappy profile exceeded the database snapshot limit for [account_ckey]")
		return FALSE
	var/datum/db_query/query = SSdbcore.NewQuery(
		{"UPDATE [format_table_name("chappy_puncher")]
		SET profile_data = :data, revision = revision + 1, pending_prestiges = :count, pending_round_id = :round_id
		WHERE ckey = :ckey AND revision = :revision"},
		list("ckey" = account_ckey, "data" = snapshot, "revision" = db_revision,
			"count" = pending_prestiges, "round_id" = pending_round_id), shutdown,
	)
	if(!query || !query.Execute(!shutdown))
		qdel(query)
		saving = FALSE
		return FALSE
	var/updated = text2num("[query.affected]")
	qdel(query)
	if(!updated)
		// Stale or ambiguously committed checkpoint: reload, never overwrite.
		loaded = FALSE
		saving = FALSE
		return FALSE
	db_revision++
	dirty = FALSE
	saving = FALSE
	return TRUE

/// Atomically credit the outstanding rewards for one authenticated account.
/// Exact pending count, round, and revision predicates prevent retry payouts.
/proc/settle_chappy_puncher_prestige(account_ckey, round_id, count, revision)
	if(!chappy_puncher_valid_ckey(account_ckey) || !round_id || !isnum(count) || count < 1 || count > CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES || count != round(count) || !isnum(revision) || revision < 0)
		return FALSE
	var/amount = count * CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS
	var/datum/db_query/query = SSdbcore.NewQuery(
		{"UPDATE [format_table_name("chappy_puncher")] AS profile
		JOIN [format_table_name("player")] AS wallet ON wallet.ckey = profile.ckey
		SET profile.pending_prestiges = 0, profile.pending_round_id = NULL,
			profile.revision = profile.revision + 1, wallet.metacoins = wallet.metacoins + :amount
		WHERE profile.ckey = :ckey AND profile.pending_round_id = :round_id
			AND profile.pending_prestiges = :count AND profile.revision = :revision"},
		list("ckey" = account_ckey, "round_id" = round_id, "count" = count, "revision" = revision, "amount" = amount),
	)
	var/success = query?.Execute() && text2num("[query.affected]") > 0
	qdel(query)
	if(success)
		logger.Log(LOG_CATEGORY_ECONOMY, "Slappy Chappy round-end prestige rewarded [account_ckey] [amount] Doubloons", list("prestiges" = count, "amount" = amount))
		var/client/owner = GLOB.directory[account_ckey]
		if(owner?.prefs)
			owner.prefs.load_metacoins(account_ckey)
			if(GLOB.directory[account_ckey] == owner)
				to_chat(owner, span_rose(span_bold("[amount] Doubloons deposited to your account! Reason: Slappy Chappy round-end prestige")))
	return success

/// Keep just three entries, with alphabetical ties. No database reads or rewards.
/proc/chappy_puncher_leaderboard(list/profiles)
	var/list/leaders = list()
	for(var/key in profiles)
		var/datum/chappy_puncher_profile/pilot = profiles[key]
		if(!pilot.shift_millions && !pilot.shift_punches)
			continue
		var/position = 1
		for(var/datum/chappy_puncher_profile/other as anything in leaders)
			if(pilot.shift_millions != other.shift_millions)
				if(pilot.shift_millions > other.shift_millions)
					break
			else if(pilot.shift_punches != other.shift_punches)
				if(pilot.shift_punches > other.shift_punches)
					break
			else if(sorttext(pilot.account_ckey, other.account_ckey) > 0)
				break
			position++
		if(position <= 3)
			leaders.Insert(position, pilot)
			if(length(leaders) > 3)
				leaders.Cut(4)
	var/list/lines = list()
	for(var/datum/chappy_puncher_profile/pilot as anything in leaders)
		var/total = num2text(pilot.shift_punches, 6)
		if(pilot.shift_millions)
			total = "[pilot.shift_millions][add_leading(total, 6, "0")]"
		lines += "[length(lines) + 1]. [html_encode(pilot.account_ckey)] — [total] punches"
	return lines

/// Called only after the ticker has transitioned to GAME_STATE_FINISHED.
/// The report is built from database rows (including disconnected players).
/// Retry outstanding settlements from completed rounds or earlier rounds on this server at a
/// subsequent round end, without adding new per-round database rows.
/datum/controller/subsystem/modular_computers/proc/settle_chappy_puncher_round()
	if(SSticker.current_state != GAME_STATE_FINISHED || chappy_round_settled)
		return
	chappy_round_settled = TRUE
	var/list/report = list()
	var/list/reported = list()
	var/deadline = world.time + 10 SECONDS
	// No gameplay can mutate these profiles now. Allow in-flight saves to
	// finish and retry a dirty checkpoint before settling the database rows.
	for(var/key in chappy_puncher_profiles)
		var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[key]
		while(profile.saving && world.time < deadline)
			sleep(1)
		if(profile.dirty && !profile.saving)
			profile.save_profile()
	if(GLOB.round_id && SSdbcore.IsConnected())
		var/datum/db_query/query = SSdbcore.NewQuery(
			{"SELECT profile.ckey, profile.pending_prestiges, profile.pending_round_id, profile.revision
			FROM [format_table_name("chappy_puncher")] AS profile
			JOIN [format_table_name("round")] AS earned_round ON earned_round.id = profile.pending_round_id
			JOIN [format_table_name("round")] AS current_round ON current_round.id = :round_id
			WHERE profile.pending_round_id <= :round_id AND profile.pending_prestiges > 0
				AND ((earned_round.server_ip = current_round.server_ip AND earned_round.server_port = current_round.server_port)
					OR earned_round.end_datetime IS NOT NULL OR earned_round.shutdown_datetime IS NOT NULL)"},
			list("round_id" = GLOB.round_id),
		)
		var/list/pending = list()
		if(query?.Execute())
			while(query.NextRow())
				pending += list(query.item.Copy())
		qdel(query)
		for(var/list/row as anything in pending)
			var/account = row[1]
			var/count = text2num("[row[2]]")
			var/earned_round = "[row[3]]"
			var/revision = text2num("[row[4]]")
			var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[account]
			// Never settle an older checkpoint while a newer local save is
			// pending. Shutdown can retry it; the next round-end can pay it.
			if(profile?.saving || (profile?.loaded && profile.dirty))
				continue
			var/success = settle_chappy_puncher_prestige(account, earned_round, count, revision)
			if(success && profile)
				// Invalidate the checkpoint; a shutdown save must not restore cleared rewards.
				profile.loaded = FALSE
			if(earned_round == GLOB.round_id)
				reported[account] = TRUE
				report += "[html_encode(account)]: [count] prestige[count == 1 ? "" : "s"] — [count * CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS] Doubloons [success ? "deposited" : "pending settlement"]."
	// Preserve the report even on a database outage, but never claim payment
	// for a checkpoint which could not be confirmed.
	for(var/key in chappy_puncher_profiles)
		var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[key]
		if(profile.round_prestiges && !reported[key])
			report += "[html_encode(profile.account_ckey)]: [profile.round_prestiges] prestige[profile.round_prestiges == 1 ? "" : "s"] — payment pending database confirmation."
	var/list/leaders = chappy_puncher_leaderboard(chappy_puncher_profiles)
	var/list/sections = list()
	if(length(leaders))
		sections += "<h2>Slappy Chappy — Top Pilots This Shift</h2>[leaders.Join("<br>")]"
	if(length(report))
		sections += "<h2>Slappy Chappy Prestiges</h2>[report.Join("<br>")]"
	if(length(sections))
		return "<div class='panel'>[sections.Join("")]</div>"

/// Accept only canonical authenticated ckeys, never a supplied file path or SQL fragment.
/proc/chappy_puncher_valid_ckey(account_ckey)
	return istext(account_ckey) && length(account_ckey) && length(account_ckey) <= 32 && account_ckey == ckey(account_ckey)

/datum/controller/subsystem/modular_computers/proc/get_chappy_puncher_profile(account_ckey)
	if(!chappy_puncher_valid_ckey(account_ckey) || account_ckey == "mockclient")
		return
	var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[account_ckey]
	if(!profile)
		profile = new
		profile.account_ckey = account_ckey
		profile.loaded = FALSE
		chappy_puncher_profiles[account_ckey] = profile
	if(!profile.loaded && !profile.loading && !profile.saving && COOLDOWN_FINISHED(profile, database_retry))
		profile.loading = TRUE
		INVOKE_ASYNC(profile, TYPE_PROC_REF(/datum/chappy_puncher_profile, load_database))
	return profile

/// Only ordinary checkpoints are staggered. End-of-round and shutdown flushes
/// still commit all dirty profiles, and prestige still checkpoints immediately.
/datum/chappy_puncher_profile/proc/checkpoint_ready()
	return loaded && dirty && !saving && COOLDOWN_FINISHED(src, checkpoint_due)

/datum/controller/subsystem/modular_computers/proc/save_chappy_puncher_profiles(shutdown = FALSE)
	if(shutdown)
		for(var/key in chappy_puncher_profiles)
			var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[key]
			profile.save_profile(TRUE)
		return
	var/profile_count = length(chappy_puncher_profiles)
	if(!profile_count || SSdbcore.shutting_down)
		return
	var/budget = CHAPPY_PUNCHER_CHECKPOINT_BATCH
	for(var/key in chappy_puncher_profiles)
		var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[key]
		if(profile.saving)
			budget--
	if(budget <= 0)
		return
	// Rotate through the account list so an unusually large population cannot
	// continually delay the same accounts. No per-profile timers are allocated.
	var/checked_connection = FALSE
	for(var/offset in 1 to profile_count)
		chappy_checkpoint_cursor = chappy_checkpoint_cursor % profile_count + 1
		var/key = chappy_puncher_profiles[chappy_checkpoint_cursor]
		var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[key]
		if(!profile.checkpoint_ready())
			continue
		if(!checked_connection)
			if(!SSdbcore.IsConnected())
				return
			checked_connection = TRUE
		INVOKE_ASYNC(profile, TYPE_PROC_REF(/datum/chappy_puncher_profile, save_profile))
		if(--budget <= 0)
			return

#undef CHAPPY_PUNCHER_MAX_BALANCE
#undef CHAPPY_PUNCHER_MAX_LEVEL
#undef CHAPPY_PUNCHER_SAVE_VERSION
#undef CHAPPY_PUNCHER_MAX_STAT
#undef CHAPPY_PUNCHER_PRESTIGE_TARGET
#undef CHAPPY_PUNCHER_MANUAL_ROUND_LIMIT
#undef CHAPPY_PUNCHER_CRITICAL_CHANCE
#undef CHAPPY_PUNCHER_LAVALAND_BOSSES
#undef CHAPPY_PUNCHER_ANOMALY_SECONDS
#undef CHAPPY_PUNCHER_MAX_RANK
#undef CHAPPY_PUNCHER_MAX_PENDING_PRESTIGES
#undef CHAPPY_PUNCHER_MAX_CORES
#undef CHAPPY_PUNCHER_PRESTIGE_DOUBLOONS
#undef CHAPPY_PUNCHER_OVERCLOCK_CHARGE
#undef CHAPPY_PUNCHER_HUNT_DURATION
#undef CHAPPY_PUNCHER_TAKEOVER_GOAL
#undef CHAPPY_PUNCHER_RETROFIT_STEP
#undef CHAPPY_PUNCHER_MAX_RETROFITS
#undef CHAPPY_PUNCHER_CHECKPOINT_BATCH
