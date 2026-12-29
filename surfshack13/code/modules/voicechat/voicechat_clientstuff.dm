/datum/controller/subsystem/voicechat/proc/join_vc(client/C, external=FALSE)
	if(!C)
		return
	RegisterSignal(C, COMSIG_TOPIC, PROC_REF(voicechat_topic), override=TRUE)
	C << browse({"
	<html><h4>If this window doesnt close briefly, something is broken</h4>
	<script>window.location.href += `?src=[ref(src)];origin=${window.location.origin};external=[external]`</script></html>
	"},"window=origin_locator")
	///join_vc -> Topic -> open_vc

/datum/controller/subsystem/voicechat/proc/voicechat_topic(atom/source, mob/user, href_list)
	var/client/C = user.client
	if(href_list["origin"])
		C << browse(null, "window=origin_locator")
		UnregisterSignal(C, COMSIG_TOPIC)
		open_vc(C, href_list["origin"], href_list["external"])

/datum/controller/subsystem/voicechat/proc/generate_userCode()
	do
		. = copytext(md5("[world.realtime][rand()]"), -4)
	while(. in userCode_mob_map)

/**
 * Starts a voicechat session that speaks for a mob, and tells node to expect it.
 * If the mob has a client the session belongs to that client, and follows it to other mobs.
 *
 * Returns the sessionId the browser has to join with. It is a secret, whoever has it can speak for the mob.
 * confirm_userCode is called once the browser has joined, disconnect ends the session.
 */
/datum/controller/subsystem/voicechat/proc/create_session(mob/M)
	var/userCode = generate_userCode()
	var/sessionId = md5("[world.time][rand()][world.realtime][rand(0,9999)][M.lastKnownIP][M.computer_id]")
	link_mob(userCode, M)
	if(M.client)
		link_client(userCode, M.client)
	send_json(alist(
		cmd = "register",
		userCode = userCode,
		sessionId = sessionId
	))
	return sessionId

/// The address browsers should connect to
/datum/controller/subsystem/voicechat/proc/get_socket_address()
	return "[world.internet_address]:[CONFIG_GET(number/port_voicechat)]"

/datum/controller/subsystem/voicechat/proc/link_mob(userCode, mob/M)
	disconnect(mob_userCode_map[M], from_byond = TRUE)
	userCode_mob_map[userCode] = M
	mob_userCode_map[M] = userCode
	register_mob_signals(M)

/datum/controller/subsystem/voicechat/proc/unlink_mob(userCode)
	var/mob/M = userCode_mob_map[userCode]
	userCode_mob_map.Remove(userCode)
	if(!M)
		return
	mob_userCode_map.Remove(M)
	unregister_mob_signals(M)
	M.toggle_voice_overlay(FALSE)

/datum/controller/subsystem/voicechat/proc/link_client(userCode, client/C)
	userCode_client_map[userCode] = C
	client_userCode_map[C] = userCode
	RegisterSignal(C, COMSIG_CLIENT_MOB_LOGIN, PROC_REF(on_client_changed_mob))
	RegisterSignal(C, COMSIG_QDELETING, PROC_REF(on_client_leaving_game))

/datum/controller/subsystem/voicechat/proc/unlink_client(userCode)
	var/client/C = userCode_client_map[userCode]
	userCode_client_map.Remove(userCode)
	if(!C)
		return
	client_userCode_map.Remove(C)
	UnregisterSignal(C, list(COMSIG_CLIENT_MOB_LOGIN, COMSIG_QDELETING))

// Connects a client to voice chat via an external browser
/datum/controller/subsystem/voicechat/proc/open_vc(client/C, origin, external)
	if(!C || !origin)
		return
	// Disconnect existing session if present
	var/existing_userCode = client_userCode_map[C]
	if(existing_userCode)
		disconnect(existing_userCode, from_byond = TRUE)
	var/sessionId = create_session(C.mob)
	// "deliver" voicechat assets
	C << browse_rsc('voicechat/node/public/voicechat.html')
	C << browse_rsc('voicechat/node/public/voicechat.js')
	C << browse_rsc('voicechat/node/public/voice_connection.js')
	C << browse_rsc('voicechat/node/public/voice_detector.js')
	C << browse_rsc('voicechat/node/public/diagnostics.js')
	C << browse_rsc('voicechat/node/public/style.css')
	C << browse_rsc('voicechat/node/public/stopclown.png')
	C << browse_rsc('voicechat/node/public/socketio.js')
	C << browse_rsc('voicechat/node/public/megaphone.png')
	C << browse_rsc('voicechat/node/public/fastclown.gif')

	// opens voicechat
	var/web_link = "[origin]/voicechat.html?sessionId=[sessionId]&socket_address=[get_socket_address()]"
	if(text2num(external))
		C << browse("<html><h4>[web_link]</h4><p>Paste into a browser that supports webRTC (firefox is recommended).</p></html>", "window=voicechat_help")
	else
		C << link(web_link)
	// Confirmation handled in confirm_userCode


// Confirms userCode when browser and mic access are granted
/datum/controller/subsystem/voicechat/proc/confirm_userCode(userCode)
	if(!userCode || (userCode in vc_clients))
		return
	var/mob/M = userCode_mob_map[userCode]
	if(!M)
		disconnect(userCode)
		return
	vc_clients += userCode
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/register_mob_signals(mob/M)
	SIGNAL_HANDLER
	if(isliving(M))
		RegisterSignals(M, list(\
			SIGNAL_ADDTRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_ADDTRAIT(TRAIT_DEAF),
			SIGNAL_ADDTRAIT(TRAIT_MUTE),
			SIGNAL_ADDTRAIT(TRAIT_MIMING),
			), PROC_REF(clear_from_room))
		RegisterSignals(M, list(\
			SIGNAL_REMOVETRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_REMOVETRAIT(TRAIT_DEAF),
			SIGNAL_REMOVETRAIT(TRAIT_MUTE),
			SIGNAL_REMOVETRAIT(TRAIT_MIMING)
			), PROC_REF(add_to_room))

		RegisterSignal(M, COMSIG_LIVING_DEATH, PROC_REF(on_mob_death))
		RegisterSignal(M, COMSIG_LIVING_REVIVE, PROC_REF(on_mob_revive))
		RegisterSignal(M, COMSIG_MOB_VOICE_ROOM_CHANGED, PROC_REF(on_voice_room_changed))


/datum/controller/subsystem/voicechat/proc/on_client_changed_mob(client/C, mob/new_mob)
	SIGNAL_HANDLER
	var/userCode = client_userCode_map[C]
	if(userCode_mob_map[userCode] == new_mob)
		return
	unlink_mob(userCode)
	link_mob(userCode, new_mob)
	if(userCode in vc_clients)
		check_mob_conditions(new_mob)

/datum/controller/subsystem/voicechat/proc/unregister_mob_signals(mob/M)
	if(isliving(M))
		UnregisterSignal(M, list(\
			SIGNAL_ADDTRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_ADDTRAIT(TRAIT_DEAF),
			SIGNAL_ADDTRAIT(TRAIT_MUTE),
			SIGNAL_ADDTRAIT(TRAIT_MIMING),
			SIGNAL_REMOVETRAIT(TRAIT_KNOCKEDOUT),
			SIGNAL_REMOVETRAIT(TRAIT_DEAF),
			SIGNAL_REMOVETRAIT(TRAIT_MUTE),
			SIGNAL_REMOVETRAIT(TRAIT_MIMING),
			COMSIG_LIVING_DEATH,
			COMSIG_LIVING_REVIVE,
			COMSIG_MOB_VOICE_ROOM_CHANGED,
		))


/datum/controller/subsystem/voicechat/proc/clear_from_room(mob/M)
	SIGNAL_HANDLER
	if(!M)
		// CRASH("signal called without user {usr: [usr || "null"]}")
		return
	var/userCode = mob_userCode_map[M]
	if(!userCode)
		return
	clear_userCode(userCode)

/datum/controller/subsystem/voicechat/proc/add_to_room(mob/M)
	SIGNAL_HANDLER
	if(!M)
		// CRASH("signal called without user {usr: [usr || "null"]}")
		return
	var/userCode = mob_userCode_map[M]
	if(!userCode)
		return
	move_userCode_to_room(userCode, M.voice_chat_room)

/datum/controller/subsystem/voicechat/proc/on_mob_death(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/on_mob_revive(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/on_voice_room_changed(mob/M)
	SIGNAL_HANDLER
	check_mob_conditions(M)

/datum/controller/subsystem/voicechat/proc/check_mob_conditions(mob/M)
	if(!M)
		return
	var/userCode = mob_userCode_map[M]
	if(!userCode)
		return
	var/room
	// everyone goes to no prox to yell at each other at round end and round start.
	if(SSticker.current_state == GAME_STATE_FINISHED)
		room = ROOM_GLOBAL_LOBBY

	else if(M.stat == DEAD)
		room = ROOM_GHOST

	else if(isliving(M))
		if(HAS_TRAIT(M, TRAIT_KNOCKEDOUT) || HAS_TRAIT(M, TRAIT_DEAF)|| HAS_TRAIT(M, TRAIT_MUTE) || HAS_TRAIT(M, TRAIT_MIMING))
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
	unlink_mob(userCode)
	unlink_client(userCode)
	var/room = userCode_room_map[userCode]
	if(room)
		current_rooms[room] -= userCode
	userCode_room_map.Remove(userCode)
	vc_clients -= userCode

	if(from_byond)
		send_json(alist(cmd= "disconnect", userCode= userCode))
	//for lobby chat

	if(SSticker.current_state < GAME_STATE_PLAYING)
		send_locations()



// Toggles the speaker overlay for a user
/datum/controller/subsystem/voicechat/proc/toggle_active(userCode, is_active)
	if(!userCode || isnull(is_active))
		return
	var/mob/M = userCode_mob_map[userCode]
	if(!M)
		return
	var/room = userCode_room_map[userCode]
	//stat is used to ensure dead people dont have talking overlays
	if(is_active && room && !M.stat)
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

