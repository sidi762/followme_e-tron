# Teleport window: joins a multiplayer pilot, goes to an airport, a kept place, a
# battery swap station or coordinates, and gets a stuck car out. Opened from
# Follow Me EV > Teleport. Pilots are read while their page is open; the other
# lists are made once when their page is shown.
io.include("base/tabbed-window.nas");
io.include("base/ask-text.nas");

# Five rows of a list that scrolls by row. An entry has a title, detail as [Chinese,
# plain text] or a function that returns this, an action and its label, drop if a small
# cross can remove it, and asking if its button may be waiting for a second click.
var PlaceList = {
	_count: 5, _height: 52,
	new: func(group) {
		var m = {parents: [PlaceList, VehiclePage], _group: group, _nodes: {}, _cache: {}, _entries: [], _first: 0, _enabled: 1};
		m._box(group, 0, 0, 332, m._count * m._height, "#ffffff", 12);
		m._thumb = group.createChild("path").set("fill", m._gray);
		m._nodes.empty = m._label(group, 166, 116, "", 16, m._ink, 1, "center-center");
		m._nodes.hint = m._label(group, 166, 142, "", 12, m._muted, 0, "center-center");
		m._rows = [];
		for (var i = 0; i < m._count; i += 1) append(m._rows, m._row(i));
		# The list follows the pointer. Along its right edge the bar does.
		var start = nil;
		group.addEventListener("mousedown", func(e) { start = {y: e.localY, first: m._first, bar: e.localX > 316}; });
		group.addEventListener("drag", func(e) {
			var rows = (e.localY - start.y) / (start.bar ? m._travel : -m._height);
			m.scroll(math.round(start.first + rows) - m._first);
			e.stopPropagation();
		});
		return m;
	},
	_row: func(i) {
		var m = me;
		var g = me._group.createChild("group", "place-" ~ i).setTranslation(0, i * me._height);
		var row = {group: g, entry: nil};
		if (i) me._line(g, 16, 0, 316, 0, me._gray);
		me._nodes["title" ~ i] = me._label(g, 16, 18, "", 15, me._ink, 1);
		# Chinese text stands apart from the numbers, as its font spaces digits widely.
		me._nodes["han" ~ i] = me._label(g, 16, 37, "", 12, me._muted);
		me._nodes["plain" ~ i] = me._label(g, 16, 37, "", 12, me._muted, 0, "left-center", 1);
		row.key = me._smallButton(g, 240, 10, 76, 32, "place-go-" ~ i, func if (row.entry != nil) row.entry.run());
		row.cross = me._smallButton(g, 206, 13, 26, 26, "place-drop-" ~ i, func if (row.entry != nil) row.entry.drop());
		row.cross.configure("×", 1, "plain");
		return row;
	},
	show: func(entries, first=0) {
		me._entries = entries;
		me._first = first;
		me._paint();
	},
	enable: func(on) {
		if (me._enabled == on) return;
		me._enabled = on;
		me._paint();
	},
	scroll: func(step) {
		if (!step) return;
		me._first += step;
		me._paint();
	},
	# Writes the details again that change as the car moves.
	refresh: func me._paint(),
	tellEmpty: func(title, hint="") {
		me._put("empty", title);
		me._put("hint", hint);
	},
	# About how wide a text is. A Chinese character is as wide as it is high, and the
	# other characters of its font are half as wide.
	_wide: func(text, px) {
		var units = 0;
		var han = hasHanFont and holdsHan(text);
		for (var i = 0; i < utf8.size(text); i += 1) {
			var c = utf8.strc(text, i);
			units += c > 255 ? 1 : (han ? 0.5 : (c == ` ` ? 0.3 : 0.58));
		}
		return math.max(1, units * px);
	},
	_paint: func {
		var count = size(me._entries);
		me._first = math.clamp(me._first, 0, math.max(0, count - me._count));
		me._nodes.empty.setVisible(!count);
		me._nodes.hint.setVisible(!count);
		forindex (var i; me._rows) {
			var row = me._rows[i];
			var entry = row.entry = me._first + i < count ? me._entries[me._first + i] : nil;
			row.group.setVisible(entry != nil);
			if (entry == nil) continue;
			var detail = typeof(entry.detail) == "func" ? entry.detail() : entry.detail;
			var room = entry["drop"] != nil ? 186 : 218;
			if (me._cache["title" ~ i] != entry.title)
				me._nodes["title" ~ i].set("character-size", math.min(15, 15 * room / me._wide(entry.title, 15)));
			me._putName("title" ~ i, entry.title, 1);
			me._put("han" ~ i, detail[0]);
			var x = 16 + (detail[0] == "" ? 0 : me._wide(detail[0], 12) + 6);
			var plain = detail[1];
			var most = int((room + 16 - x) / 6.2);
			me._put("plain" ~ i, size(plain) > most ? substr(plain, 0, most - 2) ~ "..." : plain);
			if (me._cache["x" ~ i] != x) {
				me._cache["x" ~ i] = x;
				me._nodes["plain" ~ i].setTranslation(x, 37);
			}
			var asking = entry["asking"] != nil and entry.asking();
			row.key.configure(asking ? me._t("确认？", "Confirm") : entry.label,
				entry["always"] != nil ? entry.always : me._enabled, asking ? "green" : "blue");
			row.cross.group.setVisible(entry["drop"] != nil);
		}
		var track = me._count * me._height - 16;
		var look = me._first ~ "/" ~ count;
		if (me._cache["thumb"] == look) return;
		me._cache["thumb"] = look;
		me._thumb.setVisible(count > me._count);
		me._travel = track; # of the bar for one row
		if (count > me._count) {
			var length = math.max(16, track * me._count / count);
			me._travel = (track - length) / (count - me._count);
			me._thumb.reset().rect(324, 8 + me._travel * me._first, 4, length, {"border-radius": 2});
		}
	},
};

