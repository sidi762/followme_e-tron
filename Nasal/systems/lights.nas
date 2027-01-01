####    Follow Me EV Lights   ####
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


var warningLight = aircraft.light.new("/sim/model/lights/warning", [0.5, 0.5], "/controls/lighting/warning" );

# The dial has OFF, AUTO, position and dipped detents. Existing lighting users
# (including the keyboard and multiplayer lamps) still read the effective 0/1/2.
var headlightSelector = props.globals.initNode("/controls/lighting/headlight-selector", 0, "INT");
var headlightLevel = props.globals.initNode("/controls/lighting/headlight-level", 0, "INT");
var panelBrightness = props.globals.initNode("/controls/lighting/instrument-brightness", 1);

# Higher thumbwheel numbers aim the dipped beams lower; the cluster dimmer is independent.
var adjustHeadlightLevel = func(step, wrap = 0) {
	var level = headlightLevel.getIntValue() + step;
	headlightLevel.setIntValue(wrap ? math.mod(level + 4, 4) : math.clamp(level, 0, 3));
	gui.popupTip("Headlamp level " ~ headlightLevel.getIntValue());
};
var adjustPanelBrightness = func(step) {
	panelBrightness.setDoubleValue(math.clamp(panelBrightness.getDoubleValue() + 0.1 * step, 0.3, 1));
};

var sunAngle = props.globals.getNode("/sim/time/sun-angle-rad", 1);
var effectiveHeadlights = func {
	var detent = headlightSelector.getValue();
	if (detent == 1) return sunAngle.getDoubleValue() >= 1.50 ? 2 : 0;
	return detent > 1 ? detent - 1 : 0;
};
var applyHeadlights = func {
	var level = effectiveHeadlights();
	if (vInfo.lighting.headlight.getValue() != level)
		vInfo.lighting.headlight.setIntValue(level);
};
var stepHeadlightSelector = func(direction, wrap = 0) {
	var next = headlightSelector.getValue() + direction;
	headlightSelector.setIntValue(wrap ? math.mod(next + 4, 4) : math.clamp(next, 0, 3));
};
setlistener(headlightSelector, applyHeadlights);
setlistener(sunAngle, func { if (headlightSelector.getValue() == 1) applyHeadlights(); });
setlistener(vInfo.lighting.headlight, func(n) {
	var level = n.getIntValue();
	if (level != effectiveHeadlights())
		headlightSelector.setIntValue(level == 0 ? 0 : level + 1);
}, 1);

# The key with the rain cloud is the headlamps' mode for rain and fog, Audi's all-weather light. It
# works with the dial on AUTO or dipped beam. The car has no front fog lamps; the property keeps its name.
var allWeatherLight = props.globals.getNode("/controls/lighting/front-fog", 1);
poweredAuxSwitch("/controls/lighting/front-fog");
var allWeatherAvailable = func {
	var detent = headlightSelector.getValue();
	return detent == 1 or detent == 3;
};
var toggleAllWeatherLight = func {
	if (allWeatherAvailable()) allWeatherLight.setBoolValue(!allWeatherLight.getBoolValue());
	else gui.popupTip("All-weather light needs AUTO or dipped beam");
};
setlistener(headlightSelector, func { if (!allWeatherAvailable()) allWeatherLight.setBoolValue(0); });

# The switch keeps its position if the auxiliary bus loses power.
var rearFogPowered = poweredAuxSwitch("/controls/lighting/rear-fog");

# The front strip is blue-green, or white when the daytime lights add red to it.
# Automatic driving takes priority, including when the dipped beams are on.
var autoCrashActive = props.globals.initNode("/systems/autocrash/active", 0, "BOOL");
var swapState = props.globals.getNode("/sim/followme/swap/state", 1);
# From the start of a battery swap to its handoff the parking pilot has the car.
var swapUnderWay = func {
	var state = swapState.getValue();
	return state == "reversing" or state == "aligning" or state == "swapping" or state == "exiting";
};
# The cluster telltale uses the same test.
var automaticDriving = func { return autoCrashActive.getBoolValue() or swapUnderWay(); };
var drivePower = vInfo.electrical.getNode("power-state", 1);
var lightingBus = vInfo.electrical.getNode("aux-bus-powered", 1);
var updateRunningLights = func {
	var ready = drivePower.getValue() == "ready" and lightingBus.getBoolValue();
	var blue = ready and automaticDriving();
	var white = ready and !blue and vInfo.lighting.headlight.getIntValue() < 2
		and !vInfo.lighting.highBeam.getBoolValue();
	vInfo.lighting.setBoolValue("front-strip", white or blue);
	vInfo.lighting.setBoolValue("daytime-running", white);
	vInfo.lighting.setBoolValue("autocrash", blue);
};
foreach (var input; [drivePower, lightingBus, autoCrashActive, swapState, vInfo.lighting.headlight, vInfo.lighting.highBeam])
	setlistener(input, updateRunningLights, 0, 0);
