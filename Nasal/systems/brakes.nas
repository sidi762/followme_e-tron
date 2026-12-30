####    Follow Me EV Braking System   ####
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

var BrakeController = {
	new: func() {
		var controller = {parents: [BrakeController]};
		# Cancel a pending actuator command if FlightGear restores or changes the brake.
		controller.handBrakeTimer = maketimer(0.5, func {
			controller.parkingBrakeNode.setValue(controller._handBrakeIsOn);
		});
		controller.handBrakeTimer.singleShot = 1;
		setlistener(controller.parkingBrakeNode, func(n) {
			controller.handBrakeTimer.stop();
			controller._handBrakeIsOn = n.getBoolValue();
		}, 1, 0);
		foreach (var pedal; [controller.leftBrakeNode, controller.rightBrakeNode]) {
			setlistener(pedal, func { controller.updateBrakeOutputs(); }, 0, 0);
		}
		controller.updateBrakeOutputs();
		return controller;
	},
	leftBrakeNode: props.getNode("/controls/gear/brake-left", 1),
	rightBrakeNode: props.getNode("/controls/gear/brake-right", 1),
	parkingBrakeNode: props.getNode("/controls/gear/brake-parking", 1),
	autoBrake: props.getNode("/autopilot/autobrake", 1),
	pedalPressed: props.getNode("/systems/BrakeController/pedal-pressed", 1),
	pedalPosition: props.getNode("/systems/BrakeController/pedal-position-norm", 1),
	# 0 or 1; the exterior lamps read it from the multiplayer properties.
	stopLamps: props.getNode("/systems/BrakeController/stop-lamps", 1),
	pedalSlack: 0.02, # a joystick axis at rest must not light them
	motorStopLamp: 0,
	# Separate braking intents for the tyre model's FDM, which reads them with
	# the pedals and the parking brake instead of the combined outputs below.
	automaticOutput: props.getNode("/systems/BrakeController/automatic-norm", 1),
	holdOutput: props.getNode("/systems/BrakeController/hold-norm", 1),
	handBrakeLever: props.getNode("/systems/BrakeController/handbrake-norm", 1),
	applyingFeetBrake: 0,
	_handBrakeIsOn: 0,
	_manualHandBrakeIsPulled: 0,
	aebDemand: 0,
	holdDemand: 0,
	cruiseDemand: 0,
	leftBrakeValue: 0,
	rightBrakeValue: 0,

    #//Decides how much brakings to be applied, can be adjusted via GUI and defaults to be 0.8
    keyboardBrakeIntensity: Variable.new("keyboardBrakeIntensity", 0.8, 
                                          "Braking Intensity when using s key", 
                                          0, 1, 1, 
                                          "/systems/BrakeController/keyboardBrakeIntensity"), 

	# FlightGear passes the autobrake outputs to JSBSim while engaged. The pedal
	# nodes remain driver inputs, including joystick axes and the S key.
	updateBrakeOutputs: func() {
		var left = me.leftBrakeNode.getValue();
		var right = me.rightBrakeNode.getValue();
		me.automaticOutput.setDoubleValue(math.max(me.aebDemand, me.cruiseDemand));
		me.holdOutput.setDoubleValue(me.holdDemand);
		me.handBrakeLever.setDoubleValue(me._manualHandBrakeIsPulled);
		var automatic = math.max(me.aebDemand, me.holdDemand, me.cruiseDemand);
		me.leftBrakeValue = math.max(left, automatic);
		me.rightBrakeValue = math.max(right, automatic, me._manualHandBrakeIsPulled);
		me.autoBrake.setValue("brake-left-output", me.leftBrakeValue);
		me.autoBrake.setValue("brake-right-output", me.rightBrakeValue);
		me.autoBrake.setValue("engaged", automatic > 0 or me._manualHandBrakeIsPulled);
		me.updateStopLamps();
		# Static Auto Hold maintains wheel pressure with the driver's pedal free to return.
		me.pedalPosition.setDoubleValue(math.max(left, right, me.aebDemand, me.cruiseDemand));
		me.applyingFeetBrake = left > 0 or right > 0;
		me.pedalPressed.setBoolValue(me.applyingFeetBrake);
	},
	# As GB 21670-2025 and UN R13-H ask: on with any use of the service brakes, by the
	# driver or automatic, and when the motor alone slows the car as much. The handbrake lever
	# is not a service brake.
	updateStopLamps: func() {
		var service = math.max(me.leftBrakeNode.getValue(), me.rightBrakeNode.getValue(),
			me.aebDemand, me.holdDemand, me.cruiseDemand);
		me.stopLamps.setDoubleValue(service > me.pedalSlack or me.motorStopLamp);
	},
	# From the tyre model, which knows how hard the motor brakes.
	setMotorStopLamp: func(on) {
		if (on == me.motorStopLamp) return;
		me.motorStopLamp = on;
		me.updateStopLamps();
	},
	applyBrakes: func(value) {
		me.holdDemand = value;
		me.updateBrakeOutputs();
	},
	setCruiseBrakes: func(value) {
		me.cruiseDemand = value;
		me.updateBrakeOutputs();
	},
	setAebBrakes: func(value) {
		me.aebDemand = value;
		me.updateBrakeOutputs();
	},
	applyFeetBrakes: func(value) {
		me.leftBrakeNode.setValue(value);
		me.rightBrakeNode.setValue(value);
	},

    manualHandBrakePull: func(){
        me._manualHandBrakeIsPulled = 1;
        # Right Brakes are the rear brakes since the last FDM update
        me.updateBrakeOutputs();
    },

    manualHandBrakeRelease: func(){
        me._manualHandBrakeIsPulled = 0;
        # Right Brakes are the rear brakes since the last FDM update
        me.updateBrakeOutputs();
    },

	# The switch changes the requested state immediately. The actuator takes half a second.
	setHandBrake: func(engaged) {
		if (me._handBrakeIsOn == engaged) return;
		me._handBrakeIsOn = engaged;
		if (isInternalView()) playAudio(engaged ? "handbrake_on.wav" : "handbrake_off.wav");
		me.handBrakeTimer.restart(0.5);
	},
	enableHandBrake: func() {
		me.setHandBrake(1);
	},
	disableHandBrake: func() {
		me.setHandBrake(0);
	},
	toggleHandBrake: func() {
		if (isInternalView()) playAudio("electric_handbrake.wav");
		me.setHandBrake(!me._handBrakeIsOn);
	},
    activeEmergencyBrake: func(){
        me.setAebBrakes(1);
        safety.emergencyMode();
    },
    keyboardBrake: func(){
        me.applyFeetBrakes(me.keyboardBrakeIntensity.getValue());
    },
    keyboardBrakeRelease: func(){
        me.applyFeetBrakes(0);
    },
	releaseAebBrakes: func() {
		me.setAebBrakes(0);
	},
	releaseBrake: func() {
		me.applyBrakes(0);
		me.setCruiseBrakes(0);
		me.applyFeetBrakes(0);
	},
	releaseAllBrakes: func() {
		me.releaseBrake();
		me.disableHandBrake();
	},
    handBrakeIsOn: func(){
        return me._handBrakeIsOn;
    },
    manualHandBrakeIsPulled: func(){
        return me._manualHandBrakeIsPulled;
    },
};

