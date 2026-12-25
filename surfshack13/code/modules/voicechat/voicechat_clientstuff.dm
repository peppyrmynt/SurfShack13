/datum/controller/subsystem/voicechat/proc/generate_userCode(client/C)
	if(!C)
		// CRASH("no client")
		return
	. = copytext(md5("[C.computer_id][C.address][rand()]"),-12)
	//ensure unique
	while(. in userCode_client_map)
		. = copytext(md5("[C.computer_id][C.address][rand()]"),-12)
	return .

// Register over the private socket before issuing a cryptographically random browser link.
/datum/controller/subsystem/voicechat/proc/join_vc(client/C, external = FALSE, listen_only = FALSE)
	if(!C || !actually_initialized)
		return
	var/existing_userCode = client_userCode_map[C]
	if(existing_userCode)
		disconnect(existing_userCode, from_byond = TRUE)
	var/userCode = generate_userCode(C)
	userCode_client_map[userCode] = C
	client_userCode_map[C] = userCode
	pending_joins[userCode] = list("external" = external, "listen_only" = listen_only)
	RegisterSignal(C, COMSIG_QDELETING, PROC_REF(on_client_leaving_game), override = TRUE)
	if(!send_json(alist(cmd = "register", userCode = userCode)))
		disconnect(userCode)
		to_chat(C, span_ooc("Voicechat is unavailable. Please inform an admin."))

/datum/controller/subsystem/voicechat/proc/open_registered_vc(userCode, session_id, public_url)
	if(!(userCode in pending_joins) || !actually_initialized)
		return
	var/client/C = userCode_client_map[userCode]
	var/list/join_options = pending_joins[userCode]
	pending_joins.Remove(userCode)
	if(!C || !istext(session_id) || length(session_id) != 64 || !istext(public_url) || findtext(public_url, "https://") != 1)
		return
	// Fragment keeps the bearer token out of web-server request logs and Referrer headers.
	var/web_link = "[public_url]/voicechat.html#sessionId=[session_id]"
	if(join_options["listen_only"])
		web_link += "&listenOnly=1"
	if(join_options["external"])
		C << browse("<html><h3>Private voice link</h3><p>Copy this link into your browser within two minutes. It works once. Do not share it.</p><p style='word-break:break-all'>[html_encode(web_link)]</p></html>", "window=voicechat_help")
	else
		C << link(web_link)


// Confirms userCode when the browser is ready to receive voice, even without a microphone.
/datum/controller/subsystem/voicechat/proc/confirm_userCode(userCode)
	if(!userCode || (userCode in vc_clients))
		return
	var/client/C = userCode_client_map[userCode]
	var/mob/M = C?.mob
	if(!C || !M)
		disconnect(userCode, from_byond = TRUE)
		return
	mob_client_map[M] = C

	vc_clients += userCode
	register_mob_signals(M)
	check_mob_conditions(M)
	RegisterSignal(C, COMSIG_QDELETING, PROC_REF(on_client_leaving_game), override = TRUE)
	// fires with the new mob every time the client takes one over (ghosting, cloning, mind swaps)
	RegisterSignal(C, COMSIG_CLIENT_MOB_LOGIN, PROC_REF(on_client_mob_changed), override = TRUE)

/// the big ugly.
/datum/controller/subsystem/voicechat/proc/register_mob_signals(mob/M)
	SIGNAL_HANDLER
	if(isliving(M))
		RegisterSignals(M, list(SIGNAL_ADDTRAIT(TRAIT_KNOCKEDOUT), SIGNAL_REMOVETRAIT(TRAIT_KNOCKEDOUT)), PROC_REF(on_knockout_changed))
		// deaf, mute and miming don't change rooms, they only make hearing one-way
		RegisterSignals(M, list(\
			SIGNAL_ADDTRAIT(TRAIT_MUTE),
			SIGNAL_REMOVETRAIT(TRAIT_MUTE),
			SIGNAL_ADDTRAIT(TRAIT_MIMING),
			SIGNAL_REMOVETRAIT(TRAIT_MIMING),
			SIGNAL_ADDTRAIT(TRAIT_DEAF),
			SIGNAL_REMOVETRAIT(TRAIT_DEAF),
			), PROC_REF(on_speech_trait_changed))

		RegisterSignal(M, COMSIG_LIVING_DEATH, PROC_REF(on_mob_death))
		RegisterSignal(M, COMSIG_LIVING_REVIVE, PROC_REF(on_mob_revive))


// Not hooked to the old mob's logout: when that fires the client may not be in the new mob yet,
// which left people in the wrong room (e.g. ghosts still heard by the living).
/datum/controller/subsystem/voicechat/proc/on_client_mob_changed(client/C, mob/new_mob)
	SIGNAL_HANDLER
	if(!C || !new_mob)
		return
	for(var/mob/old_mob as anything in mobs_of_client(C))
		if(old_mob != new_mob)
			mob_client_map.Remove(old_mob)
			unregister_mob_signals(old_mob)
	if(mob_client_map[new_mob] != C)
		mob_client_map[new_mob] = C
		register_mob_signals(new_mob)
	check_mob_conditions(new_mob)

/// mobs we track for this client, copied so callers can remove from mob_client_map while looping
/datum/controller/subsystem/voicechat/proc/mobs_of_client(client/C)
	. = list()
	for(var/mob/M as anything in mob_client_map)
		if(mob_client_map[M] == C)
			. += M

