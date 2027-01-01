# Follow Me EV | 404Design 2025 moving map
# The screen is 16:9. All positions, including pointer events, use the
# 960 x 540 Canvas view. One 256 px raster tile spans 384 display units.
var tileSize = 384;
var minZoom = 5;
var maxZoom = 18;
var zoom = props.globals.initNode("/systems/moving-map/zoom", 16, "INT");
var online = props.globals.initNode("/systems/moving-map/online", 1, "BOOL");
var latitude = props.globals.getNode("/position/latitude-deg", 1);
var longitude = props.globals.getNode("/position/longitude-deg", 1);
var heading = props.globals.getNode("/orientation/heading-deg", 1);
var speed = props.globals.getNode("/velocities/groundspeed-kt", 1);
var cache = getprop("/sim/fg-home") ~ "/cache/maps/ev-osmfr/";
var source = "https://a.tile.openstreetmap.fr/osmfr/";
var pending = {};
var nextRequest = 0;
var active = nil;

# Fractional XYZ coordinates at zoom zero. Rows stop at the Mercator poles.
var project = func(lat, lon) {
	var phi = math.clamp(lat, -85.05112878, 85.05112878) * D2R;
	var x = (lon + 180) / 360;
	var y = (1 - math.ln(math.tan(math.pi / 4 + phi / 2)) / math.pi) / 2;
	return [x - math.floor(x), math.clamp(y, 0, 1)];
};

# Requests own only cache keys. A late response can populate the disk cache
# but cannot paint a recycled slot or retain a closed display.
var download = func(key) {
	var req = http.save(source ~ key, cache ~ key);
	pending[key] = req;
	req.always(func(r) {
		delete(pending, key);
		if (r.status != 200 or !cached(cache ~ key)) nextRequest = systime() + 30;
	});
};

# A partial file may remain after a connection failure or simulator shutdown.
var cached = func(file) {
	var info = io.stat(file);
	if (info == nil or info[7] < 32 or info[7] > 1048576) return 0;
	var fp = io.open(file,"rb");
	var header = bits.buf(4);
	var tail = bits.buf(4);
	io.read(fp, header, 4);
	io.seek(fp, info[7]-8, 0);
	io.read(fp, tail, 4);
	io.close(fp);
	return substr(header, 1, 3) == "PNG" and tail == "IEND";
};

# Each plane is a 4 by 3 ring of images. One plane stays on screen during a
# zoom while the second fills. Only on-screen tiles are requested.
var Plane = {
	new: func(root) {
		var p = {parents: [Plane], group: root.createChild("group"), slots: [],
			level: -1, bounds: nil, needed: [], left: 0, px: nil, py: nil};
		for (var i = 0; i < 12; i += 1) {
			var image = p.group.createChild("image").setSize(tileSize, tileSize);
			image.hide();
			append(p.slots, {image: image, key: nil, loaded: nil, checked: 0});
		}
		p.group.hide();
		return p;
	},

	# Rebase periodically to keep Canvas coordinates small at street zoom.
	move: func(pos, level) {
		var n = math.pow(2, level);
		# Skip subpixel drift from the FDM, especially while parked.
		var px = math.round(pos[0] * n * tileSize);
		var py = math.round(pos[1] * n * tileSize);
		if (me.level == level and me.px == px and me.py == py) return;
		me.px = px;
		me.py = py;
		var x = px / tileSize;
		var y = py / tileSize;
		var x0 = math.floor(x - 480 / tileSize);
		var x1 = math.ceil(x + 480 / tileSize) - 1;
		var y0 = math.max(0, math.floor(y - 270 / tileSize));
		var y1 = math.min(n-1, math.ceil(y + 270 / tileSize) - 1);
		var rebase = level != me.level or math.abs(x0 - me.ox) > 64 or math.abs(y0 - me.oy) > 64;
		if (rebase) {
			me.ox = x0;
			me.oy = y0;
			me.level = level;
		}
		me.group.setTranslation(480 + me.ox*tileSize-px, 270 + me.oy*tileSize-py);
		var b = me.bounds;
		if (!rebase and b != nil and b[0] == x0 and b[1] == x1 and b[2] == y0 and b[3] == y1) return;
		me.bounds = [x0, x1, y0, y1];
		me.needed = [];
		me.left = 0;
		foreach (var slot; me.slots) slot.used = 0;
		for (var row = y0; row <= y1; row += 1) {
			for (var col = x0; col <= x1; col += 1) {
				var slot = me.slots[math.mod(row, 3)*4 + math.mod(col, 4)];
				var key = level ~ "/" ~ math.mod(col, n) ~ "/" ~ row ~ ".png";
				slot.used = 1;
				if (rebase or slot.key != key) {
					slot.image.setTranslation((col-me.ox)*tileSize, (row-me.oy)*tileSize);
					slot.key = key;
					slot.checked = 0;
				}
				slot.image.setVisible(slot.loaded == key);
				if (slot.loaded != key) {
					me.left += 1;
					if (col == math.floor(x) and row == math.floor(y))
						me.needed = [slot] ~ me.needed;
					else append(me.needed, slot);
				}
			}
		}
		foreach (var slot; me.slots) if (!slot.used) slot.image.hide();
	},

	# At most one PNG decode per tick and two concurrent cache misses.
	fill: func(now) {
		foreach (var slot; me.needed) {
			var key = slot.key;
			if (slot.loaded == key or contains(pending, key)) continue;
			if (!slot.checked) {
				if (cached(cache ~ key)) {
					slot.image.setFile(cache ~ key);
					slot.image.show();
					slot.loaded = key;
					me.left -= 1;
					return;
				}
				slot.checked = 1;
			}
			if (online.getBoolValue() and size(pending) < 2 and now >= nextRequest) {
				nextRequest = now + 0.18;
				slot.checked = 0;
				download(key);
				return;
			}
		}
	},
};

