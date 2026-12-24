#define VOICECHAT_SERVER_PATH "voicechat/server.py"
SUBSYSTEM_DEF(voicechat)
	name = "Voice Chat"
	/// faster tick times means smoother proximity. If machine is lagging, increase.
	wait = 3 //300 ms
	flags = SS_KEEP_TIMING|SS_OK_TO_FAIL_INIT
	init_order = INIT_ORDER_VOICECHAT
	// lobby too: rejoining after a dropped connection and retrying failed connections wait for
	// the next location update, which never came before the round started
	runlevels = RUNLEVEL_LOBBY|RUNLEVELS_DEFAULT
	//userCodes associated thats been fully confirmed - browser paired and mic perms on
	var/list/vc_clients = list()
	//userCode to clientRef
	var/list/userCode_client_map = alist()
	var/list/client_userCode_map = alist()
	//change with add_rooms and remove_rooms.
	var/list/current_rooms = alist(ROOM_NONE = list())
	var/list/room_has_proximity = alist()
	// usercode to room
	var/list/userCode_room_map = alist()
	// usercode to mob, only really used for the overlays
	var/list/userCode_mob_map = alist()
	// mob to client map, needed for tracking switched mobs
	var/list/mob_client_map = alist()
	/// userCodes that can't be heard (mute, miming) or can't hear (deaf). Updated by signals, see update_speech_flags
	var/list/cant_speak_users = list()
	var/list/cant_hear_users = list()
	/// ckeys of players who turned off hearing the living while dead
	var/list/ghost_hearing_optout = list()
	/// Admin-controlled nearby cross-channel listening for dead players. Off by default.
	var/ghost_all_channel_hearing = FALSE
	// SS_INIT_NO_NEED still sets initialized to true, so we use this instead
	var/actually_initialized = FALSE
	var/service_starting = FALSE
	var/list/pending_joins = alist()

/datum/controller/subsystem/voicechat/Initialize()
	. = ..()
	if(!CONFIG_GET(flag/enable_voicechat))
		return SS_INIT_NO_NEED
	if(!fexists("config/voicechat-relay.json"))
		message_admins("Voicechat requires config/voicechat-relay.json; see voicechat/README.md")
		return SS_INIT_NO_NEED

	if(!test_library())
		message_admins("library test failed cant start voicechat")
		return SS_INIT_FAILURE

	add_rooms(GLOB.rooms_proximity)
	add_rooms(GLOB.rooms_global, proximity_mode = FALSE)
	if(!start_service())
		return SS_INIT_FAILURE

	RegisterSignal(SSticker, COMSIG_TICKER_ROUND_ENDED, PROC_REF(on_round_end)) //moves everyone to no prox room at round end.
	return SS_INIT_SUCCESS

/datum/controller/subsystem/voicechat/proc/restart()
	if(!CONFIG_GET(flag/enable_voicechat))
		return
	send_ooc_announcement("Voicechat restarting in a few seconds, please reconnect with join")
	disconnect_all_clients()
	stop_service()
	actually_initialized = FALSE
	spawn(4 SECONDS)
		start_service()

/datum/controller/subsystem/voicechat/proc/on_ice_failed(userCode)
	// if(!userCode)
	// 	CRASH("ice_failed error without usercode {userCode: [userCode || "null"]")
	// var/client/C = userCode_client_map[userCode]
	// message_admins("voicechat peer connection failed for [C || userCode]")
	return


/datum/controller/subsystem/voicechat/proc/start_service()
	var/byond_port = world.port
	var/voice_port = CONFIG_GET(number/port_voicechat)
	var/pid = UNLINT(world.process)
	if(!byond_port || !voice_port || !pid)
		message_admins("missing variable {byond_port:[byond_port], voice_port:[voice_port], pid:[pid]}")
		return FALSE
	if(service_starting || !fexists("config/voicechat-relay.json") || world.system_type == MS_WINDOWS)
		return FALSE
	service_starting = TRUE
	var/cmd = "python3 [VOICECHAT_SERVER_PATH] --port=[voice_port] --byond-port=[byond_port] --byond-pid=[pid] >> voicechat.log 2>&1 &"
	var/exit_code = shell(cmd)
	if(exit_code != 0)
		service_starting = FALSE
		message_admins("launching voicechat failed {exit_code: [exit_code || "null"], cmd: [cmd || "null"]}")
		return FALSE
	spawn(10 SECONDS)
		if(service_starting)
			service_starting = FALSE
			message_admins("Voicechat did not become ready; see voicechat.log")
	return TRUE


/datum/controller/subsystem/voicechat/Shutdown()
	if(actually_initialized || service_starting)
		disconnect_all_clients()
		stop_service()
		send_ooc_announcement("voicechat stopped")
		// so the join verbs say it's off, instead of handing out links to a dead server
		actually_initialized = FALSE
	. = ..()

/datum/controller/subsystem/voicechat/proc/disconnect_all_clients()
	for(var/userCode in userCode_client_map.Copy())
		disconnect(userCode, from_byond = TRUE)


