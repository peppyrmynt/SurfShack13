// Keep integer balances within BYOND's exact integer range.
#define CHAPPY_PUNCHER_MAX_BALANCE 10000000
#define CHAPPY_PUNCHER_MAX_LEVEL 30
#define CHAPPY_PUNCHER_MAX_IDLE_SECONDS (8 * 60 * 60)
#define CHAPPY_PUNCHER_SAVE_VERSION 2
#define CHAPPY_PUNCHER_MAX_STAT 16000000
#define CHAPPY_PUNCHER_PRESTIGE_TARGET 250000
#define CHAPPY_PUNCHER_MAX_RANK 100
#define CHAPPY_PUNCHER_MAX_CORES 10000

/datum/computer_file/program/chappy_puncher
	filename = "chappypuncher"
	filedesc = "Chappy Puncher"
	downloader_category = PROGRAM_CATEGORY_GAMES
	extended_desc = "Pilot an exosuit and punch the Chappy training target! Upgrade your mechs and keep your training score between shifts."
	program_flags = PROGRAM_ON_NTNET_STORE
	can_run_on_flags = PROGRAM_PDA
	size = 3
	tgui_id = "NtosChappyPuncher"
	program_icon = "robot"

/datum/computer_file/program/chappy_puncher/proc/get_profile(mob/user)
	// Never take the account, slot or ownership from the PDA, ID card or TGUI payload.
	if(!isliving(user) || user.stat == DEAD || !user.client)
		return
	var/slot = user.mind?.original_character_slot_index
	if(!slot || user.mind.original_character_slot_ckey != user.client.ckey)
		return
	return SSmodular_computers.get_chappy_puncher_profile(user.client.ckey, slot)

/datum/computer_file/program/chappy_puncher/ui_data(mob/user)
	var/list/data = list("available" = FALSE)
	var/datum/chappy_puncher_profile/profile = get_profile(user)
	if(!profile)
		data["message"] = "Join the crew using a saved character slot to play."
		return data
	if(!profile.loaded)
		data["message"] = "Your save could not be loaded. Please contact an administrator."
		return data

	profile.accrue()
	data["available"] = TRUE
	data["slot"] = user.mind.original_character_slot_index
	data["balance"] = profile.balance
	data["balance_cap"] = CHAPPY_PUNCHER_MAX_BALANCE
	data["per_click"] = profile.click_value()
	data["per_second"] = profile.passive_rate()
	data["upgrades"] = profile.upgrade_data()
	data["can_punch"] = profile.can_punch()
	data["run_earned"] = profile.run_earned
	data["run_clicks"] = profile.run_clicks
	data["lifetime_earned"] = profile.lifetime_earned
	data["lifetime_clicks"] = profile.lifetime_clicks
	data["stat_cap"] = CHAPPY_PUNCHER_MAX_STAT
	data["prestige_rank"] = profile.prestige_rank
	data["prestige_target"] = CHAPPY_PUNCHER_PRESTIGE_TARGET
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

	switch(action)
		if("punch")
			return profile.punch_chappy()
		if("buy")
			return profile.buy_upgrade(params["upgrade"], params["quantity"])
		if("prestige")
			return profile.prestige()
		if("buy_perk")
			return profile.buy_perk(params["perk"])
		if("start_challenge")
			return profile.start_challenge(params["challenge"])
		if("claim_challenge")
			return profile.finish_challenge(TRUE)
		if("abandon_challenge")
			return profile.finish_challenge(FALSE)

/**
 * One server-owned profile for each account + slot. All copies of the app
 * resolve to this same profile, so multiple PDAs cannot duplicate production.
 */
