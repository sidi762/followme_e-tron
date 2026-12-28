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

var wiperGlassTracker = {
	new: func(jsbPhasePath, ratePath, mpPermillePath, defaultRate) {
		var m = {
			parents: [wiperGlassTracker],
			jsbPhaseNode: props.globals.getNode(jsbPhasePath, 0),
			rateNode: props.globals.getNode(ratePath, 0),
			mpNode: props.globals.getNode(mpPermillePath, 1),
			defaultRate: defaultRate,
			wasParked: 1,
			prevPhase: 0.0,
			prevPos: 0.0,
			dirSign: 1,
			parkElapsed: 999.0,
			latchedParkGap: 999.0,
			phaseActive: -1.0,
			activeRate: defaultRate,
			posNorm: 0.0,
		};
		return m;
	},

	update: func(dt, useJsb) {
		var rate = me.defaultRate;
		if (me.rateNode != nil) {
			var r = me.rateNode.getDoubleValue();
			if (r != nil and r > 0.05) rate = r;
		}
		me.activeRate = rate;

		if (useJsb and me.jsbPhaseNode != nil) {
			var ph = me.jsbPhaseNode.getDoubleValue() or 0.0;
			var pos = math.clamp((me.mpNode.getValue() or 0.0) * 0.001, 0.0, 1.0);
			me.posNorm = pos;

			if (ph > 0.0001 and ph < 1.0) {
				if (me.wasParked) {
					me.latchedParkGap = me.parkElapsed;
					me.wasParked = 0;
				} elsif (ph < me.prevPhase - 0.30) {
					# Continuous wipe wrapped directly from 1.0 -> 0.0 with zero pause
					me.latchedParkGap = 0.0;
				}
				me.phaseActive = ph;
			} else {
				if (!me.wasParked) {
					me.parkElapsed = 0.0;
					me.wasParked = 1;
				} else {
					me.parkElapsed = math.min(999.0, me.parkElapsed + dt);
				}
				me.phaseActive = -1.0;
			}
			me.prevPhase = ph;
			me.prevPos = pos;
			return;
		}

		# Fallback for Instant Replay or multiplayer passenger (followme-PAX)
		var pos = math.clamp((me.mpNode.getValue() or 0.0) * 0.001, 0.0, 1.0);
		var dpos = pos - me.prevPos;
		if (dt > 0.0001 and math.abs(dpos) > 0.0005) {
			me.dirSign = dpos >= 0.0 ? 1 : -1;
			var estRate = math.abs(dpos) / (2.0 * dt);
			if (estRate > 0.15 and estRate < 3.0) me.activeRate = 0.85 * me.activeRate + 0.15 * estRate;
		}
		me.posNorm = pos;

		if (pos > 0.0015) {
			var halfPhi = math.acos(math.clamp(1.0 - 2.0 * pos, -1.0, 1.0)) / (2.0 * math.pi);
			var ph = me.dirSign >= 0 ? halfPhi : (1.0 - halfPhi);
			if (me.wasParked) {
				me.latchedParkGap = me.parkElapsed;
				me.wasParked = 0;
			} elsif (ph < me.prevPhase - 0.30) {
				me.latchedParkGap = 0.0;
			}
			me.phaseActive = ph;
			me.prevPhase = ph;
		} else {
			if (!me.wasParked) {
				me.parkElapsed = 0.0;
				me.wasParked = 1;
			} else {
				me.parkElapsed = math.min(999.0, me.parkElapsed + dt);
			}
			me.phaseActive = -1.0;
			me.prevPhase = 0.0;
		}
		me.prevPos = pos;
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

		# Front wiper uniforms
		m.outFrontPhase = root.initNode("front-wiper-phase", -1.0, "DOUBLE");
		m.outFrontRate = root.initNode("front-wiper-rate", 1.0 / 1.4, "DOUBLE");
		m.outFrontGap = root.initNode("front-wiper-gap", 999.0, "DOUBLE");
		m.outFrontPos = root.initNode("front-wiper-pos", 0.0, "DOUBLE");

		# Rear wiper uniforms
		m.outRearPhase = root.initNode("rear-wiper-phase", -1.0, "DOUBLE");
		m.outRearRate = root.initNode("rear-wiper-rate", 1.0 / 1.6, "DOUBLE");
		m.outRearGap = root.initNode("rear-wiper-gap", 999.0, "DOUBLE");
		m.outRearPos = root.initNode("rear-wiper-pos", 0.0, "DOUBLE");

		# Lighting helpers (used especially by HDR Core Profile technique)
		m.outDaylight = root.initNode("daylight", 1.0, "DOUBLE");
		m.outSunX = root.initNode("sun-dir-x", -0.4, "DOUBLE");
		m.outSunY = root.initNode("sun-dir-y", 0.2, "DOUBLE");
		m.outSunZ = root.initNode("sun-dir-z", 0.85, "DOUBLE");

		# Also feed standard FlightGear ALS splash-vector properties for compatibility
		m.alsRain = props.globals.initNode("/environment/aircraft-effects/splash-vector-x", 0.0, "DOUBLE");
		m.alsRainY = props.globals.initNode("/environment/aircraft-effects/splash-vector-y", 0.0, "DOUBLE");
		m.alsRainZ = props.globals.initNode("/environment/aircraft-effects/splash-vector-z", -1.0, "DOUBLE");

		m.frontTracker = wiperGlassTracker.new(
			"/fdm/jsbsim/wipers/front/phase",
			"/controls/wiper/frontwiper/sweeps-per-sec",
			"/sim/multiplay/generic/int[18]",
			1.0 / 1.4
		);
		m.rearTracker = wiperGlassTracker.new(
			"/fdm/jsbsim/wipers/rear/phase",
			"/controls/wiper/rearwiper/sweeps-per-sec",
			"/sim/multiplay/generic/int[19]",
			1.0 / 1.6
		);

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

		var useJsb = (!replay and me.frontTracker.jsbPhaseNode != nil);
		me.frontTracker.update(dt, useJsb);
		me.rearTracker.update(dt, useJsb);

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

		me.outFrontPhase.setDoubleValue(me.frontTracker.phaseActive);
		me.outFrontRate.setDoubleValue(me.frontTracker.activeRate);
		me.outFrontGap.setDoubleValue(me.frontTracker.wasParked ? me.frontTracker.parkElapsed : me.frontTracker.latchedParkGap);
		me.outFrontPos.setDoubleValue(me.frontTracker.posNorm);

		me.outRearPhase.setDoubleValue(me.rearTracker.phaseActive);
		me.outRearRate.setDoubleValue(me.rearTracker.activeRate);
		me.outRearGap.setDoubleValue(me.rearTracker.wasParked ? me.rearTracker.parkElapsed : me.rearTracker.latchedParkGap);
		me.outRearPos.setDoubleValue(me.rearTracker.posNorm);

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
