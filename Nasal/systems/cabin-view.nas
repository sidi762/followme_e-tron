#// Exposure of the picture for somebody who sits in the car.
#// FlightGear's HDR pipeline sets the exposure by the brighter part of the
#// picture. From a seat that is the road behind the windows by day and a lit
#// display by night, which leaves the cabin or the road black. The eye gets used
#// to the shade around it instead. So while the view is from inside, this keeps
#// the automatic exposure from falling below a level that suits the daylight.

var cabinView = {
	SHADE: 0.8,     # EV that the cabin adds to what suits the outside
	NIGHT: 5.0,     # EV in the dark

	new: func {
		var m = {parents: [cabinView], light: 0, usual: nil};
		m.limit = props.globals.getNode("/sim/rendering/hdr/exposure/min-ev", 1);
		# kept in the property tree, so that loading this file again does not lose it
		if (m.limit.getValue() != nil)
			m.usual = props.globals.initNode("/environment/followme-ground/usual-min-ev", m.limit.getValue(), "DOUBLE").getValue();
		m.inside = props.globals.getNode("/sim/current-view/internal", 1);
		setlistener(m.inside, func m.update(), 1, 0);
		return m;
	},

	# light: on level ground, in units of 683 lx
	setLight: func(light) {
		me.light = light;
		me.update();
	},

	update: func {
		if (me.usual == nil) return;    # no HDR pipeline
		if (!me.inside.getValue()) {
			me.limit.setValue(me.usual);
			return;
		}
		# The curve of Shaders/HDR/exposure.glsl for asphalt in this light
		var seen = math.max(0.04 * me.light, 1e-6);
		var key = 1.03 - 2.0 / (math.ln(seen + 1.0) / math.ln(10) + 2.0);
		var ev = math.ln(key / seen) / math.ln(2);
		if (ev > 0) ev /= 2;
		me.limit.setValue(math.min(ev + me.SHADE, me.NIGHT));
	},
};

var cabinViewSystem = cabinView.new();
