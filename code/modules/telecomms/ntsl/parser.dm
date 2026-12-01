/**
 * Nanotrasen Scripting Language, originally removed by tgstation/tgstation#12105.
 * This parser retains its syntax, but never creates paths or references to game objects.
 * Source, tokens, nesting and parser work are bounded before executing player code.
 */
/datum/ntsl_token
	var/value
	var/kind
	var/line

/datum/ntsl_token/New(kind, value, line)
	src.kind = kind
	src.value = value
	src.line = line

/datum/ntsl_node
	var/kind
	var/value
	var/list/children = list()

/datum/ntsl_node/New(kind, value, list/children)
	src.kind = kind
	src.value = value
	if(children)
		src.children = children

/datum/ntsl_parser
	var/list/datum/ntsl_token/tokens = list()
	var/index = 1
	var/error
	var/work = 0
	var/depth = 0

/datum/ntsl_parser/proc/fail(message)
	if(!error)
		var/datum/ntsl_token/token = peek()
		error = "Line [token?.line || 1]: [message]"
	return null

/datum/ntsl_parser/proc/peek()
	return tokens[min(index, length(tokens))]

/datum/ntsl_parser/proc/take()
	work++
	if(work > NTSL_MAX_TOKENS * 8)
		fail("Parser work limit exceeded.")
	var/datum/ntsl_token/token = peek()
	index++
	return token

/datum/ntsl_parser/proc/at(value)
	var/datum/ntsl_token/token = peek()
	return token?.kind != "literal" && token?.value == value && (value != "EOF" || token.kind == "eof")

/datum/ntsl_parser/proc/expect(value)
	if(!at(value))
		return fail("Expected '[value]'.")
	take()
	return TRUE

/datum/ntsl_parser/proc/is_letter(character)
	var/ascii = text2ascii(character)
	return (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122) || character == "_" || character == "$"

/datum/ntsl_parser/proc/digit_character(character)
	var/ascii = text2ascii(character)
	return ascii >= 48 && ascii <= 57

/datum/ntsl_parser/proc/scan(source)
	if(!istext(source) || length(source) > NTSL_MAX_SOURCE)
		error = "Source must be text of at most [NTSL_MAX_SOURCE] bytes."
		return FALSE
	var/line = 1
	var/position = 1
	while(position <= length(source))
		if(length(tokens) >= NTSL_MAX_TOKENS)
			error = "Too many tokens."
			return FALSE
		var/character = copytext(source, position, position + 1)
		var/pair = copytext(source, position, position + 2)
		if(character == "\n")
			line++
		if(character in list(" ", "\t", ascii2text(13), "\n"))
			position++
			continue
		if(pair == "//")
			while(position <= length(source) && copytext(source, position, position + 1) != "\n")
				position++
			continue
		if(pair == "/*")
			position += 2
			var/closed = FALSE
			while(position <= length(source))
				if(copytext(source, position, position + 2) == "*/")
					position += 2
					closed = TRUE
					break
				if(copytext(source, position, position + 1) == "\n")
					line++
				position++
			if(!closed)
				error = "Line [line]: Unterminated comment."
				return FALSE
			continue
		if(character == "\"" || character == "'")
			var/delimiter = character
			var/value = ""
			var/closed = FALSE
			position++
			while(position <= length(source))
				character = copytext(source, position, ++position)
				if(character == delimiter)
					closed = TRUE
					break
				if(character == "\n")
					break
				if(character == "\\")
					character = copytext(source, position, ++position)
					if(character == "n")
						character = "\n"
				value += character
			if(!closed || length(value) > NTSL_MAX_STRING)
				error = "Line [line]: Unterminated or oversized string."
				return FALSE
			tokens += new /datum/ntsl_token("literal", value, line)
			continue
		if(is_letter(character))
			var/start = position++
			while(position <= length(source))
				character = copytext(source, position, position + 1)
				if(!is_letter(character) && !digit_character(character))
					break
				position++
			tokens += new /datum/ntsl_token("word", copytext(source, start, position), line)
			continue
		if(digit_character(character))
			var/start = position++
			var/decimal = FALSE
			while(position <= length(source))
				character = copytext(source, position, position + 1)
				if(character == "." && !decimal)
					decimal = TRUE
				else if(!digit_character(character))
					break
				position++
			tokens += new /datum/ntsl_token("literal", text2num(copytext(source, start, position)), line)
			continue
		if(pair in list("==", "!=", "<=", ">=", "&&", "||", "+=", "-=", "*=", "/=", "%=", "^=", "&=", "|=", "`="))
			tokens += new /datum/ntsl_token("symbol", pair, line)
			position += 2
			continue
		if(character in list("(", ")", "{", "}", "\[", "]", ".", ";", ",", "=", "+", "-", "*", "/", "%", "^", "&", "|", "`", "!", "~", "<", ">"))
			tokens += new /datum/ntsl_token("symbol", character, line)
			position++
			continue
		error = "Line [line]: Unexpected character '[character]'."
		return FALSE
	tokens += new /datum/ntsl_token("eof", "EOF", line)
	return TRUE