# Emergency stop signal, after UN Regulation 48: braking hard above 50 km/h,
# with ABS working or decelerating at more than 6 m/s^2, switches the hazard
# lights on. Letting go of the brake before stopping switches them off again;
# after a stop they stay on until the car drives off. The driver's hazard
# button overrides it either way. Only the tyre model's FDM has ABS; with the
# standard one the deceleration alone triggers it.
var EmergencyStopSignal = {
	new: func(indicators) {
		var m = {parents: [EmergencyStopSignal], indicators: indicators};
		m.timer = maketimer(0.05, func m.update());
		m.timer.simulatedTime = 1;
		m.timer.start();
		return m;
	},
	activationKmh: 50,
	decelerationMps2: 6,
	stoppedKmh: 1,
	resumeKmh: 10,
	active: 0,      # the hazard lights are on because of an emergency stop
	stopped: 0,     # and that stop has brought the car to rest
	overridden: 0,  # the driver switched them off; leave them until this braking ends
	pedal: props.getNode("/systems/BrakeController/pedal-position-norm", 1),

	update: func {
		var kmh = vInfo.getSpeedKMH();
		var braking = me.pedal.getValue() > 0;
		if (!braking) me.overridden = 0;
		if (!me.active) {
			var decel = -(getprop("/fdm/jsbsim/accelerations/udot-ft_sec2") or 0) * 0.3048;
			var absActive = getprop("/fdm/jsbsim/abs/active") or 0;
			if (braking and !me.overridden and kmh > me.activationKmh
					and (absActive > 0.5 or decel > me.decelerationMps2))
				me.switchOn();
			return;
		}
		if (!me.indicators.falseLight) {
			me.reset();             # the driver switched the hazard lights off
			me.overridden = braking;
		} elsif (me.stopped) {
			if (kmh > me.resumeKmh) me.switchOff();
		} elsif (kmh < me.stoppedKmh) {
			me.stopped = 1;
		} elsif (!braking) {
			me.switchOff();
		}
	},
	switchOn: func {
		# Hazard lights already on (the driver's button, an airbag, AEB) are not ours to switch off.
		if (me.indicators.falseLight) return;
		me.indicators.falseLightOn(1);
		me.active = 1;
		me.stopped = 0;
	},
	switchOff: func {
		me.indicators.falseLightOff(1);
		me.reset();
	},
	reset: func {
		me.active = 0;
		me.stopped = 0;
	},
};

var brakesABS = func(){
    # Does not seems to work since it appears that JSBSim does ABS by default
    var gearFrtLftSpeed = math.round(props.getNode("/",1).getValue("/fdm/jsbsim/gear/unit/wheel-speed-fps"));
    var gearFrtRgtSpeed = math.round(props.getNode("/",1).getValue("/fdm/jsbsim/gear/unit[1]/wheel-speed-fps"));
    var gearBckLftSpeed = math.round(props.getNode("/",1).getValue("/fdm/jsbsim/gear/unit[2]/wheel-speed-fps"));
    var gearBckRgtSpeed = math.round(props.getNode("/",1).getValue("/fdm/jsbsim/gear/unit[3]/wheel-speed-fps"));
    if(gearFrtLftSpeed == 0 or gearBckLftSpeed == 0 or gearFrtRgtSpeed == 0 or gearBckRgtSpeed == 0){
        safety.emergencyMode();
        props.getNode("/",1).setValue("/controls/gear/brake-left", 0);
        props.getNode("/",1).setValue("/controls/gear/brake-right", 0);
    }else{
        props.getNode("/",1).setValue("/controls/gear/brake-left", 1);
        props.getNode("/",1).setValue("/controls/gear/brake-right", 1);
    }
}