/datum/chappy_puncher_profile
	/// Independent savefile; never edited through the character preferences system.
	var/save_path
	/// Whether a new or existing save is safe to use.
	var/loaded = TRUE
	var/dirty = FALSE
	var/balance = 0
	/// UTC Unix seconds, stored as text to preserve precision across server restarts.
	var/last_update
	var/list/levels = list()
	/// Generated punches, excluding starting balances and purchases.
	var/run_earned = 0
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
		"gloves" = list("name" = "Hydraulic fists", "base_cost" = 25, "click" = 1, "passive" = 0),
		"loader" = list("name" = "Ripley sparring rig", "base_cost" = 75, "click" = 0, "passive" = 1),
		"conveyor" = list("name" = "Clarke training chassis", "base_cost" = 400, "click" = 0, "passive" = 5),
		"fabricator" = list("name" = "Gygax strike simulator", "base_cost" = 2000, "click" = 0, "passive" = 20),
		"depot" = list("name" = "Durand training squad", "base_cost" = 10000, "click" = 0, "passive" = 100),
		"phazon" = list("name" = "Phazon phase trainer", "base_cost" = 50000, "click" = 0, "passive" = 500, "max_level" = 12),
		"marauder" = list("name" = "Marauder combat division", "base_cost" = 250000, "click" = 0, "passive" = 2000, "max_level" = 6),
	)

	/// Permanent upgrades bought with reactor cores.
	var/static/list/perk_specs = list(
		"actuators" = list("name" = "Overclocked actuators", "description" = "+2 punches per click per level.", "max_level" = 10),
		"copilot" = list("name" = "Combat copilot", "description" = "+20% automation output per level.", "max_level" = 10),
		"logistics" = list("name" = "Salvage logistics", "description" = "5% cheaper equipment per level.", "max_level" = 5),
		"launch_kit" = list("name" = "Launch kit", "description" = "Start future prestiges with 100 punches per level.", "max_level" = 10),
	)
	var/static/list/challenge_specs = list(
		"bare_fists" = list("name" = "Bare metal", "description" = "Manual punches and hydraulic fists only. No automation.", "goal" = 1500, "reward" = 1, "seed" = 0),
		"autopilot" = list("name" = "Unmanned trial", "description" = "Start with 75 punches for a Ripley. No manual punches or fist upgrades.", "goal" = 25000, "reward" = 2, "seed" = 75),
		"low_power" = list("name" = "Reactor failure", "description" = "Equipment costs twice as much and automation runs at half output (minimum one punch/sec).", "goal" = 50000, "reward" = 3, "seed" = 0),
		"limited_taps" = list("name" = "Damaged controls", "description" = "Only 100 manual punches. Make every click count and invest in automation.", "goal" = 10000, "reward" = 2, "seed" = 0),
	)
	var/static/list/achievement_specs = list(
		"first_punch" = list("name" = "First impact", "description" = "Punch Chappy once."),
		"hundred_clicks" = list("name" = "Pilot aptitude", "description" = "Punch Chappy 100 times."),
		"thousand" = list("name" = "Sparring partner", "description" = "Generate 1,000 punches."),
		"automation" = list("name" = "Hangar crew", "description" = "Buy any automated training rig."),
		"hundred_thousand" = list("name" = "Veteran pilot", "description" = "Generate 100,000 punches."),
		"million" = list("name" = "Exosuit ace", "description" = "Generate 1,000,000 punches."),
		"ten_million" = list("name" = "Chappy's nightmare", "description" = "Generate 10,000,000 punches."),
		"max_equipment" = list("name" = "Fully calibrated", "description" = "Max out any equipment upgrade."),
		"prestige" = list("name" = "Reactor reborn", "description" = "Prestige once."),
		"five_prestiges" = list("name" = "Iron veteran", "description" = "Prestige five times."),
		"challenge" = list("name" = "Trial by steel", "description" = "Complete a challenge."),
		"all_challenges" = list("name" = "Master of the hangar", "description" = "Complete all four challenges."),
	)

/datum/chappy_puncher_profile/New(save_path)
	. = ..()
	src.save_path = save_path
	last_update = chappy_puncher_timestamp()
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = 0
	for(var/perk_id in perk_specs)
		perk_levels[perk_id] = 0
	if(save_path && fexists(save_path))
		loaded = load_profile()
	if(loaded)
		refresh_achievements()

