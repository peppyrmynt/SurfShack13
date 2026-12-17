/// Script values never expose game datums, typepaths or arbitrary BYOND procs.
/datum/ntsl_scope
	var/list/values = list()
	var/datum/ntsl_scope/parent

/datum/ntsl_scope/New(datum/ntsl_scope/parent)
	src.parent = parent

/datum/ntsl_record
	var/list/fields = list()
	var/list/readonly = list()

/datum/ntsl_record/New(list/fields, list/readonly)
	if(fields)
		src.fields = fields
	if(readonly)
		src.readonly = readonly

/datum/ntsl_callable
	var/datum/ntsl_node/definition
	var/datum/ntsl_scope/closure
	var/name
	var/target

/datum/ntsl_runtime
	var/list/variables = list()
	var/datum/ntsl_scope/global_scope
	var/datum/ntsl_scope/current_scope
	var/list/owned = list()
	var/list/memory = list()
	var/list/broadcasts = list()
	var/list/signals = list()
	var/error
	var/steps = 0
	var/depth = 0
	var/allocated = 0
	var/control = 0
	var/return_value
	var/loop_depth = 0
	var/initializing = FALSE

/// Break closure/scope cycles explicitly when replacing or discarding script state.
/datum/ntsl_runtime/Destroy()
	for(var/datum/value as anything in owned)
		if(istype(value, /datum/ntsl_scope))
			var/datum/ntsl_scope/scope = value
			scope.parent = null
			scope.values = null
		else if(istype(value, /datum/ntsl_callable))
			var/datum/ntsl_callable/function = value
			function.closure = null
			function.definition = null
			function.target = null
		else if(istype(value, /datum/ntsl_record))
			var/datum/ntsl_record/record = value
			record.fields = null
	owned = null
	variables = null
	global_scope = null
	current_scope = null
	memory = null
	broadcasts = null
	signals = null
	return ..()

/datum/ntsl_runtime/proc/track(datum/value)
	owned += value
	allocated += 8
	return value

/datum/ntsl_runtime/proc/fail(message)
	if(!error)
		error = message
	return null

/datum/ntsl_runtime/proc/consume_step()
	if(error)
		return FALSE
	if(++steps > NTSL_MAX_STEPS)
		fail("Instruction limit exceeded.")
		return FALSE
	return TRUE

/datum/ntsl_runtime/proc/checked(value)
	if(isnum(value) && !IS_FINITE(value))
		return fail("Non-finite numbers are unavailable.")
	if(istext(value))
		if(length(value) > NTSL_MAX_STRING)
			return fail("String limit exceeded.")
		allocated += length(value)
	else if(islist(value))
		if(length(value) > NTSL_MAX_VECTOR)
			return fail("List limit exceeded.")
		allocated += length(value)
	else if(!isnull(value) && !isnum(value) && !istype(value, /datum/ntsl_record) && !istype(value, /datum/ntsl_callable))
		return fail("Invalid script value.")
	if(allocated > NTSL_MAX_ALLOCATIONS)
		return fail("Allocation limit exceeded.")
	return value

/datum/ntsl_runtime/proc/ensure_scope()
	if(!global_scope)
		global_scope = track(new /datum/ntsl_scope)
		global_scope.values = variables
		current_scope = global_scope

/datum/ntsl_runtime/proc/get_variable(name)
	ensure_scope()
	var/datum/ntsl_scope/scope = current_scope
	while(scope)
		if(name in scope.values)
			return scope.values[name]
		scope = scope.parent
	if(name in list("vector", "at", "copy", "push_back", "remove", "cut", "swap", "insert", "pick", "length", "find", "lower", "upper", "substr", "replace", "repeat", "reverse", "proper", "explode", "implode", "tonum", "tostring", "sqrt", "abs", "floor", "ceil", "round", "clamp", "inrange", "rand", "min", "max", "sin", "cos", "asin", "acos", "log", "prob", "time", "timestamp", "mem", "clearmem", "broadcast", "signal", "remote_signal", "sleep"))
		var/datum/ntsl_callable/function = track(new /datum/ntsl_callable)
		function.name = name
		return function
	return fail("Undefined variable '[name]'.")

