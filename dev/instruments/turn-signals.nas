# Checks that the turn signals cancel after a turn, in a running FlightGear:
#   --prop:/nasal/turnsignals/file=Aircraft/followme_e-tron/dev/instruments/turn-signals.nas
# Every result line starts with TURNSIGNALS so it can be picked out of the log.

var say = func(msg) print("TURNSIGNALS " ~ msg);
var failures = 0;
var lamps = func followme.indicatorController;
var steer = func(value) setprop("/controls/flight/rudder", value);
var option = "/systems/indicator-self-cancel";
var steps = [[4, func { steer(0); setprop(option, 1); }]];
var at = func(wait, action) append(steps, [wait, action]);
var check = func(wait, label, target) at(wait, func {
	var (stalk, mode) = [getprop("/controls/lighting/indicator/stalk-position-norm"), lamps().getMode()];
	var modes = lamps().IND_MODES;
	var lit = target == 1 ? modes.LEFT_WITH_LED : (target == -1 ? modes.RIGHT_WITH_LED : modes.OFF);
	var ok = stalk == target and mode == lit;
	if (!ok) failures += 1;
	say(sprintf("%-46s %s | stalk %.2f mode %d", label, ok ? "ok" : "FAILED", stalk, mode));
});

foreach (var side; [1, -1]) (func(side) {
	var name = side == 1 ? "left" : "right";
	var press = func { if (side == 1) lamps().left_indicator_toggle(); else lamps().right_indicator_toggle(); };
	at(0.5, press);
	at(0.5, func steer(-0.5 * side));
	check(1.5, name ~ ": stays on during the turn", side);
	at(0.1, func steer(0));
	check(1.5, name ~ ": off after the turn", 0);
	at(0.1, press);
	at(0.5, func steer(-0.5 * side));
	at(0.15, func steer(0));
	check(1.5, name ~ ": stays on after a tap on the key", side);
	at(0.1, func steer(0.5 * side));
	at(1, func steer(0));
	check(1.5, name ~ ": stays on after a turn the other way", side);
	at(0.1, func steer(-0.06 * side));
	at(1.5, func steer(0));
	check(1.5, name ~ ": stays on after a change of lane", side);
	at(0.1, func setprop(option, 0));
	at(0.1, func steer(-0.5 * side));
	at(1, func steer(0));
	check(1.5, name ~ ": stays on with the option off", side);
	at(0.1, func setprop(option, 1));
	check(0.5, name ~ ": and when the option comes back", side);
	at(0.1, press);
	check(0.5, name ~ ": off by hand", 0);
})(side);

# The hazard lights outlast the stalk.
at(0.5, func { lamps().left_indicator_toggle(); });
at(1, func { lamps().falseLightOn(1); steer(-0.5); });
at(1, func steer(0));
at(1.5, func {
	var ok = lamps().getMode() == lamps().IND_MODES.BOTH_WITHOUT_LED;
	if (!ok) failures += 1;
	say("hazard lights stay on after the turn " ~ (ok ? "ok" : "FAILED"));
	lamps().falseLightOff(1);
});
at(0.5, func { say(failures ? failures ~ " FAILED" : "ALL OK"); say("DONE"); fgcommand("exit"); });

var run = func(i) {
	if (i >= size(steps)) return;
	settimer(func {
		var err = [];
		call(steps[i][1], [], nil, nil, err);
		if (size(err)) { failures += 1; say("STEP " ~ i ~ " FAILED: " ~ err[0]); }
		run(i + 1);
	}, steps[i][0]);
};
var begun = 0;
setlistener("/sim/signals/fdm-initialized", func(n) {
	if (n.getBoolValue() and !begun) { begun = 1; run(0); }
}, 1);
