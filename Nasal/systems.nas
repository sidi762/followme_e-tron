####    Follow Me   ####
####    Gijs de Rooy (Original)    ####
####    Sidi Liang    ####

#// This program is free software: you can redistribute it and/or modify
#// it under the terms of the GNU General Public License as published by
#// the Free Software Foundation, either version 2 of the License, or
#// (at your option) any later version.

#// This program is distributed in the hope that it will be useful,
#// but WITHOUT ANY WARRANTY; without even the implied warranty of
#// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#// GNU General Public License for more details.

#// You should have received a copy of the GNU General Public License
#// along with this program.  If not, see <https://www.gnu.org/licenses/>.

io.include("library.nas");

# Existing aircraft scripts may still call followme.configDialog.
var configDialog = {
	open: func dialogs.vehicleDialog.open("interior"),
	close: func dialogs.vehicleDialog.close(),
	toggle: func { if (me.is_open()) me.close(); else me.open(); },
	is_open: func dialogs.vehicleDialog.is_open(),
};

# Tyre Smoke
var tyreSmoke_0 = aircraft.tyresmoke.new(0, auto = 1, diff_norm = 0.4, check_vspeed = 0);
var tyreSmoke_1 = aircraft.tyresmoke.new(1, auto = 1, diff_norm = 0.4, check_vspeed = 0);
var tyreSmoke_2 = aircraft.tyresmoke.new(2, auto = 1, diff_norm = 0.4, check_vspeed = 0);
var tyreSmoke_3 = aircraft.tyresmoke.new(3, auto = 1, diff_norm = 0.4, check_vspeed = 0);

# Doors setup
var frontleft_door = aircraft.door.new("/controls/doors/frontleft", 1);
frontleft_door.informationNode = vInfo.controls.doors.FL;
frontleft_door.doorNum = "1";
var frontright_door = aircraft.door.new("/controls/doors/frontright", 1);
frontright_door.informationNode = vInfo.controls.doors.FR;
frontright_door.doorNum = "2";
var rearleft_door = aircraft.door.new("/controls/doors/rearleft", 1);
rearleft_door.informationNode = vInfo.controls.doors.RL;
rearleft_door.doorNum = "3";
var rearright_door = aircraft.door.new("/controls/doors/rearright", 1);
rearright_door.informationNode = vInfo.controls.doors.RR;
rearright_door.doorNum = "4";

var charging_cap = aircraft.door.new("/controls/doors/charging_cap", 1);
charging_cap.doorNum = 0;
charging_cap.informationNode = vInfo.controls.doors.charging_cap;

# Overhead console. Each latch keeps its target so a second click can
# reverse the motion without jumping to an endpoint.
var overheadLid = func(name, travelSec) {
	var position = props.globals.initNode("/controls/interior/" ~ name ~ "/position-norm", 0, "DOUBLE");
	var target = 0;
	return {
		toggle: func {
			target = 1 - target;
			interpolate(position, target, travelSec * math.abs(target - position.getDoubleValue()));
		},
		isOpen: func { return target and position.getDoubleValue() >= 0.999; },
	};
};
var glassesCase = overheadLid("glasses-case", 0.45);
var sosCover = overheadLid("sos-cover", 0.28);
var sosButton = props.globals.initNode("/controls/interior/sos/position-norm", 0, "DOUBLE");

# Momentary button. Display the simulated position locally only.
var pressSOS = func {
	if (!sosCover.isOpen() or sosButton.getDoubleValue() > 0) return;
	sosButton.setDoubleValue(1);
	settimer(func { interpolate(sosButton, 0, 0.10); }, 0.18);
	var lat = getprop("/position/latitude-deg");
	var lon = getprop("/position/longitude-deg");
	gui.popupTip(sprintf("ELT  |  MANUAL SOS\n%.4f %s   %.4f %s",
		math.abs(lat), lat < 0 ? "S" : "N", math.abs(lon), lon < 0 ? "W" : "E"), 5);
};

