####    Follow Me EV Rain & Wiper Glass Environment Bridge    ####
####    Sidi Liang / Contributors                             ####

#// This program is free software: you can redistribute it and/or modify
#// it under the terms of the GNU General Public License as published by
#// the Free Software Foundation, either version 2 of the License, or
#// (at your option) any later version.

# Bridges weather precipitation, vehicle aerodynamic relative airflow,
# integrated droplet flow coordinates (avoiding UV jumps on acceleration or
# braking), and closed-form JSBSim/MP wiper timing into shader uniforms under
# /environment/followme-glass/.

var FT2MPS = 0.3048;
var KT2MPS = 0.514444;
var DEG2RAD = math.pi / 180.0;
var FLOW_WRAP = 512.0;

# Follows one wiper of one car and publishes its state below the property root of that car,
# where the material animation of the car's own glass reads it as a color, 0 to 1. Zero in
# all three is a wiper that never moved.
var wiperGlassTracker = {
	new: func(root, end, permille, defaultRate, jsbPhasePath=nil, ratePath=nil) {
		var out = "environment/followme-glass/" ~ end ~ "-wiper/";
		return {
			parents: [wiperGlassTracker],
			posNode: root.getNode("sim/multiplay/generic/int[" ~ permille ~ "]", 1),
			jsbPhaseNode: jsbPhasePath == nil ? nil : root.getNode(jsbPhasePath),
			rateNode: ratePath == nil ? nil : root.getNode(ratePath),
			outPhase: root.initNode(out ~ "phase", 0.0, "DOUBLE"),
			outSpeed: root.initNode(out ~ "speed", 0.0, "DOUBLE"),
			outRecency: root.initNode(out ~ "recency", 0.0, "DOUBLE"),
			rate: defaultRate,
			parked: 1,
			phase: 0.0,
			pos: 0.0,
			sampleAge: 0.0,   # seconds since the position last changed
			parkedFor: 999.0, # seconds parked so far, or before the sweep under way
		};
	},

	update: func(dt, useJsb) {
		if (useJsb and me.jsbPhaseNode != nil) {
			var rate = me.rateNode == nil ? 0.0 : (me.rateNode.getValue() or 0.0);
			if (rate > 0.05) me.rate = rate;
			var phase = me.jsbPhaseNode.getValue() or 0.0;
			if (phase > 0.0001 and phase < 1.0) me._sweep(phase);
			else me._park(dt);
		} else {
			me._followPosition(dt);
		}
		me.outPhase.setDoubleValue(me.parked ? 0.0 : me.phase);
		me.outSpeed.setDoubleValue(me.rate * 0.25);
		me.outRecency.setDoubleValue(1.0 / (1.0 + me.parkedFor));
	},

	# Instant replay, the driver's car around a passenger and the cars of other players give the
	# position of the blade only, and over the network about ten times a second.
	_followPosition: func(dt) {
		var pos = math.clamp((me.posNode.getValue() or 0.0) * 0.001, 0.0, 1.0);
		me.sampleAge += dt;
		if (pos <= 0.0015) {
			me._park(dt);
			me.sampleAge = 0.0;
		} elsif (math.abs(pos - me.pos) > 0.0005) {
			var phase = math.acos(1.0 - 2.0 * pos) / (2.0 * math.pi);
			if (pos < me.pos) phase = 1.0 - phase;
			if (!me.parked and me.sampleAge > 0.0) {
				var rate = (phase - me.phase + (phase < me.phase)) / me.sampleAge;
				if (rate > 0.15 and rate < 3.0) me.rate += 0.15 * (rate - me.rate);
			}
			me._sweep(phase);
			me.sampleAge = 0.0;
		}
		me.pos = pos;
	},
	_sweep: func(phase) {
		# From one sweep straight into the next, without a stop.
		if (!me.parked and phase < me.phase - 0.30) me.parkedFor = 0.0;
		me.parked = 0;
		me.phase = phase;
	},
	_park: func(dt) {
		me.parkedFor = me.parked ? math.min(999.0, me.parkedFor + dt) : 0.0;
		me.parked = 1;
	},
};