/datum/ntsl_runtime/proc/set_variable(name, value)
	checked(value)
	ensure_scope()
	var/datum/ntsl_scope/scope = current_scope
	while(scope)
		if(name in scope.values)
			scope.values[name] = value
			return value
		scope = scope.parent
	if(length(current_scope.values) >= NTSL_MAX_VARIABLES)
		return fail("Variable limit exceeded.")
	current_scope.values[name] = value
	return value

/datum/ntsl_runtime/proc/execute_program(datum/ntsl_node/program)
	ensure_scope()
	execute(program, FALSE)
	if(control == NTSL_BREAK || control == NTSL_CONTINUE)
		fail("Loop control used outside a loop.")
	return !error

/datum/ntsl_runtime/proc/execute(datum/ntsl_node/node, scoped = TRUE)
	if(!node || control || !consume_step())
		return
	if(++depth > NTSL_MAX_DEPTH)
		fail("Execution nesting limit exceeded.")
		depth--
		return
	switch(node.kind)
		if("block")
			var/datum/ntsl_scope/previous_scope = current_scope
			if(scoped)
				current_scope = track(new /datum/ntsl_scope(current_scope))
			// Hoist declarations in their lexical scope, including recursive functions.
			for(var/datum/ntsl_node/child as anything in node.children)
				if(child.kind != "def")
					continue
				if((child.value in current_scope.values) || length(current_scope.values) >= NTSL_MAX_VARIABLES)
					fail("Duplicate function or variable limit exceeded.")
					break
				var/datum/ntsl_callable/function = track(new /datum/ntsl_callable)
				function.definition = child
				function.closure = current_scope
				current_scope.values[child.value] = function
			for(var/datum/ntsl_node/child as anything in node.children)
				if(error || control)
					break
				execute(child)
			current_scope = previous_scope
		if("def")
			// The enclosing block already installed this declaration.
			depth--
			return
		if("if")
			if(evaluate(node.children[1]))
				execute(node.children[2])
			else
				execute(node.children[3])
		if("while", "for")
			var/datum/ntsl_scope/previous_scope = current_scope
			var/is_for = node.kind == "for"
			if(is_for)
				current_scope = track(new /datum/ntsl_scope(current_scope))
				evaluate(node.children[1])
			loop_depth++
			while(!error && consume_step() && evaluate(node.children[is_for ? 2 : 1]))
				execute(node.children[is_for ? 4 : 2])
				if(control == NTSL_RETURN)
					break
				if(control == NTSL_BREAK)
					control = 0
					break
				control = 0
				if(is_for)
					evaluate(node.children[3])
			loop_depth--
			current_scope = previous_scope
		if("return")
			return_value = evaluate(node.children[1])
			control = NTSL_RETURN
		if("break", "continue")
			if(!loop_depth)
				fail("Loop control used outside a loop.")
			else
				control = node.kind == "break" ? NTSL_BREAK : NTSL_CONTINUE
		else
			evaluate(node)
	depth--

/datum/ntsl_runtime/proc/evaluate(datum/ntsl_node/node)
	if(!node || !consume_step())
		return null
	if(++depth > NTSL_MAX_DEPTH)
		depth--
		return fail("Expression or recursion limit exceeded.")
	var/result
	switch(node.kind)
		if("literal")
			result = node.value
		if("variable")
			result = get_variable(node.value)
		if("member")
			result = get_member(evaluate(node.children[1]), node.value)
		if("index")
			result = get_index(evaluate(node.children[1]), evaluate(node.children[2]))
		if("list")
			var/list/output = list()
			for(var/datum/ntsl_node/entry as anything in node.children)
				var/key = evaluate(entry.children[1])
				if(entry.children[2])
					if(!istext(key))
						fail("Associative list keys must be text.")
						break
					put_index(output, key, evaluate(entry.children[2]))
				else
					output += list(key)
			result = output
		if("assign")
			var/datum/ntsl_node/target = node.children[1]
			var/object
			var/key
			if(target.kind != "variable")
				object = evaluate(target.children[1])
				key = target.kind == "member" ? target.value : evaluate(target.children[2])
			var/value = evaluate(node.children[2])
			if(node.value != "=")
				var/previous = target.kind == "variable" ? get_variable(target.value) : (target.kind == "member" ? get_member(object, key) : get_index(object, key))
				value = binary(copytext(node.value, 1, 2), previous, value)
			if(target.kind == "variable")
				result = set_variable(target.value, value)
			else
				result = put_index(object, key, value, target.kind == "member")
		if("unary")
			var/value = evaluate(node.children[1])
			if(node.value == "!")
				result = !value
			else if(!isnum(value))
				fail("Unary arithmetic requires a number.")
			else
				switch(node.value)
					if("-")
						result = -value
					if("+")
						result = value
					if("~")
						result = ~value
		if("binary")
			var/left = evaluate(node.children[1])
			if(node.value == "&&")
				result = left && evaluate(node.children[2])
			else if(node.value == "||")
				result = left || evaluate(node.children[2])
			else
				result = binary(node.value, left, evaluate(node.children[2]))
		if("call")
			var/datum/ntsl_callable/function = evaluate(node.children[1])
			var/list/arguments = list()
			for(var/i in 2 to length(node.children))
				arguments += list(evaluate(node.children[i]))
			if(!error)
				result = invoke(function, arguments)
	depth--
	return checked(result)

