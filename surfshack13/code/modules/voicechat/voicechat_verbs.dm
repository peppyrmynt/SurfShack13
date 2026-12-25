
/mob/verb/join_vc()
	set name = "Join"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("Voice chat is unavailable. Please try again later."))
		return
	SSvoicechat.join_vc(client)

/mob/verb/join_without_microphone()
	set name = "Join Without Microphone"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("Voice chat is unavailable. Please try again later."))
		return
	SSvoicechat.join_vc(client, listen_only = TRUE)

/mob/verb/join_with_url()
	set name = "Join with URL"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("Voice chat is unavailable. Please try again later."))
		return

	if(SSvoicechat)
		SSvoicechat.join_vc(client, external=TRUE)

/mob/verb/help_voicechat()
	set name = "Help"
	set category = "ProxChat"
	src << browse({"
	<html>
		<h2>Surf Shack voice chat</h2>
		<p>Open <b>ProxChat → Join</b> and keep the browser tab open while playing.
		If the browser does not open, choose <b>Join with URL</b> and copy the private link.
		Each link works once and expires after two minutes. Do not share it.</p>
		<h3>Hearing other players</h3>
		<p><b>Join Without Microphone</b> skips the permission prompt.
		You can also choose <b>Listen without microphone</b> in the browser.
		Select <b>Enable microphone</b> later to talk.</p>
		<p>If you cannot hear anyone, move near a speaker in your channel. Click <b>Enable audio</b>
		if shown, check the volume, and make sure you are not deafened. Open <b>Settings</b>
		to select devices or test your microphone privately.</p>
		<h3>Privacy and controls</h3>
		<p><b>Mute</b> stops sending your voice. <b>Deafen</b> also silences incoming audio.
		Use the browser to unmute or resume hearing. <b>Leave</b> in the browser or in BYOND
		disconnects voice and stops the microphone.</p>
		<p><b>Toggle Hearing The Living</b> lets you opt out or back in when an admin enables nearby
		ghost hearing. While dead, you can hear other channels within 10 tiles on your Z-level.
		You cannot speak into those channels.</p>
		<h3>Connection lost?</h3>
		<p>The tab automatically tries to reconnect for 90 seconds. If the link expires, you
		refresh the page or you leave voice, select <b>Join</b> again. If the problem persists,
		tell an admin what the status says. Never send anyone your voice link.</p>
	</html>
	"}, "window=voicechat_help")

/mob/verb/toggle_ghost_hearing()
	set name = "Toggle Hearing The Living"
	set category = "ProxChat"
	if(!SSvoicechat || !client)
		return
	var/list/optout = SSvoicechat.ghost_hearing_optout
	if(client.ckey in optout)
		optout -= client.ckey
		if(SSvoicechat.ghost_all_channel_hearing)
			to_chat(src, span_ooc("While dead you will now hear nearby players in all voice channels within 10 tiles on the same Z-level. You cannot speak into other channels."))
		else
			to_chat(src, span_ooc("You are opted into hearing nearby players when an admin enables ghost all-channel hearing."))
	else
		optout += client.ckey
		to_chat(src, span_ooc("While dead you will now only hear your regular ghost voice room."))
	SSvoicechat.send_locations()

/mob/verb/mute_self()
	set name = "Mute"
	set category = "ProxChat"
	if(!SSvoicechat)
		return
	SSvoicechat.mute_mic(client)


/mob/verb/deafen()
	set name = "Deafen"
	set category = "ProxChat"
	if(!SSvoicechat)
		return
	SSvoicechat.mute_mic(client, deafen=TRUE)

/mob/verb/leave()
	set name = "Leave"
	set category = "ProxChat"
	if(!SSvoicechat)
		return
	var/userCode = SSvoicechat.client_userCode_map[client]
	if(!userCode)
		to_chat(src, span_ooc("You are already disconnected from voice chat."))
		return
	SSvoicechat.disconnect(userCode, from_byond=TRUE)
	to_chat(src, span_ooc("Disconnected"))

ADMIN_VERB(restart_voicechat, R_ADMIN, "Restart Voicechat", "Disconnects voicechat clients and restarts voicechat", "ProxChat.Admin")
	if(!SSvoicechat)
		return

	var/confirm = alert(usr, "Restarting will disconnect everyone from voicechat.", "Restart Voicechat?", "yes", "no")

	if(confirm == "yes")
		SSvoicechat.restart()

ADMIN_VERB(stop_voicechat, R_ADMIN, "Stop Voicechat", "disconnects voicechat clients and stops voicechat", "ProxChat.Admin")
	if(SSvoicechat)
		SSvoicechat.Shutdown()

ADMIN_VERB(toggle_ghost_all_channel_voicechat, R_ADMIN, "Toggle Ghost All-Channel Hearing", "Allows ghosts to hear nearby players in all voice chat rooms, within 10 tiles on the same Z-level. Turning this off restores normal voice chat.", "ProxChat.Admin")
	if(!SSvoicechat)
		return
	SSvoicechat.ghost_all_channel_hearing = !SSvoicechat.ghost_all_channel_hearing
	var/enabled = SSvoicechat.ghost_all_channel_hearing
	var/state = enabled ? "enabled" : "disabled"
	log_admin("[key_name(user)] [state] nearby ghost all-channel voice hearing.")
	message_admins("[key_name_admin(user)] [state] nearby ghost all-channel voice hearing.")
	// Refresh all existing peers immediately; nobody has to rejoin to apply the toggle.
	SSvoicechat.send_locations()
