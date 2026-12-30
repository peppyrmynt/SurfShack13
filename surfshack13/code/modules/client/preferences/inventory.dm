/datum/preferences/proc/load_inventory(ckey)
	if(!ckey || ckey == "mockclient" || !SSdbcore.IsConnected())
		return
	var/datum/db_query/query_gear = SSdbcore.NewQuery(
		"SELECT item_id,amount FROM [format_table_name("metacoin_item_purchases")] WHERE ckey = :ckey",
		list("ckey" = ckey)
	)
	if(!query_gear.Execute())
		qdel(query_gear)
		return
	while(query_gear.NextRow())
		var/key = query_gear.item[1]
		inventory += text2path(key)
	qdel(query_gear)

/datum/preferences/proc/load_metacoins(ckey)
	if(!ckey || ckey == "mockclient" || !SSdbcore.IsConnected())
		metacoins = 100
		return
	var/datum/db_query/query_get_metacoins = SSdbcore.NewQuery(
		"SELECT metacoins FROM [format_table_name("player")] WHERE ckey = :ckey",
		list("ckey" = ckey)
	)
	// Preserve the existing wallet cache when a refresh fails, rather than
	// reporting a fictional zero balance. SQL may return a number or a string.
	if(query_get_metacoins?.warn_execute() && query_get_metacoins.NextRow())
		var/mc_count = text2num("[query_get_metacoins.item[1]]")
		if(isnum(mc_count))
			metacoins = mc_count
	qdel(query_get_metacoins)

/datum/preferences/proc/adjust_metacoins(ckey, amount, reason = null, announces = TRUE, respects_roundcap = FALSE)
	if(!ckey || ckey == "mockclient" || !SSdbcore.IsConnected())
		return FALSE

	if(!max_round_coins && respects_roundcap)
		to_chat(parent, "You've hit the Doubloon limit for this shift, please try again next shift.")
		return

	if(respects_roundcap)
		if(max_round_coins <= amount)
			amount = max_round_coins
		max_round_coins -= amount

	amount = round(amount, 1) //make sure whole number
	var/previous_coins = metacoins
	metacoins += amount //store the updated doubloons in a variable, but not the actual game-to-game storage mechanism (load_metacoins() pulls from database)

	logger.Log(LOG_CATEGORY_ECONOMY, "[parent]'s doubloons were changed by [amount] Reason: [reason]", list("currency_left" = metacoins, "reason" = reason, "previous_coins" = previous_coins ))

	//SQL query - updates the doubloons in the database (this is where the storage actually happens)
	var/datum/db_query/query_inc_metacoins = SSdbcore.NewQuery(
		"UPDATE [format_table_name("player")] SET metacoins = metacoins + :amount WHERE ckey = :ckey",
		list("amount" = amount, "ckey" = ckey)
	)
	if(!query_inc_metacoins.warn_execute())
		qdel(query_inc_metacoins)
		return FALSE
	qdel(query_inc_metacoins)

	//Output to chat
	if(announces)
		if(reason)
			to_chat(parent, span_dabloon("[abs(amount)] Doubloons have been [amount >= 0 ? "deposited to" : "withdrawn from"] your account! Reason: [reason]"))
		else
			to_chat(parent, span_dabloon("[abs(amount)] Doubloons have been [amount >= 0 ? "deposited to" : "withdrawn from"] your account!"))
	return TRUE

/datum/preferences/proc/has_coins(amount)
	if(amount > metacoins)
		return FALSE
	return TRUE
