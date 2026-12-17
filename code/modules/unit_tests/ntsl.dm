/// Exercise real scripts through the scanner, parser and runtime, including hostile input.
/datum/unit_test/ntsl

/datum/unit_test/ntsl/Run()
	var/list/success_cases = list(
		"x = 1 + 2 * 3;" = 7,
		"x = (1 + 2) * 3;" = 9,
		"x = 3; x += 4; x *= 2;" = 14,
		"x = !false;" = 1,
		"x = 0; while(x < 5) { x += 1; }" = 5,
		"x = 0; while(true) { x += 1; if(x == 3) { break; } }" = 3,
		"x = 0; y = 0; while(y < 4) { y += 1; if(y < 3) { continue; } x += y; }" = 7,
		"x = 0; if(false) { x = 1; } elseif(true) { x = 2; } else { x = 3; }" = 2,
		"x = 0; if(false) { x = 1; } else if(false) { x = 2; } else { x = 3; }" = 3,
		"def twice(a) { return a * 2; } x = twice(twice(3));" = 12,
		"def sub(a,b) { return a - b; } x = sub(9, sub(4,1));" = 6,
		"def count(a) { if(a <= 0) { return 0; } return count(a - 1) + 1; } x = count(3);" = 3,
		"x = 0 && missing();" = 0,
		"x = 1 || missing();" = 1,
		"v = vector(1,2,3); at(v,2,0); x = at(v,2);" = 0,
		"mem(\"counter\", 0); x = mem(\"counter\");" = 0,
		"x = length(upper(\"hello\"));" = 5,
		"x = length(\"EOF\");" = 3,
		"x = length(\")\");" = 1,
		"x = length(implode(vector(\"\", \"a\"), \",\"));" = 2,
		"v = copy(vector(1,2,3),2,3); x = at(v,1);" = 2,
		"v = vector(1,2,3); cut(v,2,0); x = length(v);" = 1,
		"x = find(vector(4,5),5);" = 2,
		"x = clamp(9);" = 1,
		"x = ceil(3);" = 3,
		"v = list(1, list(2)); x = v\[2]\[1];" = 2,
		"v = list(\"key\" = 4); v\[\"key\"] += 2; x = v\[\"key\"];" = 6,
		"v = list(1); v.Add(2); v.Insert(2,3); v.Swap(1,3); x = v\[1] + v\[2];" = 5,
		"v = list(1,2,3); w = v.Copy(2,3); x = w\[1];" = 2,
		"v = list(1,2); v.len = 1; x = v.len;" = 1,
		"v = list(1); v += list(2); x = v.len;" = 2,
		"x = 0; for(i=0; i<5; i+=1) { if(i==2) { continue; } if(i==4) { break; } x+=i; }" = 4,
		"def f() { for(i=0; i<5; i+=1) { if(i==2) { return i; } } return 99; } x=f();" = 2,
		"def factory(a) { def next() { a+=1; return a; } return next; } inc=factory(3); x=inc()+inc();" = 9,
		"x=10; def f() { return x; } def g(x) { return f(); } x=g(20);" = 10,
		"sig = signal(\"hi\"); sig.content = upper(sig.content); x = sig.content.len;" = 2,
		"x = repeat(\"a\", 2).len;" = 2,
		"x = list(\"a\",\"bc\",\"d\").Join(\",\",2,3).len;" = 2,
		"// comment\nx = 1; /* comment */ x += 2;" = 3,
	)
	for(var/source in success_cases)
		var/datum/ntsl_parser/parser = new
		var/datum/ntsl_node/program = parser.parse(source)
		TEST_ASSERT(program, "Failed to compile [source]: [parser.error]")
		var/datum/ntsl_runtime/runtime = new
		runtime.variables = list("true" = TRUE, "false" = FALSE)
		TEST_ASSERT(runtime.execute_program(program), "Failed to run [source]: [runtime.error]")
		TEST_ASSERT_EQUAL(runtime.variables["x"], success_cases[source], "Wrong result for [source]")

	var/list/runtime_failures = list(
		"while(true) {}",
		"while(true) { continue; }",
		"def recurse() { return recurse(); } x = recurse();",
		"x = \"a\"; while(true) { x = x + x; }",
		"v = vector(1); push_back(v, v);",
		"v = vector(1); x = at(v, 0);",
		"v = vector(1); x = at(v, -1);",
		"v = vector(1); at(v, 2, 3);",
		"v = vector(1); swap(v, 1, 0);",
		"v = vector(1); while(true) { push_back(v, 1); }",
		"x = repeat(\"a\", 1000000);",
		"x = 1 / 0;",
		"x = 1 % 0;",
		"x = 1 % 0.5;",
		"x = sqrt(-1);",
		"x = 0 ^ -1;",
		"x = missing;",
		"x = missing();",
		"x = sleep(1);",
		"x = signal().vars;",
		"x = signal().type;",
		"x = signal().fields;",
		"f = list(1).Copy; x = f.target;",
		"s = signal(); s.language = \"changed\";",
		"s = signal(); s\[\"uuid\"] = \"fake\";",

		"x = 0; while(x < 65) { mem(tostring(x), x); x += 1; }",
		"broadcast(\"a\"); broadcast(\"b\"); broadcast(\"c\");",
		"signal(1457,30); signal(1457,30);",
		"break;", "x = source.vars;", "v=list(); v\[\"cycle\"]=v;", "sig=signal(); sig.content=sig;", "v=list(1); v.vars=2;", "for(;;) {}",
		"while(true) { def escape() { break; } escape(); }",
	)
	for(var/source in runtime_failures)
		var/datum/ntsl_parser/parser = new
		var/datum/ntsl_node/program = parser.parse(source)
		TEST_ASSERT(program, "Runtime failure case did not compile: [source]: [parser.error]")
		var/datum/ntsl_runtime/runtime = new
		runtime.variables = list("true" = TRUE)
		TEST_ASSERT(!runtime.execute_program(program), "Unsafe script was accepted: [source]")
		TEST_ASSERT(runtime.error, "Failure must provide an error: [source]")

	var/list/compile_failures = list(
		"x = ;", "x = (1;", "if(true) {", "x = \"unterminated;",
		"/* unterminated", "x = 1 @ 2;", "x = 1 2;",
		"def broken(a, a) {}", "x = f(1;", "}", "else {}",
	)
	var/nested = "1"
	for(var/i in 1 to 40)
		nested = "([nested])"
	compile_failures += "x = [nested];"
	for(var/source in compile_failures)
		var/datum/ntsl_parser/parser = new
		TEST_ASSERT_NULL(parser.parse(source), "Malformed script was accepted: [source]")
		TEST_ASSERT(parser.error, "Compile failure must explain the error: [source]")

	// Mutate every position of a real script. Broken input must terminate cleanly,
	// with a compile error or bounded execution, rather than a BYOND runtime.
	var/template = "def f(a) { return a+1; } x=f(3); while(x<5) { x+=1; }"
	for(var/position in 1 to length(template))
		for(var/replacement in list("\"", "(", "}", ";"))
			var/source = copytext(template, 1, position) + replacement + copytext(template, position + 1)
			var/datum/ntsl_parser/parser = new
			var/datum/ntsl_node/program = parser.parse(source)
			if(program)
				var/datum/ntsl_runtime/runtime = new
				runtime.execute_program(program)
			else
				TEST_ASSERT(parser.error, "Malformed input must return an error")