/datum/ntsl_runtime/proc/invoke(datum/ntsl_callable/function, list/arguments)
	if(!istype(function))
		return fail("Value is not callable.")
	if(!consume_step())
		return null
	if(function.definition)
		var/datum/ntsl_scope/previous_scope = current_scope
		current_scope = track(new /datum/ntsl_scope(function.closure))
		var/list/parameters = function.definition.children[2]
		for(var/i in 1 to length(parameters))
			current_scope.values[parameters[i]] = i <= length(arguments) ? arguments[i] : null
		var/previous_loop_depth = loop_depth
		var/previous_control = control
		var/previous_return = return_value
		loop_depth = 0
		control = 0
		return_value = null
		execute(function.definition.children[1], FALSE)
		var/result = return_value
		loop_depth = previous_loop_depth
		control = previous_control
		return_value = previous_return
		current_scope = previous_scope
		return result
	if(function.target)
		return list_method(function.target, function.name, arguments)
	return builtin(function.name, arguments)

/datum/ntsl_runtime/proc/binary(operator, left, right)
	if(islist(left))
		var/list/output
		switch(operator)
			if("+")
				output = left + right
			if("-")
				output = left - right
			if("&")
				output = left & right
			if("|")
				output = left | right
			if("`")
				output = left ^ right
		if(output)
			return checked(output)
	if(istext(left) && istext(right))
		switch(operator)
			if("<")
				return left < right
			if(">")
				return left > right
			if("<=")
				return left <= right
			if(">=")
				return left >= right
	switch(operator)
		if("==")
			return left == right
		if("!=")
			return left != right
		if("+")
			if((istext(left) || istext(right)) && !islist(left) && !islist(right))
				return "[left][right]"
	if(!isnum(left) || !isnum(right))
		return fail("Operator '[operator]' requires numbers.")
	switch(operator)
		if("+")
			return left + right
		if("-")
			return left - right
		if("*")
			return left * right
		if("/", "%")
			if(!right || (operator == "%" && !round(right)))
				return fail("Division by zero.")
			return operator == "/" ? left / right : left % right
		if("^")
			if(abs(right) > 32 || abs(left) > 1000000 || (left < 0 && round(right) != right) || (!left && right < 0))
				return fail("Exponent out of range.")
			return left ** right
		if("&")
			return left & right
		if("|")
			return left | right
		if("`")
			return left ^ right
		if("<")
			return left < right
		if(">")
			return left > right
		if("<=")
			return left <= right
		if(">=")
			return left >= right
	return fail("Unknown operator.")