updateRunningLights();

# The center, rear and climate displays are lit while the drive is on. They stay
# on during a battery exchange, when the 12 V battery feeds them.
var displaysPowered = props.globals.initNode("/systems/displays/powered", 0, "BOOL");
var batteryExchange = props.globals.initNode("/sim/followme/swap/in-service", 0, "BOOL");
var updateDisplays = func {
	displaysPowered.setBoolValue((drivePower.getValue() != "off" or batteryExchange.getBoolValue() or swapUnderWay())
		and lightingBus.getBoolValue());
};
setlistener(swapState, updateDisplays, 0, 0);
setlistener(drivePower, updateDisplays, 0, 0);
setlistener(batteryExchange, updateDisplays, 0, 0);
setlistener(lightingBus, updateDisplays, 1, 0);

# Only the EV body has the three-position roof lamp. In Door mode, use
# actual hinge positions so the light stays on until the last door shuts.
if (getprop("/sim/model/path") == "Aircraft/followme_e-tron/Models/followmeEV.xml") {
	var lampMode = props.globals.initNode("/controls/lighting/interior/mode", 1, "INT");
	var lampPowered = props.globals.initNode("/controls/lighting/interior/powered", 0, "BOOL");
	var cabinDoors = [frontleft_door, frontright_door, rearleft_door, rearright_door];
	var updateInteriorLight = func {
		var mode = lampMode.getIntValue();
		var requested = mode == 2;
		if (mode == 1) {
			foreach (var door; cabinDoors)
				if (door.getpos() > 0) requested = 1;
		}
		lampPowered.setBoolValue(requested and lightingBus.getBoolValue());
	};
	foreach (var door; cabinDoors)
		setlistener(door.positionN, updateInteriorLight);
	setlistener(lampMode, updateInteriorLight);
	setlistener(lightingBus, updateInteriorLight, 1);
}

var Indicator = {

    #     Usage:                                        #
    #  var leftIndicator = Indicator.new("left");       #
    #  var rightIndicator = Indicator.new("right");     #
    #                                                   #

    type: "",
    new: func(type) { 
        var newIndicator = { parents:[Indicator] };
        newIndicator.type = type;  
        newIndicator.powered = poweredAuxSwitch("/controls/lighting/indicator-" ~ type);
        newIndicator.lamp = props.globals.getNode("/sim/model/lights/indicator-" ~ type ~ "/state", 1);
        return newIndicator;
    },
    state: 0,
    switchOn: func(){
        props.getNode("/", 1).setValue("/controls/lighting/indicator-"~me.type, 1);
        me.state = 1;
    },
    switchOff: func(){
        props.getNode("/", 1).setValue("/controls/lighting/indicator-"~me.type, 0);
        me.state = 0;
    },
    isOn: func(){
        return me.state;
    },
    isOff: func(){
        return !me.state;
    },
};