/// Exercise persistent closures and nested aliases across successful/failed packets.
/datum/unit_test/ntsl_callbacks

/datum/unit_test/ntsl_callbacks/Run()
	var/datum/ntsl_parser/parser = new
	var/datum/ntsl_node/program = parser.parse({"
		history = list("counts" = list(0));
		def factory() {
			count = 0;
			def next() { count += 1; return count; }
			return next;
		}
		next = factory();
		def process_signal(sig) {
			history\["counts"]\[1] += 1;
			mem("history", history);
			sig.content = tostring(next());
			if(sig.source == "fail") {
				broadcast(signal("queued"));
				while(true) {}
			}
			return sig;
		}
	"})
	TEST_ASSERT(program, parser.error)
	var/datum/ntsl_runtime/state = new
	state.variables = list("true" = TRUE)
	TEST_ASSERT(state.execute_program(program), state.error)
	for(var/i in 1 to 3)
		var/datum/ntsl_runtime/transaction = state.snapshot()
		TEST_ASSERT(!transaction.error, transaction.error)
		var/datum/ntsl_record/packet = transaction.builtin("signal", list("original", 1459, i == 3 ? "fail" : "ok"))
		var/datum/ntsl_record/result = transaction.invoke(transaction.get_variable("process_signal"), list(packet))
		if(i == 3)
			TEST_ASSERT(transaction.error, "A failed callback must stop at the work limit")
			var/list/old_history = state.memory["history"]
			var/list/counts = old_history["counts"]
			TEST_ASSERT_EQUAL(counts[1], 2, "Failed callback must not change committed nested memory")
			qdel(transaction)
		else
			TEST_ASSERT(!transaction.error, transaction.error)
			TEST_ASSERT_EQUAL(result.fields["content"], "[i]", "Closure must persist across transactions")
			var/list/old_history = state.variables["history"]
			var/list/counts = old_history["counts"]
			TEST_ASSERT_EQUAL(counts[1], i - 1, "Transaction must not mutate its source state")
			qdel(state)
			state = transaction
	qdel(state)

/// Verify mutations use the modern signal and virtualspeaker, and errors fail open.
/datum/unit_test/ntsl_telecomms

/datum/unit_test/ntsl_telecomms/Run()
	var/old_compile_window = GLOB.ntsl_compile_window
	var/old_compilations = GLOB.ntsl_compilations
	GLOB.ntsl_compile_window = 0
	ntsl_check()
	GLOB.ntsl_compile_window = old_compile_window
	GLOB.ntsl_compilations = old_compilations

/datum/unit_test/ntsl_telecomms/proc/ntsl_check()
	var/obj/machinery/telecomms/server/server = allocate(/obj/machinery/telecomms/server)
	var/obj/item/radio/radio = allocate(/obj/item/radio)
	var/mob/living/carbon/human/human = allocate(/mob/living/carbon/human/consistent)
	var/atom/movable/virtualspeaker/speaker = new(null, human, radio)
	var/datum/signal/subspace/vocal/signal = new(radio, FREQ_COMMON, speaker, /datum/language/common, "Hello", list(), list())
	signal.data["compression"] = 0
	var/datum/ntsl_parser/parser = new
	server.ntsl_program = parser.parse("$content = upper($content); $source = \"Test\"; $job = \"Engineer\"; $filters = vector($loud, \"forbidden\"); mem(\"counter\", 1);")
	server.ntsl_enabled = TRUE
	// Isolate this test from the global runtime budget.
	var/old_window = GLOB.ntsl_window
	var/old_executions = GLOB.ntsl_executions
	GLOB.ntsl_window = 0
	server.ntsl_process(signal)
	GLOB.ntsl_window = old_window
	GLOB.ntsl_executions = old_executions
	TEST_ASSERT_EQUAL(signal.data["message"], "HELLO", "")
	TEST_ASSERT_EQUAL(signal.virt.name, "Test", "")
	TEST_ASSERT_EQUAL(signal.virt.job, "Engineer", "")
	TEST_ASSERT_EQUAL(server.ntsl_memory["counter"], 1, "")
	TEST_ASSERT_NOTEQUAL(signal.virt, speaker, "Must not mutate another signal branch's speaker")
	var/list/spans = signal.data["spans"]
	TEST_ASSERT_EQUAL(length(spans), 1, "")
	TEST_ASSERT(SPAN_YELL in spans, "Only approved spans may be used")

	parser = new
	server.ntsl_program = parser.parse("$content = \"Changed\"; mem(\"counter\", 2); while(true) {}")
	old_window = GLOB.ntsl_window
	old_executions = GLOB.ntsl_executions
	GLOB.ntsl_window = 0
	server.ntsl_process(signal)
	GLOB.ntsl_window = old_window
	GLOB.ntsl_executions = old_executions
	TEST_ASSERT_EQUAL(signal.data["message"], "HELLO", "Failure must leave the transmission intact")
	TEST_ASSERT_EQUAL(server.ntsl_memory["counter"], 1, "Failure must roll back memory writes")
	TEST_ASSERT(!server.ntsl_enabled, "Failed scripts must disable themselves")

	// The current server's compiler must initialize and dispatch callback programs.
	server.ntsl_compile_after = 0
	TEST_ASSERT(server.ntsl_compile({"
		count = 0;
		def process_signal(sig) {
			count += 1;
			mem("counts", list(count));
			sig.content = upper(sig.content) + tostring(count);
			return sig;
		}
	"}, human), server.ntsl_error)
	TEST_ASSERT(server.ntsl_callback, "Compiler must detect callback scripts")
	TEST_ASSERT(!server.ntsl_enabled, "Successful compilation must require explicitly enabling execution")
	server.ntsl_enabled = TRUE
	for(var/i in 1 to 2)
		signal.data["message"] = "hello"
		old_window = GLOB.ntsl_window
		old_executions = GLOB.ntsl_executions
		GLOB.ntsl_window = 0
		server.ntsl_process(signal)
		GLOB.ntsl_window = old_window
		GLOB.ntsl_executions = old_executions
		TEST_ASSERT_EQUAL(signal.data["message"], "HELLO[i]", server.ntsl_error)
		var/list/counts = server.ntsl_memory["counts"]
		TEST_ASSERT_EQUAL(counts[1], i, "Callback state and nested memory must persist")
	var/datum/ntsl_runtime/installed_state = server.ntsl_state
	server.ntsl_compile_after = 0
	TEST_ASSERT(!server.ntsl_compile("def process_signal(sig) { return sig;", human), "Unclosed callback must not compile")
	TEST_ASSERT_EQUAL(server.ntsl_state, installed_state, "Failed compile must preserve installed state")
	TEST_ASSERT(server.ntsl_enabled, "Failed compile must preserve execution state")

	server.ntsl_compile_after = 0
	TEST_ASSERT(server.ntsl_compile("def process_signal(sig) { return null; }", human), server.ntsl_error)
	server.ntsl_enabled = TRUE
	old_window = GLOB.ntsl_window
	old_executions = GLOB.ntsl_executions
	GLOB.ntsl_window = 0
	server.ntsl_process(signal)
	GLOB.ntsl_window = old_window
	GLOB.ntsl_executions = old_executions
	TEST_ASSERT(signal.data["reject"], "Returning null must reject the packet")
	TEST_ASSERT(signal.data["done"], "A rejected packet must suppress the radio's fallback transmission")

/// Department traffic must never be silently retuned into the public tuning range.
/datum/unit_test/ntsl_security_frequency

/datum/unit_test/ntsl_security_frequency/Run()
	TEST_ASSERT_EQUAL(ntsl_frequency(FREQ_SCIENCE), FREQ_SCIENCE, "Preserve department channel isolation")
	TEST_ASSERT_EQUAL(ntsl_frequency(FREQ_COMMAND), FREQ_COMMAND, "Preserve command channel isolation")
	TEST_ASSERT_EQUAL(ntsl_frequency(FREQ_COMMON), FREQ_COMMON, "Preserve common channel")
	TEST_ASSERT_EQUAL(ntsl_frequency(145.9), FREQ_COMMON, "Normalize decimal notation")
	TEST_ASSERT_NOTEQUAL(ntsl_frequency(FREQ_SYNDICATE), FREQ_SYNDICATE, "Do not grant protected-channel transmission")
	TEST_ASSERT_EQUAL(ntsl_frequency(1458), 1459, "Respect the host's odd-frequency rule")
	TEST_ASSERT_EQUAL(ntsl_frequency(1351, remote = TRUE), MIN_FREQ, "Remote controls use the normal signaller band")

/// Invalid queued output must fail before state commit or native radio emission.
/datum/unit_test/ntsl_security_broadcast

/datum/unit_test/ntsl_security_broadcast/Run()
	var/old_compile_window = GLOB.ntsl_compile_window
	var/old_compilations = GLOB.ntsl_compilations
	GLOB.ntsl_compile_window = 0
	ntsl_check()
	GLOB.ntsl_compile_window = old_compile_window
	GLOB.ntsl_compilations = old_compilations

/datum/unit_test/ntsl_security_broadcast/proc/ntsl_check()
	var/obj/machinery/telecomms/server/server = allocate(/obj/machinery/telecomms/server)
	var/obj/item/radio/radio = allocate(/obj/item/radio)
	var/mob/living/carbon/human/human = allocate(/mob/living/carbon/human/consistent)
	var/atom/movable/virtualspeaker/speaker = new(null, human, radio)
	var/datum/signal/subspace/vocal/signal = new(radio, FREQ_COMMON, speaker, /datum/language/common, "original", list(), list())
	signal.data["compression"] = 0
	TEST_ASSERT(server.ntsl_compile({"
		def process_signal(sig) {
			bad = signal("reply");
			bad.content = list(1);
			broadcast(bad);
			mem("must_rollback", 1);
			return sig;
		}
	"}, human), server.ntsl_error)
	server.ntsl_enabled = TRUE
	var/old_window = GLOB.ntsl_window
	var/old_executions = GLOB.ntsl_executions
	GLOB.ntsl_window = 0
	var/uncaught_error
	try
		server.ntsl_process(signal)
	catch(var/exception/exception)
		uncaught_error = "[exception]"
	GLOB.ntsl_window = old_window
	GLOB.ntsl_executions = old_executions
	TEST_ASSERT_NULL(uncaught_error, "Untrusted output must not throw outside the transaction")
	TEST_ASSERT(!server.ntsl_enabled, "Invalid output must disable the script")
	TEST_ASSERT_NULL(server.ntsl_memory["must_rollback"], "Invalid output must not commit memory")
	TEST_ASSERT_EQUAL(signal.data["message"], "original", "Invalid output must preserve the incoming message")

/// Capture native output without transmitting to real round machinery.
/obj/machinery/telecomms/server/ntsl_security_fixture
	var/test_emissions = 0
	var/test_destroy_state = FALSE

/obj/machinery/telecomms/server/ntsl_security_fixture/ntsl_broadcast(datum/signal/subspace/vocal/incoming, list/arguments)
	test_emissions++
	if(test_destroy_state)
		QDEL_NULL(ntsl_state)

/obj/machinery/telecomms/server/ntsl_security_fixture/ntsl_remote_signal(list/arguments)
	test_emissions++

/// Adding machines must not multiply the shared output/compiler budgets.
/datum/unit_test/ntsl_security_budgets

/datum/unit_test/ntsl_security_budgets/Run()
	var/list/previous = list(GLOB.ntsl_compile_window, GLOB.ntsl_compilations, GLOB.ntsl_output_window, GLOB.ntsl_outputs, GLOB.ntsl_window, GLOB.ntsl_executions)
	GLOB.ntsl_compile_window = world.time + 10 SECONDS
	GLOB.ntsl_compilations = 0
	GLOB.ntsl_output_window = world.time + 10 SECONDS
	GLOB.ntsl_outputs = 0
	GLOB.ntsl_window = world.time + 10 SECONDS
	GLOB.ntsl_executions = 0
	ntsl_check()
	GLOB.ntsl_compile_window = previous[1]
	GLOB.ntsl_compilations = previous[2]
	GLOB.ntsl_output_window = previous[3]
	GLOB.ntsl_outputs = previous[4]
	GLOB.ntsl_window = previous[5]
	GLOB.ntsl_executions = previous[6]

/datum/unit_test/ntsl_security_budgets/proc/ntsl_check()
	var/mob/living/carbon/human/human = allocate(/mob/living/carbon/human/consistent)
	for(var/i in 1 to NTSL_MAX_COMPILATIONS_PER_SECOND)
		var/obj/machinery/telecomms/server/server = allocate(/obj/machinery/telecomms/server)
		TEST_ASSERT(server.ntsl_compile("def process_signal(sig) { return sig; }", human), server.ntsl_error)
	var/obj/machinery/telecomms/server/blocked = allocate(/obj/machinery/telecomms/server)
	TEST_ASSERT(!blocked.ntsl_compile("def process_signal(sig) { return sig; }", human), "Another machine must not bypass the shared compile limit")
	TEST_ASSERT_NULL(blocked.ntsl_program, "Rate-limited compilation must preserve installed state")

	var/obj/item/radio/radio = allocate(/obj/item/radio)
	var/total_emissions = 0
	for(var/i in 1 to NTSL_MAX_OUTPUTS_PER_SECOND)
		var/obj/machinery/telecomms/server/ntsl_security_fixture/server = allocate(/obj/machinery/telecomms/server/ntsl_security_fixture)
		var/atom/movable/virtualspeaker/speaker = new(null, human, radio)
		var/datum/signal/subspace/vocal/signal = new(radio, FREQ_SCIENCE, speaker, /datum/language/common, "original", list(), list())
		signal.data["compression"] = 0
		var/datum/ntsl_parser/parser = new
		server.ntsl_program = parser.parse("broadcast(\"one\"); broadcast(\"two\"); remote_signal(1457,30);")
		server.ntsl_enabled = TRUE
		server.ntsl_process(signal)
		total_emissions += server.test_emissions
		TEST_ASSERT_EQUAL(signal.frequency, FREQ_SCIENCE, "Scripts must not expose department messages on public frequencies")
	TEST_ASSERT_EQUAL(total_emissions, NTSL_MAX_OUTPUTS_PER_SECOND, "A machine farm must remain within the shared output budget")

/// Replacing script state during yielding radio delivery must not invalidate queued output.
/datum/unit_test/ntsl_security_output_lifetime

/datum/unit_test/ntsl_security_output_lifetime/Run()
	var/list/previous = list(GLOB.ntsl_output_window, GLOB.ntsl_outputs, GLOB.ntsl_window, GLOB.ntsl_executions)
	GLOB.ntsl_output_window = 0
	GLOB.ntsl_window = 0
	ntsl_check()
	GLOB.ntsl_output_window = previous[1]
	GLOB.ntsl_outputs = previous[2]
	GLOB.ntsl_window = previous[3]
	GLOB.ntsl_executions = previous[4]

/datum/unit_test/ntsl_security_output_lifetime/proc/ntsl_check()
	var/obj/machinery/telecomms/server/ntsl_security_fixture/server = allocate(/obj/machinery/telecomms/server/ntsl_security_fixture)
	var/obj/item/radio/radio = allocate(/obj/item/radio)
	var/mob/living/carbon/human/human = allocate(/mob/living/carbon/human/consistent)
	var/atom/movable/virtualspeaker/speaker = new(null, human, radio)
	var/datum/signal/subspace/vocal/signal = new(radio, FREQ_COMMON, speaker, /datum/language/common, "original", list(), list())
	signal.data["compression"] = 0
	var/datum/ntsl_parser/parser = new
	server.ntsl_program = parser.parse("broadcast(\"one\"); broadcast(\"two\"); remote_signal(1457,30);")
	server.ntsl_enabled = TRUE
	server.test_destroy_state = TRUE
	server.ntsl_process(signal)
	TEST_ASSERT_EQUAL(server.test_emissions, 3, "Queued primitive outputs must survive their runtime being destroyed")