/// No call(), vars access, paths, game datums, sleeping or unbounded native operations.
/datum/ntsl_runtime/proc/builtin(name, list/arguments)
	var/a = length(arguments) >= 1 ? arguments[1] : null
	var/b = length(arguments) >= 2 ? arguments[2] : null
	var/c = length(arguments) >= 3 ? arguments[3] : null
	switch(name)
		if("vector")
			return checked(arguments.Copy())
		if("length")
			return (islist(a) || istext(a)) ? length(a) : 0
		if("tostring")
			if(!isnull(a) && !isnum(a) && !istext(a))
				return fail("Cannot stringify objects or lists.")
			return "[a]"
		if("tonum")
			if(!isnull(a) && !istext(a) && !isnum(a))
				return fail("tonum() requires text or a number.")
			return istext(a) ? text2num(a) : a
		if("time")
			return world.timeofday
		if("timestamp")
			return time2text(world.timeofday, "hh:mm:ss")
		if("mem")
			if(!istext(a) || length(a) > 64)
				return fail("Memory address must be text of at most 64 bytes.")
			if(length(arguments) < 2)
				return memory[a]
			if(isnull(b))
				memory -= a
				return TRUE
			if(!(a in memory) && length(memory) >= NTSL_MAX_MEMORY)
				return fail("Memory limit exceeded.")
			memory[a] = clone_value(b)
			return b
		if("clearmem")
			memory.Cut()
			return TRUE
		if("broadcast")
			if(initializing)
				return fail("Broadcasts belong inside process_signal().")
			if(length(broadcasts) >= 2)
				return fail("At most two broadcasts are allowed per execution.")
			if(istype(a, /datum/ntsl_record))
				var/datum/ntsl_record/record = a
				arguments = list(record.fields["content"], record.fields["freq"], record.fields["source"], record.fields["job"], record.fields["filters"], record.fields["say"], record.fields["ask"], record.fields["yell"], record.fields["exclaim"])
			else if(!istext(a))
				return fail("broadcast() requires a signal record or text.")
			broadcasts += list(clone_value(arguments))
			return TRUE
		if("signal", "remote_signal")
			// Preserve the old numeric signal(freq, code) API alongside Monkestation's constructor.
			if(name == "remote_signal" || (isnum(a) && isnum(b)))
				if(initializing || length(signals) || !isnum(a) || !isnum(b))
					return fail("At most one numeric remote signal is allowed per execution.")
				signals += list(list(a, b))
				return TRUE
			if(!isnull(a) && !istext(a))
				return fail("Signal content must be text.")
			var/list/fields = list("content" = a || "", "freq" = isnull(b) ? 1459 : b, "source" = isnull(c) ? "Telecommunications" : c, "job" = length(arguments) >= 4 ? arguments[4] : "Server", "filters" = length(arguments) >= 5 ? arguments[5] : list(), "pass" = TRUE, "say" = "says", "ask" = "asks", "yell" = "yells", "exclaim" = "exclaims", "language" = "Galactic Common", "sector" = list(), "uuid" = "")
			return track(new /datum/ntsl_record(fields, list("language", "sector", "uuid")))
		if("sleep")
			return fail("sleep() is unavailable in synchronous telecomms scripts.")
		if("find")
			if(islist(a))
				var/list/vector = a
				return vector.Find(b)
		if("rand")
			if(!length(arguments))
				return rand()
	if(name in list("lower", "upper", "substr", "find", "replace", "repeat", "reverse", "explode", "proper"))
		if(!istext(a))
			return fail("[name]() requires text.")
		// Native helpers must consume CPU budget too; AST steps alone cannot bound them.
		steps += length(a)
		if(!consume_step())
			return null
		switch(name)
			if("lower")
				return LOWER_TEXT(a)
			if("upper")
				return uppertext(a)
			if("proper")
				return uppertext(copytext_char(a, 1, 2)) + LOWER_TEXT(copytext_char(a, 2))
			if("substr")
				if(!isnum(b) || (!isnull(c) && !isnum(c)))
					return fail("substr() requires numeric indices.")
				return copytext(a, clamp(round(b), 1, length(a) + 1), isnull(c) ? 0 : clamp(round(c), 0, length(a) + 1))
			if("find", "replace", "explode")
				if(!istext(b) || !length(b))
					return fail("[name]() requires a nonempty text delimiter.")
				if(name == "find")
					return findtext(a, b)
				if(name == "explode")
					return checked(splittext(a, b))
				if(!istext(c) || length(a) * max(1, length(c)) > NTSL_MAX_STRING)
					return fail("Replacement could exceed the string limit.")
				return replacetext(a, b, c)
			if("repeat")
				if(!isnum(b) || b < 0 || b > NTSL_MAX_STRING || length(a) * b > NTSL_MAX_STRING)
					return fail("Repeat size out of range.")
				steps += length(a) * round(b)
				if(!consume_step() || !length(a))
					return ""
				var/result = ""
				for(var/i in 1 to round(b))
					result += a
				return result
			if("reverse")
				var/result = ""
				for(var/i = length_char(a); i >= 1; i--)
					result += copytext_char(a, i, i + 1)
				return result
	if(name in list("at", "copy", "push_back", "remove", "cut", "swap", "insert", "implode", "pick"))
		if(name == "pick" && !islist(a))
			return length(arguments) ? pick(arguments) : null
		if(!islist(a))
			return fail("[name]() requires a vector.")
		var/list/vector = a
		switch(name)
			if("pick")
				return length(vector) ? pick(vector) : null
			if("copy")
				if(isnull(b))
					b = 1
				if(isnull(c))
					c = 0
				if(!isnum(b) || !isnum(c) || b != round(b) || c != round(c) || b < 1 || b > length(vector) + 1 || (c && (c < b || c > length(vector) + 1)))
					return fail("Invalid copy range.")
				return vector.Copy(b, c)
			if("implode")
				if(!istext(b) || length(b) * length(vector) > NTSL_MAX_STRING)
					return fail("Invalid join delimiter.")
				var/result = ""
				var/first_entry = TRUE
				for(var/entry in vector)
					if(length(result) + length("[entry]") + length(b) > NTSL_MAX_STRING)
						return fail("Joined string too long.")
					result += (first_entry ? "" : b) + "[entry]"
					first_entry = FALSE
				return result
			if("push_back", "remove")
				for(var/i in 2 to length(arguments))
					var/value = arguments[i]
					if(would_cycle(vector, value))
						return fail("Cyclic list insertion.")
					if(name == "remove")
						vector.Remove(value)
					else
						if(length(vector) >= NTSL_MAX_VECTOR)
							return fail("Vector limit exceeded.")
						vector += list(value)
				return checked(vector)
		if(!isnum(b) || b != round(b) || b < 1 || b > length(vector) + (name == "insert"))
			return fail("Vector index out of range.")
		switch(name)
			if("at")
				if(length(arguments) >= 3)
					return put_index(vector, b, c)
				return vector[b]
			if("cut")
				if(!isnull(c) && (!isnum(c) || c != round(c) || (c && (c < b || c > length(vector) + 1))))
					return fail("Invalid cut range.")
				vector.Cut(b, c || 0)
				return vector
			if("insert")
				if(length(vector) >= NTSL_MAX_VECTOR || would_cycle(vector, c))
					return fail("Vector limit exceeded or nested vector supplied.")
				vector.Insert(b, c)
				return checked(vector)
			if("swap")
				if(!isnum(c) || c != round(c) || c < 1 || c > length(vector))
					return fail("Vector index out of range.")
				vector.Swap(b, c)
				return vector
	if(name in list("sqrt", "abs", "floor", "ceil", "round", "clamp", "inrange", "rand", "min", "max", "sin", "cos", "asin", "acos", "log", "prob"))
		for(var/value in arguments)
			if(!isnum(value))
				return fail("[name]() requires numbers.")
		if(!length(arguments))
			return fail("[name]() requires an argument.")
		switch(name)
			if("abs")
				return abs(a)
			if("floor")
				return round(a)
			if("ceil")
				return -round(-a)
			if("round")
				return round(a + 0.5)
			if("sqrt", "log")
				if(a < 0 || (name == "log" && a == 0))
					return fail("Math domain error.")
				return name == "sqrt" ? sqrt(a) : log(a)
			if("sin")
				return sin(a)
			if("cos")
				return cos(a)
			if("asin", "acos")
				if(a < -1 || a > 1)
					return fail("Math domain error.")
				return name == "asin" ? arcsin(a) : arccos(a)
			if("min")
				return min(arglist(arguments))
			if("max")
				return max(arglist(arguments))
			if("rand")
				return isnull(b) ? rand(0, a) : rand(a, b)
			if("prob")
				return prob(clamp(a, 0, 100))
			if("clamp", "inrange")
				if(isnull(b))
					b = -1
				if(isnull(c))
					c = 1
				if(b > c)
					return fail("Expected value, lower bound and upper bound.")
				return name == "clamp" ? clamp(a, b, c) : (a >= b && a <= c)
	return fail("Unknown function '[name]'.")

