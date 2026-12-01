GLOBAL_VAR_INIT(ntsl_window, 0)
GLOBAL_VAR_INIT(ntsl_executions, 0)
GLOBAL_VAR_INIT(ntsl_compile_window, 0)
GLOBAL_VAR_INIT(ntsl_compilations, 0)
GLOBAL_VAR_INIT(ntsl_output_window, 0)
GLOBAL_VAR_INIT(ntsl_outputs, 0)

/obj/machinery/telecomms/server
	/// Last successfully compiled source. Failed compilations leave this intact.
	var/ntsl_source = ""
	var/datum/ntsl_node/ntsl_program
	var/ntsl_enabled = FALSE
	var/ntsl_callback = FALSE
	var/datum/ntsl_runtime/ntsl_state
	var/ntsl_error = ""
	var/list/ntsl_memory = list()
	var/ntsl_compile_after = 0
	var/ntsl_output_after = 0
	var/ntsl_window = 0
	var/ntsl_executions = 0

/obj/machinery/telecomms/server/Destroy()
	ntsl_program = null
	QDEL_NULL(ntsl_state)
	ntsl_memory = null
	return ..()

/obj/machinery/telecomms/server/proc/ntsl_compile(source, mob/user)
	if(world.time < ntsl_compile_after)
		ntsl_error = "Wait a second before compiling again."
		return FALSE
	ntsl_compile_after = world.time + 1 SECONDS
	if(world.time >= GLOB.ntsl_compile_window)
		GLOB.ntsl_compile_window = world.time + 1 SECONDS
		GLOB.ntsl_compilations = 0
	if(GLOB.ntsl_compilations >= NTSL_MAX_COMPILATIONS_PER_SECOND)
		ntsl_error = "The scripting compiler is busy. Try again shortly."
		return FALSE
	GLOB.ntsl_compilations++
	var/datum/ntsl_parser/parser = new
	var/datum/ntsl_node/program
	try
		program = parser.parse(source)
	catch(var/exception/exception)
		ntsl_error = "Compilation failed."
		log_runtime("NTSL compiler exception: [exception]")
		return FALSE
	if(!program)
		ntsl_error = parser.error
		return FALSE
	var/callback = FALSE
	for(var/datum/ntsl_node/child as anything in program.children)
		if(child.kind == "def" && child.value == "process_signal")
			callback = TRUE
	var/datum/ntsl_runtime/new_state = ntsl_base_state()
	if(callback)
		new_state.initializing = TRUE
		try
			new_state.execute_program(program)
			var/datum/ntsl_callable/handler = new_state.variables["process_signal"]
			if(!istype(handler) || !handler.definition)
				new_state.fail("process_signal must be a function.")
		catch(var/exception/initialization_exception)
			new_state.fail("Initialization failed.")
			log_runtime("NTSL initialization exception: [initialization_exception]")
		new_state.initializing = FALSE
		if(new_state.error)
			ntsl_error = new_state.error
			qdel(new_state)
			return FALSE
	QDEL_NULL(ntsl_state)
	ntsl_state = new_state
	ntsl_callback = callback
	ntsl_program = program
	ntsl_source = source
	ntsl_memory = new_state.memory
	ntsl_enabled = FALSE
	ntsl_error = "Compiled successfully. Enable execution to use this script."
	log_game("[key_name(user)] compiled NTSL on [src] ([id]) at [AREACOORD(src)]: [json_encode(source)]")
	message_admins("[key_name_admin(user)] compiled NTSL on [id] at [ADMIN_VERBOSEJMP(src)].")
	return TRUE