/datum/controller/subsystem/voicechat/proc/unregister_mob_signals(mob/M)
	if(isliving(M))
		UnregisterSignal(M, list(\
			SIGNAL_ADDTRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_REMOVETRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_ADDTRAIT(TRAIT_MUTE),
			SIGNAL_REMOVETRAIT(TRAIT_MUTE),
			SIGNAL_ADDTRAIT(TRAIT_MIMING),
			SIGNAL_REMOVETRAIT(TRAIT_MIMING),
			SIGNAL_ADDTRAIT(TRAIT_DEAF),
			SIGNAL_REMOVETRAIT(TRAIT_DEAF),
			COMSIG_LIVING_DEATH,
			COMSIG_LIVING_REVIVE,
		))


// Goes through check_mob_conditions rather than straight back to the mob's room, which put
// people back in voice while still dead or knocked out when some other trait wore off.
/datum/controller/subsystem/voicechat/proc/on_knockout_changed(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/on_speech_trait_changed(mob/M)
	SIGNAL_HANDLER
	update_speech_flags(M)

/// Mutes and mimes still hear but aren't heard, the deaf are heard but don't hear.
/// Uses the same checks as normal speech. Only runs on trait/mob/life changes, not every tick.
/datum/controller/subsystem/voicechat/proc/update_speech_flags(mob/M)
	var/userCode = client_userCode_map[M?.client]
	if(!userCode)
		return
	// ghosts and lobby players are exempt, a corpse's state doesn't matter
	var/living = isliving(M) && M.stat != DEAD
	if(living && !M.can_speak())
		cant_speak_users |= userCode
	else
		cant_speak_users -= userCode
	if(living && !M.can_hear())
		cant_hear_users |= userCode
	else
		cant_hear_users -= userCode

/datum/controller/subsystem/voicechat/proc/on_mob_death(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/on_mob_revive(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/check_mob_conditions(mob/M)
	if(!M)
		return
	var/client/C = M.client
	var/userCode = client_userCode_map[C]
	if(!C || !userCode)
		return
	update_speech_flags(M)
	var/room
	// everyone goes to no prox to yell at each other at round end and round start.
	if(SSticker.current_state == GAME_STATE_FINISHED)
		room = ROOM_GLOBAL_LOBBY

	// lobby players are /mob/dead with stat DEAD too, they belong in the lobby room, not with ghosts
	else if(isnewplayer(M))
		room = M.voice_chat_room

	else if(M.stat == DEAD)
		room = ROOM_GHOST

	// unconscious: can't hear or speak. Deaf/mute/mime stay in the room, see send_locations
	else if(isliving(M))
		if(HAS_TRAIT(M, TRAIT_KNOCKEDOUT))
			room = ROOM_NONE
		else
			room = M.voice_chat_room

	if(room && userCode_room_map[userCode] != room)
		move_userCode_to_room(userCode, room)
		//for lobby chat as ticker isnt intialized.
		if(SSticker.current_state < GAME_STATE_PLAYING)
			send_locations()

/datum/controller/subsystem/voicechat/proc/on_client_leaving_game(client/C)
	var/userCode = client_userCode_map[C]
	disconnect(userCode, from_byond = TRUE)

// Disconnects a user from voice chat
/datum/controller/subsystem/voicechat/proc/disconnect(userCode, from_byond = FALSE)
	if(!userCode)
		return
	toggle_active(userCode, FALSE)
	clear_userCode(userCode)

	pending_joins.Remove(userCode)
	current_rooms[ROOM_NONE] -= userCode
	cant_speak_users -= userCode
	cant_hear_users -= userCode
	userCode_room_map.Remove(userCode)
	userCode_mob_map.Remove(userCode)
	vc_clients -= userCode

	var/client/C = userCode_client_map[userCode]
	userCode_client_map.Remove(userCode)
	if(C)
		client_userCode_map.Remove(C)
		UnregisterSignal(C, list(COMSIG_QDELETING, COMSIG_CLIENT_MOB_LOGIN))
		for(var/mob/tracked as anything in mobs_of_client(C))
			mob_client_map.Remove(tracked)
			unregister_mob_signals(tracked)

	if(from_byond)
		send_json(alist(cmd= "disconnect", userCode= userCode))
	//for lobby chat

	if(SSticker.current_state < GAME_STATE_PLAYING)
		send_locations()



// Toggles the speaker overlay for a user
/datum/controller/subsystem/voicechat/proc/toggle_active(userCode, is_active)
	if(!userCode || isnull(is_active))
		return
	var/client/C = userCode_client_map[userCode]

	if(!C || !C.mob)
		return
	var/mob/M = C.mob
	var/mob/old_mob = userCode_mob_map[userCode]
	if(M != old_mob)
		if(old_mob)
			old_mob.toggle_voice_overlay(FALSE)
		userCode_mob_map[userCode] = M
	var/room = userCode_room_map[userCode]
	// only show it when others can actually hear them: not dead or unconscious, not mute or miming
	if(is_active && room && room != ROOM_NONE && M.stat < UNCONSCIOUS && M.can_speak())
		M.toggle_voice_overlay(TRUE)
	else
		M.toggle_voice_overlay(FALSE)


// Mutes or deafens a user's microphone
/datum/controller/subsystem/voicechat/proc/mute_mic(client/C, deafen = FALSE)
	if(!C)
		return
	var/userCode = client_userCode_map[C]
	if(!userCode)
		return
	send_json(list(
		cmd = deafen ? "deafen" : "mute_mic",
		userCode = userCode
	))

