# Checks the emergency stop signal and the hazard lights after it on a runway, in a running FlightGear:
#   --aircraft=followme_e-tron-tyre --airport=BIKF --prop:/nasal/emergencystop/file=<this file>
# Every result line starts with ESTOP so it can be picked out of the log.

var say = func(msg) print("ESTOP " ~ msg);
var failures = 0;
var check = func(label, ok) {
	if (!ok) failures += 1;
	say(sprintf("%-52s %s | %.0f km/h", label, ok ? "ok" : "FAILED", kmh()));
};
var kmh = func followme.vInfo.getSpeedKMH();
var signal = func followme.emergencyStopSignal;
var hazards = func followme.indicatorController.falseLight;
var pedal = func(value) followme.brakeController.applyFeetBrakes(value);
var throttle = func(value) setprop("/controls/engines/engine/throttle", value);

# The flashes of the lamps on each side, timed by simulation time.
var flashes = {left: 0, right: 0};
var clicks = {on: 0, off: 0, duringAbs: 0};
var since = 0;
var now = func getprop("/sim/time/elapsed-sec");
var count = func {
	flashes.left = flashes.right = 0;
	clicks.on = clicks.off = clicks.duringAbs = 0;
	since = now();
};
var rate = func flashes.left == flashes.right ? flashes.left / (now() - since) : -1;
foreach (var side; ["left", "right"]) (func(side) {
	setlistener("/sim/model/lights/indicator-" ~ side ~ "/state", func(n) { flashes[side] += n.getBoolValue(); }, 0, 0);
})(side);

# The two cabin sounds use the rising and falling edges of this single relay.
var relay = "/sim/model/lights/indicator-relay";
setlistener(relay, func(n) {
	if (n.getIntValue() == 1) clicks.on += 1;
	elsif (n.getIntValue() == -1) clicks.off += 1;
	if (getprop("/fdm/jsbsim/abs/active")) clicks.duringAbs += 1;
}, 0, 0);
var checkRelay = func(label) {
	check(label, clicks.on == flashes.left and clicks.on == flashes.right
		and clicks.off > 0 and math.abs(clicks.on - clicks.off) <= 1);
};

var steps = [];
var at = func(wait, action) append(steps, [wait, nil, action]);
# Goes on as soon as the test holds, and fails after the limit.
var when = func(limit, label, test, action) append(steps, [limit, test, action, label]);
var reach = func(speed) {
	at(0.1, func { pedal(0); throttle(1); });
	when(12, "speed " ~ speed, func kmh() >= speed, func throttle(0));
};

at(8, func { engine.startEngine(engine.engine_1); followme.brakeController.disableHandBrake(); });
at(4, func setprop("/fdm/jsbsim/abs/par/enabled", 1));
foreach (var abs; [1, 0]) (func(abs) {
	var name = abs ? "ABS on: " : "ABS off: ";
	at(0.1, func setprop("/fdm/jsbsim/abs/par/enabled", abs));
	reach(95);
	at(0.1, func {
		check(name ~ "nothing yet", !signal().active and !hazards());
		# At 80% pedal the deceleration alone can trigger the lamps without cycling ABS.
		pedal(abs ? 1 : 0.8);
	});
	at(0.2, func { check(name ~ "signal on", signal().active and !hazards()); count(); });
	at(1.0, func {
		check(sprintf("%s%.1f flashes a second", name, rate()), rate() >= 3 and rate() <= 5);
		checkRelay(name ~ "fast relay follows both lamps");
		if (abs) check(name ~ "relay clicks while ABS is cycling", clicks.duringAbs > 0);
	});
	when(6, "standstill", func kmh() < 0.5, func nil);
	at(0.3, func { check(name ~ "hazard lights at rest", !signal().active and hazards()); count(); });
	at(2.4, func {
		check(sprintf("%s%.2f flashes a second at rest", name, rate()), rate() >= 1 and rate() <= 2);
		checkRelay(name ~ "normal relay at rest");
	});
	reach(12);
	at(0.2, func check(name ~ "hazard lights off after driving off", !hazards()));
})(abs);
at(0.1, func setprop("/fdm/jsbsim/abs/par/enabled", 1));
reach(95);
at(0.1, func pedal(0.8));
at(0.4, func { check("hard braking: signal on", signal().active); pedal(0.1); });
at(0.6, func {
	check("eased to 10 % pedal: signal off", !signal().active and !hazards());
	check("relay released", getprop(relay) == -1);
	pedal(0.8);
});
at(0.3, func { followme.indicatorController.falseLightOn(1); });
at(0.2, func { check("the driver's hazard lights replace it", !signal().active and hazards()); pedal(0); });
at(0.3, func { check("and stay when the brake is released", hazards()); followme.indicatorController.falseLightOff(1); });
reach(70);
at(0.1, func pedal(0.3));
at(1.0, func { check("30 % pedal: no signal", !signal().active and !hazards()); pedal(0); });
at(0.1, func { say(failures ? failures ~ " FAILED" : "ALL OK"); say("DONE"); fgcommand("exit"); });

var run = func(i, waited = 0) {
	if (i >= size(steps)) return;
	var (wait, test, action) = [steps[i][0], steps[i][1], steps[i][2]];
	settimer(func {
		var err = [];
		if (test != nil and !call(test, [], nil, nil, err) and !size(err)) {
			if (waited < wait) return run(i, waited + 0.05);
			check(steps[i][3] ~ " not reached", 0);
		}
		if (!size(err)) call(action, [], nil, nil, err);
		if (size(err)) { failures += 1; say("STEP " ~ i ~ " FAILED: " ~ err[0]); }
		run(i + 1);
	}, test == nil ? wait : 0.05);
};
var started = setlistener("/sim/signals/fdm-initialized", func { removelistener(started); run(0); }, getprop("/sim/signals/fdm-initialized") or 0);