var IndicatorController = {
    #   Usage:
    #       mode:see IND_MODES
    #       getMode(): Get currrent mode
    #       setMode(mode): Set mode, return 0 if fail
    #                      args can be 0, 1, 2, or better, use IND_MODES

    IND_MODES: {   # Indicator modes
        OFF: 0,
        RIGHT_WITHOUT_LED: 1,
        LEFT_WITHOUT_LED: 2,
        BOTH_WITHOUT_LED: 3,
        RIGHT_WITH_LED: 4,
        LEFT_WITH_LED: 5,
        BOTH_WITH_LED: 6 # WIP
    },

    new: func() {
        var m = { parents: [IndicatorController] };
        var left = m.leftIndicator;
        var right = m.rightIndicator;
        var relay = props.globals.getNode("/sim/model/lights/indicator-relay", 1);
        # 0 is silent at startup. +1 and -1 select the two recorded contacts.
        relay.setIntValue(0);
        var setPhase = func(phase) {
            left.lamp.setBoolValue(phase == 1 and left.powered.getBoolValue());
            right.lamp.setBoolValue(phase == 1 and right.powered.getBoolValue());
            relay.setIntValue(phase);
        };
        # Successive clicks in indicatorFlashing.wav are 0.4 seconds apart.
        var timer = maketimer(0.4, func { setPhase(-relay.getValue()); });
        timer.simulatedTime = 1;
        # The emergency stop signal flashes every direction indicator at 4 Hz, whatever the stalk
        # says (UN R48 6.23.7.1). It does not run over the relay and so makes no clicks.
        var signalLit = 0;
        var flashSignal = func {
            signalLit = !signalLit;
            left.lamp.setBoolValue(signalLit and lightingBus.getBoolValue());
            right.lamp.setBoolValue(signalLit and lightingBus.getBoolValue());
        };
        var signalTimer = maketimer(0.125, flashSignal);
        signalTimer.simulatedTime = 1;
        var refresh = func {
            if (signalTimer.isRunning) return;
            var phase = relay.getValue();
            if (left.powered.getBoolValue() or right.powered.getBoolValue()) {
                if (!timer.isRunning) {
                    phase = 1;
                    timer.start();
                }
            } elsif (timer.isRunning) {
                timer.stop();
                phase = -1;
            }
            setPhase(phase);
        };
        setlistener(left.powered, refresh, 0, 0);
        setlistener(right.powered, refresh, 1, 0);
        m.emergencyStopSignal = func(on) {
            if (on == signalTimer.isRunning) return;
            if (on) {
                if (timer.isRunning) {
                    timer.stop();
                    setPhase(-1);
                }
                signalLit = 0;
                flashSignal();
                signalTimer.start();
            } else {
                signalTimer.stop();
                refresh();
            }
        };

        m.stalkPosition = vInfo.lighting.indicator.getNode("stalk-position-norm", 1);
        m.stalkPosition.setDoubleValue(0);
        setlistener(m.stalkPosition, func(node) {
            var pos = node.getValue();
            m.leftIndicatorSwitchNode.setDoubleValue(math.max(0, pos));
            m.rightIndicatorSwitchNode.setDoubleValue(math.max(0, -pos));
            # The contacts close at the detents and open as the stalk leaves them.
            var modes = m.IND_MODES;
            if (pos == 1) m.setMode(modes.LEFT_WITH_LED);
            elsif (pos == -1) m.setMode(modes.RIGHT_WITH_LED);
            elsif (m.mode == modes.LEFT_WITH_LED or m.mode == modes.RIGHT_WITH_LED)
                m.setMode(modes.OFF);
            m.watchSteering(math.abs(pos) == 1 ? pos : 0);
        }, 1, 0);
        return m;
    },

    # A cam on the steering column returns the latched stalk when the wheel comes back
    # from a turn to that side. The keyboard turns the wheel in an instant, so the cam
    # follows at the pace of a driver's hands and a tap to keep the lane is no turn.
    # Steering is measured from 0 to 1 at full lock, 45 degrees at the front wheels.
    selfCancel: props.globals.initNode("/systems/indicator-self-cancel", 1, "BOOL"),
    steering: props.globals.getNode("/controls/flight/rudder", 1), # positive to the right
    camTimer: nil,
    watchSteering: func(side) {
        if (me.camTimer != nil) me.camTimer.stop();
        me.camTimer = nil;
        if (!side) return;
        var cam = 0;
        var turned = 0;
        me.camTimer = maketimer(0.1, func {
            var wheel = math.clamp(-side * (me.steering.getValue() or 0), 0, 0.2);
            cam += math.clamp(wheel - cam, -0.02, 0.04);
            if (cam >= 0.12) turned = 1;
            elsif (turned and cam <= 0.06) {
                turned = 0;
                if (me.selfCancel.getBoolValue() and me.stalkTarget == side) me.toggleStalk(side);
            }
        });
        me.camTimer.simulatedTime = 1;
        me.camTimer.start();
    },

    leftIndicator: Indicator.new("left"),
    rightIndicator: Indicator.new("right"),

    leftIndicatorSwitchNode: vInfo.lighting.indicator.leftSwitch,
    rightIndicatorSwitchNode: vInfo.lighting.indicator.rightSwitch,

    mode:0,

    falseLight: 0,

    ledMessage: props.getNode("/sim/model/livery/texture",1),
    ledMessageName: props.getNode("/sim/model/livery/message-name",1),

    savedMessage:{
        texture: "",
        name: "",
    },

    textureRight: {
        texture:"Messages/right.png",
        name: "Right",
    },
    textureLeft: {
        texture:"Messages/left.png",
        name: "Left",
    },

    saveLedMessage: func(){
        me.savedMessage.texture = me.ledMessage.getValue();
        me.savedMessage.name = me.ledMessageName.getValue();
    },
    getSavedMessage: func(){
        return me.savedMessage;
    },
    clearSavedMessage: func(){
        me.savedMessage.texture = "";
        me.savedMessage.name = "";
    },
    setLedMessage: func(content){
        me.ledMessage.setValue(content.texture or " ");
        me.ledMessageName.setValue(content.name or " ");
    },
    resumeLedMessage: func(){
        if(me.getSavedMessage().name != ""){
            me.setLedMessage(me.getSavedMessage());
            me.clearSavedMessage();
        }
    },

    getMode: func(){
        return me.mode;
    },
    setMode: func(targetMode){
        if(targetMode == me.IND_MODES.OFF and me.falseLight){
            targetMode = me.IND_MODES.BOTH_WITHOUT_LED;
        }
        if(targetMode == me.IND_MODES.OFF){
            me.resumeLedMessage();
            me.rightIndicator.switchOff();
            me.leftIndicator.switchOff();
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.RIGHT_WITHOUT_LED){
            me.resumeLedMessage();
            me.rightIndicator.switchOn();
            me.leftIndicator.switchOff();
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.LEFT_WITHOUT_LED){
            me.resumeLedMessage();
            me.leftIndicator.switchOn();
            me.rightIndicator.switchOff();
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.BOTH_WITHOUT_LED){
            me.resumeLedMessage();
            me.rightIndicator.switchOn();
            me.leftIndicator.switchOn();
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.RIGHT_WITH_LED){
            me.resumeLedMessage();
            me.saveLedMessage();
            me.rightIndicator.switchOn();
            me.leftIndicator.switchOff();
            me.setLedMessage(me.textureRight);
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.LEFT_WITH_LED){
            me.resumeLedMessage();
            me.saveLedMessage();
            me.leftIndicator.switchOn();
            me.rightIndicator.switchOff();
            me.setLedMessage(me.textureLeft);
            me.mode = targetMode;
        }else if(targetMode == me.IND_MODES.BOTH_WITH_LED){
            # WIP
            me.mode = targetMode;
        }else{
            die("Invalid mode");
        }
    },

    stalkTarget: 0, # +1 left, 0 neutral, -1 right
    stalkTravelSec: 0.24, # center to detent, estimated from IndicatorEnd.wav

    toggleStalk: func(side) {
        me.stalkTarget = me.stalkTarget == side ? 0 : side;
        if (isInternalView()) playAudio(file: "IndicatorEnd.wav", queue: "instant");
        var distance = math.abs(me.stalkTarget - me.stalkPosition.getValue());
        interpolate(me.stalkPosition, me.stalkTarget, distance * me.stalkTravelSec);
    },
    right_indicator_toggle: func {
        me.toggleStalk(-1);
        return 0;
    },
    left_indicator_toggle: func {
        me.toggleStalk(1);
    },

    # quiet: switched by a system rather than the driver's button, so no click
    falseLightOn: func(quiet=0){
        if(!quiet and isInternalView()) playAudio("electric_handbrake.wav");
        me.falseLight = 1;
        #//origin: 1,2,4,5
        if(me.mode == me.IND_MODES.RIGHT_WITHOUT_LED or
           me.mode == me.IND_MODES.LEFT_WITHOUT_LED  or 
           me.mode == me.IND_MODES.RIGHT_WITH_LED    or 
           me.mode == me.IND_MODES.LEFT_WITH_LED){
           print("falseLight mode on");
        }else{
            me.setMode(me.IND_MODES.BOTH_WITHOUT_LED);
            print("falseLight turned on");
        }

    },
    falseLightOff: func(quiet=0){
        if(!quiet and isInternalView()) playAudio("electric_handbrake.wav");
        me.falseLight = 0;
        #//origin: 1,2,4,5
        if(me.mode == me.IND_MODES.RIGHT_WITHOUT_LED or
           me.mode == me.IND_MODES.LEFT_WITHOUT_LED  or 
           me.mode == me.IND_MODES.RIGHT_WITH_LED    or 
           me.mode == me.IND_MODES.LEFT_WITH_LED){
           print("falseLight mode off");
        }else{
            me.setMode(0);
            print("falseLight turned off");
        }
    },
    false_light_toggle: func(){
        if(me.falseLight == 0){
            me.falseLightOn();
        }else if(me.falseLight == 1){
            me.falseLightOff();
        }
    },
};

#var Led = {
#
#    new: func() { return { parents:[Led] },
#    node: props.getNode("/sim/model/livery/texture",1),
#    blankTexture: "Messages/blanco.png",
#    currentMessage: "",
#    messageHistory : [],
#
#    display: func(content){
#        me.node.setValue(content);
#    },
#
#
#};
