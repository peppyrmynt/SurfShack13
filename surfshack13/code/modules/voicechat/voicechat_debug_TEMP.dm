// TEMPORARY, DELETE BEFORE MERGING (and its line in tgstation.dme). Anyone can use this verb.
// Moves your client through a bunch of mobs with a real voicechat session, and checks that voicechat follows.
// Join voicechat first, mute yourself in the browser (talking toggles the overlay it checks), then use Debug > debug.

/client/var/vc_fails = 0

/client/verb/debug()
	set name = "debug"
	set category = "Debug"

	var/code = SSvoicechat.client_userCode_map[src]
	if(!SSvoicechat.actually_initialized || !(code in SSvoicechat.vc_clients))
		to_chat(src, "join voicechat first, and allow the mic")
		return
	if(SSticker.current_state != GAME_STATE_PLAYING)
		to_chat(src, "start the round first, everyone is in the lobby room otherwise")
		return

	vc_fails = 0
	var/turf/T = get_turf(mob)
	var/mob/home = mob
	var/mob/old = mob
	var/common = ROOM_GALACTIC_COMMON
	vc_out("=== start: [code] in [mob] ([mob.type])")

	// plain key move
	var/mob/living/carbon/human/A = new(T)
	A.real_name = "VC A"
	SSvoicechat.toggle_active(code, TRUE)
	A.PossessByPlayer(ckey)
	vc_check(code, "possess human", A, common, old)

	// ghost out and back
	SSvoicechat.toggle_active(code, TRUE)
	var/mob/dead/observer/ghost = A.ghostize(TRUE)
	vc_check(code, "ghostize", ghost, ROOM_GHOST, A)
	ghost.reenter_corpse()
	vc_check(code, "reenter corpse", A, common, ghost)

	// aghost, this is what the admin button does
	ghost = A.ghostize(TRUE, TRUE)
	vc_check(code, "admin ghost", ghost, ROOM_GHOST, A)
	ghost.reenter_corpse()
	vc_check(code, "admin ghost return", A, common, ghost)

	// mind transfer
	var/mob/living/carbon/human/B = new(T)
	B.real_name = "VC B"
	SSvoicechat.toggle_active(code, TRUE)
	A.mind.transfer_to(B, TRUE)
	vc_check(code, "mind transfer", B, common, A)

	// many moves without any sleep in between
	A.PossessByPlayer(ckey)
	B.PossessByPlayer(ckey)
	A.PossessByPlayer(ckey)
	B.PossessByPlayer(ckey)
	A.PossessByPlayer(ckey)
	vc_check(code, "rapid hops", A, common, B)

	// into a mob that is already muted
	ADD_TRAIT(B, TRAIT_MUTE, "vc_debug")
	B.PossessByPlayer(ckey)
	vc_check(code, "into muted mob", B, ROOM_NONE, A, FALSE)
	REMOVE_TRAIT(B, TRAIT_MUTE, "vc_debug")
	vc_check(code, "unmuted again", B, common, A)

	// die and revive in the body, no mob change
	B.death()
	vc_check(code, "death, still in body", B, ROOM_GHOST, A, FALSE)
	B.revive(ADMIN_HEAL_ALL)
	vc_check(code, "revive", B, common, A)

	// dead, ghosted, then revive pulls us back in by itself (grab_ghost)
	B.death()
	ghost = B.ghostize(TRUE)
	vc_check(code, "death then ghost", ghost, ROOM_GHOST, B)
	B.revive(ADMIN_HEAL_ALL)
	vc_check(code, "revive pulls the ghost back in", B, common, ghost)

	// into a mob that has its own voice, that one has to end
	var/mob/living/carbon/human/other = new(T)
	other.real_name = "VC other"
	SSvoicechat.create_session(other)
	var/other_code = SSvoicechat.mob_userCode_map[other]
	other.PossessByPlayer(ckey)
	vc_check(code, "into mob with own session", other, common, B)
	vc_assert(!SSvoicechat.userCode_mob_map[other_code], "  its old session [other_code] is gone")

	// the mob gets deleted with us in it
	SSvoicechat.toggle_active(code, TRUE)
	qdel(other)
	vc_check(code, "qdel while inside", mob, ROOM_GHOST, other)
	vc_assert(isobserver(mob), "  we are a ghost now ([mob?.type])")

	// gibbed with us in it
	A.PossessByPlayer(ckey)
	vc_check(code, "possess human again", A, common, null)
	A.gib(DROP_ALL_REMAINS)
	vc_check(code, "gib", mob, vc_dead_room(), A, FALSE)

	// borged, deletes the old body
	B.PossessByPlayer(ckey)
	vc_check(code, "possess before borging", B, common, null)
	B.Robotize()
	vc_check(code, "robotize", mob, common, B)
	vc_assert(iscyborg(mob), "  we are a borg now ([mob?.type])")
	var/mob/borg = mob

	// same mob, but the species has another room
	var/mob/living/carbon/human/monkey = new(T)
	monkey.PossessByPlayer(ckey)
	vc_check(code, "possess before monkeyize", monkey, common, borg)
	monkey.monkeyize(instant = TRUE)
	vc_check(code, "monkeyize", monkey, ROOM_MONKEY, null)
	monkey.humanize(instant = TRUE)
	vc_check(code, "humanize", monkey, common, null)
	// changing species while muted must not unmute
	ADD_TRAIT(monkey, TRAIT_MUTE, "vc_debug")
	monkey.monkeyize(instant = TRUE)
	vc_check(code, "monkeyize while muted", monkey, ROOM_NONE, null, FALSE)
	REMOVE_TRAIT(monkey, TRAIT_MUTE, "vc_debug")
	vc_check(code, "unmuted monkey", monkey, ROOM_MONKEY, null)

	// go home
	old = mob
	if(QDELETED(home)) // ghosts delete themselves once you leave them
		ghost = mob.ghostize(FALSE)
		vc_check(code, "leave", ghost, ROOM_GHOST, old)
	else
		home.PossessByPlayer(ckey)
		vc_check(code, "back home", home, null, old, FALSE)
	qdel(monkey)
	qdel(borg)
	vc_assert(code in SSvoicechat.vc_clients, "still connected after cleaning up")
	vc_out("=== done, [vc_fails ? "<b>[vc_fails] FAILED</b>" : "all passed"]. Check that the browser still says connected")

