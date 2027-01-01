# Checks the ESC and ESC OFF lamps, the recuperation sign and rocker, the U key and the power reading
# of the tyre model in a running FlightGear:
#   --aircraft=followme_e-tron-tyre --prop:/nasal/esclamps/file=<this file>
# Every result line starts with ESCLAMPS so it can be picked out of the log.

var say = func(msg) print("ESCLAMPS " ~ msg);
var dash = func smartInstruments.smartInstruments;
var lamps = func sprintf("esc %d off %d", dash().escSign.getVisible(), dash().escOffSign.getVisible());
var failures = 0;
var check = func(label, ok) {
	if (!ok) failures += 1;
	say(sprintf("%-44s %s | %s", label, ok ? "ok" : "FAILED", lamps()));
};

# The sign's colors as drawn, arrows first.
var regenColors = func {
	var colors = [];
	foreach (var arrow; dash().regenSign.arrows) append(colors, arrow.get("stroke"));
	return colors ~ [dash().regenSign.bolt.get("fill")];
};
var regen = func(level) {
	append(steps, [0.1, func setprop("/controls/regen-level", level)]);
	append(steps, [0.3, func {
		var ok = dash().regenSign.group.getVisible();
		var colors = regenColors();
		forindex (var i; colors) if ((colors[i] == smartInstruments.regenGreen) != (i < 3 ? i < level : level > 0)) ok = 0;
		check("recuperation " ~ level ~ " arrows green", ok);
	}]);
};

var flashed = 0;
var watch = maketimer(0.05, func { if (dash().escSign.getVisible()) flashed = 1; });

var steps = [
	[10, func engine.startEngine(engine.engine_1)],
	[0.3, func check("ignition self-test lights both", dash().escSign.getVisible() and dash().escOffSign.getVisible())],
	[4, func check("ready: both off", !dash().escSign.getVisible() and !dash().escOffSign.getVisible())],
	[0.1, func setprop("/fdm/jsbsim/tc/par/enabled", 0)],
	[0.5, func check("traction control off: ESC OFF lit", dash().escOffSign.getVisible())],
	[0.1, func { setprop("/fdm/jsbsim/tc/par/enabled", 1); setprop("/fdm/jsbsim/esc/par/enabled", 0); }],
	[0.5, func check("stability control off: ESC OFF lit", dash().escOffSign.getVisible())],
	[0.1, func setprop("/fdm/jsbsim/esc/par/enabled", 1)],
	[0.5, func check("both on again: ESC OFF out", !dash().escOffSign.getVisible())],
	[0.1, func { watch.start(); setprop("/controls/engines/engine/throttle", 1); }],
	[2.5, func { watch.stop(); setprop("/controls/engines/engine/throttle", 0);
				 check("full throttle start: ESC lamp flashed", flashed); }],
	[1.5, func check("after the start: ESC lamp out", !dash().escSign.getVisible())],
];
foreach (var level; [3, 2, 0, 1]) regen(level);
# Every cabin's rocker: a click goes round the levels, the wheel stops at the ends.
append(steps, [0.1, func {
	foreach (var cabin; ["404Design", "404Design2", "404Design5", "404Design2023", "404Design2025", "404Design_offroad", "luxury2"]) {
		var xml = io.read_properties(getprop("/sim/aircraft-dir") ~ "/Models/Interior/InteriorX/" ~ cabin ~ ".xml", nil, 1);
		var press = {};
		foreach (var anim; xml.getChildren("animation")) {
			if (anim.getValue("type") != "pick" or anim.getValue("object-name") != "recycle_switch") continue;
			foreach (var action; anim.getChildren("action")) press[num(action.getValue("button"))] = action.getNode("binding");
		}
		setprop("/controls/regen-level", 1);
		var levels = "";
		foreach (var button; [0, 0, 0, 0, 3, 3, 3, 4, 4, 4, 4]) {
			if (contains(press, button)) fgcommand(press[button].getValue("command"), press[button]);
			levels ~= getprop("/controls/regen-level");
		}
		check("recuperation rocker in " ~ cabin ~ " " ~ levels, levels == "23012332100");
	}
	setprop("/controls/regen-level", 1);
}]);
# The headlamps' mode for rain and fog has no lamp in the cluster; the rear fog lamps do.
append(steps, [0.1, func { setprop("/controls/lighting/headlight-selector", 0); followme.toggleAllWeatherLight(); }]);
append(steps, [0.3, func { check("all-weather light refused with the dial off", !getprop("/sim/multiplay/generic/bool[14]"));
                           setprop("/controls/lighting/headlight-selector", 3); followme.toggleAllWeatherLight(); }]);
append(steps, [0.3, func { check("all-weather light on, no fog lamp sign", getprop("/sim/multiplay/generic/bool[14]") and !dash().foglightSign.getVisible());
                           setprop("/controls/lighting/rear-fog", 1); }]);
append(steps, [0.3, func { check("rear fog lamps on, sign lit", dash().foglightSign.getVisible());
                           setprop("/controls/lighting/rear-fog", 0); setprop("/controls/lighting/headlight-selector", 0); }]);
append(steps, [0.3, func check("dial off ends the all-weather light", !getprop("/sim/multiplay/generic/bool[14]") and !dash().foglightSign.getVisible())]);
# U: holding it swaps the trip in the gauges, a short press goes back a page.
var page = nil;
var tripShown = func(trip) substr(dash().tripDisplay.getText(), 0, 6) == "TRIP " ~ trip;
append(steps, [0.1, func { page = dash().displayPage; check("trip 1 at first", tripShown(1)); dash().previousPageKey(1); }]);
append(steps, [1.2, func { dash().previousPageKey(0); check("U held: trip 2, same page", tripShown(2) and dash().displayPage == page); dash().previousPageKey(1); }]);
append(steps, [1.2, func { dash().previousPageKey(0); check("U held again: trip 1", tripShown(1) and dash().displayPage == page); dash().previousPageKey(1); }]);
append(steps, [0.2, func { dash().previousPageKey(0); check("U short: previous page, trip 1", tripShown(1) and dash().displayPage != page); dash().nextCenterScreen(); }]);
append(steps, [0.1, func {
	var (d, ok) = [dash(), 1];
	foreach (var row; [[-57, "57", smartInstruments.regenGreen], [0, "0", "#ffffff"], [-134, "134", smartInstruments.regenGreen], [88, "88", "#ffffff"]]) {
		d.updatePower(row[0]);
		if (d.power.getText() != row[1] or d.power.get("fill") != row[2] or d.powerMinus.getVisible() != (row[0] < 0)) ok = 0;
	}
	check("power in green with a minus while recuperating", ok);
}]);
# The sign must stay whatever the center of the display shows.
append(steps, [0.3, func { dash().cycleSection(1); check("recuperation sign on the next page", dash().regenSign.group.getVisible()); }]);
append(steps, [0.3, func { followme.frontleft_door.open(); }]);
append(steps, [1.5, func check("recuperation sign on page " ~ dash().displayPage, dash().displayPage == "doors" and dash().regenSign.group.getVisible())]);
append(steps, [0.5, func { setprop("/controls/regen-level", 1); say(failures ? failures ~ " FAILED" : "ALL OK"); say("DONE"); fgcommand("exit"); }]);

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
	if (n.getBoolValue() and !begun) {
		begun = 1;
		run(0);
	}
}, 1);