/// Validate output before touching the real signal. A failed script leaves radio working.
/obj/machinery/telecomms/server/proc/ntsl_process(datum/signal/subspace/vocal/signal)
	if(!ntsl_enabled || !length(ntsl_program?.children) || signal.data["ntsl_generated"] || signal.data["compression"] > 0)
		return
	// Bound aggregate cost as well as individual scripts. Busy networks pass excess traffic unchanged.
	if(world.time >= GLOB.ntsl_window)
		GLOB.ntsl_window = world.time + 1 SECONDS
		GLOB.ntsl_executions = 0
	if(world.time >= ntsl_window)
		ntsl_window = world.time + 1 SECONDS
		ntsl_executions = 0
	if(GLOB.ntsl_executions >= 100 || ntsl_executions >= 20)
		return
	GLOB.ntsl_executions++
	ntsl_executions++
	var/datum/ntsl_runtime/runtime
	if(ntsl_callback && ntsl_state)
		runtime = ntsl_state.snapshot()
	else
		runtime = ntsl_base_state()
		runtime.memory = runtime.clone_value(ntsl_memory)
	var/list/incoming_spans = signal.data["spans"]
	var/list/values = list(
		"null" = null, "true" = TRUE, "false" = FALSE, "TRUE" = TRUE, "FALSE" = FALSE,
		"PI" = 3.141592653, "E" = 2.718281828, "SQURT2" = 1.414213562,
		"NORTH" = NORTH, "SOUTH" = SOUTH, "EAST" = EAST, "WEST" = WEST,
		"$common" = FREQ_COMMON, "$science" = FREQ_SCIENCE, "$command" = FREQ_COMMAND,
		"$medical" = FREQ_MEDICAL, "$engineering" = FREQ_ENGINEERING,
		"$security" = FREQ_SECURITY, "$supply" = FREQ_SUPPLY, "$service" = FREQ_SERVICE,
		"$content" = html_decode(signal.data["message"]), "$freq" = signal.frequency,
		"$source" = signal.data["name"], "$job" = signal.data["job"],
		"$pass" = !signal.data["reject"], "$filters" = incoming_spans?.Copy() || list(),
		"$say" = signal.virt.verb_say, "$ask" = signal.virt.verb_ask,
		"$yell" = signal.virt.verb_yell, "$exclaim" = signal.virt.verb_exclaim,
		"$robot" = SPAN_ROBOT, "$loud" = SPAN_YELL, "$emphasis" = SPAN_ITALICS, "$wacky" = SPAN_SANS,
		"$language" = signal.data["language"],
	)
	var/list/field_names = list("content", "freq", "source", "job", "pass", "filters", "say", "ask", "yell", "exclaim", "language")
	try
		if(ntsl_callback)
			var/list/fields = list("sector" = signal.levels.Copy(), "uuid" = signal.data["name"])
			for(var/key in field_names)
				fields[key] = values["$[key]"]
			var/datum/ntsl_record/packet = runtime.track(new /datum/ntsl_record(fields, list("language", "sector", "uuid")))
			var/result = runtime.invoke(runtime.get_variable("process_signal"), list(packet))
			if(isnull(result))
				values["$pass"] = FALSE
			else if(istype(result, /datum/ntsl_record))
				var/datum/ntsl_record/returned = result
				for(var/key in field_names)
					values["$[key]"] = returned.fields[key]
			else
				runtime.fail("process_signal must return a signal record or null.")
		else
			for(var/key in values)
				runtime.variables[key] = values[key]
			runtime.execute_program(ntsl_program)
			values = runtime.variables
		ntsl_validate(runtime, values)
		if(!runtime.error)
			// Do not commit state which would exceed the next packet's snapshot budget.
			var/datum/ntsl_runtime/checkpoint = runtime.snapshot()
			if(checkpoint.error)
				runtime.fail(checkpoint.error)
			qdel(checkpoint)
	catch(var/exception/exception)
		runtime.fail("Execution failed.")
		log_runtime("NTSL execution exception on [id]: [exception]")
	if(runtime.error)
		ntsl_enabled = FALSE
		ntsl_error = runtime.error
		log_game("NTSL disabled on [id] at [AREACOORD(src)]: [json_encode(runtime.error)]")
		qdel(runtime)
		return
	QDEL_NULL(ntsl_state)
	ntsl_state = runtime
	ntsl_memory = runtime.memory
	signal.data["message"] = ntsl_text(values["$content"], MAX_BROADCAST_LEN)
	// Preserve untouched channels exactly, including department traffic outside
	// the freely tunable handheld-radio band.
	if(values["$freq"] != signal.frequency)
		signal.frequency = ntsl_frequency(values["$freq"])
	signal.data["reject"] = !values["$pass"] || !length(signal.data["message"])
	if(signal.data["reject"])
		// Tell the originating radio this was handled, so it does not fall back to
		// a local broadcast after a script deliberately blocks the transmission.
		signal.mark_done()
	signal.data["name"] = ntsl_text(values["$source"], 64)
	signal.data["job"] = ntsl_text(values["$job"], 64)
	// Current radio rendering uses the virtualspeaker, not the legacy verb fields in data.
	// Clone it so that other branches of a copied signal keep their original identity.
	var/atom/movable/virtualspeaker/speaker = new(null, signal.virt.source, signal.virt.radio)
	speaker.name = signal.data["name"]
	speaker.job = signal.data["job"]
	speaker.verb_say = ntsl_text(values["$say"], 32)
	speaker.verb_ask = ntsl_text(values["$ask"], 32)
	speaker.verb_yell = ntsl_text(values["$yell"], 32)
	speaker.verb_exclaim = ntsl_text(values["$exclaim"], 32)
	signal.virt = speaker
	QDEL_IN(speaker, 10 SECONDS)
	var/list/filters = values["$filters"]
	signal.data["spans"] = filters & list(SPAN_ROBOT, SPAN_YELL, SPAN_ITALICS, SPAN_SANS, SPAN_COMMAND, SPAN_CLOWN)
	if(world.time < ntsl_output_after || (!length(runtime.broadcasts) && !length(runtime.signals)))
		return
	ntsl_output_after = world.time + 2 SECONDS
	// Radio delivery may yield. Another packet can replace and destroy this
	// runtime while delivery is in progress, so retain only validated plain data.
	var/list/queued_broadcasts = runtime.broadcasts
	var/list/queued_signals = runtime.signals
	for(var/list/arguments as anything in queued_broadcasts)
		if(QDELETED(src) || !ntsl_take_output_slot())
			return
		ntsl_broadcast(signal, arguments)
	for(var/list/arguments as anything in queued_signals)
		if(QDELETED(src) || !ntsl_take_output_slot())
			return
		ntsl_remote_signal(arguments)

