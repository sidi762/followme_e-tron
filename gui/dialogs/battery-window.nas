# Battery window: charging from the service truck, battery swap and the map of
# swap stations. Opened from Follow Me EV > Battery Management.
io.include("base/tabbed-window.nas");

var ChargePage = {
	new: func(page) {
		var m = {parents: [ChargePage, VehiclePage], _group: page, _nodes: {}, _cache: {}};
		m._build();
		return m;
	},

	_build: func {
		var page = me;
		var g = me._group;
		var n = me._nodes;
		me._box(g, 16, 10, 332, 132, "#ffffff", 12);
		me._label(g, 32, 34, me._t("动力电池", "Traction battery"), 13, me._muted);
		n.percent = me._label(g, 31, 74, "", 44, me._ink, 1, "left-center", 1);
		n.energy = me._label(g, 332, 34, "", 14, me._ink, 1, "right-center", 1);
		# Numbers stand apart from Chinese text, whose font has only slanted digits.
		foreach (var r; [["range", 60, "预计续航", "Range"], ["aux", 83, "低压电池", "12 V battery"]]) {
			me._label(g, 270, r[1], me._t(r[2], r[3]), 13, me._muted, 0, "right-center");
			n[r[0]] = me._label(g, 332, r[1], "", 13, me._ink, 1, "right-center", 1);
		}
		me._box(g, 32, 110, 300, 14, "#e2e6eb", 7);
		n.level = g.createChild("path");

		me._label(g, 16, 166, me._t("服务车充电", "Service truck charging"), 13, me._muted);
		me._box(g, 16, 180, 332, 164, "#ffffff", 12);
		me._truck = me._row(182, "truck", me._t("服务车", "Service truck"), func(on) followme.callServiceTruck(on));
		me._cable = me._row(236, "cable", me._t("充电线", "Charge cable"), func(on) followme.connectChargeCable(on));
		me._label(g, 32, 307, me._t("充电", "Charging"), 15, me._ink, 1);
		n.charge = me._label(g, 32, 327, "", 12, me._muted);
		n.power = me._label(g, 332, 316, "", 16, me._ink, 1, "right-center", 1);
		foreach (var y; [236, 290]) me._line(g, 32, y, 332, y, me._gray);
		me._start = me._button(g, 16, 364, 214, "charge-button", "blue", func followme.chargeBatteryStart());
		me._fill = me._button(g, 240, 364, 108, "fill-button", "slate", func { followme.quickRecharge(); page.update(); });
	},

	# A title, the reason or consequence below it, and a switch. The whole row clicks.
	_row: func(y, name, title, run) {
		var page = me;
		var g = me._group.createChild("group", "charge-" ~ name).setTranslation(16, y);
		var row = {_on: nil, _enabled: nil};
		me._box(g, 4, 2, 324, 50, "#ffffff", 8);
		me._label(g, 16, 17, title, 15, me._ink, 1);
		me._nodes[name] = me._label(g, 16, 37, "", 12, me._muted);
		var track = me._box(g, 274, 15, 42, 24, me._gray, 12);
		var knob = g.createChild("path").circle(10, 0, 27).set("fill", "#ffffff");
		row.configure = func(on, enabled, text) {
			page._put(name, text);
			if (row._on == on and row._enabled == enabled) return;
			row._on = on;
			row._enabled = enabled;
			track.set("fill", on ? (enabled ? page._green : "#9fcfc5") : (enabled ? "#b4bdc8" : "#dfe4ea"));
			knob.setTranslation(on ? 304 : 286, 0);
		};
		g.addEventListener("click", func(e) {
			if (e.button != 0 or !row._enabled) return;
			run(!row._on);
			page.update();
		});
		return row;
	},

	update: func {
		var pack = followme.cSource;
		var percent = pack.getRemainingPercentageFloat();
		var charging = getprop("/controls/is-recharging") ? 1 : 0;
		me._put("percent", sprintf("%.0f%%", percent));
		me._put("energy", sprintf("%.1f / %.0f kWh", pack.getRemainingInkWh(), followme.kWs2kWh(pack.electricalCapacity)));
		var range = smartInstruments.smartInstruments.estimatedRangeKm(pack.getRemainingInkWh());
		# The trip computer needs a kilometre of driving before it can tell.
		me._put("range", range == nil ? "--" : sprintf("%.0f km", range));
		me._put("aux", sprintf("%.0f%%", followme.cSource_small.getRemainingPercentageFloat()));
		var width = math.round(3 * percent);
		var color = charging ? me._blue : (percent <= 20 ? me._red : me._green);
		if (me._cache["width"] != width or me._cache["color"] != color) {
			me._cache["width"] = width;
			me._cache["color"] = color;
			me._nodes.level.reset().rect(32, 110, math.max(1, width), 14, {"border-radius": math.min(7, width / 2)}).set("fill", color);
			me._nodes.level.setVisible(width > 0);
		}

		var truck = getprop("/services/service-truck/enable") ? 1 : 0;
		var cable = getprop("/services/service-truck/connect") ? 1 : 0;
		var still = math.abs(getprop("/velocities/groundspeed-kt") or 0) < 0.1;
		var driveOff = followme.powerState == "off";
		var full = pack.remaining >= pack.electricalCapacity;
		var stop = me._t("请先停车", "Stop the car first");
		me._truck.configure(truck, still, !still ? stop : truck ? me._t("已停在车旁", "Parked beside the car")
			: me._t("停到车旁，提供直流快充", "Parks beside the car for fast charging"));
		me._cable.configure(cable, truck and driveOff and still,
			cable ? me._t("已连接，拔下前无法启动车辆", "Connected. Unplug before starting the car")
			: !truck ? me._t("请先呼叫服务车", "Call the service truck first")
			: !still ? stop
			: !driveOff ? me._t("请先关闭车辆动力", "Switch the drive off first")
			: me._t("打开充电口并接线", "Opens the charge port and plugs in"));
		var minutes = math.ceil((pack.electricalCapacity - pack.remaining) / followme.chargerPowerKW / 60);
		me._put("charge", full ? me._t("电量已满", "Battery is full")
			: charging ? me._t("正在充电，右侧为剩余时间", "Charging, with the time left")
			: cable ? me._t("可以开始，右侧为预计时间", "Ready, with the time to full")
			: me._t("接好充电线后可以开始", "Plug in the cable to begin"));
		me._put("power", full or !cable ? "" : (charging ? sprintf("%.0f kW   ", followme.chargerPowerKW) : "") ~ sprintf("%d min", minutes));
		var ready = charging or (cable and driveOff and still and !full and !getprop("/sim/freeze/replay-state"));
		var look = charging ~ "/" ~ ready;
		if (me._cache["button"] != look) {
			me._cache["button"] = look;
			me._start.configure(charging ? me._t("停止充电", "Stop charging") : me._t("开始充电", "Start charging"),
				ready, charging ? "red" : "blue");
		}
		# Not a real way to charge, so it works anywhere. A station may have the battery.
		var fill = !full and !getprop("/sim/followme/swap/in-service") ? 1 : 0;
		if (me._cache["fill"] != fill) {
			me._cache["fill"] = fill;
			me._fill.configure(me._t("立即充满", "Fill now"), fill);
		}
	},
};

