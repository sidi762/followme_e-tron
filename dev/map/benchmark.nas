# Opt-in FlightGear test. Runs a straight drive on BIKF runway 11 and exits.
# Set /sim/map-test/mode to off, follow, or zoom. See dev/map/README.md.
var mode = getprop("/sim/map-test/mode") or "follow";
var times = [];
var previous = nil;
var started = 0;
var origin = nil;
var misses = 0;
var swaps = 0;
var oldLevel = 17;
var failure = 0;

var check = func(ok, what) {
	if (!ok) {
		failure = 1;
		print("MAPBENCH FAILED ", what);
	}
};

# Wall time between successive main-loop callbacks, including render waits.
# Do not print, take screenshots or sort samples inside the measured window.
var sample = func {
	var now = systime();
	if (previous != nil) append(times, (now - previous) * 1000);
	previous = now;
	var m = evMap.active;
	if (m != nil) {
		if (m.current.left) misses += 1;
		if (m.current.level != oldLevel) {
			oldLevel = m.current.level;
			swaps += 1;
		}
	}
};

var report = func {
	var metres = geo.aircraft_position().distance_to(origin);
	var sorted = sort(times, func(a,b) a < b ? -1 : a > b ? 1 : 0);
	var total = 0;
	var slow = 0;
	var n = size(times);
	var worst = math.ceil(n * 0.01);
	forindex (var i; sorted) {
		total += sorted[i];
		if (i >= n - worst) slow += sorted[i];
	}
	print(sprintf("MAPBENCH %s n=%d m=%.1f fps=%.2f mean_ms=%.3f p95_ms=%.3f p99_ms=%.3f low1_fps=%.2f max_ms=%.3f partial_frames=%d swaps=%d",
		mode, n, metres, n*1000/total, total/n, sorted[math.ceil(n*0.95)-1],
		sorted[math.ceil(n*0.99)-1], worst*1000/slow, sorted[n-1], misses, swaps));
	check(metres > 40, "no movement");
	check((evMap.active != nil) == (mode != "off"), "screen state");
	if (mode != "off") {
		var m = evMap.active;
		check(m.current.left == 0, "visible tiles missing");
		check(math.abs(m.lastLon - getprop("/position/longitude-deg")) < 0.00015, "lagging centre");
		check(math.abs(m.lastSpeed - getprop("/velocities/groundspeed-kt")*1.852) < 3, "speed");
		if (mode == "zoom") check(swaps == 4, "zoom changes");
	}
};

var drive = func {
	origin = geo.aircraft_position();
	setprop("/controls/engines/engine/throttle", 0.55);
	var listener = setlistener("/sim/signals/frame", sample);
	if (mode == "zoom") {
		foreach (var t; [2, 5, 8, 11])
			settimer(func { evMap.active.step(evMap.active.target == 17 ? -1 : 1); }, t);
	}
	settimer(func {
		removelistener(listener);
		report();
		setprop("/controls/engines/engine/throttle", 0);
		setprop("/systems/screen-enable", 0);
		check(evMap.active == nil, "deactivation");
		print(failure ? "MAPBENCH FAILED" : "MAPBENCH DONE");
		fgcommand("exit");
	}, 14);
};

setlistener("/sim/signals/fdm-initialized", func(n) {
	if (started or !n.getBoolValue()) return;
	started = 1;
	settimer(func {
		setprop("/systems/interior/type","404Design 2025");
		setprop("/systems/moving-map/zoom",17);
		setprop("/systems/screen-enable", mode != "off");
		engine.startEngine(engine.engine_1);
		followme.brakeController.disableHandBrake();
	}, 2);
	settimer(drive, 8);
	settimer(func { print("MAPBENCH FAILED timeout"); fgcommand("exit"); }, 28);
},1);
