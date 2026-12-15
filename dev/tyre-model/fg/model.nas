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

var tips = [];
var testConsole = func {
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
		testConsole();
	}, 5);
	settimer(func { print("TYRETEST STEP timeout FAILED"); fgcommand("exit"); }, 17);
}, 1);