var teleportWindow = {
	parents: [TabbedWindow],
	_title: "Teleport", _id: "followme-teleport",
	_height: 440, _page: "pilots",
	_tabs: [["pilots", "玩家", "Pilots"], ["airports", "机场", "Airports"], ["places", "地点", "Places"], ["rescue", "脱困", "Rescue"]],

	_start: func(root, page) {
		var w = me;
		me._nodes = {};
		me._cache = {};
		me._order = [];
		me._airport = nil;
		me._search = "";
		me._trigger = nil;
		if (followme.teleport.state != "travelling") followme.teleport.state = "idle";
		me._build(root);
		me._disconnectWheel = bindVehicleScroll(me._window, me._list._group,
			{_max_scroll: [0, 1], _size: [me._scale * 332, me._scale * me._list._count * me._list._height],
			 scrollBy: func(x, y) w._list.scroll(y < 0 ? -1 : 1)}, 1);
		me._show(page == nil ? me._page : page);
		me._display.update();
		me._timer = maketimer(1, me, me._update);
		me._timer.simulatedTime = 0;
		me._timer.start();
	},
	_stop: func {
		me._timer.stop();
		me._disconnectWheel();
		me._list = me._timer = me._back = nil;
	},

	_build: func(root) {
		var w = me;
		var n = me._nodes;
		var header = func(name) {
			var page = {parents: [VehiclePage], _group: root.createChild("group", name ~ "-page").setTranslation(0, 46)};
			w._pages[name] = page;
			return page._group;
		};
		me._pages = {};

		var g = header("pilots");
		me._label(g, 16, 16, me._t("在线玩家", "Online pilots"), 13, me._muted);
		n.count = me._label(g, me._t(76, 108), 16, "", 13, me._muted, 1, "left-center", 1);
		me._behind = me._smallButton(g, 156, 0, 94, 32, "stop-behind", func w._setAhead(0));
		me._front = me._smallButton(g, 254, 0, 94, 32, "stop-ahead", func w._setAhead(1));

		g = header("airports");
		me._return = me._smallButton(g, 16, 0, 32, 32, "airport-list", func {
			if (w._airport != nil and w._spot == "") w._airport = nil;
			w._spot = w._search = "";
			w._fill();
		});
		me._return.configure("‹", 1, "plain");
		n.where = me._label(g, 16, 16, "", 13, me._muted);
		n.whereLatin = me._label(g, 56, 16, "", 13, me._ink, 1, "left-center", 1);
		me._find = me._smallButton(g, 258, 0, 90, 32, "airport-find", func w._ask());

		g = header("places");
		me._keep = me._smallButton(g, 16, 0, 162, 32, "place-keep", func w._askName());
		me._keep.configure(me._t("收藏当前位置", "Keep this place"), 1, "plain");
		me._goTo = me._smallButton(g, 186, 0, 162, 32, "place-coordinates", func {
			if (w._armed("#coordinates")) w._confirm("#coordinates", func followme.teleport.go(w._typed));
			else w._askCoordinates();
		});

		g = header("rescue");
		me._label(g, 16, 16, me._t("车辆脱困和存档", "Free a stuck car, or save and restore it"), 13, me._muted);

		me._list = PlaceList.new(root.createChild("group", "places").setTranslation(16, 86));
		n.status = me._label(root, 16, 364, "", 13, me._muted);
		n.whom = me._label(root, 0, 364, "", 13, me._muted, 0, "left-center", 1);
		me._back = me._button(root, 16, 384, 332, "teleport-back", "blue", func w._confirm("#back", func followme.teleport.goBack()));
	},

	_onShow: func(page) {
		me._notice = nil;
		me._spot = "";
		me._fill();
	},
	_compass: [["北", "N"], ["东北", "NE"], ["东", "E"], ["东南", "SE"], ["南", "S"], ["西南", "SW"], ["西", "W"], ["西北", "NW"]],
	_far: func(m) { return m < 1000 ? sprintf("%d m", m) : sprintf(m < 100000 ? "%.1f km" : "%.0f km", m / 1000); },
	# A kind of place, if any, the direction and distance from the car now, and more.
	_detail: func(kind, spot, more="") {
		var w = me;
		if (more != "") more = "   " ~ more;
		return func {
			var here = geo.aircraft_position();
			var way = w._compass[math.mod(int(here.course_to(spot) / 45 + 0.5), 8)];
			var far = w._far(here.distance_to(spot)) ~ more;
			if (isChinese) return [(kind == "" ? "" : kind ~ "  ") ~ way[0], far];
			return ["", (kind == "" ? "" : kind ~ "   ") ~ way[1] ~ "   " ~ far];
		};
	},
	_go: func(run) {
		me._notice = nil;
		run();
		me._update();
	},
	# A trip starts with the second click on its button, which asks for it for six
	# seconds. The second half of a double click does not count. key names the trip, as
	# the rows are made anew while they are in view.
	_arm: func(key) {
		(me._trigger, me._armedAt) = [key, systime()];
		me._update();
	},
	_armed: func(key) { return me._trigger == key and systime() - me._armedAt < 6; },
	_confirm: func(key, run) {
		if (!me._armed(key)) me._arm(key);
		elsif (systime() - me._armedAt > 0.4) {
			me._trigger = nil;
			me._go(run);
		}
	},
	_trip: func(title, detail, run) {
		var w = me;
		var entry = me._entry(title, detail, nil);
		var key = "to " ~ title;
		entry.asking = func w._armed(key);
		entry.run = func w._confirm(key, run);
		return entry;
	},
	_entry: func(title, detail, run, label=nil) {
		var w = me;
		return {title: title, detail: detail, run: func w._go(run), label: label == nil ? me._t("传送", "Go") : label};
	},

	# Makes the list of the page in view.
	_fill: func {
		me._trigger = nil;
		if (me._page == "pilots") {
			me._list.tellEmpty(me._t("没有在线玩家", "Nobody else is online"),
				me._t("从 Multiplayer 菜单连接服务器后，这里会列出玩家", "Connect to a server from the Multiplayer menu"));
			me._list.show(me._pilots());
			me._setAhead(followme.teleport.ahead);
		} elsif (me._page == "airports") me._fillAirports();
		elsif (me._page == "places") me._list.show(me._places());
		else me._list.show(me._rescues());
	},

	_setAhead: func(on) {
		followme.teleport.ahead = on;
		me._behind.configure(me._t("停在后方", "Stop behind"), 1, on ? "plain" : "blue");
		me._front.configure(me._t("停在前方", "Stop ahead"), 1, on ? "blue" : "plain");
	},
	# Nearest first, but only for pilots not listed yet: a row must not change
	# hands while the pointer is on its way to the button.
	_pilots: func {
		var known = {};
		foreach (var p; followme.teleport.pilots()) known[p.callsign] = p;
		var list = [];
		foreach (var name; me._order) if (contains(known, name)) {
			append(list, known[name]);
			delete(known, name);
		}
		foreach (var p; sort(values(known), func(a, b) a.distance - b.distance)) append(list, p);
		me._order = [];
		var entries = [];
		foreach (var p; list) (func {
			var pilot = p;
			append(me._order, pilot.callsign);
			append(entries, me._trip(pilot.callsign, me._detail("", pilot.spot, pilot.model),
				func followme.teleport.goToPilot(pilot.node)));
		})();
		me._put("count", size(list) ? "" ~ size(list) : "");
		return entries;
	},

	_fillAirports: func {
		var w = me;
		var entries = [];
		if (me._airport == nil) {
			foreach (var a; followme.teleport.airports(me._search)) (func {
				var airport = a;
				var entry = w._entry(airport.id, w._detail("", airport.spot, airport.name), func {
					(w._airport, w._spot) = [airport, ""];
					w._fill();
				}, w._t("选择", "Open"));
				entry.always = 1;
				append(entries, entry);
			})();
			me._list.tellEmpty(me._t("没有找到机场", "No airport found"), me._t("请输入 ICAO 代码的前几位", "Type the first letters of the ICAO code"));
		} else {
			foreach (var s; followme.teleport.spots(me._airport.id)) (func {
				var spot = s;
				if (w._spot != "" and find(w._spot, string.uc(spot.title)) < 0) return;
				append(entries, w._trip(spot.title, spot.runway ? [w._t("跑道起点", ""), w._t("", "Start of the runway")]
					: [w._t("停机位", ""), w._t("", "Parking stand")], func followme.teleport.go(spot)));
			})();
			me._list.tellEmpty(me._t("没有找到停机位", "No stand found"));
		}
		var searching = me._airport != nil or me._search != "";
		me._return.group.setVisible(searching);
		me._put("where", searching ? "" : me._t("最近的机场", "Closest airports"));
		me._put("whereLatin", me._airport == nil ? me._search : me._airport.id ~ (me._spot != "" ? "  " ~ me._spot : "  " ~ me._airport.name));
		me._find.configure(me._airport == nil ? me._t("输入代码", "Find code") : me._t("查找", "Find stand"), 1, "plain");
		me._list.show(entries);
	},
	_askAt: func(title, label, text, done) {
		var (x, y) = me._window.getPosition();
		var w = me;
		me._asking = askText(title, label, text, [x + (me._host == nil ? 30 : 196), y + 90], func(answer) { if (w._window != nil) done(answer); });
	},
	_ask: func {
		var w = me;
		if (me._airport == nil) me._askAt("Airport", me._t("机场 ICAO 代码，可以只输入开头", "ICAO code, or its first letters"), me._search, func(text) {
			w._search = string.uc(text);
			w._fill();
		});
		else me._askAt("Stand", me._t("停机位或跑道名称的一部分", "Part of the name of a stand or runway"), me._spot, func(text) {
			w._spot = string.uc(text);
			w._fill();
		});
	},

	# Kept places first, then where the last trips went, then the swap stations.
	_places: func {
		var w = me;
		var entries = [];
		var add = func(place, kind, drop=nil) {
			var spot = geo.Coord.new().set_latlon(place.lat, place.lon);
			var entry = w._trip(place.name, w._detail(kind, spot), func followme.teleport.go(place));
			if (drop != nil) entry.drop = drop;
			append(entries, entry);
		};
		var kept = {};
		foreach (var p; followme.teleport.saved()) (func {
			var name = p.name;
			kept[name] = 1;
			add(p, w._t("收藏", "Kept"), func {
				followme.teleport.forget(name);
				w._list.show(w._places(), w._list._first);
			});
		})();
		foreach (var p; followme.teleport.recent) if (!contains(kept, p.name)) add(p, me._t("最近", "Recent"));
		foreach (var r; followme.g318Stations.nearby()) (func {
			var station = r.station;
			var name = followme.g318Stations.name(station.key, station.name);
			append(entries, w._trip(name, w._detail(w._t("换电站", "Swap station"), station.coord),
				func followme.teleport.goToStation(station, name)));
		})();
		return entries;
	},
	_askName: func {
		var w = me;
		var near = airportinfo();
		var name = "Place " ~ (size(followme.teleport.saved()) + 1);
		if (near != nil and geo.aircraft_position().distance_to(geo.Coord.new().set_latlon(near.lat, near.lon)) < 5000) name = near.id ~ " " ~ name;
		me._askAt("Keep this place", me._t("给这个位置起个名字", "A name for this place"), name, func(text) {
			followme.teleport.keep(text);
			w._notice = [w._t("已收藏", "Kept"), text];
			w._list.show(w._places());
			w._update();
		});
	},
	_askCoordinates: func {
		var w = me;
		me._askAt("Coordinates", me._t("纬度在前，经度在后", "Latitude, then longitude") ~ ":  30.075, 101.613", "", func(text) {
			var spot = followme.teleport.parse(text);
			if (spot == nil) {
				w._notice = [w._t("看不懂这个经纬度", "These are no coordinates"), ""];
				w._update();
				return;
			}
			w._typed = {lat: spot[0], lon: spot[1], heading: getprop("/orientation/heading-deg"),
				name: sprintf("%.4f, %.4f", spot[0], spot[1])};
			w._notice = nil;
			w._arm("#coordinates");
		});
	},

	_rescues: func {
		var w = me;
		var text = func(zh, en) [w._t(zh, ""), w._t("", en)];
		var saved = getprop("/save/latitude-deg") != nil;
		var entries = [
			me._entry(me._t("就近脱困", "Nearest road"), text("到最近的道路或干燥地面", "Or dry ground, up to 500 m away"),
				func followme.teleport.goNearby(), me._t("脱困", "Move")),
			me._entry(me._t("原地复位", "Reset here"), text("重新落在当前位置", "Sets the car down again"),
				func followme.resetOnPosition(), me._t("复位", "Reset")),
			me._entry(me._t("翻正车辆", "Flip upright"), text("翻车后转回四轮着地", "After the car rolled over"), func {
				setprop("/orientation/roll-deg", 0);
				setprop("/velocities/groundspeed-kt", 0);
			}, me._t("翻正", "Flip")),
			me._entry(me._t("保存车辆状态", "Save the car"), text("位置、电量、车灯和车门", "Position, battery, lamps, doors"), func {
				followme.save();
				w._notice = [w._t("已保存，退出模拟前有效", "Saved until you quit FlightGear"), ""];
				w._list.show(w._rescues());
			}, me._t("保存", "Save")),
			me._entry(me._t("恢复车辆状态", "Restore the car"), saved ? text("回到上次保存的状态", "As it was last saved")
				: text("还没有保存过", "Nothing saved yet"), func {
				followme.resume();
				setprop("/velocities/groundspeed-kt", 0);
				setprop("/position/altitude-agl-ft", 0);
			}, me._t("恢复", "Restore")),
		];
		entries[3].always = 1;
		if (!saved) entries[4].always = 0;
		return entries;
	},

	_notice: nil,
	# What the car is doing or what holds it back, and the place this is about.
	_message: func(obstacle) {
		var place = followme.teleport.place;
		var name = place == nil or !contains(place, "name") ? "" : place.name;
		var rescued = place != nil and contains(place, "paved");
		if (obstacle == "travelling")
			return rescued ? [me._t("正在移到能开的地方", "Moving to where it can drive"), ""]
				: name == "" ? [me._t("正在返回出发点", "Returning to the starting point"), ""] : [me._t("正在前往", "On the way to"), name];
		if (obstacle == "swap") return [me._t("换电过程中不能传送", "Wait until the battery swap has finished"), ""];
		if (obstacle == "cable") return [me._t("请先拔下充电线", "Unplug the charge cable first"), ""];
		if (obstacle == "replay") return [me._t("回放时不能传送", "Not available during replay"), ""];
		if (me._armed("#coordinates")) return [me._t("确认后前往", "Confirm to go to"), me._typed.name];
		if (me._notice != nil) return me._notice;
		var state = followme.teleport.state;
		if (state == "arrived")
			return rescued ? [place.paved ? me._t("已移到最近的道路", "Moved to the closest road") : me._t("已移到干燥地面", "Moved to dry ground"), ""]
				: name == "" ? [me._t("已返回出发点", "Back at the starting point"), ""] : [me._t("已到达，驻车制动已拉起", "Parking brake on. Arrived at"), name];
		if (state == "failed") return [me._t("目的地的地景没有加载出来", "The scenery there did not load"), ""];
		return ["", ""];
	},

	_update: func {
		var obstacle = followme.teleport.obstacle();
		me._list.enable(obstacle == nil);
		var typed = me._armed("#coordinates");
		me._goTo.configure(typed ? me._t("确认？", "Confirm") : me._t("输入经纬度", "Coordinates"), obstacle == nil, typed ? "green" : "plain");
		if (me._page == "pilots") me._list.show(me._pilots(), me._list._first);
		else me._list.refresh();
		# An arrival changes the order of the places and adds a recent one.
		var arrived = followme.teleport.state == "arrived";
		if (arrived and !me._cache["arrived"] and (me._page == "places" or me._airport == nil and me._page == "airports")) me._fill();
		me._cache["arrived"] = arrived;

		var (message, whom) = me._message(obstacle);
		# A kept place may have a Chinese name while the texts are English.
		if (isChinese or whom == "") me._put("status", message);
		else me._putName("status", message ~ " " ~ whom);
		me._putName("whom", isChinese ? whom : "");
		# The name follows the Chinese text, whose glyphs are 13 wide.
		if (whom != "") me._nodes.whom.setTranslation(22 + 13 * utf8.size(message), 364);
		var back = followme.teleport.origin == nil or obstacle != nil ? 0 : (me._armed("#back") ? 2 : 1);
		if (me._cache["back"] != back) {
			me._cache["back"] = back;
			me._back.configure(back == 2 ? me._t("确认返回出发点？", "Confirm the return") : me._t("返回出发点", "Return to the starting point"),
				back, back == 2 ? "green" : "blue");
		}
	},
};
