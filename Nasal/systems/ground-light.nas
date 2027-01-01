#// Light that the ground throws back at the car.
#// The environment map of FlightGear's HDR pipeline holds the sky only. The car's
#// shaders (Models/Effects/Shaders/pbr-common.glsl) add the ground from the
#// radiance that is worked out here once a second. Units are those of the
#// pipeline: 1 is 683 cd/m2.

var groundLight = {
	# Share of light each kind of surface reflects, red, green, blue
	albedos: [
		["snow|ice|glacier|pack", [0.72, 0.74, 0.78]],
		["ocean|water|lake|stream|river|lagoon|pond|canal|reservoir|watercourse", [0.03, 0.04, 0.05]],
		["sand|desert|dune|beach|littoral|dirt|gravel|barren|rock|cliff", [0.26, 0.21, 0.15]],
		["concrete|^pc_", [0.27, 0.26, 0.24]],
		["^pa_|asphalt|road|freeway|railway|tarmac|^runway|^taxiway|urban|town|construction|industrial", [0.13, 0.125, 0.12]],
	],
	vegetation: [0.06, 0.085, 0.03],
	cover: {"overcast": 0.22, "broken": 0.60, "scattered": 0.85, "few": 0.95},

	new: func {
		var m = {parents: [groundLight], name: nil, albedo: groundLight.albedos[4][1]};
		var out = props.globals.getNode("/environment/followme-ground", 1);
		m.out = [out.initNode("red", 0.0, "DOUBLE"), out.initNode("green", 0.0, "DOUBLE"), out.initNode("blue", 0.0, "DOUBLE")];
		m.sunAngle = props.globals.initNode("/sim/time/sun-angle-rad", 1.0, "DOUBLE");
		m.timer = maketimer(1.0, m, groundLight.update);
		m.timer.start();
		return m;
	},

	surface: func {
		var hit = geodinfo(getprop("/position/latitude-deg") or 0, getprop("/position/longitude-deg") or 0);
		if (hit == nil or hit[1] == nil or !size(hit[1].names)) return;
		var name = string.lc(hit[1].names[0]);
		if (name == me.name) return;
		me.name = name;
		me.albedo = me.vegetation;
		foreach (var kind; me.albedos) {
			foreach (var word; split("|", kind[0])) {
				var start = word[0] == `^`;
				var at = find(start ? substr(word, 1) : word, name);
				if (at == 0 or (at > 0 and !start)) { me.albedo = kind[1]; return; }
			}
		}
	},

	# What is left of the direct sun below the clouds
	clouds: func {
		var left = 1.0;
		foreach (var layer; props.globals.getNode("/environment/clouds", 1).getChildren("layer")) {
			var c = layer.getValue("coverage");
			if (c != nil and contains(me.cover, c)) left = math.min(left, me.cover[c]);
		}
		return left;
	},

	update: func {
		me.surface();
		var height = math.pi / 2 - me.sunAngle.getValue();
		var up = math.max(math.sin(height), 0.0);
		# Kasten and Young (1989): air the sunlight has to cross
		var deg = math.max(height * R2D, 0.0);
		var air = 1.0 / (up + 0.50572 * math.pow(deg + 6.07995, -1.6364));
		var left = me.clouds();
		# daylight of the sky lasts until the sun is 6 degrees below the horizon
		var sky = math.pow(math.clamp((height * R2D + 6.0) / 66.0, 0.0, 1.0), 1.6);
		var depth = [0.10, 0.16, 0.30];
		var blue = [15.0, 19.0, 26.0];
		var (weights, total) = [[0.21, 0.72, 0.07], 0];
		forindex (var i; me.out) {
			# 128 klx outside the atmosphere
			var light = 187.0 * 0.92 * math.exp(-depth[i] * air) * up * left + blue[i] * sky;
			me.out[i].setDoubleValue(me.albedo[i] * light / math.pi);
			total += weights[i] * light;
		}
		cabinViewSystem.setLight(total);
	},
};

var groundLightSystem = groundLight.new();