aircraft.door.toggle = func(){
    var pos = me.getpos();
    me.informationNode.setValue(1 - me.getpos());
    if(pos == 0){
        me.open();
        if(me.doorNum) playAudio(file: 'door_open.wav', queue: 'fx_door_'~me.doorNum);
    }
    if(pos == 1){
        me.close();
        if(me.doorNum) playAudio(file: 'door_shut.wav', queue: 'fx_door_'~me.doorNum);
    }
}

# Keep the driver switch position when the accessory bus loses power.
# The passenger aircraft also loads this file and has no local battery model.
var poweredAuxSwitch = func(path) {
    var request = props.globals.getNode(path, 1);
    var output = request.getNode("powered", 1);
    var bus = props.globals.initNode("/systems/electrical/e-tron/aux-bus-powered", 1, "BOOL");
    var refresh = func { output.setBoolValue(request.getBoolValue() and bus.getBoolValue()); };
    setlistener(request, refresh);
    setlistener(bus, refresh, 1);
    return output;
};

# Wiper
io.include("systems/wiper.nas");
var frontWiper = wiper.new("/controls/wiper/frontwiper");
var rearWiper = wiper.new("/controls/wiper/rearwiper", 1);
io.include("systems/rain-glass.nas");
io.include("systems/cabin-view.nas");
io.include("systems/ground-light.nas");

# Lights
io.include("systems/lights.nas");
var indicatorController = IndicatorController.new();

# Mirror the tyre FDM's initialized ESC switch. An aircraft-set alias would
# create the JSBSim property before the FDM can set its enabled default.
var escControl = props.globals.getNode("/fdm/jsbsim/esc/par/enabled");
if (escControl != nil)
	setlistener(escControl, func(n) { setprop("/sim/multiplay/generic/bool[16]", n.getBoolValue()); }, 1);
var toggleStabilityControl = func {
	if (escControl == nil) {
		gui.popupTip("ESC requires the tyre model");
		return;
	}
	escControl.setDoubleValue(!escControl.getBoolValue());
	gui.popupTip(escControl.getBoolValue() ? "ESC ON" : "ESC OFF");
};

# The cabin's recuperation rocker. Only the tyre model gives the property a value.
var regenLevel = props.globals.getNode("/controls/regen-level", 1);
var setRegenLevel = func(level) {
	if (regenLevel.getValue() != level) regenLevel.setIntValue(level);
	gui.popupTip("RECUPERATION " ~ ["OFF", "LOW", "MEDIUM", "HIGH"][level]);
};
var adjustRegenLevel = func(delta) {
	if (regenLevel.getValue() == nil) gui.popupTip("Recuperation requires the tyre model");
	else setRegenLevel(math.clamp(regenLevel.getValue() + delta, 0, 3));
};
var cycleRegenLevel = func adjustRegenLevel(regenLevel.getValue() == 3 ? -3 : 1);

# Brakes
io.include("systems/brakes.nas");
var brakeController = BrakeController.new();
var emergencyStopSignal = EmergencyStopSignal.new(indicatorController);

# All cockpit parking brake picks use this entry point.
var toggleHandBrake = func {
	brakeController.toggleHandBrake();
};

# External service-truck charger, kW delivered to the pack.
var chargerPowerKW = 240;
var chargeBatteryStop = func {
    vInfo.electrical.isRecharging.setValue(0);
    screen.log.write("Recharge Stopped", 0, 0.584, 1);
    setprop("/sim/sound/voices/pilot", "Recharge Stopped. Have a nice ride!");
};

var updateCharging = func(dt) {
    if (!supplyCableConnected or powerState != "off") {
        chargeBatteryStop();
        return;
    }
    cSource.addToBattery(chargerPowerKW * dt);
    if (cSource.remaining >= cSource.electricalCapacity) {
        chargeBatteryStop();
        screen.log.write("Battery is Successfully recharged!", 0, 0.584, 1);
    }
};