var ink = "#142538";
var white = "#ffffff";
var label = func(parent, x, y, size, align="center-center", bold=1) {
	return parent.createChild("text").setTranslation(x,y).setAlignment(align)
		.setFont("LiberationFonts/LiberationSans-" ~ (bold ? "Bold" : "Regular") ~ ".ttf")
		.setFontSize(size).setColor(1,1,1);
};
var panel = func(parent, x, y, w, h, r) {
	parent.rect(x,y+3,w,h,{"border-radius":r}).set("fill","rgba(0,0,0,0.18)");
	parent.rect(x,y,w,h,{"border-radius":r}).set("fill",ink);
};

var MovingMap = {
	new: func {
		var display = canvas.new({name:"Follow Me EV map",size:[960,540],view:[960,540],mipmapping:0});
		display.setColorBackground(0.81,0.85,0.87,1);
		var root = display.createGroup();
		var m = {parents:[MovingMap], display:display, current:Plane.new(root), spare:Plane.new(root),
			target:zoom.getValue(), due:0, lastLat:nil, lastLon:nil, lastHdg:nil, lastSpeed:nil,
			lastScale:nil, lastDist:nil, message:nil, loadingSince:nil,
			hover:0, nextWheel:0, wheelListeners:[]};
		m.current.group.show();
		m.buildOverlay(root);
		# The AC3D mesh is named "box" like many other cabin parts.
		# FlightGear Next takes the kind of map here, no longer a file name, so name the object
		display.addPlacement({node: "center_display", texture: "base-color", "capture-events": 1});
		m.bindWheel(root);
		root.addEventListener("mousedown",func(e) {
			if (e.clientX >= 846 and e.clientY >= 162 and e.clientY <= 378)
				m.step(e.clientY < 270 ? 1 : -1);
		});
		m.timer = maketimer(1/25, m, MovingMap.update);
		m.timer.start();
		return m;
	},

	# Screen-fixed instruments and a freely rotating vehicle marker.
	buildOverlay: func(root) {
		var pin = root.createChild("group").setTranslation(480,270);
		pin.createChild("path").circle(34,0,3).set("fill","rgba(0,44,100,0.23)");
		pin.createChild("path").circle(32).set("fill",white);
		pin.createChild("path").circle(28).set("fill","#0078f1");
		me.arrow = pin.createChild("path").moveTo(0,-21).lineTo(17,17)
			.lineTo(0,10).lineTo(-17,17).close().set("fill",white);

		panel(root,20,18,202,66,20);
		me.velocity = label(root,93,51,37,"right-center");
		label(root,101,54,18,"left-center",0).setText("km/h");
		root.rect(153,34,2,34).set("fill","#516476");
		me.course = label(root,187,51,21);
		panel(root,852,168,86,204,24);
		foreach (var y; [211,329])
			root.rect(877,y-3,36,6,{"border-radius":3}).set("fill",white);
		root.rect(892,193,6,36,{"border-radius":3}).set("fill",white);
		me.indicator = label(root,895,270,19);
		me.indicator.set("fill","#84ceff");
		panel(root,20,468,166,56,14);
		me.distance = label(root,103,487,21);
		me.bar = root.createChild("path").set("stroke",white).set("stroke-width",3);
		panel(root,558,484,382,40,12);
		label(root,749,504,17,"center-center",0).setText("© OpenStreetMap contributors  ·  OSM France");
		me.status = root.createChild("group");
		panel(me.status,351,18,258,50,18);
		me.notice = label(me.status,480,43,20);
	},

	step: func(delta) {
		zoom.setIntValue(math.clamp(me.target + delta, minZoom, maxZoom));
	},

	# Some macOS devices produce SCROLL_2D. FG exposes these as mouse
	# buttons 3/4 even when the 3D Canvas does not receive a wheel event.
	bindWheel: func(root) {
		var m = me;
		var wheel = func(delta) {
			var now = systime();
			if (now < m.nextWheel or getprop("/devices/status/mice/mouse/mode") != 0
				or getprop("/devices/status/mice/mouse/button[2]")) return;
			m.nextWheel = now + 0.1;
			m.step(delta);
		};
		root.addEventListener("wheel",func(e) {
			if (e.deltaY != 0) wheel(e.deltaY > 0 ? 1 : -1);
		});
		root.addEventListener("mouseenter",func { m.hover = 1; });
		root.addEventListener("mouseleave",func { m.hover = 0; });
		foreach (var i; [3,4])
			append(m.wheelListeners, setlistener("/devices/status/mice/mouse/button["~i~"]",
				func(n) {
					if (m.hover and n.getBoolValue()) wheel(n.getIndex() == 3 ? 1 : -1);
				},0,0));
	},

	# A burst of wheel events issues tile requests only for the settled zoom.
	selectZoom: func(level) {
		me.target = math.clamp(int(level), minZoom, maxZoom);
		me.due = systime() + 0.20;
		me.indicator.setText("Z" ~ me.target);
	},

	setNotice: func(message) {
		if (message == me.message) return;
		me.message = message;
		me.status.setVisible(message != "");
		if (message != "") me.notice.setText(message);
	},

	updateScale: func(lat) {
		me.scaleLat = lat;
		var metres = 40075016.686 * math.cos(lat*D2R) / (tileSize*math.pow(2,me.current.level));
		var dist = 1;
		while (dist*10 <= metres*132) dist *= 10;
		if (dist*5 <= metres*132) dist *= 5;
		elsif (dist*2 <= metres*132) dist *= 2;
		var w = math.round(dist/metres);
		if (me.lastScale == w and me.lastDist == dist) return;
		me.lastScale = w;
		me.lastDist = dist;
		me.distance.setText(dist >= 1000 ? (dist/1000) ~ " km" : dist ~ " m");
		me.bar.reset().moveTo(103-w/2,503).vert(7).horiz(w).vert(-7);
	},

	update: func {
		var now = systime();
		var lat = math.clamp(latitude.getDoubleValue(),-85.05112878,85.05112878);
		var lon = longitude.getDoubleValue();
		var hdg = math.mod(math.round(heading.getDoubleValue())+360,360);
		var kmh = math.round(math.abs(speed.getDoubleValue())*1.852);
		if (kmh != me.lastSpeed) {
			me.velocity.setText(sprintf("%d", kmh));
			me.lastSpeed = kmh;
		}
		if (hdg != me.lastHdg) {
			me.arrow.setRotation(hdg*D2R);
			me.course.setText(["N","NE","E","SE","S","SW","W","NW"][math.mod(int((hdg+22.5)/45),8)]);
			me.lastHdg = hdg;
		}
		if (me.lastLat != lat or me.lastLon != lon) {
			me.pos = project(lat,lon);
			me.current.move(me.pos, me.current.level < 0 ? me.target : me.current.level);
			if (me.lastLat == nil or math.abs(me.scaleLat-lat) > 0.002) me.updateScale(lat);
			me.lastLat = lat;
			me.lastLon = lon;
		}
		var changing = me.current.level != me.target;
		if (changing and now < me.due) return;
		var layer = changing ? me.spare : me.current;
		if (changing) layer.move(me.pos,me.target);
		if (layer.left) layer.fill(now);
		if (changing and !layer.left) {
			me.current.group.hide();
			me.spare = me.current;
			me.current = layer;
			me.current.group.show();
			me.updateScale(lat);
		}
		# Don't flash a loading banner when a cached row rolls into view.
		if (!layer.left) me.loadingSince = nil;
		elsif (me.loadingSince == nil) me.loadingSince = now;
		me.setNotice(!layer.left or now-me.loadingSince < 0.35 ? "" :
			(!online.getBoolValue() ? "Not cached" :
				(nextRequest > now+1 ? "Map unavailable" : "Loading map...")));
	},

	close: func {
		me.timer.stop();
		foreach (var id; me.wheelListeners) removelistener(id);
		me.display.del();
	},
};

# The legacy screen option is opt-in. Do not allocate a canvas or contact
# the tile provider when another interior is selected or the display is off.
var syncScreen = func {
	var visible = getprop("/systems/screen-enable") and getprop("/systems/displays/powered")
		and getprop("/systems/interior/type") == "404Design 2025";
	if (visible and active == nil) {
		active = MovingMap.new();
		active.selectZoom(zoom.getValue());
	} elsif (!visible and active != nil) {
		active.close();
		active = nil;
	}
};
setlistener(zoom,func(n) {if (active != nil) active.selectZoom(n.getValue());},0,0);
setlistener("/systems/screen-enable",syncScreen,0,0);
setlistener("/systems/displays/powered",syncScreen,0,0);
setlistener("/systems/interior/type",syncScreen,1,0);
