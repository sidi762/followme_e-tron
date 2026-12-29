# Isolate the screen cost with a parked car and a replayed longitude.
# Run in a disposable FlightGear session with cached tiles (see README).
var order = [0,1,1,0,1,0,0,1];
var phase = -1;
var previous = nil;
var samples = [];
var start = nil;
var partial = 0;
var origin = -22.654865;
var lon = props.globals.initNode("/sim/map-test/lon", origin);

# Give each display 1.6 s to settle, then replay the same six-second trace
# whether or not the map is enabled. Leave JSBSim and the camera unchanged.
var sample = func {
	if (start == nil) return;
	var now = systime();
	var dt = now - start;
	lon.setDoubleValue(origin + math.max(0, dt-1.6)*0.001);
	if (dt < 1.6) return;
	if (previous != nil) append(samples, (now-previous)*1000);
	if (evMap.active != nil and evMap.active.current.left > 0) partial += 1;
	previous = now;
};
setlistener("/sim/signals/frame",sample);

# Summarize outside the sampling window. Recreate the map for each on phase.
var step = func {
	start = nil;
	if (phase >= 0) {
		var ordered = sort(samples, func(a,b) a < b ? -1 : a > b ? 1 : 0);
		var n = size(ordered);
		var total = 0;
		foreach (var value; ordered) total += value;
		print(sprintf("MAPTEST phase=%d active=%d n=%d fps=%.3f mean=%.4f p95=%.3f p99=%.3f partial=%d",
			phase, order[phase], n, n*1000/total, total/n, ordered[math.ceil(n*0.95)-1],
			ordered[math.ceil(n*0.99)-1], partial));
		if ((evMap.active != nil) != order[phase] or partial == n)
			print("MAPTEST FAILED check cabin selection and cached coverage");
		setprop("/systems/screen-enable",0);
	}
	phase += 1;
	if (phase >= size(order)) {
		fgcommand("exit");
		return;
	}
	lon.setDoubleValue(origin);
	setprop("/systems/screen-enable",order[phase]);
	samples = [];
	previous = nil;
	partial = 0;
	start = systime();
	settimer(step,7.6);
};

# Prime the texture and have the map read only the simulated trace.
settimer(func {
	setprop("/systems/interior/type","404Design 2025");
	setprop("/systems/moving-map/online",0);
	setprop("/systems/moving-map/zoom",17);
	evMap.longitude = lon;
	setprop("/systems/screen-enable",1);
},2);
settimer(func { setprop("/systems/screen-enable",0); step(); },6);
settimer(func { print("MAPTEST FAILED timeout"); fgcommand("exit"); },75);