var rainGlassSystem = {
	new: func {
		var m = {parents: [rainGlassSystem]};
		var root = props.globals.getNode("/environment/followme-glass", 1);
		m.root = root;

		# Inputs
		m.rainNode = props.globals.initNode("/environment/rain-norm", 0.0, "DOUBLE");
		m.windNorthNode = props.globals.initNode("/environment/wind-from-north-fps", 0.0, "DOUBLE");
		m.windEastNode = props.globals.initNode("/environment/wind-from-east-fps", 0.0, "DOUBLE");
		m.sunAngleNode = props.globals.initNode("/sim/time/sun-angle-rad", 1.0, "DOUBLE");
		m.headingNode = props.globals.initNode("/orientation/heading-deg", 0.0, "DOUBLE");
		m.pitchNode = props.globals.initNode("/orientation/pitch-deg", 0.0, "DOUBLE");
		m.uBodyNode = props.globals.getNode("/velocities/uBody-fps", 0);
		m.vBodyNode = props.globals.getNode("/velocities/vBody-fps", 0);
		m.mpSpeedKtNode = props.globals.initNode("/sim/multiplay/generic/float[15]", 0.0, "DOUBLE");
		m.mpDirNode = props.globals.initNode("/sim/multiplay/generic/int[11]", 1, "INT");
		m.dtSimNode = props.globals.initNode("/sim/time/delta-sec", 0.0, "DOUBLE");
		m.dtRealNode = props.globals.initNode("/sim/time/delta-realtime-sec", 0.0, "DOUBLE");
		m.replayNode = props.globals.initNode("/sim/replay/replay-state", 0, "INT");
		m.freezeNode = props.globals.initNode("/sim/freeze/master", 0, "BOOL");

		# Outputs for Effects / Shaders
		m.outRain = root.initNode("rain-rate", 0.0, "DOUBLE");
		m.outWetness = root.initNode("wetness", 0.0, "DOUBLE");
		m.outRearSpray = root.initNode("rear-spray", 0.0, "DOUBLE");
		m.outSimTime = root.initNode("sim-time", 0.0, "DOUBLE");

		m.outAirFwd = root.initNode("air-fwd-mps", 0.0, "DOUBLE");
		m.outAirLat = root.initNode("air-lat-mps", 0.0, "DOUBLE");
		m.outCatchSideL = root.initNode("catch-side-l", 1.0, "DOUBLE");
		m.outCatchSideR = root.initNode("catch-side-r", 1.0, "DOUBLE");

		m.outWsVelU = root.initNode("ws-vel-u", 0.0, "DOUBLE");
		m.outWsVelV = root.initNode("ws-vel-v", -0.18, "DOUBLE");
		m.outWsFlowU = root.initNode("ws-flow-u", 0.0, "DOUBLE");
		m.outWsFlowV = root.initNode("ws-flow-v", 0.0, "DOUBLE");

		m.outSideVelU = root.initNode("side-vel-u", 0.0, "DOUBLE");
		m.outSideVelV = root.initNode("side-vel-v", -0.24, "DOUBLE");
		m.outSideFlowU = root.initNode("side-flow-u", 0.0, "DOUBLE");
		m.outSideFlowV = root.initNode("side-flow-v", 0.0, "DOUBLE");

		m.outRearVelU = root.initNode("rear-vel-u", 0.0, "DOUBLE");
		m.outRearVelV = root.initNode("rear-vel-v", -0.24, "DOUBLE");
		m.outRearFlowU = root.initNode("rear-flow-u", 0.0, "DOUBLE");
		m.outRearFlowV = root.initNode("rear-flow-v", 0.0, "DOUBLE");

		m.outRoofVelU = root.initNode("roof-vel-u", 0.0, "DOUBLE");
		m.outRoofVelV = root.initNode("roof-vel-v", 0.04, "DOUBLE");
		m.outRoofFlowU = root.initNode("roof-flow-u", 0.0, "DOUBLE");
		m.outRoofFlowV = root.initNode("roof-flow-v", 0.0, "DOUBLE");

		# Lighting helpers (used especially by HDR Core Profile technique)
		m.outDaylight = root.initNode("daylight", 1.0, "DOUBLE");
		m.outSunX = root.initNode("sun-dir-x", -0.4, "DOUBLE");
		m.outSunY = root.initNode("sun-dir-y", 0.2, "DOUBLE");
		m.outSunZ = root.initNode("sun-dir-z", 0.85, "DOUBLE");

		# Also feed standard FlightGear ALS splash-vector properties for compatibility
		m.alsRain = props.globals.initNode("/environment/aircraft-effects/splash-vector-x", 0.0, "DOUBLE");
		m.alsRainY = props.globals.initNode("/environment/aircraft-effects/splash-vector-y", 0.0, "DOUBLE");
		m.alsRainZ = props.globals.initNode("/environment/aircraft-effects/splash-vector-z", -1.0, "DOUBLE");

		m.wipers = [
			wiperGlassTracker.new(props.globals, "front", 18, 1.0 / 1.4, "fdm/jsbsim/wipers/front/phase",
				"controls/wiper/frontwiper/sweeps-per-sec"),
			wiperGlassTracker.new(props.globals, "rear", 19, 1.0 / 1.6, "fdm/jsbsim/wipers/rear/phase",
				"controls/wiper/rearwiper/sweeps-per-sec"),
		];
		m.otherWipers = {};
		m.otherScan = 0.0;

		m.wetness = 0.0;
		m.simTime = 0.0;
		m.wsFlowU = 0.0; m.wsFlowV = 0.0;
		m.sideFlowU = 0.0; m.sideFlowV = 0.0;
		m.rearFlowU = 0.0; m.rearFlowV = 0.0;
		m.roofFlowU = 0.0; m.roofFlowV = 0.0;

		m.timer = maketimer(0.0, func m.update());
		m.timer.start();
		return m;
	},

	_wrapFlow: func(v) {
		if (v > FLOW_WRAP) return v - FLOW_WRAP;
		if (v < -FLOW_WRAP) return v + FLOW_WRAP;
		return v;
	},

	# The other players' FollowMes, looked up once a second and only while their glass is wet.
	updateOtherWipers: func(dt) {
		me.otherScan -= dt;
		if (me.otherScan <= 0.0) {
			me.otherScan = 1.0;
			var found = {};
			foreach (var entry; contains(multiplayer.model, "list") ? multiplayer.model.list : []) {
				if (find("followme", entry.node.getValue("sim/model/path") or "") < 0) continue;
				var car = entry.root ~ " " ~ entry.callsign;
				found[car] = contains(me.otherWipers, car) ? me.otherWipers[car] : [
					wiperGlassTracker.new(entry.node, "front", 18, 1.0 / 1.4),
					wiperGlassTracker.new(entry.node, "rear", 19, 1.0 / 1.6),
				];
			}
			me.otherWipers = found;
		}
		foreach (var car; keys(me.otherWipers))
			foreach (var wiper; me.otherWipers[car]) wiper.update(dt, 0);
	},

	update: func {
		var replay = me.replayNode.getIntValue() or 0;
		var dt = replay ? (me.freezeNode.getBoolValue() ? 0.0 : (me.dtRealNode.getDoubleValue() or 0.0))
		                : (me.dtSimNode.getDoubleValue() or 0.0);
		dt = math.clamp(dt, 0.0, 0.25);

		var rain = math.clamp(me.rainNode.getDoubleValue() or 0.0, 0.0, 1.0);

		# Vehicle body velocity (m/s): +uCar forward, +vCar right
		var uCar = 0.0;
		var vCar = 0.0;
		if (!replay and me.uBodyNode != nil) {
			uCar = (me.uBodyNode.getDoubleValue() or 0.0) * FT2MPS;
			vCar = me.vBodyNode != nil ? ((me.vBodyNode.getDoubleValue() or 0.0) * FT2MPS) : 0.0;
		} else {
			var dir = (me.mpDirNode.getIntValue() or 1) >= 0 ? 1.0 : -1.0;
			uCar = (me.mpSpeedKtNode.getDoubleValue() or 0.0) * KT2MPS * dir;
		}

		# Ambient wind rotated into vehicle frame (wind-from-north > 0 blows southward)
		var hdgRad = (me.headingNode.getDoubleValue() or 0.0) * DEG2RAD;
		var ch = math.cos(hdgRad);
		var sh = math.sin(hdgRad);
		var wFromN = (me.windNorthNode.getDoubleValue() or 0.0) * FT2MPS;
		var wFromE = (me.windEastNode.getDoubleValue() or 0.0) * FT2MPS;
		# Headwind opposing vehicle forward direction (N = ch, E = sh)
		var headWind = wFromN * ch + wFromE * sh;
		# Crosswind blowing from left (-Y) toward right (+Y): air velocity dot (-sh, ch)
		var airMoveN = -wFromN;
		var airMoveE = -wFromE;
		var crossAir = airMoveN * (-sh) + airMoveE * ch;

		# Relative oncoming airflow felt on exterior glass (m/s)
		# airFwd > 0: air streaming front -> rear over the car
		# airLat > 0: air streaming left (-y_fg) -> right (+y_fg) across the car
		var airFwd = uCar + headWind;
		var airLat = crossAir - vCar;
		var airSpeed = math.sqrt(airFwd * airFwd + airLat * airLat);

		if (dt > 0.0) {
			me.simTime += dt;
			if (me.simTime > 4096.0) me.simTime -= 4096.0;

			# Runoff limits film thickness. In drizzle water stays in separate beads.
			var targetWet = math.clamp(rain * 1.30, 0.0, 1.0);
			if (targetWet > me.wetness) {
				var wetRate = 0.08 + 1.45 * rain;
				var alphaWet = 1.0 - math.exp(-dt * wetRate);
				me.wetness += (targetWet - me.wetness) * alphaWet;
			} else {
				# Airflow accelerates evaporation and blow-off after rain stops
				var dryRate = (1.0 / 32.0) * (1.0 + 0.085 * airSpeed);
				var alphaDry = 1.0 - math.exp(-dt * dryRate);
				me.wetness += (targetWet - me.wetness) * alphaDry;
			}
		}

		# Rear wake road-spray mist when driving forward on wet pavement
		var rearSpray = me.wetness * math.clamp((uCar - 5.0) / 22.0, 0.0, 1.0);

		# Crosswind rain-catch asymmetry on side windows
		var catchL = math.clamp(1.0 + 0.055 * airLat, 0.40, 1.85);
		var catchR = math.clamp(1.0 - 0.055 * airLat, 0.40, 1.85);

		# Droplet mobility scales with precipitation intensity & wetness
		var dropMobility = (0.28 + 0.72 * math.max(rain, 0.5 * me.wetness)) * (me.wetness > 0.01 ? 1.0 : 0.0);

		# 1. Front windshield (~40.2 deg slope): aerodynamic balance point around ~14.5 m/s (52 km/h)
		var qFwd = (airFwd * math.abs(airFwd)) / (14.5 * 14.5);
		var wsVelV = dropMobility * (-0.23 + 0.23 * math.clamp(qFwd, -1.4, 4.2));
		var wsVelU = dropMobility * math.clamp(0.016 * airLat, -0.45, 0.45);

		# 2. Side windows (~79 deg slope, +u rearward, +v upward)
		var sideVelU = dropMobility * math.clamp(0.032 * airFwd, -0.75, 1.35);
		var sideVelV = dropMobility * (-0.27 + 0.0025 * math.min(airSpeed, 30.0));

		# 3. Rear barn-door windows (~82 deg slope, +u lateral, +v upward)
		var rearWakeShield = 1.0 - 0.35 * math.clamp(airFwd / 25.0, 0.0, 1.0);
		var rearVelU = dropMobility * math.clamp(0.012 * airLat, -0.35, 0.35);
		var rearVelV = dropMobility * (-0.25 * rearWakeShield);

		# 4. Sunroof (~8 deg forward tilt, +u lateral, +v forward)
		var roofVelU = dropMobility * math.clamp(0.014 * airLat, -0.40, 0.40);
		var roofVelV = dropMobility * (0.045 - math.clamp(0.030 * airFwd, -0.60, 1.10));

		if (dt > 0.0) {
			me.wsFlowU = me._wrapFlow(me.wsFlowU + wsVelU * dt);
			me.wsFlowV = me._wrapFlow(me.wsFlowV + wsVelV * dt);
			me.sideFlowU = me._wrapFlow(me.sideFlowU + sideVelU * dt);
			me.sideFlowV = me._wrapFlow(me.sideFlowV + sideVelV * dt);
			me.rearFlowU = me._wrapFlow(me.rearFlowU + rearVelU * dt);
			me.rearFlowV = me._wrapFlow(me.rearFlowV + rearVelV * dt);
			me.roofFlowU = me._wrapFlow(me.roofFlowU + roofVelU * dt);
			me.roofFlowV = me._wrapFlow(me.roofFlowV + roofVelV * dt);
		}

		foreach (var wiper; me.wipers) wiper.update(dt, !replay);
		if (me.wetness > 0.002) {
			me.updateOtherWipers(math.clamp(me.dtRealNode.getDoubleValue() or 0.0, 0.0, 0.25));
		} elsif (size(me.otherWipers)) {
			me.otherWipers = {};
			me.otherScan = 0.0;
		}

		# Sun elevation & approximate model-frame sun direction for Core/HDR & Mie glint
		var sunAng = me.sunAngleNode.getDoubleValue() or 1.0;
		var sunElev = 0.5 * math.pi - sunAng;
		var daylight = math.clamp((sunElev + 0.14) / 0.34, 0.04, 1.0);
		var sunHoriz = math.cos(sunElev);
		# Approximate solar azimuth from south modulated by heading so highlights turn with the car
		var sunDirX = -sunHoriz * ch;
		var sunDirY = sunHoriz * sh;
		var sunDirZ = math.sin(sunElev);

		# Write outputs
		me.outRain.setDoubleValue(rain);
		me.outWetness.setDoubleValue(me.wetness);
		me.outRearSpray.setDoubleValue(rearSpray);
		me.outSimTime.setDoubleValue(me.simTime);

		me.outAirFwd.setDoubleValue(airFwd);
		me.outAirLat.setDoubleValue(airLat);
		me.outCatchSideL.setDoubleValue(catchL);
		me.outCatchSideR.setDoubleValue(catchR);

		me.outWsVelU.setDoubleValue(wsVelU);
		me.outWsVelV.setDoubleValue(wsVelV);
		me.outWsFlowU.setDoubleValue(me.wsFlowU);
		me.outWsFlowV.setDoubleValue(me.wsFlowV);

		me.outSideVelU.setDoubleValue(sideVelU);
		me.outSideVelV.setDoubleValue(sideVelV);
		me.outSideFlowU.setDoubleValue(me.sideFlowU);
		me.outSideFlowV.setDoubleValue(me.sideFlowV);

		me.outRearVelU.setDoubleValue(rearVelU);
		me.outRearVelV.setDoubleValue(rearVelV);
		me.outRearFlowU.setDoubleValue(me.rearFlowU);
		me.outRearFlowV.setDoubleValue(me.rearFlowV);

		me.outRoofVelU.setDoubleValue(roofVelU);
		me.outRoofVelV.setDoubleValue(roofVelV);
		me.outRoofFlowU.setDoubleValue(me.roofFlowU);
		me.outRoofFlowV.setDoubleValue(me.roofFlowV);

		me.outDaylight.setDoubleValue(daylight);
		me.outSunX.setDoubleValue(sunDirX);
		me.outSunY.setDoubleValue(sunDirY);
		me.outSunZ.setDoubleValue(sunDirZ);

		# Standard ALS splash-vector hook
		me.alsRain.setDoubleValue(math.clamp(-0.06 * airFwd, -2.0, 0.5));
		me.alsRainY.setDoubleValue(math.clamp(0.04 * airLat, -1.0, 1.0));
		me.alsRainZ.setDoubleValue(-1.0);
	},
};

