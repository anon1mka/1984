/// Used for all kinds of weather, ex. lavaland ash storms.
SUBSYSTEM_DEF(weather)
	name = "Weather"
	ss_flags = SS_BACKGROUND
	dependencies = list(
		/datum/controller/subsystem/mapping,
	)
	wait = 1 SECONDS
	runlevels = RUNLEVEL_GAME

	var/list/processing = list()
	var/list/eligible_zlevels = list()
	var/list/next_hit_by_zlevel = list() //Used by barometers to know when the next storm is coming
	/// Shared screen-space weather holders: z level -> alist(plane -> /obj/effect/abstract/weather_holder/z_level)
	var/alist/z_particles = alist()
	/// All live cleanables on the map. Populated by /obj/effect/decal/cleanable/Initialize, pruned on Destroy.
	/// Cleaning weathers iterate this list and progressively wash away decals in their impacted areas.
	var/list/obj/effect/decal/cleanable/cleanable_list = list()

/datum/controller/subsystem/weather/get_metrics()
	. = ..()
	var/list/custom_data = list()
	custom_data["processing"] = length(processing)
	.["custom"] = custom_data

/datum/controller/subsystem/weather/fire()
	// process active weather
	for(var/V in processing)
		var/datum/weather/our_event = V
		if(istype(our_event, /datum/weather/particle))
			var/datum/weather/particle/particle_event = our_event
			particle_event.process_particles()
		if(our_event.aesthetic || our_event.stage != MAIN_STAGE)
			continue
		our_event.fire()
		our_event.handle_weather_process()
		if(our_event.self_fire)
			continue
		for(var/mob/living/act_on as anything in GLOB.mob_living_list)
			if(our_event.can_weather_act(act_on))
				our_event.weather_act(act_on)

	// Progressive cleanable removal for active cleaning weathers
	if(length(cleanable_list))
		var/list/datum/weather/cleaning_weathers = null
		for(var/datum/weather/W in processing)
			if(W.cleaning && W.stage == MAIN_STAGE)
				LAZYADD(cleaning_weathers, W)

		if(cleaning_weathers)
			for(var/obj/effect/decal/cleanable/cleanable as anything in cleanable_list)
				if(QDELETED(cleanable))
					cleanable_list -= cleanable
					continue
				if(cleanable.cleaning_animation || !cleanable.washable_by_rain)
					continue
				var/turf/cleanable_turf = get_turf(cleanable)
				if(!cleanable_turf)
					continue

				for(var/datum/weather/W in cleaning_weathers)
					if(!(cleanable_turf.z in W.impacted_z_levels))
						continue
					if(!(get_area(cleanable_turf) in W.impacted_areas))
						continue
					if(prob(W.clean_chance))
						cleanable.fade_and_disappear()
					break

	// start random weather on relevant levels
	for(var/z in eligible_zlevels)

	// start random weather on relevant levels
	for(var/z in eligible_zlevels)
		var/possible_weather = eligible_zlevels[z]
		var/datum/weather/weather = pickweight(possible_weather)
		eligible_zlevels -= z
		if(run_weather(weather, list(text2num(z))))
			var/randTime = rand(weather.weather_cooldown_lower, weather.weather_cooldown_upper)
			addtimer(CALLBACK(src, PROC_REF(make_eligible), z, possible_weather), randTime + initial(weather.weather_duration_upper), TIMER_UNIQUE) //Around 5-10 minutes between weathers
			next_hit_by_zlevel["[z]"] = world.time + randTime + initial(weather.telegraph_duration)

/datum/controller/subsystem/weather/Initialize()
	for(var/V in subtypesof(/datum/weather))
		var/datum/weather/W = V
		var/probability = initial(W.probability)
		var/target_trait = initial(W.target_trait)

		// any weather with a probability set may occur at random
		if(probability)
			for(var/z in levels_by_trait(target_trait))
				LAZYINITLIST(eligible_zlevels["[z]"])
				eligible_zlevels["[z]"][W] = probability
	generate_holders(1, world.maxz)
	return SS_INIT_SUCCESS

/// Creates an empty per-z holder map for every existing z level.
/datum/controller/subsystem/weather/proc/generate_holders(z_min, z_max)
	if(z_max < z_min)
		return
	for(var/z_level in z_min to z_max)
		if(isnull(z_particles[z_level]))
			z_particles[z_level] = alist()

/// Registers weather holders under one shared screen-space container per (z, plane).
/datum/controller/subsystem/weather/proc/add_weather_objects(list/obj/effect/abstract/weather_holder/new_objects, z_level)
	var/alist/holders_by_plane = z_particles[z_level]
	if(isnull(holders_by_plane))
		// A z level created after SSweather.Initialize() has no slot yet.
		holders_by_plane = alist()
		z_particles[z_level] = holders_by_plane

	for(var/obj/effect/abstract/weather_holder/new_object as anything in new_objects)
		var/obj/effect/abstract/weather_holder/z_level/holder = holders_by_plane[new_object.plane]
		if(isnull(holder))
			holder = new()
			holder.plane = new_object.plane
			holders_by_plane[new_object.plane] = holder
		holder.vis_contents += new_object

/// Detaches weather holders from the shared container for this z level.
/datum/controller/subsystem/weather/proc/remove_weather_objects(list/old_objects, z_level)
	var/alist/holders_by_plane = z_particles[z_level]
	if(isnull(holders_by_plane))
		return
	for(var/plane in holders_by_plane)
		var/obj/effect/abstract/weather_holder/z_level/holder = holders_by_plane[plane]
		holder.vis_contents -= old_objects

/datum/controller/subsystem/weather/proc/run_weather(datum/weather/weather_datum_type, z_levels)
	if(istext(weather_datum_type))
		for(var/V in subtypesof(/datum/weather))
			var/datum/weather/W = V
			if(initial(W.name) == weather_datum_type)
				weather_datum_type = V
				break
	if(!ispath(weather_datum_type, /datum/weather))
		CRASH("run_weather called with invalid weather_datum_type: [weather_datum_type || "null"]")

	if(isnull(z_levels))
		z_levels = levels_by_trait(initial(weather_datum_type.target_trait))
	else if(isnum(z_levels))
		z_levels = list(z_levels)
	else if(!islist(z_levels))
		CRASH("run_weather called with invalid z_levels: [z_levels || "null"]")

	var/datum/weather/W = new weather_datum_type(z_levels)
	return W.telegraph()

/datum/controller/subsystem/weather/proc/make_eligible(z, possible_weather)
	eligible_zlevels[z] = possible_weather
	next_hit_by_zlevel["[z]"] = null

/datum/controller/subsystem/weather/proc/get_weather(z, area_path)
	var/datum/weather/A
	for(var/V in processing)
		var/datum/weather/W = V
		if((z in W.impacted_z_levels) && W.area_type == area_path)
			A = W
			break
	return A

