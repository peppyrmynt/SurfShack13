#define VOICECHAT_LIB_PATH  "voicechat/pipes/unix/byondsocket"

/datum/controller/subsystem/voicechat/proc/test_library()
	var/text = "hello word"
	var/out = call_ext(VOICECHAT_LIB_PATH, "byond:Echo")(text)
	var/confirmed = (out == text)
	return confirmed


/proc/json_encode_sanitize(list/data)
	. = json_encode(data)
	//NOT in: alphanumeric, ", {}, :, commas, spaces, []
	var/static/regex/r = new/regex(@'[^\w"{}:,\s\[\]]', "g")
	. = r.Replace(., "")
	. = replacetext(., "\\", "\\\\")
	return .

/// this errors if voicechat isnt setup. To stop it, turn off voicechat in voicechat.txt config
/datum/controller/subsystem/voicechat/proc/send_json(list/data)
	var/json = json_encode_sanitize(data)
	return call_ext(VOICECHAT_LIB_PATH, "byond:SendJSON")(json)


/datum/controller/subsystem/voicechat/proc/handle_topic(T, addr)
	// Never log the callback body. It contains credentials and sometimes a join link.
	if(addr != "127.0.0.1" || !istext(T) || length(T) > 4096)
		return

	var/list/data
	try
		data = json_decode(T)
	catch
		return
	if(!islist(data) || data["voicechat"] != 1 || !istext(data["callback_key"]))
		return

	// Read the launch key only at startup. The Python process writes it atomically
	// next to the private socket with the same game account and mode 0600.
	var/static/launch_key
	if(data["service_started"])
		if(!service_starting || !fexists("byond_node.sock.auth"))
			return
		var/key_from_file = file2text("byond_node.sock.auth")
		if(length(key_from_file) != 64 || data["callback_key"] != key_from_file)
			return
		launch_key = key_from_file
		on_service_start()
		return

	if(!actually_initialized || !launch_key || data["callback_key"] != launch_key)
		return

	if(data["service_stopped"])
		launch_key = null
		on_service_stop()
		return

	if(data["registered"])
		open_registered_vc(data["registered"], data["sessionId"], data["public_url"])
		return

	if(data["pong"])
		world.log << "started: [data["time"]] round trip: [world.timeofday] approx: [world.timeofday -  data["time"]] x 1/10 seconds, data: [data["pong"]]"
		return

	if(data["confirmed"])
		confirm_userCode(data["confirmed"])
		return

	if(data["voice_activity"])
		toggle_active(data["voice_activity"], data["active"])
		return

	if(data["disconnect"])
		disconnect(userCode= data["disconnect"])

	if(data["ice_failed"])
		on_ice_failed(userCode=data["ice_failed"])
		return

#undef VOICECHAT_LIB_PATH
