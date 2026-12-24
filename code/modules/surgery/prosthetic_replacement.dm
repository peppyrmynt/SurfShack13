/datum/surgery/prosthetic_replacement
	name = "Prosthetic replacement"
	surgery_flags = NONE
	requires_bodypart_type = NONE
	possible_locs = list(
		BODY_ZONE_R_ARM,
		BODY_ZONE_L_ARM,
		BODY_ZONE_L_LEG,
		BODY_ZONE_R_LEG,
		BODY_ZONE_HEAD,
	)
	steps = list(
		/datum/surgery_step/incise,
		/datum/surgery_step/retract_skin,
		/datum/surgery_step/clamp_bleeders,
		/datum/surgery_step/add_prosthetic,
	)

/datum/surgery/prosthetic_replacement/can_start(mob/user, mob/living/carbon/target)
	if(!..())
		return FALSE
	if(!iscarbon(target))
		return FALSE
	var/mob/living/carbon/carbon_target = target
	if(!carbon_target.get_bodypart(user.zone_selected)) //can only start if limb is missing
		return TRUE
	return FALSE



/datum/surgery_step/add_prosthetic
	name = "add prosthetic"
	implements = list(
		/obj/item/bodypart = 100,
		/obj/item/borg/apparatus/organ_storage = 100,
		/obj/item/chainsaw = 100,
		/obj/item/melee/synthetic_arm_blade = 100,
		/obj/item/food/pizzaslice = 100, // /tg/station allows pizza slices as arbitrary arm prosthetics.
	)
	time = 32
	var/organ_rejection_dam = 0

/datum/surgery_step/add_prosthetic/preop(mob/user, mob/living/carbon/target, target_zone, obj/item/tool, datum/surgery/surgery)
	if(istype(tool, /obj/item/borg/apparatus/organ_storage))
		if(!tool.contents.len)
			to_chat(user, span_warning("There is nothing inside [tool]!"))
			return SURGERY_STEP_FAIL
		var/obj/item/organ_storage_contents = tool.contents[1]
		if(!isbodypart(organ_storage_contents))
			to_chat(user, span_warning("[organ_storage_contents] cannot be attached!"))
			return SURGERY_STEP_FAIL
		tool = organ_storage_contents
	if(isbodypart(tool))
		var/obj/item/bodypart/bodypart_to_attach = tool
		if(IS_ORGANIC_LIMB(bodypart_to_attach))
			organ_rejection_dam = 10
			if(ishuman(target))
				var/mob/living/carbon/human/human_target = target
				var/obj/item/bodypart/chest/target_chest = human_target.get_bodypart(BODY_ZONE_CHEST)
				if((!(bodypart_to_attach.bodyshape & target_chest.acceptable_bodyshape)) && (!(bodypart_to_attach.bodytype & target_chest.acceptable_bodytype)))
					to_chat(user, span_warning("[bodypart_to_attach] doesn't match the patient's morphology."))
					return SURGERY_STEP_FAIL
				if(bodypart_to_attach.check_for_frankenstein(target))
					organ_rejection_dam = 30

			if(!bodypart_to_attach.can_attach_limb(target))
				target.balloon_alert(user, "that doesn't go on the [target.parse_zone_with_bodypart(target_zone)]!")
				return SURGERY_STEP_FAIL

		if(target_zone == bodypart_to_attach.body_zone) //so we can't replace a leg with an arm, or a human arm with a monkey arm.
			display_results(
				user,
				target,
				span_notice("You begin to replace [target]'s [target.parse_zone_with_bodypart(target_zone)] with [tool]..."),
				span_notice("[user] begins to replace [target]'s [target.parse_zone_with_bodypart(target_zone)] with [tool]."),
				span_notice("[user] begins to replace [target]'s [target.parse_zone_with_bodypart(target_zone)]."),
			)
		else
			to_chat(user, span_warning("[tool] isn't the right type for [target.parse_zone_with_bodypart(target_zone)]."))
			return SURGERY_STEP_FAIL
	else if(target_zone == BODY_ZONE_L_ARM || target_zone == BODY_ZONE_R_ARM || (istype(tool, /obj/item/food/pizzaslice) && (target_zone in list(BODY_ZONE_L_LEG, BODY_ZONE_R_LEG))))
		display_results(
			user,
			target,
			span_notice("You begin to attach [tool] onto [target]..."),
			span_notice("[user] begins to attach [tool] onto [target]'s [target.parse_zone_with_bodypart(target_zone)]."),
			span_notice("[user] begins to attach something onto [target]'s [target.parse_zone_with_bodypart(target_zone)]."),
		)
	else
		to_chat(user, span_warning("[tool] must be installed onto an arm."))
		return SURGERY_STEP_FAIL

