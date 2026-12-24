// Keep integer balances within BYOND's exact integer range.
#define CHAPPY_PUNCHER_MAX_BALANCE 10000000
#define CHAPPY_PUNCHER_MAX_LEVEL 30
#define CHAPPY_PUNCHER_MAX_IDLE_SECONDS (8 * 60 * 60)
#define CHAPPY_PUNCHER_SAVE_VERSION 1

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
			return profile.buy_upgrade(params["upgrade"])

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
	COOLDOWN_DECLARE(action_cooldown)

	/// Stable save IDs from the original prototype; only the displayed upgrade names have changed.
	/// Prices and production are always calculated server-side.
	var/static/list/upgrade_specs = list(
		"gloves" = list("name" = "Hydraulic fists", "base_cost" = 25, "click" = 1, "passive" = 0),
		"loader" = list("name" = "Ripley sparring rig", "base_cost" = 75, "click" = 0, "passive" = 1),
		"conveyor" = list("name" = "Clarke training chassis", "base_cost" = 400, "click" = 0, "passive" = 5),
		"fabricator" = list("name" = "Gygax strike simulator", "base_cost" = 2000, "click" = 0, "passive" = 20),
		"depot" = list("name" = "Durand training squad", "base_cost" = 10000, "click" = 0, "passive" = 100),
	)

/datum/chappy_puncher_profile/New(save_path)
	. = ..()
	src.save_path = save_path
	last_update = chappy_puncher_timestamp()
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = 0
	if(save_path && fexists(save_path))
		loaded = load_profile()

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

/datum/chappy_puncher_profile/proc/click_value()
	. = 1
	for(var/upgrade_id in upgrade_specs)
		. += levels[upgrade_id] * upgrade_specs[upgrade_id]["click"]

/datum/chappy_puncher_profile/proc/passive_rate()
	. = 0
	for(var/upgrade_id in upgrade_specs)
		. += levels[upgrade_id] * upgrade_specs[upgrade_id]["passive"]

/datum/chappy_puncher_profile/proc/upgrade_cost(upgrade_id)
	return upgrade_specs[upgrade_id]["base_cost"] * ((levels[upgrade_id] + 1) ** 2)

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
		balance = min(CHAPPY_PUNCHER_MAX_BALANCE, balance + rate * elapsed)
		dirty = TRUE

/// Balance changes and cooldowns are shared among all PDAs used by this character.
/datum/chappy_puncher_profile/proc/punch_chappy()
	if(!loaded || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	accrue()
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	if(balance >= CHAPPY_PUNCHER_MAX_BALANCE)
		return FALSE
	balance = min(CHAPPY_PUNCHER_MAX_BALANCE, balance + click_value())
	dirty = TRUE
	return TRUE

/datum/chappy_puncher_profile/proc/buy_upgrade(upgrade_id)
	if(!loaded || !istext(upgrade_id) || !(upgrade_id in upgrade_specs) || !COOLDOWN_FINISHED(src, action_cooldown))
		return FALSE
	COOLDOWN_START(src, action_cooldown, 0.2 SECONDS)
	// Settle production at the old rate before increasing it.
	accrue()
	if(levels[upgrade_id] >= CHAPPY_PUNCHER_MAX_LEVEL)
		return FALSE
	var/cost = upgrade_cost(upgrade_id)
	if(balance < cost)
		return FALSE
	balance -= cost
	levels[upgrade_id]++
	dirty = TRUE
	return TRUE

/datum/chappy_puncher_profile/proc/upgrade_data()
	var/list/data = list()
	for(var/upgrade_id in upgrade_specs)
		var/list/spec = upgrade_specs[upgrade_id]
		var/level = levels[upgrade_id]
		data += list(list(
			"id" = upgrade_id,
			"name" = spec["name"],
			"level" = level,
			"max_level" = CHAPPY_PUNCHER_MAX_LEVEL,
			"cost" = upgrade_cost(upgrade_id),
			"click_bonus" = spec["click"],
			"passive_bonus" = spec["passive"],
		))
	return data

/datum/chappy_puncher_profile/proc/load_profile()
	var/list/saved_data
	try
		var/savefile/profile_file = new(save_path)
		READ_FILE(profile_file["profile"], saved_data)
	catch(var/exception/error)
		stack_trace("Could not read Chappy Puncher save '[save_path]': [error]")
		return FALSE
	// Don't silently overwrite a corrupt or newer-format save.
	if(!islist(saved_data) || saved_data["version"] != CHAPPY_PUNCHER_SAVE_VERSION || !islist(saved_data["levels"]))
		return FALSE
	var/static/regex/timestamp_format = regex("^\[0-9\]{10}$")
	if(!istext(saved_data["last_update"]) || !timestamp_format.Find(saved_data["last_update"]))
		return FALSE

	balance = sanitize_integer(saved_data["balance"], 0, CHAPPY_PUNCHER_MAX_BALANCE, 0)
	last_update = saved_data["last_update"]
	var/list/saved_levels = saved_data["levels"]
	for(var/upgrade_id in upgrade_specs)
		levels[upgrade_id] = sanitize_integer(saved_levels[upgrade_id], 0, CHAPPY_PUNCHER_MAX_LEVEL, 0)
	return TRUE

/// Checkpoint only dirty profiles; no disk writes during individual click actions.
/datum/chappy_puncher_profile/proc/save_profile()
	if(!loaded || !dirty || !save_path)
		return FALSE
	var/list/saved_data = list(
		"version" = CHAPPY_PUNCHER_SAVE_VERSION,
		"balance" = balance,
		"last_update" = last_update,
		"levels" = levels,
	)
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
