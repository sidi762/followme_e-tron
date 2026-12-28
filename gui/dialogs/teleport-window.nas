# Teleport window: joins a multiplayer pilot and returns to where the trip began.
# Opened from Follow Me EV > Teleport. It reads the pilots only while it is open.
io.include("base/window.nas");
io.include("base/page.nas");

var teleportWindow = {
	parents: [VehiclePage],
	_width: 364, _height: 424, _rowCount: 5, _rowHeight: 56,
	_window: nil, _position: nil,

	open: func {
		if (me._window != nil) {
			me._window.raise();
			return;
		}
		var w = me;
		me._nodes = {};
		me._cache = {};
		me._first = 0;
		me._order = [];
		if (followme.teleport.state != "travelling") followme.teleport.state = "idle";
		# Keep the mouse targets live without taking FlightGear's steering and brake keys.
		var win = me._window = canvas.Window.new([me._width, me._height], "dialog", "followme-teleport", 0);
		win.setTitle("Teleport");
		win.onClose = func w.close();
		var (x, y) = win.getPosition();
		var (dw, dh) = [2*x + me._width + 2, 2*y + me._height + 24];
		var k = math.min(1, (dw - 12) / me._width, (dh - 62) / me._height);
		var (cw, ch) = [int(k * me._width), int(k * me._height)];
		var start = me._position == nil ? [dw - cw - 20, 54] : me._position;
		win.setSize(cw, ch);
		win.setPosition(math.clamp(start[0], 4, dw - cw - 4), math.clamp(start[1], 34, dh - ch - 10));
		var display = win.createCanvas();
		display.set("background", me._bg)
			.setInt("size[0]", 2*cw).setInt("size[1]", 2*ch)
			.setInt("view[0]", me._width).setInt("view[1]", me._height)
			.setBool("mipmapping", 1);
		styleVehicleWindow(win);
		me._build(display.createGroup());
		me._disconnectWheel = bindVehicleScroll(win, me._list,
			{_max_scroll: [0, 1], _size: [k * 332, k * me._rowCount * me._rowHeight],
			 scrollBy: func(x, y) w._scroll(y < 0 ? -1 : 1)}, 1);
		me._update();
		display.update();
		me._timer = maketimer(1, me, me._update);
		me._timer.start();
	},
	close: func {
		if (me._window == nil) return;
		me._timer.stop();
		me._disconnectWheel();
		me._position = me._window.getPosition();
		var win = me._window;
		me._window = me._rows = me._list = me._timer = me._back = nil;
		win.del();
	},

	_build: func(root) {
		var w = me;
		var n = me._nodes;
		me._box(root, 0, 0, me._width, me._height, me._bg);
		me._label(root, 16, 18, me._t("在线玩家", "Online pilots"), 13, me._muted);
		n.count = me._label(root, 348, 18, "", 13, me._muted, 1, "right-center", 1);
		me._list = root.createChild("group", "pilots").setTranslation(16, 32);
		me._box(me._list, 0, 0, 332, me._rowCount * me._rowHeight, "#ffffff", 12);
		me._thumb = me._list.createChild("path").set("fill", me._gray);
		n.empty = me._label(me._list, 166, 126, me._t("没有在线玩家", "Nobody else is online"), 16, me._ink, 1, "center-center");
		n.hint = me._label(me._list, 166, 152, me._t("从 Multiplayer 菜单连接服务器后，这里会列出玩家",
			"Connect to a server from the Multiplayer menu"), 12, me._muted, 0, "center-center");
		me._rows = [];
		for (var i = 0; i < me._rowCount; i += 1) append(me._rows, me._row(i));
		n.status = me._label(root, 16, 332, "", 13, me._muted);
		n.whom = me._label(root, 0, 332, "", 13, me._muted, 0, "left-center", 1);
		me._back = me._button(root, 16, 356, 332, "teleport-back", "blue", func {
			if (followme.teleport.goBack()) w._destination = nil;
			w._update();
		});
		me._label(root, 182, 411, me._t("到达后停在对方身后，并拉起驻车制动", "You arrive behind the pilot with the parking brake on"),
			11, me._muted, 0, "center-center");
	},
	_row: func(i) {
		var w = me;
		var g = me._list.createChild("group", "pilot-" ~ i).setTranslation(0, i * me._rowHeight);
		var row = {group: g, pilot: nil, shown: nil};
		if (i) me._line(g, 16, 0, 316, 0, me._gray);
		me._nodes["name" ~ i] = me._label(g, 16, 19, "", 15, me._ink, 1, "left-center", 1);
		# Chinese text stands apart from the numbers, as its font has only slanted digits.
		me._nodes["way" ~ i] = me._label(g, 16, 39, "", 12, me._muted);
		me._nodes["place" ~ i] = me._label(g, 46, 39, "", 12, me._muted, 0, "left-center", 1);
		var key = g.createChild("group", "pilot-go-" ~ i).setTranslation(240, 12);
		row.face = me._box(key, 0, 0, 76, 32, me._gray, 8);
		row.title = me._label(key, 38, 16, me._t("传送", "Join"), 14, "#ffffff", 1, "center-center");
		row.paint = func(hover=0) {
			row.face.set("fill", row.enabled ? w._buttonColors.blue[hover] : "#dfe4ea");
			row.title.set("fill", row.enabled ? "#ffffff" : "#687584");
		};
		key.addEventListener("mouseenter", func row.paint(1));
		key.addEventListener("mouseleave", func row.paint(0));
		key.addEventListener("click", func(e) {
			if (e.button != 0 or !row.enabled or row.pilot == nil) return;
			if (followme.teleport.goToPilot(row.pilot.node)) w._destination = row.pilot.callsign;
			w._update();
		});
		row.enabled = 0;
		return row;
	},

	_scroll: func(step) {
		me._first += step;
		me._update();
	},

	_compass: [["北", "N"], ["东北", "NE"], ["东", "E"], ["东南", "SE"], ["南", "S"], ["西南", "SW"], ["西", "W"], ["西北", "NW"]],
	_far: func(m) { return m < 1000 ? sprintf("%d m", m) : sprintf(m < 100000 ? "%.1f km" : "%.0f km", m / 1000); },

	# Nearest first, but only for pilots not listed yet: a row must not change
	# hands while the pointer is on its way to the button.
	_sorted: func(pilots) {
		var known = {};
		foreach (var p; pilots) known[p.callsign] = p;
		var list = [];
		foreach (var name; me._order) if (contains(known, name)) {
			append(list, known[name]);
			delete(known, name);
		}
		foreach (var p; sort(values(known), func(a, b) a.distance - b.distance)) append(list, p);
		me._order = [];
		foreach (var p; list) append(me._order, p.callsign);
		return list;
	},

	_destination: nil,
	# What the car is doing or what holds it back, and the pilot this is about.
	_message: func(obstacle) {
		var name = me._destination or "";
		if (obstacle == "travelling")
			return name == "" ? [me._t("正在返回出发点", "Returning to the starting point"), ""] : [me._t("正在前往", "On the way to"), name];
		if (obstacle == "swap") return [me._t("换电过程中不能传送", "Wait until the battery swap has finished"), ""];
		if (obstacle == "cable") return [me._t("请先拔下充电线", "Unplug the charge cable first"), ""];
		if (obstacle == "replay") return [me._t("回放时不能传送", "Not available during replay"), ""];
		var state = followme.teleport.state;
		if (state == "arrived")
			return name == "" ? [me._t("已返回出发点", "Back at the starting point"), ""] : [me._t("已到达", "Arrived at"), name];
		if (state == "failed") return [me._t("目的地的地景没有加载出来", "The scenery there did not load"), ""];
		return ["", ""];
	},

	_update: func {
		var pilots = me._sorted(followme.teleport.pilots());
		var count = size(pilots);
		var obstacle = followme.teleport.obstacle();
		me._first = math.clamp(me._first, 0, math.max(0, count - me._rowCount));
		me._put("count", count ? "" ~ count : "");
		me._nodes.empty.setVisible(!count);
		me._nodes.hint.setVisible(!count);
		forindex (var i; me._rows) {
			var row = me._rows[i];
			var index = me._first + i;
			row.pilot = index < count ? pilots[index] : nil;
			row.group.setVisible(row.pilot != nil);
			if (row.pilot == nil) continue;
			me._put("name" ~ i, row.pilot.callsign);
			var way = me._compass[math.mod(int(row.pilot.bearing / 45 + 0.5), 8)];
			me._put("way" ~ i, me._t(way[0], way[1]));
			me._put("place" ~ i, me._far(row.pilot.distance) ~ "   " ~ row.pilot.model);
			if (row.enabled != (obstacle == nil)) {
				row.enabled = obstacle == nil;
				row.paint();
			}
		}
		var track = me._rowCount * me._rowHeight - 16;
		var look = me._first ~ "/" ~ count;
		if (me._cache["thumb"] != look) {
			me._cache["thumb"] = look;
			me._thumb.setVisible(count > me._rowCount);
			if (count > me._rowCount) me._thumb.reset().rect(324, 8 + track * me._first / count, 4,
				track * me._rowCount / count, {"border-radius": 2});
		}
		var (message, whom) = me._message(obstacle);
		me._put("status", hasHanFont or whom == "" ? message : message ~ " " ~ whom);
		me._put("whom", hasHanFont ? whom : "");
		# The callsign follows the Chinese text, whose glyphs are 13 wide.
		if (whom != "") me._nodes.whom.setTranslation(22 + 13 * utf8.size(message), 332);
		var back = followme.teleport.origin != nil and obstacle == nil;
		if (me._cache["back"] != back) {
			me._cache["back"] = back;
			me._back.configure(me._t("返回出发点", "Return to the starting point"), back);
		}
	},
};
