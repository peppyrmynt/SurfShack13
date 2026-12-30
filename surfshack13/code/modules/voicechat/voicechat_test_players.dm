// Fake players for testing voicechat alone. Everything for them is in this file and voicechat_test.html.
// To SSvoicechat they are normal sessions, the only difference is that their mob has no client.

/// More than this gets hard on the browser, as every player connects to every other one
#define MAX_TEST_PLAYERS 6

ADMIN_VERB(add_voicechat_test_players, R_DEBUG, "Add Voicechat Test Players", "Spawns mobs around you that beep over voicechat, run by a page in your browser", "ProxChat.Admin")
	if(!SSvoicechat?.actually_initialized)
		to_chat(user, span_warning("Voicechat is not running."))
		return
	var/amount = tgui_input_number(user, "How many test players?", "Voicechat Test Players", default = 2, max_value = MAX_TEST_PLAYERS, min_value = 1)
	if(amount)
		GLOB.voicechat_test_page.find_origin(user, amount)

ADMIN_VERB(remove_voicechat_test_players, R_DEBUG, "Remove Voicechat Test Players", "Deletes all voicechat test players", "ProxChat.Admin")
	for(var/mob/living/carbon/human/voicechat_test/test_player in GLOB.mob_list)
		qdel(test_player)

/mob/living/carbon/human/voicechat_test
	real_name = "Voicechat Test Player"

/mob/living/carbon/human/voicechat_test/Destroy()
	SSvoicechat.disconnect(SSvoicechat.mob_userCode_map[src], from_byond = TRUE)
	return ..()

GLOBAL_DATUM_INIT(voicechat_test_page, /datum/voicechat_test_page, new)

/// Opens the page that runs the test players. find_origin -> Topic -> open
/datum/voicechat_test_page

/// The page has to come from the byond client for the browser to trust it, and only the client knows its own address
/datum/voicechat_test_page/proc/find_origin(client/admin, amount)
	admin << browse({"
	<html><h4>If this window doesnt close briefly, something is broken</h4>
	<script>window.location.href += `?src=[ref(src)];origin=${window.location.origin};amount=[amount]`</script></html>
	"}, "window=voicechat_test_origin")

/datum/voicechat_test_page/Topic(href, list/href_list)
	. = ..()
	var/client/admin = usr?.client
	// anyone can send this
	if(!admin || !check_rights_for(admin, R_DEBUG))
		return
	admin << browse(null, "window=voicechat_test_origin")
	open(admin, href_list["origin"], clamp(text2num(href_list["amount"]), 1, MAX_TEST_PLAYERS))

/datum/voicechat_test_page/proc/open(client/admin, origin, amount)
	var/turf/center = get_turf(admin.mob)
	if(!origin || !center)
		to_chat(admin, span_warning("You need to be somewhere on the map to spawn test players."))
		return

	var/list/sessions = list()
	for(var/i in 1 to amount)
		var/turf/spot = get_step(center, GLOB.alldirs[i])
		if(!spot || spot.density)
			spot = center
		sessions += SSvoicechat.create_session(new /mob/living/carbon/human/voicechat_test(spot))

	admin << browse_rsc('voicechat/node/public/voicechat_test.html')
	admin << browse_rsc('voicechat/node/public/voicechat_test.js')
	admin << browse_rsc('voicechat/node/public/voice_connection.js')
	admin << browse_rsc('voicechat/node/public/diagnostics.js')
	admin << browse_rsc('voicechat/node/public/socketio.js')
	admin << browse_rsc('voicechat/node/public/style.css')
	admin << link("[origin]/voicechat_test.html?sessions=[sessions.Join(",")]&socket_address=[SSvoicechat.get_socket_address()]")

	message_admins("[key_name_admin(admin)] spawned [amount] voicechat test players.")
	log_admin("[key_name(admin)] spawned [amount] voicechat test players.")

#undef MAX_TEST_PLAYERS