# The swap page of a variant that cannot be parked in a bay.
var NoSwapPage = {
	new: func(page) {
		var m = {parents: [NoSwapPage, VehiclePage], _group: page};
		m._label(page, 182, 170, m._t("该车型无法换电", "This vehicle cannot swap batteries"), 18, m._ink, 1, "center-center");
		m._label(page, 182, 202, m._t("可以使用服务车充电，或在地图上查看换电站", "Charge from the service truck, or see the stations on the map"),
			hasHanFont ? 13 : 12, m._muted, 0, "center-center");
		return m;
	},
};

var batteryWindow = {
	parents: [TabbedWindow],
	_title: "Battery", _id: "followme-battery",
	_height: 470, _page: "charge",
	_tabs: [["charge", "充电", "Charge"], ["swap", "换电", "Swap"], ["map", "地图", "Map"]],

	# page: "charge", "swap" or "map". Without one, go where the car is being served.
	_start: func(root, page) {
		var w = me;
		me._canSwap = contains(followme, "g318Swap");
		var at = func(id, x, y) root.createChild("group", id).setTranslation(x, y);
		var map = followme.G318Map.new(at("map-page", 16, 46));
		me._pages = {
			charge: ChargePage.new(at("charge-page", 0, 36)),
			swap: (me._canSwap ? followme.G318SwapPage : NoSwapPage).new(at("swap-page", 0, 36)),
			map: map,
		};
		me._disconnectWheel = bindVehicleScroll(me._window, map._panel,
			{_max_scroll: [0, 1], _size: [me._scale * map._w, me._scale * map._h],
			 scrollBy: func(x, y) map.wheel(y < 0 ? 1 : -1)},
			1, func w._page == "map");
		me._show(page == nil ? me._firstPage() : page);
		me._display.update();
		me._timer = maketimer(0.2, me, me._update);
		me._timer.simulatedTime = 0;
		me._timer.start();
	},
	_stop: func {
		me._timer.stop();
		me._timer = nil;
		me._disconnectWheel();
		# Taking the page away stops a car that is parking itself.
		if (me._canSwap) setprop("/sim/followme/swap/visible", 0);
	},

	_firstPage: func {
		if (me._canSwap and (followme.swapUnderWay() or getprop("/sim/followme/swap/state") == "paused")) return "swap";
		if (getprop("/services/service-truck/enable")) return "charge";
		if (me._canSwap) {
			# Wakes the swap controller, which publishes its state at once.
			setprop("/sim/followme/swap/visible", 1);
			if (me._atStation()) return "swap";
		}
		return me._page;
	},
	# A queue reaches further than the parking guidance.
	_atStation: func {
		return getprop("/sim/followme/swap/state") != "absent" or getprop("/sim/followme/swap/queue-number") > 0
			or getprop("/sim/followme/swap/can-queue") ? 1 : 0;
	},
	# The Stop button is on the swap page, so stay there while the car moves itself.
	_canLeave: func !followme.swapUnderWay(),
	_onShow: func(page) {
		me._near = nil;
		if (me._canSwap) setprop("/sim/followme/swap/visible", page == "charge" ? 0 : 1);
	},
	_update: func {
		if (me._canSwap and me._page != "charge") {
			# Arriving at a station or leaving it turns the page; the driver can turn it back.
			var near = me._atStation();
			var turn = me._near != nil and near != me._near;
			me._near = near;
			if (turn and me._page == (near ? "map" : "swap")) {
				me._show(near ? "swap" : "map");
				return;
			}
		}
		me._pages[me._page].update();
	},
};
