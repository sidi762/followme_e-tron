# Moves the car somewhere else at once. A destination is a hash with lat, lon and
# heading in degrees, so any source of places can use it. Multiplayer pilots are
# the first. alt, if given, is the height in metres of whoever is there: it finds
# the right road where one runs above another or through a tunnel.
var Teleport = {
	state: "idle", # "travelling" until the scenery has loaded, then "arrived" or "failed"
	origin: nil, # where the last trip started

	# Why the car has to stay, or nil.
	obstacle: func {
		if (me.state == "travelling") return "travelling";
		if (getprop("/sim/freeze/replay-state")) return "replay";
		if (swapUnderWay() or getprop("/sim/followme/swap/in-service")) return "swap";
		if (getprop("/services/service-truck/connect")) return "cable";
		return nil;
	},

	go: func(place) {
		if (me.obstacle() != nil) return 0;
		var here = geo.aircraft_position();
		me.origin = {lat: here.lat(), lon: here.lon(), alt: here.alt(), heading: getprop("/orientation/heading-deg")};
		me.place = place;
		if (autospeed.active) autospeed.stopAutoSpeed();
		if (autoCrashActive.getBoolValue()) autopilot.stopAutoPilot();
		brakeController.releaseBrake();
		brakeController.enableHandBrake();
		me.state = "travelling";
		me._leveled = 0;
		me._started = systime();
		repositionCar(place.lat, place.lon, place.heading);
		me._timer.start();
		return 1;
	},
	goBack: func { return me.origin != nil and me.go(me.origin); },

	# FlightGear keeps the FDM waiting until the scenery under the car is there.
	_update: func {
		var there = getprop("/sim/sceneryloaded") and getprop("/sim/signals/fdm-initialized");
		if (!there) {
			if (systime() - me._started > 120) me._finish("failed");
			return;
		}
		var place = me.place;
		if (!me._leveled and contains(place, "alt")) {
			me._leveled = 1;
			var ground = geo.elevation(place.lat, place.lon, place.alt + 2);
			if (ground != nil and math.abs(geo.aircraft_position().alt() - ground) > 2) {
				repositionCar(place.lat, place.lon, place.heading, ground + 0.5);
				return;
			}
		}
		me._finish("arrived");
	},
	_finish: func(state) {
		me._timer.stop();
		me.state = state;
	},

	# Pilots FlightGear has within range, with their distance and bearing from here.
	pilots: func {
		var here = geo.aircraft_position();
		var found = [];
		if (!contains(multiplayer.model, "list")) return found;
		foreach (var entry; multiplayer.model.list) {
			var node = entry.node;
			var lat = node.getValue("position/latitude-deg");
			var lon = node.getValue("position/longitude-deg");
			if (!node.getValue("valid") or lat == nil or lon == nil) continue;
			var spot = geo.Coord.new().set_latlon(lat, lon);
			append(found, {callsign: entry.callsign, model: entry.model, node: node,
				distance: here.distance_to(spot), bearing: here.course_to(spot)});
		}
		return found;
	},
	# Stop behind the other vehicle, facing the same way. Its tail is up to 40 m
	# behind the position an airliner reports.
	goToPilot: func(node) {
		if (!node.getValue("valid")) return 0;
		var heading = node.getValue("orientation/true-heading-deg");
		var isCar = find("followme", node.getValue("sim/model/path") or "") >= 0;
		var spot = geo.Coord.new().set_latlon(node.getValue("position/latitude-deg"), node.getValue("position/longitude-deg"));
		spot.apply_course_distance(heading + 180, isCar ? 10 : 45);
		return me.go({lat: spot.lat(), lon: spot.lon(), heading: heading,
			alt: node.getValue("position/altitude-ft") * FT2M});
	},

	# Gets a stuck car, in a river for example, to the closest place it can drive
	# from. A road up to 100 m further away is worth more than open ground.
	goNearby: func {
		if (me.state == "travelling") return;
		if (me.obstacle() != nil) return gui.popupTip("Not possible while charging, swapping the battery or in replay", 4);
		var here = geo.aircraft_position();
		var course = getprop("/orientation/heading-deg");
		# Asking again from the same spot means that it was no good. Look further away.
		var again = me._nearby != nil and here.distance_to(me._nearby.spot) < 5;
		var reach = again ? 2 * me._nearby.reach : 5;
		var place = me._findNearby(here, course, reach);
		if (place == nil and again) place = me._findNearby(here, course, reach = 5);
		if (place == nil) return gui.popupTip("No road or dry ground within 500 m", 4);
		var origin = me.origin;
		if (!me.go(place)) return;
		me.origin = origin; # The way back in the Teleport window is not for rescues.
		me._nearby = {spot: geo.Coord.new().set_latlon(place.lat, place.lon), reach: reach};
		gui.popupTip(sprintf("Moved %.0f m to %s. Parking brake on.", here.distance_to(me._nearby.spot),
			place.paved ? "the road" : "dry ground"), 5);
	},
	_nearby: nil,

	_off: func(spot, course, distance) {
		var c = geo.Coord.new(spot);
		c.apply_course_distance(course, distance);
		return c;
	},
	# Solid ground no higher than top. Water is not solid, and buildings have no material.
	_ground: func(spot, top) {
		var g = geodinfo(spot.lat(), spot.lon(), top);
		return g != nil and g[1] != nil and g[1].solid ? g : nil;
	},
	_isPaved: func(spot, top) {
		var g = me._ground(spot, top);
		return g != nil and g[1].rolling_friction < 0.03;
	},
	# Room for the car, on a slope of no more than about 13 degrees.
	_hasRoom: func(spot, heading, height) {
		foreach (var way; [[0, 2.5], [180, 2.5], [90, 1.2], [270, 1.2]]) {
			var g = me._ground(me._off(spot, heading + way[0], way[1]), height + 3);
			if (g == nil or math.abs(g[0] - height) > 0.24 * way[1]) return 0;
		}
		return 1;
	},
	_findNearby: func(here, course, reach) {
		# A low bridge overhead counts, the mountain above a tunnel does not. A car
		# that has sunk is below everything, so start from the surface over it.
		var level = geo.elevation(here.lat(), here.lon(), here.alt() + 3);
		if (level == nil) level = geo.elevation(here.lat(), here.lon()) or here.alt();
		var top = math.max(level, here.alt()) + 30;
		var dry = nil;
		for (var distance = reach; distance <= 500; distance = math.max(distance + 3, distance * 1.12)) {
			if (dry != nil and distance > dry.distance + 100) break;
			# Spots 6 m apart cannot step over a road. Those ahead of the car come first.
			var count = math.ceil(math.pi * distance / 6);
			for (var i = 0; i <= 2 * count; i += 1) {
				var turn = 180 / count * int((i + 1) / 2) * (math.mod(i, 2) ? 1 : -1);
				var spot = me._off(here, course + turn, distance);
				var g = me._ground(spot, top);
				if (g == nil) continue;
				if (g[1].rolling_friction < 0.03) {
					var place = me._onRoad(spot, course, g[0]);
					# Moving into the lane must not bring the car back to where it is stuck.
					if (place != nil and here.distance_to(geo.Coord.new().set_latlon(place.lat, place.lon)) > 0.6 * reach)
						return place;
				} elsif (dry == nil and me._hasRoom(spot, course, g[0]))
					dry = {lat: spot.lat(), lon: spot.lon(), heading: course, alt: g[0], paved: 0, distance: distance};
			}
		}
		return dry;
	},
	# Turn the car as little as needed to follow the road, in the middle of its right half.
	_onRoad: func(spot, course, height) {
		var top = height + 3;
		var follows = func(way) {
			foreach (var d; [-14, -7, 7, 14]) if (!me._isPaved(me._off(spot, way, d), top)) return 0;
			return 1;
		};
		var heading = course;
		for (var i = 0; i <= 36; i += 1) {
			var way = course + 5 * int((i + 1) / 2) * (math.mod(i, 2) ? 1 : -1);
			if (!follows(way)) continue;
			# The road runs in the middle of the directions that stay on it. An apron allows them all.
			var (low, high) = [way, way];
			while (high - way < 40 and follows(high + 2)) high += 2;
			while (way - low < 40 and follows(low - 2)) low -= 2;
			heading = high - low < 60 ? (low + high) / 2 : way;
			break;
		}
		var reach = func(side) {
			for (var d = 0; d < 15; d += 0.5) if (!me._isPaved(me._off(spot, heading + side, d + 0.5), top)) break;
			return d;
		};
		var (left, right) = [reach(-90), reach(90)];
		var width = left + right;
		# Without room in the lane, by a wall for example, take the middle or the spot itself.
		foreach (var shift; width < 25 ? [right - width / 4, right - width / 2, 0] : [0]) {
			var place = me._off(spot, heading + 90, shift);
			var g = me._ground(place, top);
			if (g != nil and me._hasRoom(place, heading, g[0]))
				return {lat: place.lat(), lon: place.lon(), heading: geo.normdeg(heading), alt: g[0], paved: 1};
		}
		return nil;
	},
};
Teleport._timer = maketimer(0.25, Teleport, Teleport._update);
var teleport = Teleport;