/// Only these script-owned types have properties. No vars/type/proc reflection exists.
/datum/ntsl_runtime/proc/get_member(object, key)
	if(istype(object, /datum/ntsl_record))
		var/datum/ntsl_record/record = object
		if(key in record.fields)
			return record.fields[key]
	if(islist(object))
		if(key == "len")
			return length(object)
		if(key in list("Add", "Copy", "Cut", "Find", "Insert", "Join", "Remove", "Swap"))
			var/datum/ntsl_callable/function = track(new /datum/ntsl_callable)
			function.name = key
			function.target = object
			return function
	if(istext(object) && key == "len")
		return length(object)
	return fail("Unknown property '[key]'.")

/datum/ntsl_runtime/proc/get_index(object, key)
	if(islist(object))
		var/list/vector = object
		if(istext(key))
			return vector[key]
		if(isnum(key) && key == round(key) && key >= 1 && key <= length(vector))
			return vector[key]
	if(istext(object) && isnum(key) && key == round(key) && key >= 1 && key <= length_char(object))
		return copytext_char(object, key, key + 1)
	return fail("List index out of range.")

/datum/ntsl_runtime/proc/put_index(object, key, value, member = FALSE)
	checked(value)
	if(error || would_cycle(object, value))
		return fail("Cyclic list or record assignment.")
	if(istype(object, /datum/ntsl_record))
		var/datum/ntsl_record/record = object
		if(!(key in record.fields) || (key in record.readonly))
			return fail("Unknown or read-only signal property '[key]'.")
		record.fields[key] = value
		return value
	if(islist(object))
		var/list/vector = object
		if(member)
			if(key != "len" || !isnum(value) || value != round(value) || value < 0 || value > NTSL_MAX_VECTOR)
				return fail("Invalid list length.")
			vector.len = value
			return value
		if(istext(key))
			if(length(key) > 64 || (!(key in vector) && length(vector) >= NTSL_MAX_VECTOR))
				return fail("List key or size limit exceeded.")
		else if(!isnum(key) || key != round(key) || key < 1 || key > length(vector))
			return fail("List index out of range.")
		vector[key] = value
		checked(vector)
		return value
	return fail("Assignment requires a list or signal record.")