# The charge button toggles a session. Settle the old state at the time of the click.
var chargeBatteryStart = func {
    var wasCharging = vInfo.electrical.isRecharging.getValue();
    updateElectrical();
    if (wasCharging) {
        if (vInfo.electrical.isRecharging.getValue()) chargeBatteryStop();
        return;
    }
    var message = "";
    if (!getprop("/services/service-truck/connect")) {
        message = "Cannot recharge. Call service truck and connect the cable first.";
    } elsif (powerState != "off") {
        message = "Cannot recharge. Shut down the engine first.";
    } elsif (cSource.remaining >= cSource.electricalCapacity) {
        message = "Battery is fully charged.";
    } else {
        var minutes = (cSource.electricalCapacity - cSource.remaining) / chargerPowerKW / 60;
        message = sprintf("Recharging. About %.0f mins remaining.", minutes);
        vInfo.electrical.isRecharging.setValue(1);
    }
    screen.log.write(message, 0, 0.584, 1);
    setprop("/sim/sound/voices/pilot", message);
};

# Call the service truck or send it away, which also unplugs the cable.
var callServiceTruck = func(wanted) {
    if (!wanted) connectChargeCable(0);
    setprop("/services/service-truck/enable", wanted);
    if (wanted) {
        setprop("/sim/sound/voices/pilot", "Hey there! How can I help?");
    } else {
        setprop("/sim/sound/voices/pilot", "Goodbye, drive safe!");
        settimer(func { setprop("/sim/sound/voices/copilot", "Thanks comrade!"); }, 2);
    }
};
# The connector itself refuses while the drive is on (electrical.nas).
var connectChargeCable = func(wanted) {
    var cable = "/services/service-truck/connect";
    if (wanted == getprop(cable)) return;
    setprop(cable, wanted);
    if (getprop(cable)) charging_cap.open();
    else charging_cap.close();
};

# Parking Radar
#//Rear: covers the 1.5 m bumper and widens to 3 m at the 3 m range
var parkingRadar = Radar.new(height: 0.3, installCoordX: 0, installCoordY: 3.8, maxRange: 3, maxWidth: 3,
    baseWidth: 1.5, updateInterval: 0.1, reportSectors: 1);
#//Front: shorter range, with the higher front tone recorded from an Audi A4L B8 (no long sample, so it
#//repeats the beep when close) on its own queue so that both ends can sound together
var frontParkingRadar = Radar.new(height: 0.3, installCoordX: 0, installCoordY: 0, maxRange: 1.2, maxWidth: 2,
    baseWidth: 1.4, orientationMode: 180, updateInterval: 0.1, beepSound: "parking_radar_high.wav",
    continuousSound: "parking_radar_high.wav", continuousDistance: 0.3, audioQueue: "fx_radar_front",
    reportSectors: 1);
var isParkingRadarActive = Variable.new("isParkingRadarActive", 0, "Indicates the status of the parking radar", 0, 1, 0, "/systems/isParkingRadarActive");
var parkingAssist = ParkingAssist.new(parkingRadar, frontParkingRadar, isParkingRadarActive);
var toggleParkingRadar = func(){
    parkingAssist.toggle();
}

# Safety System
io.include("systems/safety.nas");
var safety = Safety.new(140, 75);

# Magic bush tyres
var reduceRollingFriction = func(){
    print("rolling_friction-coeff reduced to 0.006");
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit/rolling_friction_coeff", 0.006);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[1]/rolling_friction_coeff", 0.006);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[2]/rolling_friction_coeff", 0.006);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[3]/rolling_friction_coeff", 0.006);
}
var resumeRollingFriction = func(){
    print("rolling_friction-coeff resumed to 0.06");
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit/rolling_friction_coeff", 0.06);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[1]/rolling_friction_coeff", 0.06);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[2]/rolling_friction_coeff", 0.06);
    props.getNode("/",1).setValue("/fdm/jsbsim/gear/unit[3]/rolling_friction_coeff", 0.06);
}

# Service Staion
io.include("service.nas");
#var stationPath = getprop("sim/aircraft-dir")~'/Models/Service-Station/Service-Staion.ac';
#var stationCoord = geo.aircraft_position();
#var stationCourse = getprop("/orientation/heading-deg");
#stationCoord.apply_course_distance(stationCourse, 100); # Model to be added 100 m ahead
#var model = geo.put_model(stationPath, stationCoord, stationCourse); # Place the default glider

