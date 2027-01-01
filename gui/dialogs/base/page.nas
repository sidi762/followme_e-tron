# Drawing helpers for pages of a vehicle window. A page draws into any group,
# so a display in the car can hold it as well as a dialog. Whoever shows it
# calls update() while it is visible; a hidden page does no work.
# FlightGear 2024.2 ships a font with Chinese glyphs. Its Latin letters are all equally
# wide, so it is kept for texts that hold Chinese. Without it the texts are English.
var hanFont = func(bold=0) { return "Noto/NotoSansCJK/NotoSansMonoCJK-" ~ (bold ? "Bold" : "Regular") ~ ".otf"; };
var latinFont = func(bold=0) { return "LiberationFonts/LiberationSans-" ~ (bold ? "Bold" : "Regular") ~ ".ttf"; };
var hasHanFont = (resolvepath("Fonts/" ~ hanFont()) or "") != "";
var holdsHan = func(text) {
	for (var i = 0; i < utf8.size(text); i += 1) if (utf8.strc(text, i) >= 0x2e80) return 1;
	return 0;
};
var fontFor = func(text, bold=0) { return hasHanFont and holdsHan(text) ? hanFont(bold) : latinFont(bold); };

# The texts are Chinese or English: 0 follows the language of the system, 1 is Chinese,
# 2 is English. Chinese needs the font as well. language.nas draws open windows again.
var languageChoice = props.globals.initNode("/systems/language", 0, "INT");
var wantsChinese = func {
	var choice = languageChoice.getValue();
	if (choice == 0) choice = substr(getprop("/sim/intl/current-locale") or "", 0, 2) == "zh" ? 1 : 2;
	return hasHanFont and choice == 1;
};
var isChinese = wantsChinese();

var VehiclePage = {
	_ink: "#16283a", _muted: "#515d6e", _blue: "#005bc4", _green: "#027b65", _red: "#be2838",
	_bg: "#f5f5f7", _gray: "#d7dce3",
	# Resting, hovered and pressed.
	_buttonColors: {
		blue: ["#005bc4", "#004fa9", "#003d86"],
		green: ["#027b65", "#026854", "#014f40"],
		red: ["#be2838", "#a91d2c", "#851427"],
		slate: ["#5a6878", "#4d5a69", "#3e4955"],
	},
	_t: func(zh, en) { return isChinese ? zh : en; },
	_box: func(g, x, y, w, h, fill, r=0) {
		return g.createChild("path").rect(x, y, w, h, r > 0 ? {"border-radius": r} : nil).set("fill", fill);
	},
	_line: func(g, x, y, u, v, color, width=1) {
		return g.createChild("path").moveTo(x, y).lineTo(u, v).set("fill", "none")
			.set("stroke", color).set("stroke-width", width);
	},
	# A text that is set later may hold Chinese, unless latin tells that it never does.
	_label: func(g, x, y, text, px, color, bold=0, align="left-center", latin=0) {
		var font = text == "" and isChinese and !latin ? hanFont(bold) : fontFor(text, bold);
		return g.createChild("text").setText(text).setFont(font).setAlignment(align)
			.set("character-size", px).set("font-resolution", 2*px)
			.set("fill", color).setTranslation(x, y).setBool("capture-events", 0);
	},
	# Named texts live in _nodes and are only written when they change.
	_put: func(name, text) {
		if (me._cache[name] == text) return;
		me._nodes[name].setText(text);
		me._cache[name] = text;
	},
	# For a name that may or may not hold Chinese.
	_putName: func(name, text, bold=0) {
		if (me._cache[name] == text) return;
		me._nodes[name].setFont(fontFor(text, bold));
		me._put(name, text);
	},
	# instant: act on the press instead of the release, for a stop button.
	_button: func(parent, x, y, w, id, color, run, instant=0) {
		var page = me;
		var g = parent.createChild("group", id).setTranslation(x, y);
		var b = {group: g, _down: 0, _hover: 0, _enabled: 0, _color: color};
		var face = me._box(g, 0, 0, w, 43, me._gray, 9);
		var title = me._label(g, w/2 + (instant ? 9 : 0), 21.5, "", 16, "#ffffff", 1, "center-center");
		if (instant) me._box(g, 20, 16, 11, 11, "#ffffff", 2).setBool("capture-events", 0);
		var paint = func {
			face.set("fill", b._enabled ? page._buttonColors[b._color][b._down ? 2 : b._hover] : "#dfe4ea");
			title.set("fill", b._enabled ? "#ffffff" : "#687584");
		};
		b.configure = func(label, enabled, color=nil) {
			if (color != nil) b._color = color;
			b._enabled = enabled;
			b._down = 0;
			title.setText(label);
			paint();
		};
		g.addEventListener("mouseenter", func { b._hover = 1; paint(); });
		g.addEventListener("mouseleave", func { b._hover = b._down = 0; paint(); });
		g.addEventListener("mouseup", func { b._down = 0; paint(); });
		g.addEventListener("mousedown", func(e) {
			if (e.button != 0 or !b._enabled) return;
			b._down = 1;
			paint();
			if (instant) run();
		});
		g.addEventListener("click", func(e) {
			if (e.button == 0 and b._enabled and !instant) run();
		});
		return b;
	},
	# A lower button for lists and headers. "plain" is for lesser actions.
	_smallColors: {
		blue: ["#005bc4", "#004fa9", "#ffffff"],
		green: ["#027b65", "#026854", "#ffffff"],
		plain: ["#e2e6eb", "#d3d9e1", "#16283a"],
		off: ["#dfe4ea", "#dfe4ea", "#687584"],
	},
	_smallButton: func(parent, x, y, w, h, id, run) {
		var page = me;
		var g = parent.createChild("group", id).setTranslation(x, y);
		var b = {group: g, _enabled: 0, _hover: 0, _color: "blue", _label: nil};
		var face = me._box(g, 0, 0, w, h, me._gray, 8);
		var title = me._label(g, w/2, h/2, "", 14, "#ffffff", 1, "center-center");
		var paint = func {
			var colors = page._smallColors[b._enabled ? b._color : "off"];
			face.set("fill", colors[b._hover]);
			title.set("fill", colors[2]);
		};
		b.configure = func(label, enabled, color="blue") {
			if (b._label != label) title.setText(b._label = label);
			if (b._enabled == enabled and b._color == color) return;
			b._enabled = enabled;
			b._color = color;
			paint();
		};
		g.addEventListener("mouseenter", func { b._hover = 1; paint(); });
		g.addEventListener("mouseleave", func { b._hover = 0; paint(); });
		g.addEventListener("click", func(e) { if (e.button == 0 and b._enabled) run(); });
		paint();
		return b;
	},
	setVisible: func(on) { me._group.setVisible(on); },
	update: func {},
};