/// Lists/records cannot contain themselves, even indirectly. Closures are private
/// and may reference scopes; those cycles are cloned with a memo and explicitly freed.
/datum/ntsl_runtime/proc/would_cycle(container, value, list/seen = list(), nesting = 0)
	if(!consume_step() || nesting > NTSL_MAX_DEPTH)
		fail("Data nesting limit exceeded.")
		return TRUE
	if(container == value)
		return TRUE
	if(!islist(value) && !istype(value, /datum/ntsl_record))
		return FALSE
	if(seen[value])
		return FALSE
	seen[value] = TRUE
	var/list/entries
	if(islist(value))
		entries = value
	else
		var/datum/ntsl_record/record = value
		entries = record.fields
	for(var/i in 1 to length(entries))
		var/key = entries[i]
		if(would_cycle(container, key, seen, nesting + 1))
			return TRUE
		if(istext(key) && would_cycle(container, entries[key], seen, nesting + 1))
			return TRUE
	return FALSE

/// Snapshot the reachable graph, preserving aliases and lexical closures, before
/// processing a packet. Failed callbacks discard this entire transaction.
/datum/ntsl_runtime/proc/snapshot()
	ensure_scope()
	var/datum/ntsl_runtime/copy = new
	var/list/memo = list()
	copy.global_scope = copy.clone_value(global_scope, memo)
	copy.variables = copy.global_scope?.values || list()
	copy.current_scope = copy.global_scope
	copy.memory = copy.clone_value(memory, memo)
	return copy