/datum/ntsl_parser/proc/parse(source)
	if(!scan(source))
		return null
	var/datum/ntsl_node/program = new("block")
	while(!at("EOF") && !error)
		var/datum/ntsl_node/statement = statement()
		if(statement)
			program.children += statement
	return error ? null : program

/datum/ntsl_parser/proc/parse_block()
	if(++depth > NTSL_MAX_DEPTH)
		return fail("Block nesting limit exceeded.")
	if(!expect("{"))
		return null
	var/datum/ntsl_node/block = new("block")
	while(!at("}") && !at("EOF") && !error)
		var/datum/ntsl_node/statement = statement()
		if(statement)
			block.children += statement
	expect("}")
	depth--
	return block

/datum/ntsl_parser/proc/statement()
	if(at(";"))
		take()
		return null
	var/datum/ntsl_token/token = peek()
	if(token.kind == "word")
		switch(token.value)
			if("if")
				take()
				return conditional()
			if("while")
				take()
				expect("(")
				var/datum/ntsl_node/condition = expression()
				expect(")")
				return new /datum/ntsl_node("while", null, list(condition, parse_block()))
			if("for")
				take()
				expect("(")
				var/datum/ntsl_node/start = at(";") ? null : expression()
				expect(";")
				var/datum/ntsl_node/condition = at(";") ? new /datum/ntsl_node("literal", TRUE) : expression()
				expect(";")
				var/datum/ntsl_node/increment = at(")") ? null : expression()
				expect(")")
				return new /datum/ntsl_node("for", null, list(start, condition, increment, parse_block()))
			if("def")
				take()
				var/datum/ntsl_token/name = take()
				if(name.kind != "word" || reserved(name.value))
					return fail("Expected function name.")
				expect("(")
				var/list/parameters = list()
				while(!at(")") && !error)
					var/datum/ntsl_token/parameter = take()
					if(parameter.kind != "word" || reserved(parameter.value) || (parameter.value in parameters) || length(parameters) >= NTSL_MAX_VECTOR)
						return fail("Invalid or duplicate function parameter.")
					parameters += parameter.value
					if(!at(")"))
						expect(",")
				expect(")")
				var/datum/ntsl_node/function = new("def", name.value, list(parse_block()))
				function.children += list(parameters)
				return function
			if("return")
				take()
				var/datum/ntsl_node/value = at(";") ? null : expression()
				expect(";")
				return new /datum/ntsl_node("return", null, list(value))
			if("break", "continue")
				take()
				expect(";")
				return new /datum/ntsl_node(token.value)
	var/datum/ntsl_node/value = expression()
	expect(";")
	return value

/datum/ntsl_parser/proc/reserved(name)
	return name in list("if", "else", "elseif", "while", "for", "def", "return", "break", "continue")