/// Keep the full timestamp as text; converting Unix time directly to a DM number loses seconds.
/proc/chappy_puncher_timestamp()
	var/stamp = rustg_unix_timestamp()
	return copytext(stamp, 1, findtext(stamp, "."))

/// Return elapsed seconds without converting the full Unix timestamp to a float.
/proc/chappy_puncher_elapsed(previous, current)
	var/static/regex/timestamp_format = regex("^\[0-9\]{10}$")
	if(!istext(previous) || !istext(current) || !timestamp_format.Find(previous) || !timestamp_format.Find(current))
		return 0
	var/high_difference = text2num(copytext(current, 1, 6)) - text2num(copytext(previous, 1, 6))
	var/low_difference = text2num(copytext(current, 6)) - text2num(copytext(previous, 6))
	return clamp(high_difference * 100000 + low_difference, 0, CHAPPY_PUNCHER_MAX_IDLE_SECONDS)

/datum/chappy_puncher_profile/proc/max_upgrade_level(upgrade_id)
	var/limit = upgrade_specs[upgrade_id]["max_level"]
	return limit ? limit : CHAPPY_PUNCHER_MAX_LEVEL

/datum/chappy_puncher_profile/proc/can_punch()
	return challenge_id != "autopilot" && (challenge_id != "limited_taps" || run_clicks < 100)

/datum/chappy_puncher_profile/proc/upgrade_allowed(upgrade_id)
	if(challenge_id == "bare_fists")
		return upgrade_id == "gloves"
	if(challenge_id == "autopilot")
		return upgrade_id != "gloves"
	return TRUE

/datum/chappy_puncher_profile/proc/click_value()
	if(!can_punch())
		return 0
	var/value = 1 + levels["gloves"]
	if(!challenge_id)
		value += 2 * perk_levels["actuators"]
		value = round(value * (100 + 5 * prestige_rank) / 100)
	return value

/datum/chappy_puncher_profile/proc/passive_rate()
	if(challenge_id == "bare_fists")
		return 0
	var/rate = 0
	for(var/upgrade_id in upgrade_specs)
		rate += levels[upgrade_id] * upgrade_specs[upgrade_id]["passive"]
	if(challenge_id == "low_power" && rate)
		return max(1, round(rate / 2))
	if(!challenge_id)
		rate = round(rate * (100 + 5 * prestige_rank + 20 * perk_levels["copilot"]) / 100)
	return rate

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
	run_earned = min(CHAPPY_PUNCHER_MAX_STAT, run_earned + earned)
	lifetime_earned = min(CHAPPY_PUNCHER_MAX_STAT, lifetime_earned + earned)
	dirty = TRUE
	refresh_achievements()
	return TRUE

/// Lazy production: no object processing or client timer. At most eight hours per absence.
/datum/chappy_puncher_profile/proc/accrue(now = null)
	if(!loaded)
		return
	if(isnull(now))
		now = chappy_puncher_timestamp()
	var/elapsed = chappy_puncher_elapsed(last_update, now)
	if(!elapsed)
		return
	last_update = now
	var/rate = passive_rate()
	if(rate)
		gain(rate * elapsed)
		// Persist the clock even if the wallet was already full.
		dirty = TRUE

