/// Regression tests for security fixes ported from tgstation.
/// Each one sends the kind of forged input a modified client could send, and checks that it is refused.
/datum/unit_test/upstream_security
	abstract_type = /datum/unit_test/upstream_security

/// Creates a UI that ui_act() will accept input from, without needing a client.
/datum/unit_test/upstream_security/proc/make_interactive_ui(mob/user, datum/source, interface)
	var/datum/tgui/ui = allocate(/datum/tgui, user, source, interface)
	ui.status = UI_INTERACTIVE
	return ui

/// tgstation#98139: safe dials must only accept the turn amounts the UI offers.
/datum/unit_test/upstream_security/safe_dial

/datum/unit_test/upstream_security/safe_dial/Run()
	var/mob/living/carbon/human/consistent/user = EASY_ALLOCATE()
	var/obj/structure/safe/safe = EASY_ALLOCATE()
	var/datum/tgui/ui = make_interactive_ui(user, safe, "Safe")
	usr = user

	for(var/direction in list("turnright", "turnleft"))
		safe.dial = 0
		safe.ui_act(direction, list("num" = "150"), ui)
		TEST_ASSERT_EQUAL(safe.dial, 0, "Safe accepted a forged [direction] of 150 ticks")

	safe.dial = 0
	safe.ui_act("turnleft", list("num" = "10"), ui)
	TEST_ASSERT_EQUAL(safe.dial, 10, "Safe refused a normal 10 tick turn")

/// tgstation#98190: votes must be for an option that exists.
/datum/unit_test/upstream_security/vote_choices
	var/datum/vote/previous_vote
	var/list/previous_voted

/datum/unit_test/upstream_security/vote_choices/Run()
	var/mob/living/carbon/human/consistent/voter = EASY_ALLOCATE()
	voter.key = "VoteTestKey"

	var/datum/vote/custom_vote/vote = allocate(/datum/vote/custom_vote)
	vote.choices = list("Real option" = 0)
	previous_vote = SSvote.current_vote
	previous_voted = SSvote.voted.Copy()
	SSvote.current_vote = vote

	var/forged_choice = "<b>forged</b>"
	SSvote.submit_single_vote(voter, forged_choice)
	TEST_ASSERT(!(forged_choice in vote.choices), "submit_single_vote accepted an option that does not exist")
	SSvote.submit_multi_vote(voter, forged_choice)
	TEST_ASSERT(!(forged_choice in vote.choices), "submit_multi_vote accepted an option that does not exist")

	SSvote.submit_single_vote(voter, "Real option")
	TEST_ASSERT_EQUAL(vote.choices["Real option"], 1, "submit_single_vote refused a real option")
	SSvote.submit_multi_vote(voter, "Real option")
	TEST_ASSERT_EQUAL(vote.choices["Real option"], 2, "submit_multi_vote refused a real option")

/datum/unit_test/upstream_security/vote_choices/Destroy()
	SSvote.current_vote = previous_vote
	SSvote.voted = previous_voted
	for(var/mob/living/carbon/human/voter in allocated)
		voter.key = null
	return ..()

/// tgstation#90665: reading vars directly would bypass every can_vv_get() check.
/datum/unit_test/upstream_security/vars_not_readable

/datum/unit_test/upstream_security/vars_not_readable/Run()
	var/datum/thing = allocate(/datum)
	TEST_ASSERT(!thing.can_vv_get("vars"), "The vars list can be read through can_vv_get")
	TEST_ASSERT(thing.can_vv_get("tag"), "An ordinary variable can no longer be read through can_vv_get")

/// tgstation#90667: an admin's href token must not be readable by other admins.
/datum/unit_test/upstream_security/href_token_not_readable
	var/datum/admins/holder

/datum/unit_test/upstream_security/href_token_not_readable/Run()
	holder = new(list(new /datum/admin_rank("Unit Test Rank")), "hreftokentestckey")
	TEST_ASSERT(!holder.can_vv_get("href_token"), "Admin href_token can be read through can_vv_get")
	TEST_ASSERT(holder.can_vv_get("name"), "An ordinary admin datum variable can no longer be read")

