/// TGS custom event, runs tools/tgs_scripts/Voicechat.sh
#define VOICECHAT_TGS_EVENT "Voicechat"

SUBSYSTEM_DEF(voicechat)
	name = "Voice Chat"
	/// faster tick times means smoother proximity. If machine is lagging, increase.
	wait = 3 //300 ms
	flags = SS_KEEP_TIMING|SS_OK_TO_FAIL_INIT
	init_order = INIT_ORDER_VOICECHAT
	runlevels = RUNLEVEL_GAME|RUNLEVEL_POSTGAME
	//userCodes associated thats been fully confirmed - browser paired and mic perms on
	var/list/vc_clients = list()
	// Every session has a userCode and the mob it speaks for, see create_session
	var/list/userCode_mob_map = alist()
	var/list/mob_userCode_map = alist()
	// Sessions of players also have a client, which can switch to another mob
	var/list/userCode_client_map = alist()
	var/list/client_userCode_map = alist()
	//change with add_rooms and remove_rooms.
	var/list/current_rooms = alist(ROOM_NONE = list())
	var/list/room_has_proximity = alist()
	// usercode to room
	var/list/userCode_room_map = alist()
	// SS_INIT_NO_NEED still sets initialized to true, so we use this instead
	var/actually_initialized = FALSE
	/// Loopback port that node listens on for our messages. Node picks it, and tells us when it starts
	var/node_socket_port
	/// Why the last message to node could not be sent, empty if it was
	var/last_send_error

/datum/controller/subsystem/voicechat/Initialize()
	. = ..()
	if(!CONFIG_GET(flag/enable_voicechat))
		return SS_INIT_NO_NEED

	if(!test_library())
		message_admins("library test failed cant start voicechat")
		return SS_INIT_FAILURE

	add_rooms(GLOB.rooms_proximity)
	add_rooms(GLOB.rooms_global, proximity_mode = FALSE)
	start_node()

	RegisterSignal(SSticker, COMSIG_TICKER_ROUND_ENDED, PROC_REF(on_round_end)) //moves everyone to no prox room at round end.
	actually_initialized = TRUE
	return SS_INIT_SUCCESS

/datum/controller/subsystem/voicechat/proc/restart()
	send_ooc_announcement("Voicechat restarting in a few seconds, please reconnect with join")
	disconnect_all_clients()
	start_node() //replaces the running one

/datum/controller/subsystem/voicechat/proc/on_ice_failed(userCode)
	// if(!userCode)
	// 	CRASH("ice_failed error without usercode {userCode: [userCode || "null"]")
	// var/client/C = userCode_client_map[userCode]
	// message_admins("voicechat peer connection failed for [C || userCode]")
	return


/// Has TGS start node and coturn, replacing them if they are already running.
/datum/controller/subsystem/voicechat/proc/start_node()
	node_socket_port = null // the new one picks another
	var/byond_port = world.port
	var/node_port = CONFIG_GET(number/port_voicechat)
	var/pid = UNLINT(world.process)
	if(!byond_port || !node_port || !pid)
		message_admins("missing variable {byond_port:[byond_port], node_port:[node_port], pid:[pid]}")
		return FALSE

	var/list/parameters = list("start", byond_port, node_port, num2text(pid, 8), CONFIG_GET(number/port_voicechat_turn))
	if(world.internet_address)
		parameters += world.internet_address // for coturn, which can't tell if it is behind NAT
	if(!world.TgsAvailable())
		var/msg = "Voicechat can't be started without TGS. Start it by hand from the game directory: tools/tgs_scripts/Voicechat.sh . [parameters.Join(" ")]"
		log_world(msg)
		message_admins(msg)
		return FALSE

	world.TgsTriggerEvent(VOICECHAT_TGS_EVENT, parameters)
	return TRUE


/datum/controller/subsystem/voicechat/Shutdown()
	if(actually_initialized)
		disconnect_all_clients()
		stop_node()
		send_ooc_announcement("voicechat stopped")
	. = ..()

/datum/controller/subsystem/voicechat/proc/disconnect_all_clients()
	for(var/userCode in vc_clients)
		disconnect(userCode, from_byond = TRUE)


/datum/controller/subsystem/voicechat/proc/stop_node()
	if(world.TgsAvailable())
		world.TgsTriggerEvent(VOICECHAT_TGS_EVENT, list("stop"))


/datum/controller/subsystem/voicechat/fire()
	send_locations()

/datum/controller/subsystem/voicechat/proc/on_node_start(socket_port)
	node_socket_port = socket_port
	// node lost its sessions if it was restarted after a crash, so these can't be connected anymore
	for(var/userCode in userCode_mob_map)
		disconnect(userCode)
	send_json(alist(cmd = "ping", message = "byond connected", time = world.timeofday))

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


// faster the better
/datum/controller/subsystem/voicechat/proc/send_locations()
	var/list/packet = list(cmd = "loc")
	var/locs_sent = 0

	for(var/userCode in vc_clients)
		var/mob/M = userCode_mob_map[userCode]
		var/room =  userCode_room_map[userCode]
		if(!room || !M)
			continue
		if(room == ROOM_NONE)
			// send them alone in a room, otherwise node never tells their browser to drop its peers
			var/room_alone = "[userCode]_noprox"
			packet[room_alone] = list()
			packet[room_alone][userCode] = list(1, 1)
			locs_sent++
			continue
		if(room_has_proximity[room])
			var/turf/T = get_turf(M)
			if(!T)
				continue
			var/localroom = "[T.z]_[room]"
			if(!packet[localroom])
				packet[localroom] = list()
			packet[localroom][userCode] = list(T.x, T.y)
		else
			var/room_noprox = room + "_noprox"
			if(!packet[room_noprox])
				packet[room_noprox] = list()
			packet[room_noprox][userCode] = list(1, 1)

		locs_sent ++

	if(!locs_sent) //dont send empty packets
		return
	send_json(packet)


/datum/controller/subsystem/voicechat/proc/on_round_end()
	for(var/userCode in vc_clients)
		move_userCode_to_room(userCode, ROOM_GLOBAL_LOBBY)

#undef VOICECHAT_TGS_EVENT
