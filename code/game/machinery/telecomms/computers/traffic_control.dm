/// NTSL editing requires telecomms access; every request revalidates the selected server.
/obj/machinery/computer/telecomms/traffic
	name = "telecommunications traffic control console"
	desc = "Compiles Nanotrasen Scripting Language programs for nearby telecommunications servers."
	icon_screen = "comm_logs"
	circuit = /obj/item/circuitboard/computer/comm_traffic
	req_access = list(ACCESS_TCOMMS)
	var/network = "tcommsat"
	var/datum/weakref/selected_server
	var/status = ""
	var/list/access_log = list()

/obj/machinery/computer/telecomms/traffic/proc/available_servers()
	var/list/servers = list()
	for(var/obj/machinery/telecomms/server/server in GLOB.telecomms_list)
		if(server.network == network && server.z == z && get_dist(src, server) <= 25)
			servers += server
	return servers

/obj/machinery/computer/telecomms/traffic/ui_interact(mob/user, datum/tgui/ui)
	. = ..()
	if(!allowed(user))
		balloon_alert(user, "access denied!")
		return
	ui = SStgui.try_update_ui(user, src, ui)
	if(!ui)
		ui = new(user, src, "NtslEditor", name)
		ui.open()

/obj/machinery/computer/telecomms/traffic/ui_data(mob/user)
	var/list/data = list("network" = network, "status" = status, "servers" = list(), "logs" = list())
	if(!allowed(user))
		return data
	data["logs"] = access_log.Copy()
	var/list/servers = available_servers()
	for(var/obj/machinery/telecomms/server/server as anything in servers)
		data["servers"] += list(list("id" = server.id, "ref" = REF(server)))
	var/obj/machinery/telecomms/server/server = selected_server?.resolve()
	if(server in servers)
		data["selected"] = REF(server)
		data["source"] = server.ntsl_source
		data["enabled"] = server.ntsl_enabled
		data["error"] = server.ntsl_error
		data["compiled"] = !!server.ntsl_program
		data["callback"] = server.ntsl_callback
		data["draftKey"] = "ntsl-[GLOB.round_id]-[REF(server)]"
	return data

/obj/machinery/computer/telecomms/traffic/ui_act(action, list/params, datum/tgui/ui, datum/ui_state/state)
	. = ..()
	if(.)
		return
	if(!allowed(usr))
		return FALSE
	if(action == "network")
		if(!istext(params["network"]) || length(params["network"]) > 15)
			return FALSE
		network = params["network"]
		selected_server = null
		return TRUE
	var/list/servers = available_servers()
	if(action == "select")
		for(var/obj/machinery/telecomms/server/server as anything in servers)
			if(REF(server) == params["ref"])
				selected_server = WEAKREF(server)
				return TRUE
		return FALSE
	var/obj/machinery/telecomms/server/server = selected_server?.resolve()
	// The client supplies its editing target, preventing another user's selection from
	// redirecting an already-open editor's compile or toggle onto the wrong server.
	if(!(server in servers) || params["ref"] != REF(server))
		return FALSE
	switch(action)
		if("compile")
			var/success = server.ntsl_compile(params["source"], usr)
			ntsl_log("[key_name(usr)] [success ? "compiled" : "failed to compile"] on [server.id]")
			return TRUE
		if("toggle")
			if(!server.ntsl_program)
				return FALSE
			server.ntsl_enabled = !server.ntsl_enabled
			server.ntsl_error = ""
			ntsl_log("[key_name(usr)] [server.ntsl_enabled ? "enabled" : "disabled"] [server.id]")
			log_game("[key_name(usr)] [server.ntsl_enabled ? "enabled" : "disabled"] NTSL on [server.id] at [AREACOORD(server)]")
			return TRUE
		if("clear_memory")
			server.ntsl_memory = list()
			if(server.ntsl_state)
				server.ntsl_state.memory = server.ntsl_memory
			ntsl_log("[key_name(usr)] cleared memory on [server.id]")
			return TRUE
	return FALSE

/obj/item/circuitboard/computer/comm_traffic
	name = "Telecommunications Traffic Control"
	greyscale_colors = CIRCUIT_COLOR_ENGINEERING
	build_path = /obj/machinery/computer/telecomms/traffic

/datum/design/board/comm_traffic
	name = "Telecommunications Traffic Control Console Board"
	desc = "Allows construction of a console for NTSL telecommunications scripting."
	id = "comm_traffic"
	build_path = /obj/item/circuitboard/computer/comm_traffic
	category = list(RND_CATEGORY_COMPUTER + RND_SUBCATEGORY_COMPUTER_ENGINEERING)
	departmental_flags = DEPARTMENT_BITFLAG_ENGINEERING

/obj/machinery/computer/telecomms/traffic/proc/ntsl_log(entry)
	if(length(access_log) >= 50)
		access_log.Cut(1, 2)
	access_log += "[time2text(world.timeofday, "hh:mm:ss")]: [entry]"