/datum/controller/subsystem/voicechat/proc/stop_service()
	service_starting = FALSE
	actually_initialized = FALSE
	send_json(alist(cmd = "stop_voicechat"))


/datum/controller/subsystem/voicechat/fire()
	if(!actually_initialized)
		return
	send_locations()

/datum/controller/subsystem/voicechat/proc/on_service_start()
	if(service_starting)
		service_starting = FALSE
		actually_initialized = TRUE
	else
		stop_service()

/datum/controller/subsystem/voicechat/proc/on_service_stop()
	actually_initialized = FALSE
	for(var/userCode in userCode_client_map.Copy())
		disconnect(userCode)

/datum/controller/subsystem/voicechat/proc/add_rooms(list/rooms, proximity_mode = TRUE)
	if(!islist(rooms))
		rooms = list(rooms)
	rooms.Remove(current_rooms) //remove existing rooms
	for(var/room in rooms)
		if(isnum(room))
			continue
		current_rooms[room] = list()
		room_has_proximity[room] = proximity_mode


/datum/controller/subsystem/voicechat/proc/remove_rooms(list/rooms)
	if(!islist(rooms))
		rooms = list(rooms)
	rooms &= current_rooms //remove nonexistant rooms
	for(var/room in rooms)
		for(var/userCode in current_rooms[room])
			userCode_room_map[userCode] = null
		current_rooms.Remove(room)
		room_has_proximity.Remove(room)

/// remove user from room
/datum/controller/subsystem/voicechat/proc/clear_userCode(userCode)
	var/own_room = userCode_room_map[userCode]
	if(own_room && own_room != ROOM_NONE)
		current_rooms[own_room] -= userCode

	userCode_room_map[userCode] = ROOM_NONE
	current_rooms[ROOM_NONE] |= userCode

/datum/controller/subsystem/voicechat/proc/move_userCode_to_room(userCode, room)
	if(room == ROOM_INVALID)
		var/msg = "invalid room supplied. mob: [userCode_mob_map[userCode]]"
		message_admins(msg)
		CRASH(msg)
	if(room == ROOM_NONE)
		clear_userCode(userCode)
		return
	if(!room || !current_rooms.Find(room))
		return
	var/own_room = userCode_room_map[userCode]
	if(own_room)
		current_rooms[own_room] -= userCode

	userCode_room_map[userCode] = room
	current_rooms[room] += userCode
	// message_admins("move to room worked {room: [userCode_room_map[userCode] || "null"]}")


/datum/controller/subsystem/voicechat/proc/link_userCode_client(userCode, client)
	if(!client|| !userCode)
		// CRASH("{userCode: [userCode || "null"], client: [client  || "null"]}")
		return
	userCode_client_map[userCode] = client
	client_userCode_map[client] = userCode

// faster the better
/datum/controller/subsystem/voicechat/proc/send_locations()
	if(!actually_initialized)
		return
	var/list/packet = list(cmd = "loc")

	for(var/userCode in vc_clients)
		var/client/C = userCode_client_map[userCode]
		var/room =  userCode_room_map[userCode]
		if(!room || !C)
			continue
		if(room == ROOM_NONE)
			continue
		var/mob/M = C.mob
		if(!M)
			continue
		var/turf/T
		if(ghost_all_channel_hearing || room_has_proximity[room])
			T = get_turf(M)
		// Even non-proximity rooms need real positions for the ghost listening radius.
		if(ghost_all_channel_hearing && T)
			if(!packet["channel_positions"])
				packet["channel_positions"] = list()
			packet["channel_positions"][userCode] = list(T.x, T.y, T.z)
		if(room_has_proximity[room])
			if(!T) // nullspace, a runtime here would stop location updates for everyone
				continue
			var/localroom = "[T.z]_[room]"
			if(!packet[localroom])
				packet[localroom] = list()
			packet[localroom][userCode] = list(T.x, T.y)
			// The admin toggle grants nearby cross-channel listening only to dead players.
			// Living brains can also use ROOM_GHOST, so check their actual life state.
			if(ghost_all_channel_hearing && room == ROOM_GHOST && M.stat == DEAD && !isnewplayer(M) && !(C.ckey in ghost_hearing_optout))
				if(!packet["listeners"])
					packet["listeners"] = list()
				packet["listeners"][userCode] = list(T.x, T.y, T.z)
		else
			var/room_noprox = room + "_noprox"
			if(!packet[room_noprox])
				packet[room_noprox] = list()
			packet[room_noprox][userCode] = list(1, 1)


	// still send when nobody is in a room, so the signaling service can tell clients they lost their peers
	// the signaling service decides per pair who hears who from these
	if(length(cant_speak_users))
		packet["cant_speak"] = cant_speak_users.Copy()
	if(length(cant_hear_users))
		packet["cant_hear"] = cant_hear_users.Copy()
	if(!send_json(packet))
		on_service_stop()
		message_admins("Voicechat connection lost. See voicechat.log and restart the service.")


/datum/controller/subsystem/voicechat/proc/on_round_end()
	for(var/userCode in vc_clients)
		move_userCode_to_room(userCode, ROOM_GLOBAL_LOBBY)

#undef VOICECHAT_SERVER_PATH