# Testing
var testingProgram_1_Entry = func(){
    autospeed.startAutoSpeed();
    autospeed.targetSpeedChange(100);
    settimer(testingProgram_1, 10);
}

var testingProgram_1 = func(){
    props.getNode("/",1).setValue("/controls/gear/brake-left", 1);
    props.getNode("/",1).setValue("/controls/gear/brake-right", 1);
    props.getNode("/",1).setValue("/controls/gear/brake-parking", 1);
}

var testingProgram_2_Entry = func(){
    autospeed.startAutoSpeed();
    autospeed.targetSpeedChange(100);
    settimer(testingProgram_2, 10);
}

var testingProgram_2 = func(){
    props.getNode("/",1).setValue("/controls/gear/brake-left", 1);
    props.getNode("/",1).setValue("/controls/gear/brake-right", 1);
    #props.getNode("/",1).setValue("/controls/gear/brake-parking", 1);
}

#setlistener("/controls/gear/brake-left", brakeWithABS);

# Others
#// Without a heading the car takes the one it had at startup. Without an altitude, in
#// metres above sea level, FlightGear puts it on the ground.
var repositionCar = func(lat, lon, heading=nil, altitude=nil){
    if(heading == nil) heading = getprop("/sim/presets/heading-deg");
    #// The presets place the center of gravity, while /position is a point further forward.
    var cgLat = getprop("/fdm/jsbsim/position/lat-geod-deg");
    var cgLon = getprop("/fdm/jsbsim/position/long-gc-deg");
    if(cgLat != nil and cgLon != nil and heading != nil){
        var cg = geo.Coord.new().set_latlon(cgLat, cgLon);
        var place = geo.Coord.new().set_latlon(lat, lon);
        place.apply_course_distance(heading + 180, cg.distance_to(geo.aircraft_position()));
        lat = place.lat();
        lon = place.lon();
    }
    applyPresets(lat, lon, heading, altitude, "", "");
}
#// FlightGear looks up where the stand is and which way it faces.
var repositionCarToStand = func(airport, stand){
    applyPresets(-9999, -9999, nil, nil, airport, stand);
}
var applyPresets = func(lat, lon, heading, altitude, airport, stand){
    #// Clear the other presets to prevent issues
    props.getNode("/sim/presets/carrier", 1).setValue("");
    props.getNode("/sim/presets/parkpos", 1).setValue(stand);
    props.getNode("/sim/presets/airport-id", 1).setValue(airport);
    props.getNode("/sim/presets/runway", 1).setValue("");
    props.getNode("/sim/presets/runway-requested", 1).setValue(0);
    props.getNode("/sim/presets/altitude-ft", 1).setValue(altitude == nil ? -9999 : altitude * M2FT);
    props.getNode("/sim/presets/onground", 1).setValue(altitude == nil);
    props.getNode("/sim/presets/airspeed-kt", 1).setValue(0);
    if(heading != nil) props.getNode("/sim/presets/heading-deg", 1).setValue(heading);
    #// Set the latlon in the presets
    props.getNode("/sim/presets/latitude-deg", 1).setValue(lat);
    props.getNode("/sim/presets/longitude-deg", 1).setValue(lon);
    fgcommand("reposition");
}

var resetOnPosition = func(){
    var lat = props.getNode("/position/latitude-deg").getValue();
    var lon = props.getNode("/position/longitude-deg").getValue();
    repositionCar(lat, lon);

    #//The old method, kept for educational purposes
    #//var groundAlt = props.getNode("/position/ground-elev-ft").getValue();
    #//setprop("/fdm/jsbsim/simulation/reset", 1); #This will position the aircraft back to the initial spawn point
    #//props.getNode("/position/altitude-ft").setValue(groundAlt+7);
    #latProp.setValue(lat);
    #lonProp.setValue(lon);
}