/client/proc/vc_out(text)
	to_chat(src, text)
	log_world("VC DEBUG: [text]")

/client/proc/vc_assert(passed, text)
	if(!passed)
		vc_fails++
	vc_out("[passed ? "ok  " : "<b>FAIL</b>"] [text]")

/// gib can leave you in a brain or as a ghost, both talk in the ghost room
/client/proc/vc_dead_room()
	return ROOM_GHOST

/// expected_room null skips the room. try_mute mutes the new and the old mob to check that their signals are (un)registered
/client/proc/vc_check(code, step, mob/expected, expected_room, mob/old, try_mute = TRUE)
	sleep(1 SECONDS) // lets a few real location updates go out, so the browser sees every step too
	vc_out("--- [step]")
	var/list/room_map = SSvoicechat.userCode_room_map
	vc_assert(mob == expected, "  client is in the expected mob ([mob] [mob?.type])")
	vc_assert(code in SSvoicechat.vc_clients, "  still connected")
	vc_assert(SSvoicechat.client_userCode_map[src] == code, "  client has the same userCode")
	vc_assert(SSvoicechat.userCode_mob_map[code] == mob, "  voice is on our mob ([SSvoicechat.userCode_mob_map[code] || "null"])")
	vc_assert(SSvoicechat.mob_userCode_map[mob] == code, "  our mob has the userCode")

	var/mobs_with_code = 0
	for(var/M in SSvoicechat.mob_userCode_map)
		if(SSvoicechat.mob_userCode_map[M] == code)
			mobs_with_code++
	vc_assert(mobs_with_code == 1, "  exactly one mob has it ([mobs_with_code])")

	var/rooms_with_code = 0
	for(var/room in SSvoicechat.current_rooms)
		for(var/in_room in SSvoicechat.current_rooms[room])
			if(in_room == code)
				rooms_with_code++
	vc_assert(rooms_with_code == 1, "  in exactly one room ([rooms_with_code])")
	if(expected_room)
		vc_assert(room_map[code] == expected_room, "  room is [room_map[code]], expected [expected_room]")

	var/list/client_signals = SSvoicechat._signal_procs?[src]
	vc_assert(client_signals?[COMSIG_CLIENT_MOB_LOGIN] && client_signals?[COMSIG_QDELETING], "  listening to the client")
	if(isliving(mob))
		vc_assert(length(SSvoicechat._signal_procs?[mob]) == 11, "  listening to our mob ([length(SSvoicechat._signal_procs?[mob])]/11 signals)")
		if(try_mute)
			var/mob/living/us = mob
			var/room_before = room_map[code]
			ADD_TRAIT(us, TRAIT_MUTE, "vc_check")
			vc_assert(room_map[code] == ROOM_NONE, "  muting our mob silences us ([room_map[code]])")
			REMOVE_TRAIT(us, TRAIT_MUTE, "vc_check")
			vc_assert(room_map[code] == room_before, "  unmuting brings us back ([room_map[code]])")

	if(!old || old == mob)
		return
	vc_assert(!length(SSvoicechat._signal_procs?[old]), "  not listening to the old mob ([length(SSvoicechat._signal_procs?[old])] signals)")
	vc_assert(!old.voice_image || !(old.voice_image in old.vis_contents), "  no talking overlay left on the old mob")
	if(try_mute && isliving(old) && !QDELETED(old))
		var/room_before = room_map[code]
		ADD_TRAIT(old, TRAIT_MUTE, "vc_check")
		vc_assert(room_map[code] == room_before, "  muting the old mob does nothing to us ([room_map[code]])")
		REMOVE_TRAIT(old, TRAIT_MUTE, "vc_check")