/datum/ntsl_parser/proc/conditional()
	if(++depth > NTSL_MAX_DEPTH)
		return fail("Conditional nesting limit exceeded.")
	expect("(")
	var/datum/ntsl_node/condition = expression()
	expect(")")
	var/datum/ntsl_node/body = parse_block()
	var/datum/ntsl_node/alternative
	if(at("elseif"))
		take()
		alternative = conditional()
	else if(at("else"))
		take()
		if(at("if"))
			take()
			alternative = conditional()
		else
			alternative = parse_block()
	depth--
	return new /datum/ntsl_node("if", null, list(condition, body, alternative))

/datum/ntsl_parser/proc/precedence(operator)
	switch(operator)
		if("=", "+=", "-=", "*=", "/=", "%=", "^=", "&=", "|=", "`=")
			return 1
		if("||")
			return 2
		if("&&")
			return 3
		if("|", "&", "`")
			return 4
		if("==", "!=")
			return 5
		if("<", ">", "<=", ">=")
			return 6
		if("+", "-")
			return 7
		if("*", "/", "%")
			return 8
		if("^")
			return 9
	return 0

/datum/ntsl_parser/proc/expression(minimum = 1)
	if(error)
		return null
	if(++depth > NTSL_MAX_DEPTH)
		return fail("Expression nesting limit exceeded.")
	var/datum/ntsl_token/token = take()
	var/datum/ntsl_node/left
	if(token.kind == "literal")
		left = new("literal", token.value)
	else if(token.value in list("!", "~", "-", "+"))
		left = new("unary", token.value, list(expression(10)))
	else if(token.value == "(")
		left = expression()
		expect(")")
	else if(token.value == "list" && at("("))
		left = list_expression()
	else if(token.kind == "word" && !reserved(token.value))
		left = new("variable", token.value)
	else
		return fail("Expected a value.")
	while(!error)
		if(at("("))
			left = call_expression(left)
			continue
		if(at("."))
			take()
			var/datum/ntsl_token/member = take()
			if(member.kind != "word")
				return fail("Expected property name.")
			left = new /datum/ntsl_node("member", member.value, list(left))
			continue
		if(at("\["))
			take()
			left = new /datum/ntsl_node("index", null, list(left, expression()))
			expect("]")
			continue
		var/datum/ntsl_token/operator = peek()
		var/priority = operator.kind == "symbol" ? precedence(operator.value) : 0
		if(priority < minimum)
			break
		take()
		if(priority == 1 && !(left.kind in list("variable", "member", "index")))
			return fail("Invalid assignment target.")
		left = new /datum/ntsl_node(priority == 1 ? "assign" : "binary", operator.value, list(left, expression(priority == 1 ? priority : priority + 1)))
	depth--
	return left

/datum/ntsl_parser/proc/call_expression(datum/ntsl_node/call_target)
	if(++depth > NTSL_MAX_DEPTH)
		return fail("Function nesting limit exceeded.")
	expect("(")
	var/datum/ntsl_node/invocation = new("call", null, list(call_target))
	while(!at(")") && !error)
		if(length(invocation.children) > NTSL_MAX_VECTOR)
			return fail("Too many arguments.")
		invocation.children += expression()
		if(!at(")"))
			expect(",")
	expect(")")
	depth--
	return invocation

/// list(1, 2, "key" = value), with numeric indexing and string associations.
/datum/ntsl_parser/proc/list_expression()
	expect("(")
	var/datum/ntsl_node/result = new("list")
	while(!at(")") && !error)
		if(length(result.children) >= NTSL_MAX_VECTOR)
			return fail("Too many list entries.")
		var/datum/ntsl_node/key = expression(2)
		var/datum/ntsl_node/value
		if(at("="))
			take()
			value = expression()
		result.children += new /datum/ntsl_node("entry", null, list(key, value))
		if(!at(")"))
			expect(",")
	expect(")")
	return result
