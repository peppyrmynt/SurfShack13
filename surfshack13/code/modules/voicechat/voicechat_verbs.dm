
/mob/verb/join_vc()
	set name = "Join"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("voicechat disabled"))
		return
	SSvoicechat.join_vc(client)

/mob/verb/join_without_microphone()
	set name = "Join Without Microphone"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("voicechat disabled"))
		return
	SSvoicechat.join_vc(client, listen_only = TRUE)

/mob/verb/join_with_url()
	set name = "Join with URL"
	set category = "ProxChat"
	if(!SSvoicechat || !SSvoicechat.actually_initialized)
		to_chat(src, span_ooc("voicechat disabled"))
		return

	if(SSvoicechat)
		SSvoicechat.join_vc(client, external=TRUE)

/mob/verb/help_voicechat()
	set name = "Help"
	set category = "ProxChat"
	src << browse({"
	<html>
		<h2>Experimental Proximity Chat</h2>
		<p>
			Try <b>join</b> to load with default browser.
			If the browser fails to open, try <b>"Join with URL"</b> instead.<br>
			Once the external browser is loaded:<br>
				1. Allow microphone permissions to talk, or use <b>Listen without microphone</b> to hear others without a microphone.<br>
				2. Verify this is working, by looking for a voice indicator over your mob when speaking.<br>
				3. If playback is blocked, click <b>Enable audio</b> on the voicechat page.<br>
		</p>
		<h4>Verbs</h4>
		<p>
			Join - uses default web browser<br>
			Join Without Microphone - opens the web browser directly in listening mode, without requesting microphone access<br>
			Join with URL - gives you a private link to copy<br>
			Leave - disconnects you from voicechat, note the website doesnt close<br>
			Mute - mutes yourself<br>
			Deafen - deafens yourself<br>
			Toggle Hearing The Living - while dead, opt into hearing nearby players in all voice channels within 10 tiles on the same Z-level when an admin enables this feature. You cannot speak into other channels.<br>
			Note: for security, <b>mute and deafen are one way, use the web browser to unmute</b>
		</p>
		<h4>Trouble shooting tips</h4>
		<p>
			* Ensure browser extensions are off and the page is whitelisted.<br>
			* VPNS occasionally break voicechat.<br>
			* If your connection drops, the page reconnects on its own. Only use Join again if it says disconnected.<br>
			* For best results, look up if your browser supports webRTC well.
		</p>
		<h4>Issues</h4>
		<p>
			Your private link automatically reconnects after a network drop. Use Join again if the link has expired or you left BYOND. Do not share the link.
		</p>
		<p>
			If your are still having issues, its most likely with microphone setup or rtc connections.
			To verify the microphone is connected on the website, open the settings tabs and click test mic. If you can hear your
			mic playback then its working fine.
			To check if its an RTC connection issue, open your browser debugger console and check for connection failed errors.
			If you confirmed a connection failure, contact an admin. Voice uses HTTPS and the server-operated TURN relay.
		</p>
		<h4>Source</h4>
		<p>
			A small demo is availible at <a href="https://github.com/forgman6/voice_chat_byond">github.com/forgman6/voice_chat_byond</a><br>
		</p>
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
		to_chat(src, span_ooc("No connection found, make sure to close the tab"))
		return
	SSvoicechat.disconnect(userCode, from_byond=TRUE)
	to_chat(src, span_ooc("Disconnected"))

ADMIN_VERB(restart_voicechat, R_ADMIN, "Restart Voicechat", "Disconnects voicechat clients and restarts voicechat", "ProxChat.Admin")
	if(!SSvoicechat)
		return

	var/confirm = alert(usr, "Restarting will disconnect everyone from voicechat.", "Restart Voicechat?", "yes", "no", "TWAT's option")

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