/obj/machinery/telecomms/server/proc/ntsl_remote_signal(list/arguments)
	var/frequency = ntsl_frequency(arguments[1], remote = TRUE)
	var/code = clamp(round(arguments[2]), 1, 100)
	var/logging_data = "NTSL server [id] at [AREACOORD(src)] sent [format_frequency(frequency)]/[code]"
	add_to_signaler_investigate_log(logging_data)
	var/datum/signal/command = new(list("code" = code), logging_data = logging_data)
	var/datum/radio_frequency/connection = SSradio.return_frequency(frequency)
	connection.post_signal(src, command)

/obj/machinery/telecomms/server/proc/ntsl_validate(datum/ntsl_runtime/runtime, list/values)
	for(var/key in list("$content", "$source", "$job", "$say", "$ask", "$yell", "$exclaim"))
		if(!istext(values[key]))
			runtime.fail("[key] must contain text.")
	if(!IS_FINITE(values["$freq"]) || !IS_FINITE(values["$pass"]) || !ntsl_valid_filters(values["$filters"]))
		runtime.fail("Invalid frequency, pass flag or filters.")
	for(var/list/arguments as anything in runtime.broadcasts)
		if(!length(arguments) || !istext(arguments[1]))
			runtime.fail("Broadcast content must be text.")
		if(length(arguments) >= 2 && !isnull(arguments[2]) && !IS_FINITE(arguments[2]))
			runtime.fail("Broadcast frequency must be numeric.")
		for(var/i in 3 to min(4, length(arguments)))
			if(!isnull(arguments[i]) && !istext(arguments[i]))
				runtime.fail("Broadcast identity must be text.")
		if(length(arguments) >= 5 && !isnull(arguments[5]) && !ntsl_valid_filters(arguments[5]))
			runtime.fail("Broadcast filters must be a vector.")
		for(var/i in 6 to length(arguments))
			if(i > 9 || (!isnull(arguments[i]) && !istext(arguments[i])))
				runtime.fail("Broadcast speech verbs must be text.")