var rainGlass = rainGlassSystem.new();

# Extend only the stock Classic compositor, which has no scene-color texture.
# Camera-specific compositors and explicitly selected graphics pipelines retain
# their own passes. The texture binding is checked per camera in the shader.
var windshieldPipeline = "Aircraft/followme_e-tron/Models/Effects/windshield-classic";
var compositorProperty = "/sim/rendering/default-compositor";
var previousCompositor = nil;
var installWindshieldCapture = func {
	var selected = getprop(compositorProperty);
	var classic = selected == "Compositor/Classic/classic";
	if (selected != nil and selected != "" and selected != "Compositor/default" and !classic) return;
	# The same default path selects HDR on newer FGData. Inspect the small
	# redirect file before extending it; the Classic pass numbers are specific.
	if (!classic) {
		var file = resolvepath("Compositor/default.xml");
		if (file == "" or find("Classic/classic.xml", io.readfile(file)) < 0) return;
	}

	# FlightGear draws trees with alpha-to-coverage when the window has MSAA. That
	# needs a multisampled target, otherwise they become opaque rectangles.
	if (getprop("/sim/rendering/window-has-multi-sample-buffers"))
		windshieldPipeline = "Aircraft/followme_e-tron/Models/Effects/windshield-classic-msaa";

	previousCompositor = (selected == nil or selected == "") ? "Compositor/default" : selected;
	setprop(compositorProperty, windshieldPipeline);
	if (!fgcommand("reload-compositor")) setprop(compositorProperty, previousCompositor);
};

setlistener("/sim/signals/reinit", func(n) {
	if (n.getBoolValue() and previousCompositor != nil and getprop(compositorProperty) == windshieldPipeline)
		setprop(compositorProperty, previousCompositor);
});

setlistener("/sim/signals/fdm-initialized", func(n) {
	if (n.getBoolValue()) installWindshieldCapture();
}, 1);