/datum/unit_test/upstream_security/href_token_not_readable/Destroy()
	GLOB.deadmins -= "hreftokentestckey"
	GLOB.admin_datums -= "hreftokentestckey"
	holder = null // Admin datums are not made to be qdeleted, so just drop the only reference
	return ..()

/// tgstation#91948: newscaster channel names and descriptions must not accept HTML.
/datum/unit_test/upstream_security/newscaster_channel

/datum/unit_test/upstream_security/newscaster_channel/Run()
	var/mob/living/carbon/human/consistent/user = EASY_ALLOCATE()
	var/obj/machinery/newscaster/newscaster = EASY_ALLOCATE()
	var/datum/tgui/ui = make_interactive_ui(user, newscaster, "Newscaster")
	usr = user

	newscaster.ui_act("setChannelName", list("channeltext" = "<b>forged</b>"), ui)
	TEST_ASSERT_NULL(newscaster.channel_name, "Newscaster accepted HTML in a channel name")
	newscaster.ui_act("setChannelDesc", list("channeldesc" = "<b>forged</b>"), ui)
	TEST_ASSERT_NULL(newscaster.channel_desc, "Newscaster accepted HTML in a channel description")

	newscaster.ui_act("setChannelName", list("channeltext" = "Station News"), ui)
	TEST_ASSERT_EQUAL(newscaster.channel_name, "Station News", "Newscaster refused a normal channel name")
	newscaster.ui_act("setChannelDesc", list("channeldesc" = "All the news."), ui)
	TEST_ASSERT_EQUAL(newscaster.channel_desc, "All the news.", "Newscaster refused a normal channel description")

/// tgstation#98575: telecomms input must not put HTML in the logs admins read.
/datum/unit_test/upstream_security/telecomms_logs

/datum/unit_test/upstream_security/telecomms_logs/Run()
	var/mob/living/carbon/human/consistent/user = EASY_ALLOCATE()
	var/obj/machinery/telecomms/hub/hub = EASY_ALLOCATE()
	var/obj/item/multitool/multitool = EASY_ALLOCATE()
	user.put_in_active_hand(multitool, forced = TRUE)
	var/datum/tgui/ui = make_interactive_ui(user, hub, "Telecomms")
	usr = user

	hub.ui_act("id", list("value" = "<b>id</b>"), ui)
	TEST_ASSERT_EQUAL(hub.id, "<b>id</b>", "Telecomms hub did not process the test input")
	hub.ui_act("network", list("value" = "<b>net</b>"), ui)
	hub.ui_act("delete", list("value" = "<b>freq</b>"), ui)
	TEST_ASSERT(!findtext(json_encode(user.logging), "<b>"), "Telecomms wrote raw HTML to the logs")

	hub.freq_listening = list(1459)
	hub.ui_act("delete", list("value" = 1459), ui)
	TEST_ASSERT_EQUAL(length(hub.freq_listening), 0, "Telecomms hub refused to remove a real frequency")

/// tgstation#98575: derpspeech decodes the message, so it has to encode it again.
/datum/unit_test/upstream_security/derpspeech

/datum/unit_test/upstream_security/derpspeech/Run()
	var/mob/living/carbon/human/consistent/speaker = EASY_ALLOCATE()
	var/datum/status_effect/speech/stutter/derpspeech/effect = speaker.apply_status_effect(/datum/status_effect/speech/stutter/derpspeech, 1 MINUTES)
	TEST_ASSERT_NOTNULL(effect, "Derpspeech was not applied")

	// The result is random, so try it enough times to cover every branch.
	for(var/i in 1 to 50)
		var/list/message_args = list("&lt;b&gt;hello&lt;/b&gt;", "", "", FALSE)
		effect.handle_message(speaker, message_args)
		var/result = message_args[TREAT_MESSAGE_ARG]
		TEST_ASSERT(length(result), "Derpspeech removed the whole message")
		TEST_ASSERT(!findtext(result, "<"), "Derpspeech let raw HTML through: [html_encode(result)]")