/obj/machinery/telecomms/server/proc/ntsl_broadcast(datum/signal/subspace/vocal/incoming, list/arguments)
	var/atom/movable/virtualspeaker/speaker = new(null, src, incoming.virt.radio)
	speaker.name = length(arguments) >= 3 && istext(arguments[3]) ? ntsl_text(arguments[3], 64) : ntsl_text(id, 64)
	speaker.job = length(arguments) >= 4 && istext(arguments[4]) ? ntsl_text(arguments[4], 64) : "Telecommunications"
	var/list/verbs = list("verb_say", "verb_ask", "verb_yell", "verb_exclaim")
	for(var/i in 6 to min(9, length(arguments)))
		if(istext(arguments[i]))
			speaker.vars[verbs[i - 5]] = ntsl_text(arguments[i], 32)
	var/list/spans = length(arguments) >= 5 && islist(arguments[5]) ? arguments[5] : list()
	spans = spans & list(SPAN_ROBOT, SPAN_YELL, SPAN_ITALICS, SPAN_SANS, SPAN_COMMAND, SPAN_CLOWN)
	var/frequency = ntsl_frequency(length(arguments) >= 2 && isnum(arguments[2]) ? arguments[2] : incoming.frequency)
	var/datum/signal/subspace/vocal/outgoing = new(incoming.source, frequency, speaker, incoming.language, ntsl_text(arguments[1], MAX_BROADCAST_LEN), spans, list())
	outgoing.levels = incoming.levels.Copy()
	outgoing.data["compression"] = 0
	outgoing.data["ntsl_generated"] = TRUE
	QDEL_IN(speaker, 10 SECONDS)
	if(!relay_information(outgoing, /obj/machinery/telecomms/hub))
		relay_information(outgoing, /obj/machinery/telecomms/broadcaster)

/proc/ntsl_text(value, limit)
	return strip_html(copytext_char(value, 1, limit + 1), limit)

/// Vocal traffic uses the full station band. Remote controls use the normal
/// signaller band. Both retain the host radio rules for odd/protected channels.
/proc/ntsl_frequency(value, remote = FALSE)
	if(!IS_FINITE(value))
		return FREQ_COMMON
	// Avoid overflowing finite but extreme input while converting 145.9 style.
	if(value >= 100 && value < 1000)
		value *= 10
	return sanitize_frequency(clamp(value, MIN_FREE_FREQ, MAX_FREE_FREQ), free = !remote)

/proc/ntsl_valid_filters(value)
	if(!islist(value) || length(value) > NTSL_MAX_VECTOR)
		return FALSE
	var/list/filters = value
	for(var/i in 1 to length(filters))
		if(!istext(filters[i]))
			return FALSE
	return TRUE

/// Consume a global slot BEFORE calling machinery, which may yield or re-enter.
/proc/ntsl_take_output_slot()
	if(world.time >= GLOB.ntsl_output_window)
		GLOB.ntsl_output_window = world.time + 1 SECONDS
		GLOB.ntsl_outputs = 0
	if(GLOB.ntsl_outputs >= NTSL_MAX_OUTPUTS_PER_SECOND)
		return FALSE
	GLOB.ntsl_outputs++
	return TRUE

/// Constants and allowlisted records shared by modern callbacks and legacy scripts.
/obj/machinery/telecomms/server/proc/ntsl_base_state()
	var/datum/ntsl_runtime/runtime = new
	runtime.variables = list("null" = null, "true" = TRUE, "false" = FALSE, "TRUE" = TRUE, "FALSE" = FALSE, "PI" = 3.141592653, "E" = 2.718281828, "SQURT2" = 1.414213562, "NORTH" = NORTH, "SOUTH" = SOUTH, "EAST" = EAST, "WEST" = WEST)
	var/list/channels = list("common" = FREQ_COMMON, "science" = FREQ_SCIENCE, "command" = FREQ_COMMAND, "medical" = FREQ_MEDICAL, "engineering" = FREQ_ENGINEERING, "security" = FREQ_SECURITY, "supply" = FREQ_SUPPLY, "service" = FREQ_SERVICE, "centcom" = FREQ_CENTCOM, "aiprivate" = FREQ_AI_PRIVATE)
	var/list/filters = list("robot" = SPAN_ROBOT, "loud" = SPAN_YELL, "emphasis" = SPAN_ITALICS, "wacky" = SPAN_SANS, "commanding" = SPAN_COMMAND, "clown" = SPAN_CLOWN)
	var/list/languages = list("common" = "Galactic Common")
	runtime.variables["channels"] = runtime.track(new /datum/ntsl_record(channels, channels.Copy()))
	runtime.variables["filter_types"] = runtime.track(new /datum/ntsl_record(filters, filters.Copy()))
	runtime.variables["languages"] = runtime.track(new /datum/ntsl_record(languages, languages.Copy()))
	return runtime
