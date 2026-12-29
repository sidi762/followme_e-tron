# A window whose pages are drawn with the helpers in page.nas, one for each tab. It
# leaves FlightGear's steering and brake keys alone, so it can stay open on the road.
# The vehicle window can hold the same tabs and pages instead, one at a time.
io.include("window.nas");
io.include("page.nas");

var TabbedWindow = {
	parents: [VehiclePage],
	_width: 364,
	_window: nil, _position: nil, _host: nil,
	# Set by the window: _title, _id, _height, _page (the first one shown) and _tabs as
	# [name, Chinese, English]. _start(root, page) makes _pages (by name) and shows one,
	# _stop() ends what _start began. _canLeave tells whether the tabs may turn.
	_canLeave: func 1,
	_onShow: func(page) {},

	open: func(page=nil) {
		if (me._window == nil) me._start(me._create(), page);
		else {
			me._window.raise();
			if (page != nil) me._show(page);
		}
	},
	close: func {
		if (me._window == nil) return;
		me._stop();
		me._destroy();
	},
	# host: the window with its canvas display, the group to draw in and its scale.
	attach: func(host) {
		me.close();
		me._host = host;
		(me._window, me._display, me._scale) = [host.window, host.display, host.scale];
		me._buildTabs(host.group);
		me._start(host.group, nil);
	},
	# The own window has to stay while its tabs may not turn.
	canAttach: func me._window == nil or me._canLeave(),

	# Returns the group to draw in. _scale is the size on the screen for a unit in it.
	_create: func {
		var w = me;
		var win = me._window = canvas.Window.new([me._width, me._height], "dialog", me._id, 0);
		win.setTitle(me._title);
		win.onClose = func w.close();
		# The new window is centred, which gives the size of the desktop. Leave the view of
		# the road clear, including on narrow or short displays.
		var (x, y) = win.getPosition();
		var (dw, dh) = [2*x + me._width + 2, 2*y + me._height + 24];
		var k = me._scale = math.min(1, (dw - 12) / me._width, (dh - 62) / me._height);
		var (cw, ch) = [int(k * me._width), int(k * me._height)];
		var start = me._position == nil ? [dw - cw - 20, 54] : me._position;
		win.setSize(cw, ch);
		win.setPosition(math.clamp(start[0], 4, dw - cw - 4), math.clamp(start[1], 34, dh - ch - 10));
		me._display = win.createCanvas();
		me._display.set("background", me._bg)
			.setInt("size[0]", 2*cw).setInt("size[1]", 2*ch)
			.setInt("view[0]", me._width).setInt("view[1]", me._height)
			.setBool("mipmapping", 1);
		styleVehicleWindow(win);
		var root = me._display.createGroup();
		me._box(root, 0, 0, me._width, me._height, me._bg);
		me._buildTabs(root);
		return root;
	},
	_destroy: func {
		var (win, host) = [me._window, me._host];
		if (host == nil) me._position = win.getPosition();
		me._window = me._display = me._pages = me._faces = me._host = nil;
		if (host == nil) win.del();
		else host.group.removeAllChildren();
	},

	_buildTabs: func(root) {
		var w = me;
		me._box(root, 16, 8, 332, 30, "#e2e6eb", 8);
		me._faces = {};
		var width = 328 / size(me._tabs);
		forindex (var i; me._tabs) (func {
			var tab = w._tabs[i];
			var g = root.createChild("group", "tab-" ~ tab[0]).setTranslation(18 + i * width, 10);
			w._faces[tab[0]] = {face: w._box(g, 0, 0, width, 26, "#ffffff", 7),
				title: w._label(g, width / 2, 13, w._t(tab[1], tab[2]), 14, w._ink, 1, "center-center")};
			g.addEventListener("click", func(e) {
				if (e.button == 0 and w._canLeave()) w._show(tab[0]);
			});
		})();
	},
	_show: func(page) {
		me._page = page;
		foreach (var name; keys(me._faces)) {
			me._pages[name].setVisible(name == page);
			me._faces[name].face.set("fill", name == page ? "#ffffff" : "#e2e6eb");
			me._faces[name].title.set("fill", name == page ? me._ink : me._muted);
		}
		me._onShow(page);
		me._update();
	},
};
