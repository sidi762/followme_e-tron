# Run with dev/tyre-model/fg/run.sh followme_e-tron model.nas
# Uses an isolated FG_HOME. The script exits after the console returns to rest.
var failures = 0;
var check = func(label, condition) {
	if (!condition) failures += 1;
	print("MODELTEST ", condition ? "ok " : "FAIL ", label);
};

# Test the actual multiplayer channels consumed by the exterior materials.
var checkLamps = func(label, front, white, blue) {
	check(label, getprop("/sim/multiplay/generic/bool[17]") == front
		and getprop("/sim/multiplay/generic/bool[18]") == white
		and getprop("/sim/multiplay/generic/bool[19]") == blue);
};

var testLamps = func {
	setprop("/controls/lighting/headlight", 0);
	setprop("/controls/lighting/highBeam", 0);
	checkLamps("power off", 0, 0, 0);
	followme.quickRecharge();
	engine.engine_1.startEngine();
	followme.advancePowerSupply(0.3);
	engine.engine_1.update_engine();
	checkLamps("daytime running lights", 1, 1, 0);
	setprop("/controls/lighting/headlight", 2);
	checkLamps("dipped beams", 0, 0, 0);
	autopilot.toggle_auto_pilot();
	checkLamps("AutoCrash priority", 1, 0, 1);
	autopilot.stopAutoPilot();
	checkLamps("forced disengagement", 0, 0, 0);
	setprop("/controls/lighting/headlight", 0);
	autopilot.toggle_auto_pilot();
	autopilot.toggle_auto_pilot();
	checkLamps("return to daytime lights", 1, 1, 0);
	engine.engine_1.stopEngine();
	checkLamps("shutdown", 0, 0, 0);
};

# Exercise the XML bindings without depending on the driver's camera angle.
var click = func(file, object) {
	var xml = io.read_properties(getprop("/sim/aircraft-dir") ~ "/Models/Interior/" ~ file, nil, 1);
	foreach (var anim; xml.getChildren("animation")) {
		if (anim.getValue("type") != "pick" or anim.getValue("object-name") != object) continue;
		foreach (var binding; anim.getNode("action").getChildren("binding"))
			fgcommand(binding.getValue("command"), binding);
		return;
	}
	check("missing pick " ~ object, 0);
};

var testInteriorLight = func {
	var mode = "/controls/lighting/interior/mode";
	var lit = "/controls/lighting/interior/powered";
	var toggle = func click("Instruments/Sunroof/overhead.xml", "interior_light_switch");
	var idle = followme.accessoryPowerW();
	check("Door position at rest", getprop(mode) == 1 and !getprop(lit));
	followme.charging_cap.setpos(1);
	check("charge flap ignored", !getprop(lit));
	followme.charging_cap.setpos(0);
	foreach (var door; [followme.frontleft_door, followme.frontright_door,
	                   followme.rearleft_door, followme.rearright_door]) {
		door.setpos(0.3);
		check("door " ~ door.doorNum ~ " opens", getprop(lit));
		door.setpos(0);
	}
	followme.frontleft_door.setpos(1);
	followme.rearright_door.setpos(1);
	followme.frontleft_door.setpos(0);
	check("one door still open", getprop(lit));
	followme.rearright_door.setpos(0);
	check("last door shut", !getprop(lit));
	toggle();
	check("On with doors shut", getprop(mode) == 2 and getprop(lit) and followme.accessoryPowerW() == idle + 5);
	setprop("/controls/lighting/rear-fog", 1);
	check("rear fog powered", getprop("/sim/multiplay/generic/bool[15]"));
	followme.auxBusPowered.setBoolValue(0);
	check("bus disconnected", !getprop(lit) and !getprop("/sim/multiplay/generic/bool[15]"));
	followme.auxBusPowered.setBoolValue(1);
	check("bus restored", getprop(lit) and getprop("/sim/multiplay/generic/bool[15]"));
	setprop("/controls/lighting/rear-fog", 0);
	toggle();
	followme.frontleft_door.setpos(1);
	check("Off with door open", getprop(mode) == 0 and !getprop(lit));
	followme.frontleft_door.setpos(0);
	toggle();
	check("back to Door", getprop(mode) == 1 and followme.accessoryPowerW() == idle);
};

# The selector publishes a relative texture path to the multiplayer model.
var testLiveries = func {
	var selector = liveries.liverySelector;
	var original = selector.selectedName();
	foreach (var item; [["Gulf Blue", "gulf_blue"], ["Lava Orange", "lava_orange"], ["Pink1206", "Pink1206"],
	                   ["Offroad-Military", "Offroad_military"], ["Offroad-Gold", "Offroad_gold"],
	                   ["Offroad-Gulf Blue", "Offroad_gulf_blue"], ["Offroad-Lava Orange", "Offroad_lava_orange"]]) {
		check(item[0], selector.applyTexture(item[0])
			and getprop("/sim/multiplay/generic/string[19]") == "Liveries/FollowmeEV/" ~ item[1] ~ ".png");
	}
	selector.applyTexture(original);
};

var tips = [];
var testConsole = func {
	var cd = func click("InteriorX/404Design2025.xml", "cd_switch");
	cd();
	var show = gui.popupTip;
	gui.popupTip = func(label, delay = nil, extra...) {
		append(tips, label);
		show(label, delay);
	};
	followme.pressSOS();
	followme.glassesCase.toggle();
	followme.sosCover.toggle();
	followme.pressSOS();
	check("closed and moving cover block SOS", !size(tips));
	settimer(func {
		check("CD ejected", getprop("/controls/interior/cd/position-norm") == 1);
		cd();
		check("both lids open", followme.glassesCase.isOpen() and followme.sosCover.isOpen());
		var indicators = followme.indicatorController.getMode();
		followme.pressSOS();
		check("momentary press", followme.sosButton.getDoubleValue() == 1);
		followme.pressSOS();
		gui.popupTip = show;
		check("one ELT tip", size(tips) == 1 and substr(tips[0], 0, 3) == "ELT");
		if (size(tips)) print("MODELTEST ", tips[0]);
		check("hazards unchanged", followme.indicatorController.getMode() == indicators);
		settimer(func {
			check("spring return", followme.sosButton.getDoubleValue() == 0);
			followme.sosCover.toggle();
			followme.glassesCase.toggle();
		}, 0.55);
		settimer(func {
			check("CD retracted", getprop("/controls/interior/cd/position-norm") == 0);
			check("lids closed", getprop("/controls/interior/sos-cover/position-norm") == 0
				and getprop("/controls/interior/glasses-case/position-norm") == 0);
			print(failures ? "TYRETEST STEP model FAILED" : "TYRETEST DONE");
			fgcommand("exit");
		}, 1.5);
	}, 0.85);
};

var started = 0;
setlistener("/sim/signals/fdm-initialized", func(n) {
	if (!n.getBoolValue() or started) return;
	started = 1;
	settimer(func {
		print("MODELTEST path ", getprop("/sim/model/path"));
		testLamps();
		if (getprop("/sim/model/path") == "Aircraft/followme_e-tron/Models/followmeEV.xml") {
			testInteriorLight();
			testLiveries();
		}
		testConsole();
	}, 5);
	settimer(func { print("TYRETEST STEP timeout FAILED"); fgcommand("exit"); }, 17);
}, 1);