/datum/surgery_step/add_prosthetic/success(mob/user, mob/living/carbon/target, target_zone, obj/item/tool, datum/surgery/surgery, default_display_results = FALSE)
	. = ..()
	if(istype(tool, /obj/item/borg/apparatus/organ_storage))
		tool.icon_state = initial(tool.icon_state)
		tool.desc = initial(tool.desc)
		tool.cut_overlays()
		tool = tool.contents[1]
	if(isbodypart(tool) && user.temporarilyRemoveItemFromInventory(tool))
		var/obj/item/bodypart/bodypart_to_attach = tool
		bodypart_to_attach.try_attach_limb(target)
		if(bodypart_to_attach.check_for_frankenstein(target))
			bodypart_to_attach.bodypart_flags |= BODYPART_IMPLANTED
		if(organ_rejection_dam)
			target.adjustToxLoss(organ_rejection_dam)
		display_results(
			user,
			target,
			span_notice("You succeed in replacing [target]'s [target.parse_zone_with_bodypart(target_zone)]."),
			span_notice("[user] successfully replaces [target]'s [target.parse_zone_with_bodypart(target_zone)] with [tool]!"),
			span_notice("[user] successfully replaces [target]'s [target.parse_zone_with_bodypart(target_zone)]!"),
		)
		display_pain(target, "You feel synthetic sensation wash from your [target.parse_zone_with_bodypart(target_zone)], which you can feel again!", TRUE)
		return
	else
		var/obj/item/bodypart/bodypart_to_attach = target.newBodyPart(target_zone, FALSE, FALSE)
		bodypart_to_attach.try_attach_limb(target)
		bodypart_to_attach.bodypart_flags |= BODYPART_PSEUDOPART | BODYPART_IMPLANTED
		user.visible_message(span_notice("[user] finishes attaching [tool]!"), span_notice("You attach [tool]."))
		display_results(
			user,
			target,
			span_notice("You attach [tool]."),
			span_notice("[user] finishes attaching [tool]!"),
			span_notice("[user] finishes the attachment procedure!"),
		)
		display_pain(target, "You feel a strange sensation from your new [target.parse_zone_with_bodypart(target_zone)].", TRUE)
		if(istype(tool, /obj/item/food/pizzaslice))
			if(!user.temporarilyRemoveItemFromInventory(tool))
				qdel(bodypart_to_attach)
				return
			if(target_zone == BODY_ZONE_L_LEG || target_zone == BODY_ZONE_R_LEG)
				tool.forceMove(bodypart_to_attach) // The slice is stored in the leg until the limb comes off.
			bodypart_to_attach.AddComponent(/datum/component/pizza_prosthetic_limb, tool)
			if(target_zone == BODY_ZONE_L_ARM || target_zone == BODY_ZONE_R_ARM)
				target_zone == BODY_ZONE_R_ARM ? target.put_in_r_hand(tool) : target.put_in_l_hand(tool)
			return
		if(istype(tool, /obj/item/chainsaw))
			qdel(tool)
			var/obj/item/chainsaw/mounted_chainsaw/new_arm = new(target)
			target_zone == BODY_ZONE_R_ARM ? target.put_in_r_hand(new_arm) : target.put_in_l_hand(new_arm)
			return
		else if(istype(tool, /obj/item/melee/synthetic_arm_blade))
			qdel(tool)
			var/obj/item/melee/arm_blade/new_arm = new(target,TRUE,TRUE)
			target_zone == BODY_ZONE_R_ARM ? target.put_in_r_hand(new_arm) : target.put_in_l_hand(new_arm)
			return
	return ..() //if for some reason we fail everything we'll print out some text okay?


/// Keeps a pizza slice as a weak, yellow prosthetic limb and returns that same slice when removed.
/datum/component/pizza_prosthetic_limb
	dupe_mode = COMPONENT_DUPE_UNIQUE
	var/obj/item/pizza_limb
	var/initial_item_flags
	var/initial_interaction_flags
	var/brute_damage_taken = 0
	var/step_count = 0

