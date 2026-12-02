/// Admin-triggered restoration of the old Jungle Fever antagonist.
/datum/antagonist/monkey
	name = "Infected Monkey"
	job_rank = "Monkey"
	roundend_category = "monkeys"
	antagpanel_category = "Monkey"
	show_to_ghosts = TRUE
	count_against_dynamic_roll_chance = FALSE
	suicide_cry = "EEK OOP!!"
	stinger_sound = 'sound/music/antag/monkey.ogg'
	/// Only new infections count; repeatedly biting the same infected victim does not inflate this.
	var/infections_spread = 0

/datum/antagonist/monkey/can_be_owned(datum/mind/new_owner)
	var/mob/living/carbon/human/body = new_owner.current
	return ..() && istype(body) && body.stat != DEAD && !HAS_TRAIT(body, TRAIT_NO_TRANSFORM) && !body.transformation_timer

/datum/antagonist/monkey/on_gain()
	var/mob/living/carbon/human/body = owner.current
	var/datum/disease/transformation/jungle_fever/infection = locate() in body.diseases
	if(!infection)
		infection = new
		if(!body.ForceContractDisease(infection, make_copy = FALSE, del_on_fail = TRUE))
			owner.remove_antag_datum(type)
			return
	infection.update_stage(infection.max_stages)
	infection.do_disease_transformation(body)
	forge_objectives()
	return ..()

/datum/antagonist/monkey/forge_objectives()
	var/datum/objective/monkey/spread/spread = new
	spread.owner = owner
	objectives += spread
	var/datum/objective/monkey/escape = new
	escape.owner = owner
	objectives += escape

/datum/antagonist/monkey/greet()
	. = ..()
	to_chat(owner, span_boldannounce("You are an infected monkey! Bite the crew to spread Jungle Fever and help your fellow infected monkeys."))
	to_chat(owner, span_notice("With an empty hand, left-click a living target in combat mode to bite. Remove your mask first. Thick suits can stop bites. You can still use tools and crawl through vents while wearing equipment."))
	owner.announce_objectives()

/datum/antagonist/monkey/apply_innate_effects(mob/living/mob_override)
	. = ..()
	var/mob/living/body = mob_override || owner.current
	body.add_traits(list(TRAIT_ADVANCEDTOOLUSER, TRAIT_LITERATE, TRAIT_VENTCRAWLER_ALWAYS), JUNGLE_FEVER_TRAIT)

/datum/antagonist/monkey/remove_innate_effects(mob/living/mob_override)
	. = ..()
	var/mob/living/body = mob_override || owner.current
	body.remove_traits(list(TRAIT_ADVANCEDTOOLUSER, TRAIT_LITERATE, TRAIT_VENTCRAWLER_ALWAYS), JUNGLE_FEVER_TRAIT)

/datum/antagonist/monkey/on_removal()
	var/mob/living/body = owner.current
	. = ..()
	var/datum/disease/transformation/jungle_fever/infection = locate() in body?.diseases
	if(infection)
		qdel(infection)

/datum/antagonist/monkey/alpha
	name = "Alpha Monkey"
	show_name_in_check_antagonists = TRUE

/datum/antagonist/monkey/alpha/greet()
	. = ..()
	to_chat(owner, span_boldannounce("You are the Alpha Monkey, the origin of this outbreak! Lead your fellow infected monkeys and spread Jungle Fever throughout the station."))

/datum/objective/monkey
	explanation_text = "Ensure at least one living infected monkey escapes to Central Command!"
	martyr_compatible = TRUE
	reward_for_completion = FALSE

/datum/objective/monkey/check_completion()
	for(var/mob/living/carbon/human/monkey in GLOB.alive_mob_list)
		if(!ismonkey(monkey) || monkey.stat == DEAD)
			continue
		if((locate(/datum/disease/transformation/jungle_fever) in monkey.diseases) && monkey.onCentCom())
			return TRUE
	return FALSE

/datum/objective/monkey/spread
	explanation_text = "Spread Jungle Fever throughout the station by biting and infecting other people!"

/datum/objective/monkey/spread/check_completion()
	var/datum/antagonist/monkey/infector = owner?.has_antag_datum(/datum/antagonist/monkey)
	return infector?.infections_spread > 0
