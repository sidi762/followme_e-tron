io.include("base/settings-dialog.nas");

# Everything that can be set on the car. "In the Car" holds what a driver can reach
# from the seat, also while driving. The workshop fits parts and needs the car to
# stand still. What only exists in a simulation has a section of its own. The battery
# and the teleport window can also be used from here.
var vehicleDialog = {
	parents: [SettingsDialog],
	_dialogName: "vehicle-dialog",
	_id: "followme-vehicle",
	_title: "Vehicle",
	_page: "driving",
	_sections: [
		["车内", "In the Car", [["driving", "驾驶", "Driving"], ["media", "屏幕与声音", "Screens & Sound"]]],
		["行程", "Trip", [["battery", "电池与换电", "Battery & Swap"], ["teleport", "传送与脱困", "Teleport"]]],
		["修理店", "Workshop", [["interior", "内饰", "Interior"], ["exterior", "外观", "Exterior"], ["chassis", "底盘与安全", "Chassis & Safety"]]],
		["模拟", "Simulation", [["controls", "操作与人员", "Controls & People"]]],
	],

	_panels: {battery: func { return batteryWindow; }, teleport: func { return teleportWindow; }},

	open: func(page=nil) {
		if (page == nil and me._window == nil and me._isPart(me._page) and me._moving()) page = "driving";
		call(SettingsDialog.open, [page], me);
	},

	_moving: func math.abs(getprop("/velocities/groundspeed-kt") or 0) > 0.5,
	_isPart: func(page) page == "interior" or page == "exterior" or page == "chassis",
	_build: func(page) {
		me._isTyreModel = props.getNode("/fdm/jsbsim/abs/par/enabled") != nil;
		return call(me["_" ~ page], [], me);
	},
	# States without a property to listen to.
	_tick: func(page) {
		if (me._closedNow == nil) me._addCover();
		var closed = me._moving() ? 1 : 0;
		if (me._closedNow != closed) {
			me._closedNow = closed;
			me._caption(2, closed ? me._t("停车后可用", "when parked") : "");
			foreach (var name; ["interior", "exterior", "chassis"]) me._pages[name].mute(closed);
		}
		if (closed and me._isPart(page)) me._dismissPicker();
		me._pages[page].host.setVisible(!closed or !me._isPart(page));
		me._closed.setVisible(closed and me._isPart(page));
		if (page == "controls") me._realistic(followme.steeringAssistance.mode == 1);
		elsif (page == "chassis") {
			if (!me._isTyreModel) me._bushTyre(getprop("/fdm/jsbsim/gear/unit/rolling_friction_coeff") < 0.03);
			var safety = followme.safety;
			me._safetyState.setText(safety.frontAirbagProp.getValue() or safety.sideAirbagProp.getValue() ? me._t("气囊已弹出", "Airbags used")
				: (safety.isOn ? me._t("已开启", "On")
				: (safety.isEnabled ? me._t("启动车辆后开启", "Starts with the engine") : me._t("已关闭", "Switched off"))));
		}
	},
	_openCanvas: func {
		me._closedNow = nil;
		call(SettingsDialog._openCanvas, [], me);
	},
	_addCover: func {
		me._closed = me._canvas.createGroup("workshop-closed").hide();
		var middle = me._side + 28 + int(me._width / 2);
		me._text(me._closed, middle, 180, me._t("请先停车", "The workshop needs the car to stand still"), isChinese ? 18 : 15, me._ink, 1, "center-center");
		me._text(me._closed, middle, 206, me._t("修理店只能改装停着的车", "Stop the car to change its parts."), 13, me._secondary, 0, "center-center");
	},
	# The workshop is heard when the car leaves it.
	_onLeave: func(page, next) {
		if (me._isPart(page) and (next == nil or !me._isPart(next)) and !me._moving()) followme.playAudio("repair.wav");
	},

	_brakeSlider: func(y) {
		var path = "/systems/BrakeController/keyboardBrakeIntensity";
		var w = me._width - 112;
		var g = me._body.createChild("group", "brake-slider").setTranslation(0, y);
		g.createChild("path").rect(0, 0, w, 25).set("fill", me._bg);
		g.createChild("path").rect(7, 10, w - 14, 4, {"border-radius": 2}).set("fill", "#c8cad0");
		var filled = g.createChild("path").set("fill", me._blue);
		var knob = g.createChild("path").circle(7, 0, 12).set("fill", "#ffffff")
			.set("stroke", "#969aa3").set("stroke-width", 1);
		var label = me._text(me._body, w + 6, y + 12, "", 14, me._ink);
		var write = func(v) setprop(path, math.clamp(math.round(v * 100) / 100, 0.1, 1));
		var scrub = func(e) {
			var px = g.canvasToLocal([e.clientX, e.clientY])[0];
			write(0.1 + 0.9 * (px - 7) / (w - 14));
			e.stopPropagation();
		};
		g.addEventListener("mousedown", scrub);
		g.addEventListener("drag", scrub);
		me._watch(path, func(v) {
			var length = math.round((w - 14) * math.clamp((v - 0.1) / 0.9, 0, 1));
			filled.reset().rect(7, 10, length, 4, {"border-radius": 2});
			knob.setTranslation(7 + length, 0);
			label.setText(sprintf("%.0f%%", 100 * v));
		});
		me._button(me._width - 60, y, 60, me._t("默认", "Default"), func write(0.8));
	},
	# Choices of equal width in one row.
	_choices: func(y, path, items) {
		var w = (me._width - 6 * (size(items) - 1)) / size(items);
		forindex (var i; items) me._choice(int(i * (w + 6)), y, int(w), items[i][0], path, items[i][1]);
	},
	# A title with an abbreviation, which stands upright beside the Chinese text.
	_short: func(zh, letters, en) { return isChinese ? [zh, letters] : en; },

	_driving: func {
		var half = int((me._width - 6) / 2);
		var right = me._width - half;
		var y = me._heading(0, me._t("驾驶模式", "Drive mode"));
		me._choices(y, "/controls/mode", [[me._t("性能", "Performance"), 1], [me._t("舒适", "Comfort"), 0.65], [me._t("低功耗", "Low Power"), 0.4]]);
		if (me._isTyreModel) {
			y = me._heading(y + 50, me._t("动能回收", "Regenerative braking"));
			me._choices(y, "/controls/regen-level", [[me._t("全关", "Off"), 0], [me._t("低", "Low"), 1], [me._t("中", "Medium"), 2], [me._t("高", "High"), 3]]);
		}

		y = me._heading(y + 50, me._t("驾驶辅助", "Driver assistance"));
		me._checkbox(0, y, half, me._short("自动紧急制动", "AEB", "Auto braking (AEB)"), "/systems/safety/aeb_on", func followme.safety.toggleAEB());
		me._checkbox(right, y, half, me._t("泊车雷达", "Parking radar"), "/systems/isParkingRadarActive", func followme.toggleParkingRadar());
		if (me._isTyreModel) {
			me._checkbox(0, y + 27, half, me._short("车身稳定", "ESC", "Stability (ESC)"), "/fdm/jsbsim/esc/par/enabled");
			me._checkbox(right, y + 27, half, me._short("牵引力控制", "TC", "Traction (TC)"), "/fdm/jsbsim/tc/par/enabled");
			me._checkbox(0, y + 54, half, me._short("防抱死刹车", "ABS", "Antilock brakes (ABS)"), "/fdm/jsbsim/abs/par/enabled");
			y += 54;
		}

		var (off, pause) = [me._t("关", "Off"), me._t("间歇", "Intermittent")];
		y = me._heading(y + 50, me._t("前雨刮", "Front wipers"));
		me._choices(y, "/controls/wiper/frontwiper/mode", [[off, 0], [pause, 3], [me._t("低速", "Low"), 2], [me._t("高速", "High"), 1]]);
		y = me._heading(y + 50, me._t("后雨刮", "Rear wiper"));
		me._choices(y, "/controls/wiper/rearwiper/mode", [[off, 0], [pause, 3], [me._t("连续", "Continuous"), 2]]);
		return y + 25;
	},

	_media: func {
		var w = me._width;
		var half = int((w - 6) / 2);
		var y = me._heading(0, me._t("车顶引导屏", "Message bar"));
		var messages = liveries.displaySelector;
		messages.updateList();
		me._dropdown(0, y, w, "/" ~ messages.texturePropertyBase ~ messages.outputNameProp, messages.items,
			func(name) messages.applyTexture(name));
		y = me._heading(y + 50, me._t("中控屏", "Center screen"));
		me._checkbox(0, y, w, me._short("实时地图，仅限", "404Design 2025", "Live OSM map (404Design 2025)"), "/systems/screen-enable");
		y = me._heading(y + 50, me._t("语言", "Language"));
		if (hasHanFont) me._choices(y, "/systems/language", [[me._t("跟随系统", "System"), 0], ["中文", 1], ["English", 2]]);
		else me._text(me._body, 0, y + 12, "English. Chinese needs a font with Chinese characters.", 12, me._secondary);
		y = me._heading(y + 50, me._t("启动时的欢迎语", "Welcome message at startup"));
		me._choices(y, "/systems/welcome-message", [[me._t("关", "Off"), 0], [me._t("中文", "Chinese"), 1], [me._t("英文", "English"), 2], [me._t("特别版", "Special"), 3]]);
		y = me._heading(y + 50, me._t("启动音", "Startup sound"));
		me._button(0, y, half, me._t("选择声音…", "Select Sound…"), func smartInstruments.setStartupSound_dlg.open());
		y = me._heading(y + 50, me._t("行驶音效", "Driving sounds"));
		me._checkbox(0, y, half, me._t("漂移音", "Drift sound"), "/systems/drifting-sound");
		return y + 25;
	},

	_interior: func {
		var w = me._width;
		var half = int((w - 6) / 2);
		var right = w - half;
		var y = me._heading(0, me._t("内饰风格", "Interior style"));
		me._dropdown(0, y, w, "/systems/interior/type", followme.interiorTypes);
		y += 51;
		me._heading(y, me._t("车速表", "Speedometer"));
		me._heading(y, me._t("电量表", "Battery gauge"), right);
		me._dropdown(0, y + 19, half, "/systems/speedometer/type",
			["None", "Type_A", "Type_M", "Type_B", "Type_BT", "Concept", "Original"]);
		me._dropdown(right, y + 19, half, "/systems/battery-gauge/type",
			["None", "Type_A", "Type_M", "Type_BT", "Concept", "Original"]);
		y = me._heading(y + 70, me._t("附加部件", "Extra parts"));
		me._checkbox(0, y, half, me._t("开关面板", "Switches"), "/systems/instruments/enable_switches");
		me._checkbox(right, y, half, me._t("装饰品", "Decorations"), "/systems/decorations-enable");
		return y + 25;
	},

	_exterior: func {
		var w = me._width;
		me._text(me._body, 0, 13, me._t("车牌", "License plate"), 13, "#45454b", 1);
		followme.plateSelector.updateList();
		me._dropdown(100, 0, w - 100, "/systems/plate/name", followme.plateSelector.items);
		me._watch("/systems/plate/name", func(name) {
			var file = name == "NONE" ? "NONE" : "texture/" ~ name ~ ".png";
			setprop("/systems/plate/file", file);
			setprop("/systems/rear_plate/file", name == "NONE" ? "plate/texture/e-tron.png" : "plate/" ~ file);
		}, 0);
		# A click paints the car at once.
		var y = me._heading(36, me._t("涂装", "Livery"));
		var selector = liveries.liverySelector;
		selector.updateList();
		return me._grid(y, 2, selector.items, "/" ~ selector.texturePropertyBase ~ selector.textureProp,
			func selector.selectedName(), func(name) selector.applyTexture(name));
	},

	_chassis: func {
		var w = me._width;
		var half = int((w - 6) / 2);
		var third = int((w - 12) / 3);
		var y = me._heading(0, me._t("方向盘行程", "Steering wheel travel"));
		var normal = me._button(0, y, third, me._t("普通", "Normal"), func followme.setSteeringTravelToNormal());
		var long = me._button(third + 6, y, third, me._t("长", "Long"), func followme.setSteeringTravelToMax());
		var direct = me._button(2 * (third + 6), y, third, "1:1", func followme.setSteeringTravelToMin());
		me._watch("/controls/steering_wheel/steering_limit-deg", func(v) {
			normal(v != nil and math.abs(v - 450) < 1);
			long(v != nil and math.abs(v - 900) < 1);
			direct(v != nil and math.abs(v - 45) < 1);
		});
		y = me._heading(y + 50, me._t("转向灯", "Turn signals"));
		me._checkbox(0, y, w, me._t("转弯后自动回正", "Cancel after a turn"), "/systems/indicator-self-cancel");
		# The tyre model computes the rolling resistance itself.
		if (!me._isTyreModel) {
			y = me._heading(y + 50, me._t("轮胎", "Tyres"));
			me._bushTyre = me._button(0, y, w, me._t("魔法越野胎，几乎没有滚动阻力", "Magic bush tyres, with little resistance"), func {
				if (getprop("/fdm/jsbsim/gear/unit/rolling_friction_coeff") < 0.03) followme.resumeRollingFriction();
				else followme.reduceRollingFriction();
				vehicleDialog._tick("chassis");
			}, 1);
		}
		y = me._heading(y + 50, me._t("气囊与碰撞检测", "Airbags and crash detection"));
		me._safetyState = me._text(me._body, w, y - 12, "", 12, me._secondary, 0, "right-center");
		if (isChinese) me._safetyState.setFont(hanFont);
		me._button(0, y, half, me._t("更换气囊并开启", "Replace Airbags"), func { followme.safety.init(); vehicleDialog._tick("chassis"); });
		me._button(w - half, y, half, me._t("关闭", "Switch Off"), func { followme.safety.reset(); vehicleDialog._tick("chassis"); });
		me._text(me._body, 0, y + 37, me._t("关闭后一直停用，直到更换气囊", "Once off, it stays off until the airbags are replaced."), 12, me._secondary);
		return y + 45;
	},

	_controls: func {
		var w = me._width;
		var y = me._heading(0, me._t("键盘刹车力度", "Keyboard braking intensity"));
		me._brakeSlider(y);
		y = me._heading(y + 50, me._t("转向", "Steering"));
		me._realistic = me._button(0, y, w, me._t("拟真转向（试验功能）", "Realistic steering (experimental)"), func {
			if (followme.steeringAssistance.mode == 1) followme.disableAdvancedSteering();
			else followme.enableAdvancedSteering();
			vehicleDialog._tick("controls");
		}, 1);
		me._text(me._body, 30, y + 33, me._t("先在“底盘与安全”里把方向盘行程设为“普通”", "Needs Normal travel under Chassis & Safety."), 12, me._secondary);
		y = me._heading(y + 66, me._isTyreModel ? me._t("驾驶员体重和同车人员", "Driver weight and company") : me._t("同车人员", "Company"));
		# Only the tyre model's FDM carries the occupants' weight. The co-driver
		# adds /systems/occupants/codriver-kg on the rear right seat.
		if (me._isTyreModel) {
			me._choices(y, "/systems/occupants/driver-kg", [["50 kg", 50], ["60 kg", 60], ["75 kg", 75], ["90 kg", 90]]);
			y += 32;
		}
		me._checkbox(0, y, w, me._t("副驾驶", "Co-driver"), "/systems/codriver-enable");
		y = me._heading(y + 50, me._t("画面", "Graphics"));
		me._checkbox(0, y, w, me._t("旧版灯光，供没有合成器的版本使用", "ALS lights, for versions without Compositor"), "/systems/enable_als_lights");
		return y + 25;
	},
};