/// Balance changes and cooldowns are shared among all PDAs used by this character.
/datum/chappy_puncher_profile/proc/punch_chappy()
	if(!loaded || !can_punch() || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	accrue()
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	if(balance >= CHAPPY_PUNCHER_MAX_BALANCE)
		return FALSE
	var/value = click_value()
	run_clicks = min(CHAPPY_PUNCHER_MAX_STAT, run_clicks + 1)
	lifetime_clicks = min(CHAPPY_PUNCHER_MAX_STAT, lifetime_clicks + 1)
	return gain(value)

/// Quote only affordable levels, using the same routine for display and transactions.
/datum/chappy_puncher_profile/proc/upgrade_quote(upgrade_id, quantity)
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
	return list("count" = count, "total" = total)

/datum/chappy_puncher_profile/proc/buy_upgrade(upgrade_id, quantity = null)
	if(!loaded || !istext(upgrade_id) || !(upgrade_id in upgrade_specs) || !COOLDOWN_FINISHED(src, action_cooldown))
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
	accrue()
	var/list/quote = upgrade_quote(upgrade_id, amount)
	if(!quote["count"])
		return FALSE
	balance -= quote["total"]
	levels[upgrade_id] += quote["count"]
	dirty = TRUE
	refresh_achievements()
	return TRUE

/datum/chappy_puncher_profile/proc/upgrade_data()
	var/list/data = list()
	for(var/upgrade_id in upgrade_specs)
		var/list/spec = upgrade_specs[upgrade_id]
		data += list(list(
			"id" = upgrade_id,
			"name" = spec["name"],
			"level" = levels[upgrade_id],
			"max_level" = max_upgrade_level(upgrade_id),
			"cost" = upgrade_cost(upgrade_id),
			"click_bonus" = spec["click"],
			"passive_bonus" = spec["passive"],
			"allowed" = upgrade_allowed(upgrade_id),
			"one" = upgrade_quote(upgrade_id, 1),
			"five" = upgrade_quote(upgrade_id, 5),
			"max" = upgrade_quote(upgrade_id, max_upgrade_level(upgrade_id)),
		))
	return data

/datum/chappy_puncher_profile/proc/snapshot_run()
	return list("balance" = balance, "levels" = levels.Copy(), "run_earned" = run_earned, "run_clicks" = run_clicks)

/datum/chappy_puncher_profile/proc/restore_run(list/run)
	balance = run["balance"]
	levels = run["levels"]
	run_earned = run["run_earned"]
	run_clicks = run["run_clicks"]
	last_update = chappy_puncher_timestamp()
	dirty = TRUE

/datum/chappy_puncher_profile/proc/reset_run(seed)
	balance = seed
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = 0
	run_earned = 0
	run_clicks = 0
	last_update = chappy_puncher_timestamp()
	dirty = TRUE

/datum/chappy_puncher_profile/proc/prestige_reward()
	if(challenge_id || prestige_rank >= CHAPPY_PUNCHER_MAX_RANK)
		return 0
	return min(CHAPPY_PUNCHER_MAX_CORES - cores, round(run_earned / CHAPPY_PUNCHER_PRESTIGE_TARGET))

/datum/chappy_puncher_profile/proc/prestige()
	if(!loaded || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	accrue()
	var/reward = prestige_reward()
	if(!reward)
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	cores += reward
	prestige_rank++
	reset_run(100 * perk_levels["launch_kit"])
	refresh_achievements()
	save_profile()
	return TRUE

/datum/chappy_puncher_profile/proc/buy_perk(perk_id)
	if(!loaded || challenge_id || !istext(perk_id) || !(perk_id in perk_specs) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	var/level = perk_levels[perk_id]
	var/cost = level + 1
	if(level >= perk_specs[perk_id]["max_level"] || cores < cost)
		return FALSE
	accrue()
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	cores -= cost
	perk_levels[perk_id]++
	dirty = TRUE
	save_profile()
	return TRUE

/datum/chappy_puncher_profile/proc/perk_data()
	var/list/data = list()
	for(var/perk_id in perk_specs)
		var/list/spec = perk_specs[perk_id]
		data += list(list("id" = perk_id, "name" = spec["name"], "description" = spec["description"], "max_level" = spec["max_level"], "level" = perk_levels[perk_id], "cost" = perk_levels[perk_id] + 1))
	return data

/datum/chappy_puncher_profile/proc/start_challenge(new_challenge)
	if(!loaded || challenge_id || !istext(new_challenge) || !(new_challenge in challenge_specs) || (new_challenge in completed_challenges) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	if(cores + challenge_specs[new_challenge]["reward"] > CHAPPY_PUNCHER_MAX_CORES)
		return FALSE
	accrue()
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	normal_backup = snapshot_run()
	challenge_id = new_challenge
	reset_run(challenge_specs[challenge_id]["seed"])
	save_profile()
	return TRUE

/datum/chappy_puncher_profile/proc/finish_challenge(claim_reward)
	if(!loaded || !challenge_id || !normal_backup || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	accrue()
	if(claim_reward)
		var/list/spec = challenge_specs[challenge_id]
		if(run_earned < spec["goal"] || (challenge_id in completed_challenges) || cores + spec["reward"] > CHAPPY_PUNCHER_MAX_CORES)
			return FALSE
		cores += spec["reward"]
		completed_challenges += challenge_id
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	restore_run(normal_backup)
	normal_backup = null
	challenge_id = ""
	refresh_achievements()
	save_profile()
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
			"can_start" = (!challenge_id && !(id in completed_challenges) && cores + spec["reward"] <= CHAPPY_PUNCHER_MAX_CORES),
		))
	return data

/datum/chappy_puncher_profile/proc/unlock_achievement(id, condition)
	if(condition && !(id in achievements))
		achievements += id
		dirty = TRUE

/datum/chappy_puncher_profile/proc/refresh_achievements()
	unlock_achievement("first_punch", lifetime_clicks >= 1)
	unlock_achievement("hundred_clicks", lifetime_clicks >= 100)
	unlock_achievement("thousand", lifetime_earned >= 1000)
	unlock_achievement("automation", passive_rate() > 0)
	unlock_achievement("hundred_thousand", lifetime_earned >= 100000)
	unlock_achievement("million", lifetime_earned >= 1000000)
	unlock_achievement("ten_million", lifetime_earned >= 10000000)
	for(var/id in upgrade_specs)
		if(levels[id] >= max_upgrade_level(id))
			unlock_achievement("max_equipment", TRUE)
			break
	unlock_achievement("prestige", prestige_rank >= 1)
	unlock_achievement("five_prestiges", prestige_rank >= 5)
	unlock_achievement("challenge", length(completed_challenges) >= 1)
	unlock_achievement("all_challenges", length(completed_challenges) == length(challenge_specs))

/datum/chappy_puncher_profile/proc/achievement_data()
	var/list/data = list()
	for(var/id in achievement_specs)
		var/list/spec = achievement_specs[id]
		data += list(list("id" = id, "name" = spec["name"], "description" = spec["description"], "unlocked" = (id in achievements)))
	return data

/// Sanitize both live and suspended run records using the same rules.
/datum/chappy_puncher_profile/proc/sanitize_run(list/run)
	if(!islist(run) || !islist(run["levels"]))
		return
	var/list/saved_levels = run["levels"]
	var/list/clean_levels = list()
	for(var/id in upgrade_specs)
		clean_levels[id] = sanitize_integer(saved_levels[id], 0, max_upgrade_level(id), 0)
	return list(
		"balance" = sanitize_integer(run["balance"], 0, CHAPPY_PUNCHER_MAX_BALANCE, 0),
		"levels" = clean_levels,
		"run_earned" = sanitize_integer(run["run_earned"], 0, CHAPPY_PUNCHER_MAX_STAT, 0),
		"run_clicks" = sanitize_integer(run["run_clicks"], 0, CHAPPY_PUNCHER_MAX_STAT, 0),
	)

/datum/chappy_puncher_profile/proc/load_profile()
	var/list/saved_data
	try
		var/savefile/profile_file = new(save_path)
		READ_FILE(profile_file["profile"], saved_data)
	catch(var/exception/error)
		stack_trace("Could not read Chappy Puncher save '[save_path]': [error]")
		return FALSE
	// Don't silently overwrite a corrupt or newer-format save.
	if(!islist(saved_data) || (saved_data["version"] != 1 && saved_data["version"] != CHAPPY_PUNCHER_SAVE_VERSION) || !islist(saved_data["levels"]))
		return FALSE
	var/static/regex/timestamp_format = regex("^\[0-9\]{10}$")
	if(!istext(saved_data["last_update"]) || !timestamp_format.Find(saved_data["last_update"]))
		return FALSE

	var/list/run = sanitize_run(saved_data)
	if(!run)
		return FALSE
	restore_run(run)
	last_update = saved_data["last_update"]
	dirty = FALSE
	if(saved_data["version"] == 1)
		// Old saves lack production totals. Reconstruct at least the value of
		// owned equipment and the current wallet, rather than resetting them.
		run_earned = balance
		for(var/id in upgrade_specs)
			for(var/level = 1; level <= levels[id]; level++)
				run_earned = min(CHAPPY_PUNCHER_MAX_STAT, run_earned + upgrade_specs[id]["base_cost"] * level ** 2)
		lifetime_earned = run_earned
		dirty = TRUE
		return TRUE

	lifetime_earned = max(run_earned, sanitize_integer(saved_data["lifetime_earned"], 0, CHAPPY_PUNCHER_MAX_STAT, 0))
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
	return TRUE

/// Checkpoint only dirty profiles; no disk writes during individual click actions.
/datum/chappy_puncher_profile/proc/save_profile()
	if(!loaded || !dirty || !save_path)
		return FALSE
	var/list/saved_data = snapshot_run()
	saved_data["version"] = CHAPPY_PUNCHER_SAVE_VERSION
	saved_data["last_update"] = last_update
	saved_data["lifetime_earned"] = lifetime_earned
	saved_data["lifetime_clicks"] = lifetime_clicks
	saved_data["prestige_rank"] = prestige_rank
	saved_data["cores"] = cores
	saved_data["perk_levels"] = perk_levels
	saved_data["completed_challenges"] = completed_challenges
	saved_data["achievements"] = achievements
	saved_data["challenge_id"] = challenge_id
	saved_data["normal_backup"] = normal_backup
	try
		var/savefile/profile_file = new(save_path)
		WRITE_FILE(profile_file["profile"], saved_data)
	catch(var/exception/error)
		stack_trace("Could not write Chappy Puncher save '[save_path]': [error]")
		return FALSE
	dirty = FALSE
	return TRUE

/// Both inputs must originate from the authenticated character, not client parameters.
/proc/chappy_puncher_save_path(account_ckey, slot)
	if(!istext(account_ckey) || !length(account_ckey) || account_ckey != ckey(account_ckey) || !isnum(slot) || slot < 1 || slot != round(slot))
		return
	// Retain the original save path so anyone who tested the prototype keeps their progress.
	return "data/player_saves/[account_ckey[1]]/[account_ckey]/crate_tycoon_[slot].sav"

/datum/controller/subsystem/modular_computers/proc/get_chappy_puncher_profile(account_ckey, slot)
	var/path = chappy_puncher_save_path(account_ckey, slot)
	if(!path)
		return
	var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[path]
	if(!profile)
		profile = new(path)
		chappy_puncher_profiles[path] = profile
	return profile

/datum/controller/subsystem/modular_computers/proc/save_chappy_puncher_profiles()
	for(var/path in chappy_puncher_profiles)
		var/datum/chappy_puncher_profile/profile = chappy_puncher_profiles[path]
		profile.save_profile()

#undef CHAPPY_PUNCHER_MAX_BALANCE
#undef CHAPPY_PUNCHER_MAX_LEVEL
#undef CHAPPY_PUNCHER_MAX_IDLE_SECONDS
#undef CHAPPY_PUNCHER_SAVE_VERSION
#undef CHAPPY_PUNCHER_MAX_STAT
#undef CHAPPY_PUNCHER_PRESTIGE_TARGET
#undef CHAPPY_PUNCHER_MAX_RANK
#undef CHAPPY_PUNCHER_MAX_CORES
