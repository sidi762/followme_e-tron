io.include("window.nas");
io.include("page.nas");

# Shared Canvas window lifecycle, settings controls and keyboard focus. A dialog
# lists its pages in _sections as [Chinese, English, [[name, Chinese, English], ...]].
# _build(name) draws a page into me._body when it is first shown and returns its
# height. _tick(name) runs twice a second for the page in view. _panels gives, by page name, a TabbedWindow
# that draws the page while it is in view.
var SettingsDialog = {
	_window: nil,
	_side: 142, # width of the list of pages
	_height: 470, # of all pages, so that nothing moves when they turn
	_panels: {},
	_bg: "#f5f5f7",
	_ink: "#1d1d1f",
	_secondary: "#515158",
	_blue: "#005bc4",
	_font: "LiberationFonts/LiberationSans-Regular.ttf",
	_bold: "LiberationFonts/LiberationSans-Bold.ttf",

	# FlightGear owns the named dialog lifecycle. Its XML open/close hooks
	# call the two Canvas methods below, including during a GUI reset.
	open: func(page=nil) {
		if (me._window != nil) {
			me._window.raise();
			if (page != nil) me._show(page);
			return;
		}
		if (page != nil) me._page = page;
		fgcommand("dialog-show", props.Node.new({"dialog-name": me._dialogName}));
	},

	close: func {
		if (me.is_open()) fgcommand("dialog-close", props.Node.new({"dialog-name": me._dialogName}));
	},

	_openCanvas: func {
		# FlightGear next moved the Canvas desktop to /canvas/desktop; 2024.1 uses /sim/gui/canvas.
		var desktopW = getprop("/canvas/desktop/size[0]");
		var desktopH = getprop("/canvas/desktop/size[1]");
		if (desktopW == nil) desktopW = getprop("/sim/gui/canvas/size[0]");
		if (desktopH == nil) desktopH = getprop("/sim/gui/canvas/size[1]");
		var w = math.min(540, desktopW - 16);
		me._width = w - me._side - 48;
		me._listeners = [];
		me._pickers = {};
		var dialog = me;
		var win = canvas.Window.new([w, 300], "dialog", me._id);
		me._window = win;
		win.setTitle(me._title);
		win.onClose = func dialog.close();
		me._canvas = win.createCanvas();
		me._canvas.set("background", me._bg);
		var h = math.min(me._height, math.max(120, desktopH - 68));
		win.setSize(w, h);
		win.setPosition(math.clamp(100, 4, desktopW - w - 4),
			math.clamp(100, 30, desktopH - h - 36));
		me._canvas.setInt("size[0]", 2 * w).setInt("size[1]", 2 * h);
		me._canvas.setInt("view[0]", w).setInt("view[1]", h);
		me._canvas.setBool("mipmapping", 1);
		styleVehicleWindow(win);
		me._pages = {};
		me._order = [];
		foreach (var section; me._sections) foreach (var entry; section[2]) {
			append(me._order, entry[0]);
			me._addPage(entry[0], w - me._side - 14, h);
		}
		me._buildSidebar(h);
		me._canvas.addEventListener("keydown", func(e) dialog._key(e));
		me._canvas.addEventListener("wm.focus-out", func dialog._dismissPicker(0));
		me._timer = maketimer(0.5, func dialog._tick(dialog._page));
		me._timer.simulatedTime = 0;
		if (!me._canShow(me._page)) me._page = me._order[0];
		me._show(me._page);
		me._timer.start();
		me._canvas.update();
	},

	# All pages stay in view as a list on the left, under the titles of their sections.
	_buildSidebar: func(h) {
		var dialog = me;
		var root = me._canvas.createGroup("sidebar");
		root.createChild("path").rect(10, 10, me._side, h - 20, {"border-radius": 8}).set("fill", "#e8e9ed");
		me._captions = [];
		# Rows move closer together where the display is low.
		var k = math.min(1, (h - 32) / (32 * size(me._sections) + 32 * size(me._order)));
		var y = 16;
		foreach (var section; me._sections) {
			append(me._captions, me._text(root, 22, y + 12 * k, me._t(section[0], section[1]), 12, me._secondary));
			y += 24 * k;
			foreach (var entry; section[2]) (func {
				var name = entry[0];
				var g = root.createChild("group", "page-" ~ name).setTranslation(16, y);
				var state = {on: 0, hover: 0, muted: 0};
				var face = g.createChild("path").rect(0, 0, dialog._side - 12, 30 * k, {"border-radius": 6});
				var title = dialog._text(g, 10, 15 * k, dialog._t(entry[1], entry[2]), 14, dialog._ink);
				var paint = func {
					face.set("fill", state.on ? "#005bc4" : (state.hover ? "#d9dbe1" : "#e8e9ed"));
					title.set("fill", state.on ? "#ffffff" : (state.muted ? "#85868d" : dialog._ink));
				};
				g.addEventListener("mouseenter", func { state.hover = 1; paint(); });
				g.addEventListener("mouseleave", func { state.hover = 0; paint(); });
				g.addEventListener("click", func dialog._show(name));
				dialog._pages[name].mark = func(on) { state.on = on; paint(); };
				dialog._pages[name].mute = func(muted) { if (state.muted != muted) { state.muted = muted; paint(); } };
				y += 32 * k;
			})();
			y += 8 * k;
		}
	},
	_addPage: func(name, w, h) {
		var page = me._pages[name] = {host: me._canvas.createGroup("content-" ~ name).setTranslation(me._side + 14, 0),
			items: [], focus: -1, size: [w, h]};
		if (!contains(me._panels, name)) return;
		var panel = page.panel = me._panels[name]();
		# Panels do not scroll, so they shrink on a low display. Their margin of 16 ends
		# where the other pages begin.
		page.scale = math.min(1, h / panel._height, w / panel._width);
		page.host.setTranslation(me._side + 28 - 16 * page.scale, 0).setScale(page.scale);
	},
	_canShow: func(name) {
		var panel = me._pages[name]["panel"];
		return panel == nil or panel.canAttach();
	},
	_caption: func(i, note="") {
		var text = me._t(me._sections[i][0], me._sections[i][1]) ~ (note == "" ? "" : me._t("，", ", ") ~ note);
		me._captions[i].setText(text);
	},
	# Each page keeps its own scroll position, controls and focus.
	_buildPage: func(name) {
		var page = me._pages[name];
		var (w, h) = page.size;
		var scroll = page.scroll = styleVehicleScroll(canvas.gui.widgets.ScrollArea.new(page.host), [245/255, 245/255, 247/255]);
		var content = scroll.getContent();
		var extent = content.createChild("path").set("fill", "none");
		me._body = page.body = content.createChild("group", "options").setTranslation(14, 14);
		me._items = page.items;
		page.height = me._build(name) + 28;
		# Include the margins in the scrollable extent, even before fonts are laid out.
		extent.rect(0, 0, w - 1, page.height).update();
		scroll.setSize(w, h);
		scroll._view.vert.setVisible(page.height > h);
		scroll.update();
		me._bindWheel(page);
	},
	_bindWheel: func(page) {
		var dialog = me;
		page.disconnect = bindVehicleScroll(me._window, page.host, page.scroll, 28,
			func dialog._picker == nil and dialog._items == page.items);
	},
	_show: func(name) {
		var page = me._pages[name];
		var panel = page["panel"];
		# A panel may be busy, here or in a window of its own.
		if (!me._canShow(name)) {
			if (panel._host == nil) panel.open();
			return;
		}
		if (me._page != name) {
			var old = me._pages[me._page]["panel"];
			if (old != nil) {
				if (!old.canAttach()) return;
				old.close();
			}
			me._dismissPicker(0);
			me._onLeave(me._page, name);
			me._pages[me._page].focus = me._focusIndex;
			me._page = name;
		}
		if (panel == nil and page["scroll"] == nil) me._buildPage(name);
		foreach (var k; me._order) {
			me._pages[k].host.setVisible(k == name);
			me._pages[k].mark(k == name);
		}
		me._items = page.items;
		me._focusIndex = page.focus;
		# The steering and brake keys go to the car while a panel is in view.
		me._window._allowfocus = panel == nil;
		if (panel != nil) {
			me._window.clearFocus();
			if (panel._host == nil) panel.attach({window: me._window, display: me._canvas, group: page.host, scale: page.scale});
		} else {
			me._scroll = page.scroll;
			me._body = page.body;
			me._window.setFocus();
			me._body.setFocus();
		}
		me._tick(name);
	},
	_tick: func(name) {},
	# Called when page next replaces a page, and with nil when the window closes.
	_onLeave: func(name, next) {},

	is_open: func me._window != nil,
	toggle: func { if (me.is_open()) me.close(); else me.open(); },
	_picker: nil,

	_closeCanvas: func {
		if (me._window == nil) return;
		me._dismissPicker(0);
		foreach (var picker; values(me._pickers)) picker.disconnect();
		me._pickers = nil;
		me._timer.stop();
		foreach (var page; values(me._pages)) {
			if (page["disconnect"] != nil) page.disconnect();
			elsif (page["panel"] != nil and page.panel._host != nil) page.panel.close();
		}
		me._onLeave(me._page, nil);
		foreach (var id; me._listeners) removelistener(id);
		me._window.del();
		me._window = me._canvas = me._scroll = me._body = me._timer = nil;
		me._items = me._listeners = me._pages = me._captions = nil;
	},

	_t: func(zh, en) { return hasHanFont ? zh : en; },
	_text: func(parent, x, y, value, size, color, bold=0, align="left-center") {
		var font = bold ? me._bold : me._font;
		for (var i = 0; i < utf8.size(value); i += 1) if (utf8.strc(value, i) >= 0x2e80) { font = hanFont; break; }
		return parent.createChild("text").setText(value).setAlignment(align)
			.setFont(font).set("character-size", size)
			.set("font-resolution", size * 2).set("fill", color)
			.setTranslation(x, y);
	},

	# Focus follows the displayed row order and scrolls off-screen controls into view.
	_register: func(group, y, activate, focusStyle, keyboardAdjust=nil) {
		var index = size(me._items);
		append(me._items, {group: group, y: y + 10, activate: activate,
			paintFocus: focusStyle, adjust: keyboardAdjust});
		var dialog = me;
		group.addEventListener("mousedown", func(e) dialog._focus(index, 0));
	},

	_focus: func(index, keyboard) {
		if (me._focusIndex >= 0) me._items[me._focusIndex].paintFocus(0);
		me._focusIndex = index;
		var item = me._items[index];
		item.group.setFocus();
		item.paintFocus(keyboard);
		if (keyboard) {
			var top = me._scroll._content_pos[1];
			var height = me._window.getSize()[1];
			if (item.y < top) me._scroll.scrollTo(0, item.y - 6);
			elsif (item.y + 26 > top + height) me._scroll.scrollTo(0, item.y + 32 - height);
		}
	},

	_key: func(e) {
		if (me._picker != nil) { me._pickerKey(e); return; }
		if (e.key == "Escape" or e.key == "Esc") me.close();
		elsif (e.key == "Tab") {
			var count = size(me._items);
			if (!count or !me._pages[me._page].host.getVisible()) return;
			var i = me._focusIndex;
			me._focus(math.mod(i < 0 ? (e.shiftKey ? count - 1 : 0) :
				i + (e.shiftKey ? count - 1 : 1), count), 1);
		} elsif (e.key == "PageUp" or e.key == "PageDown") {
			var count = size(me._order);
			me._show(me._order[math.mod(vecindex(me._order, me._page) + (e.key == "PageUp" ? count - 1 : 1), count)]);
		} elsif (me._focusIndex >= 0) {
			var item = me._items[me._focusIndex];
			if ((e.key == "Enter" or e.key == " " or e.key == "Space") and item.activate != nil) item.activate();
			elsif (item.adjust != nil and (e.key == "Left" or e.key == "Right"))
				item.adjust(e.key == "Right" ? 1 : -1);
			else return;
		} else return;
		e.stopPropagation();
	},

	_watch: func(path, callback, initial=1) {
		append(me._listeners, setlistener(path, func(n) callback(n.getValue()), initial, 0));
	},

	_heading: func(y, title, x=0) {
		me._text(me._body, x, y + 7, title, 13, "#45454b", 1);
		return y + 19;
	},

	# Exclusive choices use a tint. Only independent settings draw a checkbox. Its
	# title may be [Chinese, Latin], as the Chinese font slants Latin letters.
	_button: func(x, y, w, title, action, checkbox=0) {
		var tail = nil;
		if (typeof(title) == "vector") (title, tail) = title;
		var g = me._body.createChild("group", title).setTranslation(x, y);
		var bg = g.createChild("path", "surface").rect(0.5, 0.5, w - 1, 24, {"border-radius": 6})
			.set("stroke-width", 1);
		var box = nil;
		var check = nil;
		if (checkbox) {
			box = g.createChild("path", "box").rect(6.5, 4.5, 16, 16, {"border-radius": 3})
				.set("stroke-width", 1);
			check = g.createChild("path", "check").moveTo(10, 12.5).lineTo(13, 15.5).lineTo(19, 9.5)
				.set("fill", "none").set("stroke", "#ffffff").set("stroke-width", 1.75)
				.set("stroke-linecap", "round").set("stroke-linejoin", "round");
		}
		var label = me._text(g, checkbox ? 30 : int(w / 2), 12, title, 14, me._ink,
			0, checkbox ? "left-center" : "center-center");
		if (tail != nil) me._text(g, 36 + 14 * utf8.size(title), 12, tail, 14, me._ink);
		var state = {selected: 0, hover: 0, down: 0, focus: 0};
		var paint = func {
			var selected = state.selected and !checkbox;
			bg.set("fill", selected ? (state.down ? "#c9dffc" : (state.hover ? "#d5e7fc" : "#e1edfc")) :
				(state.down ? "#dce5f0" : (state.hover ? "#eaf1fa" : (checkbox ? "#f5f5f7" : "#ffffff"))));
			bg.set("stroke", state.focus ? "#007aff" : (selected ? "#a1c5ed" :
				(checkbox ? "#f5f5f7" : "#c9cbd1")));
			bg.set("stroke-width", state.focus ? 2 : 1);
			label.set("fill", selected ? "#004caa" : "#1d1d1f");
			if (checkbox) {
				box.set("fill", state.selected ? "#005bc4" : "#ffffff")
					.set("stroke", state.selected ? "#005bc4" : "#888b92");
				check.setVisible(state.selected);
			}
		};
		g.addEventListener("mouseenter", func { state.hover = 1; paint(); });
		g.addEventListener("mouseleave", func { state.hover = state.down = 0; paint(); });
		g.addEventListener("mousedown", func { state.down = 1; paint(); });
		g.addEventListener("mouseup", func { state.down = 0; paint(); });
		g.addEventListener("click", func action());
		me._register(g, y, action, func(show) { state.focus = show; paint(); });
		paint();
		return func(selected) { state.selected = selected; paint(); };
	},

	_choice: func(x, y, w, title, path, value) {
		var select = me._button(x, y, w, title, func setprop(path, value));
		me._watch(path, func(v) select(v != nil and math.abs(v - value) < 0.001));
	},

	_checkbox: func(x, y, w, text, path, toggle=nil) {
		if (toggle == nil) { toggle = func { setprop(path, !getprop(path)); }; }
		var select = me._button(x, y, w, text, toggle, 1);
		me._watch(path, func(value) select(value == 1));
	},

	# Names in columns, of which one is in use. path changes with it.
	_grid: func(y, columns, names, path, current, choose) {
		var dialog = me;
		var rows = math.ceil(size(names) / columns);
		var width = me._width / columns;
		me._body.createChild("path").rect(0.5, y + 0.5, me._width - 1, rows * 24 + 7, {"border-radius": 6})
			.set("fill", "#ffffff").set("stroke", "#c9cbd1").set("stroke-width", 1);
		var cells = [];
		forindex (var i; names) (func {
			var name = names[i];
			var top = y + 4 + 24 * math.mod(i, rows);
			var g = dialog._body.createChild("group", name).setTranslation(4 + int(i / rows) * width, top);
			var state = {on: 0, hover: 0, focus: 0};
			var face = g.createChild("path").rect(0.5, 0.5, width - 9, 23, {"border-radius": 5}).set("stroke-width", 2);
			var label = dialog._text(g, 9, 12, string.replace(name, "_", " "), 14, dialog._ink);
			var paint = func {
				face.set("fill", state.on ? "#005bc4" : (state.hover ? "#eaf1fa" : "#ffffff"))
					.set("stroke", state.focus ? "#007aff" : "none");
				label.set("fill", state.on ? "#ffffff" : dialog._ink);
			};
			g.addEventListener("mouseenter", func { state.hover = 1; paint(); });
			g.addEventListener("mouseleave", func { state.hover = 0; paint(); });
			g.addEventListener("click", func choose(name));
			dialog._register(g, top, func choose(name), func(show) { state.focus = show; paint(); });
			append(cells, func(used) { state.on = used == name; paint(); });
		})();
		me._watch(path, func {
			var used = current();
			foreach (var cell; cells) cell(used);
		});
		return y + rows * 24 + 8;
	},

	# choose(value), if given, applies a choice that takes more than setting path.
	_dropdown: func(x, y, w, path, values, choose=nil) {
		var dialog = me;
		if (choose == nil) {
			if (getprop(path) == nil and size(values)) setprop(path, values[0]);
			choose = func(value) { setprop(path, value); };
		}
		var g = me._body.createChild("group", path).setTranslation(x, y);
		var bg = g.createChild("path").rect(0.5, 0.5, w - 1, 25, {"border-radius": 6})
			.set("fill", "#ffffff").set("stroke", "#c9cbd1").set("stroke-width", 1);
		var label = me._text(g, 10, 13, "", 14, me._ink);
		g.createChild("path").moveTo(w - 19, 11).lineTo(w - 15, 15).lineTo(w - 11, 11)
			.set("fill", "none").set("stroke", me._secondary).set("stroke-width", 1.5);
		var openList = func dialog._openPicker(g, w, path, values, choose);
		me._register(g, y, openList, func(focus) bg.set("stroke", focus ? "#007aff" : "#c9cbd1"));
		g.addEventListener("click", openList);
		me._watch(path, func(value) {
			label.setText(value == nil ? "" : value);
			if (dialog._picker != nil and dialog._picker.path == path)
				forindex (var i; values) if (values[i] == value) dialog._highlightPicker(i);
		});
	},

	# Place the list in window coordinates so it remains accessible when the form is scrolled.
	_openPicker: func(anchor, width, path, values, apply) {
		me._dismissPicker(0);
		if (!size(values)) return;
		var (x, y) = anchor.localToCanvas([0, 0]);
		var h = me._window.getSize()[1];
		var below = math.max(0, h - y - 30);
		var above = math.max(0, y - 4);
		var listH = math.min(24 * size(values), 216, math.max(below, above));
		var picker = me._pickers[path];
		if (picker == nil) {
			picker = me._makePicker(anchor, width, path, values, apply);
			me._pickers[path] = picker;
		}
		me._picker = picker;
		picker.height = listH;
		picker.host.setTranslation(x, below >= listH ? y + 28 : y - listH - 2);
		picker.overlay.show();
		picker.frame.reset().rect(-1, -1, width + 2, listH + 2, {"border-radius": 3});
		picker.scroll.setSize(width, listH);
		picker.scroll._view.vert.setVisible(listH < size(values) * 24);
		var value = getprop(path);
		var active = 0;
		forindex (var i; values) if (values[i] == value) active = i;
		me._highlightPicker(active);
		picker.host.setFocus();
	},

	# Keep the popup graph for the lifetime of the form. Removing the event target
	# during a Canvas click can invalidate the renderer's active dispatch path.
	_makePicker: func(anchor, width, path, items, apply) {
		var dialog = me;
		var (w, h) = me._window.getSize();
		var overlay = me._canvas.createGroup("settings-picker-" ~ path).set("z-index", 20);
		var backdrop = overlay.createChild("path").rect(0, 0, w, h).setColorFill(0, 0, 0, 0);
		backdrop.addEventListener("click", func dialog._dismissPicker(1));
		var host = overlay.createChild("group");
		var frame = host.createChild("path").set("fill", "#c9cbd1");
		var scroll = styleVehicleScroll(canvas.gui.widgets.ScrollArea.new(host), [1, 1, 1]);
		var content = scroll.getContent();
		content.createChild("path").rect(0, 0, width, size(items) * 24).set("fill", "#ffffff").update();
		var picker = {overlay: overlay, anchor: anchor, host: host, frame: frame, scroll: scroll, rows: [],
			values: items, path: path, apply: apply, index: 0, height: 0};
		var choose = func(value) func { apply(value); dialog._dismissPicker(1); };
		var hover = func(index) func {
			if (dialog._picker == picker) dialog._highlightPicker(index, 0);
		};
		forindex (var i; items) {
			var row = content.createChild("group", "choice-" ~ i).setTranslation(0, i * 24);
			var bg = row.createChild("path").rect(0, 0, width - 7, 24).set("fill", "#ffffff");
			me._text(row, 10, 12, items[i], 14, me._ink);
			append(picker.rows, bg);
			row.addEventListener("click", choose(items[i]));
			row.addEventListener("mouseenter", hover(i));
		}
		picker.disconnect = bindVehicleScroll(me._window, host, scroll, 24, func dialog._picker == picker);
		return picker;
	},

	_highlightPicker: func(i, reveal=1) {
		var p = me._picker;
		p.rows[p.index].set("fill", "#ffffff");
		p.index = math.clamp(i, 0, size(p.values) - 1);
		p.rows[p.index].set("fill", "#e1edfc");
		if (!reveal) return;
		var y = p.index * 24;
		if (y < p.scroll._content_pos[1]) p.scroll.scrollTo(0, y);
		elsif (y + 24 > p.scroll._content_pos[1] + p.height) p.scroll.scrollTo(0, y + 24 - p.height);
	},

	_pickerKey: func(e) {
		var p = me._picker;
		if (e.key == "Escape" or e.key == "Esc") me._dismissPicker(1);
		elsif (e.key == "Enter" or e.key == " ") {
			p.apply(p.values[p.index]);
			me._dismissPicker(1);
		} elsif (e.key == "Up") me._highlightPicker(p.index - 1);
		elsif (e.key == "Down") me._highlightPicker(p.index + 1);
		elsif (e.key == "Home") me._highlightPicker(0);
		elsif (e.key == "End") me._highlightPicker(size(p.values) - 1);
		elsif (e.key == "Tab") { me._dismissPicker(1); me._key(e); return; }
		else return;
		e.stopPropagation();
	},

	_dismissPicker: func(restoreFocus) {
		var p = me._picker;
		if (p == nil) return;
		me._picker = nil;
		p.overlay.hide();
		if (restoreFocus) p.anchor.setFocus();
	},
};
