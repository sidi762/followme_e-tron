# Vehicle settings that outlive a session. FlightGear keeps them beside the
# battery charge in FG_HOME/aircraft-data, in one file per variant. Doors, lamps
# and other states start afresh. ABS, TC and ESC come back on, as in a real car.
var interiorTypes = ["404Design (Default)", "404Design 2.0", "404Design 2022", "404Design 2023",
	"404Design 2025", "404Design Offroad", "Luxury", "Luxury 2.0", "Race", "Sport (Legacy)",
	"Followme Original"];

# Some properties react to every write, so leave a setting that is already right.
var propertySetting = func(path) {
	return {
		get: func getprop(path),
		set: func(value) { if (getprop(path) != value) setprop(path, value); },
	};
};

var settings = {
	"interior": {
		get: func getprop("/systems/interior/type"),
		# A cabin that no longer exists would leave the car without one.
		set: func(value) { if (vecindex(interiorTypes, value) != nil) setprop("/systems/interior/type", value); },
	},
	"livery": {
		get: func liveries.liverySelector.selectedName(),
		set: func(value) liveries.liverySelector.applyTexture(value),
	},
	"message": {
		# While an indicator shows its arrow, the chosen message is set aside.
		get: func {
			var aside = indicatorController.getSavedMessage().name;
			return aside != "" ? aside : liveries.displaySelector.selectedName();
		},
		set: func(value) liveries.displaySelector.applyTexture(value),
	},
	"plate": propertySetting("/systems/plate/name"),
	"plate-file": propertySetting("/systems/plate/file"),
	"rear-plate-file": propertySetting("/systems/rear_plate/file"),
	"speedometer": propertySetting("/systems/speedometer/type"),
	"battery-gauge": propertySetting("/systems/battery-gauge/type"),
	"decorations": propertySetting("/systems/decorations-enable"),
	"switches": propertySetting("/systems/instruments/enable_switches"),
	"codriver": propertySetting("/systems/codriver-enable"),
	"driver-kg": propertySetting("/systems/occupants/driver-kg"),
	"map": propertySetting("/systems/screen-enable"),
	"gauge-trip": propertySetting("/instrumentation/smart-dashboard/gauge-trip"),
	"language": propertySetting("/systems/language"),
	"panel-brightness": propertySetting("/controls/lighting/instrument-brightness"),
	"headlamp-level": propertySetting("/controls/lighting/headlight-level"),
	"als-lights": propertySetting("/systems/enable_als_lights"),
	"indicator-self-cancel": propertySetting("/systems/indicator-self-cancel"),

	"drive-mode": propertySetting("/controls/mode"),
	"regen-level": propertySetting("/controls/regen-level"),
	"steering-travel": {
		get: func steeringAssistance.steeringLimit,
		set: func(value) setSteeringTravel(value),
	},
	"realistic-steering": {
		get: func steeringAssistance.mode,
		set: func(value) { if (value) enableAdvancedSteering(); else disableAdvancedSteering(); },
	},
	"keyboard-braking": propertySetting("/systems/BrakeController/keyboardBrakeIntensity"),
	"auto-hold": {
		get: func autohold.active,
		set: func(value) { if (value) autohold.startAutoHold(); },
	},
	"aeb": {
		get: func safety.aebEnabled,
		set: func(value) { if (value) safety.enableAEB(); },
	},

	"welcome-message": propertySetting("/systems/welcome-message"),
	"drift-sound": propertySetting("/systems/drifting-sound"),
	"startup-sound": {
		get: func {
			var cluster = smartInstruments.smartInstruments;
			return cluster.startupSound == nil ? nil : cluster.startupSoundPath ~ cluster.startupSound;
		},
		set: func(value) smartInstruments.smartInstruments.setStartupSound(value),
	},
	"startup-sound-enabled": {
		get: func smartInstruments.smartInstruments.startupSoundIsEnabled,
		set: func(value) { smartInstruments.smartInstruments.startupSoundIsEnabled = value; },
	},
};

var storedSettings = props.globals.getNode("/sim/followme/settings", 1);
var storeSettings = func {
	foreach (var name; keys(settings)) {
		var value = settings[name].get();
		if (value != nil) storedSettings.getNode(name, 1).setValue(value);
		else storedSettings.removeChildren(name);
	}
};
var restoreSettings = func {
	foreach (var node; storedSettings.getChildren()) {
		var name = node.getName();
		if (!contains(settings, name)) continue;
		# One bad entry must not cost the driver the others.
		call(settings[name].set, [node.getValue()], nil, nil, var err = []);
		if (size(err)) print("Vehicle setting ", name, " was not restored: ", err[0]);
	}
};

# FlightGear has read the file by now, but the scripts loaded after this one still
# set their defaults. Until those are replaced there is nothing worth saving.
aircraft.data.add(storedSettings);
settimer(func {
	restoreSettings();
	setlistener("/sim/signals/save", storeSettings, 0, 1);
}, 0);