/datum/component/pizza_prosthetic_limb/Initialize(obj/item/pizza)
	if(!isbodypart(parent) || !istype(pizza, /obj/item/food/pizzaslice))
		return COMPONENT_INCOMPATIBLE
	var/obj/item/bodypart/limb = parent
	if(!(limb.body_zone in list(BODY_ZONE_L_ARM, BODY_ZONE_R_ARM, BODY_ZONE_L_LEG, BODY_ZONE_R_LEG)) || !limb.owner)
		return COMPONENT_INCOMPATIBLE
	pizza_limb = pizza
	limb.name = "[pizza.name] ([limb.name])"
	initial_item_flags = pizza.item_flags
	initial_interaction_flags = pizza.interaction_flags_item
	if(limb.body_zone in list(BODY_ZONE_L_ARM, BODY_ZONE_R_ARM))
		pizza_limb.item_flags |= HAND_ITEM | ABSTRACT
		pizza_limb.interaction_flags_item &= ~INTERACT_ITEM_ATTACK_HAND_PICKUP
		ADD_TRAIT(pizza_limb, TRAIT_NODROP, "pizza prosthetic limb")
	limb.add_color_override("#F2C94C", 100) // golden cheese yellow
	limb.speed_modifier = 2
	limb.owner.update_bodypart_speed_modifier()
	limb.owner.update_body_parts()
	RegisterSignal(limb, COMSIG_BODYPART_REMOVED, PROC_REF(on_limb_removed))
	RegisterSignal(limb.owner, COMSIG_CARBON_LIMB_DAMAGED, PROC_REF(on_limb_damaged))
	if(limb.body_zone in list(BODY_ZONE_L_LEG, BODY_ZONE_R_LEG))
		RegisterSignal(limb.owner, COMSIG_MOVE_INTENT_TOGGLED, PROC_REF(on_move_intent_toggled))
		RegisterSignal(limb.owner, COMSIG_HUMAN_EQUIPPING_ITEM, PROC_REF(on_equip))
		RegisterSignal(limb.owner, COMSIG_MOVABLE_MOVED, PROC_REF(on_step))
		if(ishuman(limb.owner))
			var/mob/living/carbon/human/human_owner = limb.owner
			if(human_owner.shoes)
				human_owner.dropItemToGround(human_owner.shoes, force = TRUE)
		if(limb.owner.move_intent != MOVE_INTENT_WALK)
			limb.owner.toggle_move_intent()
	RegisterSignal(pizza_limb, COMSIG_QDELETING, PROC_REF(on_pizza_deleted))
	RegisterSignal(pizza_limb, COMSIG_MOVABLE_MOVED, PROC_REF(on_pizza_moved))

/datum/component/pizza_prosthetic_limb/UnregisterFromParent()
	var/obj/item/bodypart/limb = parent
	if(limb.owner)
		UnregisterSignal(limb.owner, COMSIG_CARBON_LIMB_DAMAGED)
		if(limb.body_zone in list(BODY_ZONE_L_LEG, BODY_ZONE_R_LEG))
			UnregisterSignal(limb.owner, list(COMSIG_MOVE_INTENT_TOGGLED, COMSIG_HUMAN_EQUIPPING_ITEM, COMSIG_MOVABLE_MOVED))
	UnregisterSignal(limb, COMSIG_BODYPART_REMOVED)
	if(pizza_limb && !QDELING(pizza_limb))
		UnregisterSignal(pizza_limb, list(COMSIG_QDELETING, COMSIG_MOVABLE_MOVED))
		REMOVE_TRAIT(pizza_limb, TRAIT_NODROP, "pizza prosthetic limb")
		pizza_limb.item_flags = initial_item_flags
		pizza_limb.interaction_flags_item = initial_interaction_flags

/// Shoes cannot be worn over pizza legs.
/datum/component/pizza_prosthetic_limb/proc/on_equip(mob/living/carbon/human/source, obj/item/equip_target, slot)
	SIGNAL_HANDLER
	if(slot == ITEM_SLOT_FEET)
		return COMPONENT_BLOCK_EQUIP

/// Play the pizza material's footstep sound while walking.
/datum/component/pizza_prosthetic_limb/proc/on_step(mob/living/carbon/source, atom/oldloc, direction, forced, list/old_locs, momentum_change)
	SIGNAL_HANDLER
	if(forced || !momentum_change || SHOULD_DISABLE_FOOTSTEPS(source) || source.moving_diagonally == SECOND_DIAG_STEP)
		return
	if(source.move_intent != MOVE_INTENT_WALK || source.body_position == LYING_DOWN || source.buckled || source.throwing)
		return
	if(source.movement_type & (VENTCRAWLING | FLYING) || HAS_TRAIT(source, TRAIT_IMMOBILIZED) || CHECK_MOVE_LOOP_FLAGS(source, MOVEMENT_LOOP_OUTSIDE_CONTROL))
		return
	var/turf/open/turf = get_turf(source)
	if(!istype(turf) || !turf.footstep)
		return
	// Only one pizza leg plays the sound when both are attached.
	var/obj/item/bodypart/left_leg = source.get_bodypart(BODY_ZONE_L_LEG)
	if(left_leg != parent && left_leg?.GetComponent(/datum/component/pizza_prosthetic_limb))
		return
	step_count++
	if(step_count % 2)
		return
	playsound(source, 'sound/effects/meatslap.ogg', 50, FALSE, falloff_distance = 1)