/datum/ntsl_runtime/proc/clone_value(value, list/memo = list(), nesting = 0)
	if(!consume_step() || nesting > NTSL_MAX_DEPTH)
		return fail("State nesting or work limit exceeded.")
	if(isnull(value) || isnum(value) || istext(value))
		return checked(value)
	if(memo[value])
		return memo[value]
	if(islist(value))
		var/list/original = value
		if(length(original) > NTSL_MAX_VECTOR && original != memory)
			return fail("List limit exceeded.")
		var/list/copy = original.Copy()
		memo[value] = copy
		for(var/i in 1 to length(original))
			var/key = original[i]
			copy[i] = clone_value(key, memo, nesting + 1)
			if(istext(key))
				copy[key] = clone_value(original[key], memo, nesting + 1)
		return copy
	if(istype(value, /datum/ntsl_scope))
		var/datum/ntsl_scope/original = value
		var/datum/ntsl_scope/copy = track(new /datum/ntsl_scope)
		memo[value] = copy
		copy.parent = clone_value(original.parent, memo, nesting + 1)
		// Variable maps have their own bound, separate from user lists.
		if(length(original.values) > NTSL_MAX_VARIABLES)
			return fail("Variable limit exceeded.")
		copy.values = list()
		memo[original.values] = copy.values
		for(var/key in original.values)
			copy.values[key] = clone_value(original.values[key], memo, nesting + 1)
		return copy
	if(istype(value, /datum/ntsl_callable))
		var/datum/ntsl_callable/original = value
		var/datum/ntsl_callable/copy = track(new /datum/ntsl_callable)
		memo[value] = copy
		copy.definition = original.definition
		copy.name = original.name
		copy.closure = clone_value(original.closure, memo, nesting + 1)
		copy.target = clone_value(original.target, memo, nesting + 1)
		return copy
	if(istype(value, /datum/ntsl_record))
		var/datum/ntsl_record/original = value
		var/datum/ntsl_record/copy = track(new /datum/ntsl_record)
		memo[value] = copy
		copy.fields = clone_value(original.fields, memo, nesting + 1)
		copy.readonly = original.readonly.Copy()
		return copy
	return fail("Invalid stored script value.")

/datum/ntsl_runtime/proc/list_method(list/vector, name, list/arguments)
	var/a = length(arguments) >= 1 ? arguments[1] : null
	var/b = length(arguments) >= 2 ? arguments[2] : null
	var/c = length(arguments) >= 3 ? arguments[3] : null
	steps += length(vector)
	if(!consume_step())
		return null
	switch(name)
		if("Add", "Insert")
			var/start = name == "Insert" ? a : length(vector) + 1
			if(name == "Insert" && start == 0)
				start = length(vector) + 1
			if(!isnum(start) || start != round(start) || start < 1 || start > length(vector) + 1)
				return fail("Invalid insertion index.")
			for(var/i = (name == "Insert" ? 2 : 1); i <= length(arguments); i++)
				var/value = arguments[i]
				if(length(vector) >= NTSL_MAX_VECTOR || would_cycle(vector, value))
					return fail("List size limit or cyclic insertion.")
				vector.Insert(start++, value)
			return vector
		if("Remove")
			for(var/value in arguments)
				vector.Remove(value)
			return vector
		if("Copy", "Cut")
			if(isnull(a))
				a = 1
			if(isnull(b))
				b = 0
			if(!isnum(a) || !isnum(b) || a != round(a) || b != round(b) || a < 1 || a > length(vector) + 1 || (b && (b < a || b > length(vector) + 1)))
				return fail("Invalid list range.")
			if(name == "Copy")
				return vector.Copy(a, b)
			vector.Cut(a, b)
			return vector
		if("Find")
			if((!isnull(b) && (!isnum(b) || b != round(b) || b < 1 || b > length(vector) + 1)) || (!isnull(c) && (!isnum(c) || c != round(c) || c < 0 || c > length(vector) + 1)))
				return fail("Invalid search range.")
			return vector.Find(a, b || 1, c || 0)
		if("Join")
			var/list/selected = list_method(vector, "Copy", list(b, c))
			if(error)
				return null
			return builtin("implode", list(selected, isnull(a) ? "" : a))
		if("Swap")
			if(!isnum(a) || !isnum(b) || a != round(a) || b != round(b) || a < 1 || b < 1 || a > length(vector) || b > length(vector))
				return fail("Invalid swap indices.")
			vector.Swap(a, b)
			return vector
	return fail("Unknown list method.")