/// Pizza legs cannot support running.
/datum/component/pizza_prosthetic_limb/proc/on_move_intent_toggled(mob/living/source)
	SIGNAL_HANDLER
	if(source.move_intent != MOVE_INTENT_WALK)
		source.toggle_move_intent()

/datum/component/pizza_prosthetic_limb/proc/on_limb_damaged(mob/living/carbon/source, obj/item/bodypart/damaged_limb, brute_damage, burn_damage)
	SIGNAL_HANDLER
	if(damaged_limb != parent || brute_damage <= 0)
		return
	brute_damage_taken += brute_damage
	if(brute_damage_taken < 5)
		return
	damaged_limb.dismember(dam_type = BRUTE, silent = FALSE)
	return COMPONENT_PREVENT_LIMB_DAMAGE

/datum/component/pizza_prosthetic_limb/proc/on_limb_removed(obj/item/bodypart/source, mob/living/carbon/old_owner)
	SIGNAL_HANDLER
	UnregisterSignal(old_owner, COMSIG_CARBON_LIMB_DAMAGED)
	if(source.body_zone in list(BODY_ZONE_L_LEG, BODY_ZONE_R_LEG))
		UnregisterSignal(old_owner, list(COMSIG_MOVE_INTENT_TOGGLED, COMSIG_HUMAN_EQUIPPING_ITEM, COMSIG_MOVABLE_MOVED))
	if(!pizza_limb || QDELING(pizza_limb))
		return
	UnregisterSignal(pizza_limb, COMSIG_MOVABLE_MOVED)
	REMOVE_TRAIT(pizza_limb, TRAIT_NODROP, "pizza prosthetic limb")
	pizza_limb.item_flags = initial_item_flags
	pizza_limb.interaction_flags_item = initial_interaction_flags
	pizza_limb.forceMove(old_owner.drop_location())

/datum/component/pizza_prosthetic_limb/proc/on_pizza_deleted(obj/item/source)
	SIGNAL_HANDLER
	if(!QDELING(parent))
		qdel(parent)

/datum/component/pizza_prosthetic_limb/proc/on_pizza_moved(obj/item/source, atom/old_loc, atom/new_loc)
	SIGNAL_HANDLER
	var/obj/item/bodypart/limb = parent
	var/atom/expected_location = (limb.body_zone in list(BODY_ZONE_L_ARM, BODY_ZONE_R_ARM)) ? limb.owner : limb
	if(expected_location == new_loc)
		return
	qdel(limb)


/// Pizza slices can be pushed into an empty socket just like peg limbs.
/obj/item/food/pizzaslice/attack(mob/living/target, mob/living/user, params)
	if(!ishuman(target))
		return ..()
	var/mob/living/carbon/human/human_target = target
	var/target_zone = check_zone(user.zone_selected)
	if(!(target_zone in list(BODY_ZONE_L_ARM, BODY_ZONE_R_ARM, BODY_ZONE_L_LEG, BODY_ZONE_R_LEG)))
		return ..()
	if(human_target.get_bodypart(target_zone))
		return ..()
	var/obj/item/bodypart/pizza_limb = human_target.newBodyPart(target_zone, FALSE, FALSE)
	if(!pizza_limb)
		return
	if(!pizza_limb.can_attach_limb(human_target))
		to_chat(user, span_warning("[human_target] rejects [src]."))
		qdel(pizza_limb)
		return
	if(!user.temporarilyRemoveItemFromInventory(src))
		qdel(pizza_limb)
		return
	if(!pizza_limb.try_attach_limb(human_target))
		to_chat(user, span_warning("[human_target] rejects [src]."))
		forceMove(human_target.drop_location())
		qdel(pizza_limb)
		return
	pizza_limb.bodypart_flags |= BODYPART_PSEUDOPART | BODYPART_IMPLANTED
	if(target_zone == BODY_ZONE_L_LEG || target_zone == BODY_ZONE_R_LEG)
		forceMove(pizza_limb)
	pizza_limb.AddComponent(/datum/component/pizza_prosthetic_limb, src)
	if(target_zone == BODY_ZONE_L_ARM || target_zone == BODY_ZONE_R_ARM)
		target_zone == BODY_ZONE_R_ARM ? human_target.put_in_r_hand(src) : human_target.put_in_l_hand(src)
	if(human_target == user)
		user.visible_message(span_warning("[user] jams [src] into [user.p_their()] empty socket!"), span_notice("You push [src] into your empty socket."))
	else
		human_target.visible_message(span_warning("[user] jams [src] into [human_target]'s empty socket!"), span_notice("[user] pushes [src] into your empty socket."))
	return
