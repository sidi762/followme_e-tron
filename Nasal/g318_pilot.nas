# Low-speed parking controller for the installed FollowMe e-tron tyre model.
# SPDX-License-Identifier: GPL-2.0-or-later
# Local +x points to the driver's right when facing out; +y goes into the bay.
# Heading error is clockwise from the outward axis. Braking goes through the
# automatic channel of the brake controller, so the pedals stay the driver's.
var G318Pilot = {
    epoch: 0,
    new: func {
        return {parents:[G318Pilot], armed:0, reason:"", prompt:"", parked:0, phase:"idle", target:nil, side:0, straightExit:0,
                restoreHold:0, initialGear:nil, initialDir:nil, serial:0};
    },

    clock: func {
        var t = getprop("/fdm/jsbsim/simulation/sim-time-sec");
        if (t == nil) t = getprop("/sim/time/elapsed-sec");
        return t;
    },

    controls: func(pedal, brake, rudder, park) {
        setprop("/controls/engines/engine/throttle", pedal);
        setprop("/controls/flight/rudder", rudder);
        followme.brakeController.setCruiseBrakes(brake);
        setprop("/controls/gear/brake-parking", park);
        me.parked = park;
    },

    # The threshold ignores the noise of an analogue trigger at rest.
    pedalPressed: func {
        return math.max(getprop("/controls/gear/brake-left") or 0,
                        getprop("/controls/gear/brake-right") or 0) > 0.05;
    },

    # The parking brake request is visible before its half-second actuator
    # moves. It only counts while this controller has not set the brake itself.
    driverBrakes: func {
        return me.pedalPressed() or (!me.parked and followme.brakeController.handBrakeIsOn());
    },

    doors: func {
        return [followme.frontleft_door, followme.frontright_door,
                followme.rearleft_door, followme.rearright_door, followme.charging_cap];
    },

    hold: func {
        if (me.armed) me.controls(0, 0.68, 0, 1);
    },

    restore: func {
        if (me.initialGear != nil) engine.engine_1.setGear(me.initialGear);
        if (me.restoreHold and !autohold.active) autohold.startAutoHold();
        me.restoreHold = 0;
        me.initialGear = nil;
    },

    release: func {
        if (!me.armed) return;
        me.hold();
        me.restore();
        # The driver deliberately releases the parking brake after handoff.
        me.controls(0, 0, 0, 1);
        me.armed = 0;
        me.phase = "idle";
        me.target = nil;
    },

    abort: func {
        if (!me.armed) return;
        me.controls(0, 1, 0, 1);
        me.restore();
        me.armed = 0;
        me.target = nil;
        me.phase = "aborted";
        # Drop our service-brake demand after arrest, or as soon as the driver
        # releases the parking brake. Never leave a timer capable of driving a
        # later manoeuvre or overriding its inputs.
        var pilot = me;
        var id = me.serial;
        var elapsed = 0;
        var done = func {
            if (G318Pilot.epoch != id or pilot.phase != "aborted") return;
            var rolling = math.abs(getprop("/velocities/groundspeed-kt") or 0) > 0.10;
            if (rolling and elapsed < 4 and getprop("/controls/gear/brake-parking")) {
                elapsed += 0.12;
                settimer(done, 0.12);
                return;
            }
            followme.brakeController.setCruiseBrakes(0);
            if (!rolling and engine.engine_1.getDirection() != pilot.initialDir) engine.engine_1.toggleDirection();
        };
        settimer(done, 0.25);
    },

    fail: func(cause) {
        me.reason = cause;
        print("G318Pilot | ", cause);
        me.abort();
        return "error";
    },

    arm: func {
        if (me.armed) return 1;
        me.reason = "";
        me.prompt = "";
        if (me.side != 0 and me.side != -1) {
            me.reason = "unsupported staging side";
            return 0;
        }
        me.approach = me.side;
        # Latch the selected departure before taking the controls. A change
        # during the exchange applies on the next visit, never mid-turn.
        me.leaveStraight = me.straightExit == 1;
        if (getprop("/sim/aero") != "followme_e-tron-tyre" or
            getprop("/fdm/jsbsim/tyre/par/mu0") == nil or
            getprop("/fdm/jsbsim/driveline/in/direction") == nil) {
            me.reason = "tyre model unavailable";
            return 0;
        }
        if (getprop("/services/service-truck/connect") or getprop("/controls/is-recharging") or
            autospeed.active or followme.brakeController.aebDemand or
            getprop("/systems/BrakeController/handbrake-norm")) {
            me.reason = "disconnect service, release manual handbrake or cancel cruise";
            return 0;
        }
        G318Pilot.epoch += 1;
        me.serial = G318Pilot.epoch;
        me.armed = 1;
        me.phase = "waiting";
        me.target = nil;
        me.initialDir = engine.engine_1.getDirection();
        me.initialGear = engine.engine_1.getGear();
        me.restoreHold = autohold.active;
        me.hold();
        if (me.restoreHold) autohold.stopAutoHold();
        followme.brakeController.applyBrakes(0);
        foreach (var d; me.doors()) if (d.getpos() > 0) d.close();
        if (!engine.mainSwitchStarted) engine.startEngine(engine.engine_1);
        if (!engine.mainSwitchStarted) {
            me.fail("drive power unavailable");
            return 0;
        }
        return 1;
    },

    # Project the rear axle on two tangents joined by a 90-degree left
    # arc in station space. Both gears trace the same physical tyre path.
    # x=-8.5, y=-10.5 and yaw=-90 at the staging point refer to the CG.
    sidePath: func(x, y, theta, dir, speed) {
        var axle = 1.29;
        var radius = 5.0;
        var rx = x - axle * math.sin(theta);
        var ry = y + axle * math.cos(theta);
        var cx = -radius;
        var cy = -10.5 + radius;
        var bendLength = radius * math.pi * 0.5;
        var lead = 8.5 - radius - axle;
        var end = bendLength + axle - cy;
        var s = 0;
        var lateral = 0;
        var heading = 0;
        if (rx < cx) {
            s = rx - cx;
            lateral = -10.5 - ry;
            heading = -0.5 * math.pi;
        } elsif (ry > cy) {
            s = bendLength + ry - cy;
            lateral = rx;
        } else {
            var dx = rx - cx;
            var dy = cy - ry;
            var angle = math.atan2(dx, dy);
            s = radius * angle;
            lateral = math.sqrt(dx*dx + dy*dy) - radius;
            heading = angle - 0.5 * math.pi;
        }
        # Begin winding the wheels just before a tangent change. The
        # controller then corrects the residual heading and cross-track error.
        var ahead = s - dir * speed * 0.09;
        var blend = math.min(1, math.max(0, math.min(ahead, bendLength - ahead) / 0.44 + 0.5));
        return [dir < 0 ? end - s : s + lead, lateral, theta - heading, -blend / radius];
    },

    # The car's place on the way to targetY. lost tells why it cannot be driven
    # from there. The answer also decides if a stopped manoeuvre can go on.
    route: func(x, y, yaw, v, targetY) {
        var dir = targetY < -5 ? 1 : -1;
        var theta = yaw * math.pi / 180.0;
        var way = {dir: dir, left: (y - targetY) * dir, rear: x - 1.29 * math.sin(theta),
                   error: theta, bend: 0, lost: nil,
                   side: me.approach == -1 and (dir < 0 or !me.leaveStraight)};
        if (way.side) {
            var path = me.sidePath(x, y, theta, dir, v);
            way.left = path[0];
            way.rear = path[1];
            way.error = path[2];
            way.bend = path[3];
            if (math.abs(way.rear) > 1.25 or math.abs(way.error) > 0.46 or x < -10.0 or x > 1.3 or
                (y > -5.0 and math.abs(x) + 2.3 * math.abs(math.sin(theta)) > 1.0))
                way.lost = "outside side approach";
        } elsif (math.abs(x) > 1.35 or math.abs(yaw) > 19) {
            way.lost = "outside straight approach";
        }
        if (way.lost == nil and (v > 2.45 or y < -13.0 or y > 0.36 or way.left < -0.35))
            way.lost = "outside parking envelope";
        return way;
    },

    tick: func(x,y,yaw,velocity,targetY) {
        if (!me.armed) return "error";
        var now = me.clock();
        if (now == nil or x == nil or y == nil or yaw == nil or velocity == nil or targetY == nil)
            return me.fail("missing parking input");
        var v = math.abs(velocity);
        var way = me.route(x, y, yaw, v, targetY);
        if (way.lost != nil) return me.fail(way.lost);
        var (dir, left, rear, side) = [way.dir, way.left, way.rear, way.side];
        if (getprop("/services/service-truck/connect") or getprop("/controls/is-recharging") or
            followme.brakeController.aebDemand or getprop("/systems/BrakeController/handbrake-norm"))
            return me.fail("drive interlock");
        if (me.target == nil or me.target != targetY) {
            me.target = targetY;
            me.phase = "waiting";
            me.started = now;
            me.last = now;
            me.integral = 0;
            me.still = 0;
            me.travel = now;
            me.best = left;
        }
        var dt = math.min(0.25, math.max(0, now - me.last));
        me.last = now;
        if (now - me.started > 38) return me.fail("parking timeout");
        if (me.phase == "arrived") {
            me.hold();
            return "arrived";
        }
        if (me.phase == "waiting") {
            me.hold();
            # Never set off against the driver's foot.
            me.prompt = me.pedalPressed() ? "release the brake pedal" : "";
            if (me.prompt != "") {
                me.started = now;
                return "running";
            }
            if (now - me.started > 9) return me.fail("motor or door not ready");
            if (v > 0.05 or now - me.started < 0.16) return "running";
            foreach (var d; me.doors()) if (d.getpos() > 0.005) return "running";
            if (!engine.mainSwitchStarted) {
                engine.startEngine(engine.engine_1);
                if (!engine.mainSwitchStarted) return me.fail("drive power unavailable");
            }
            if (!engine.engine_1.isRunning() or followme.powerState != "ready") return "running";
            if (engine.engine_1.getDirection() != dir) engine.engine_1.toggleDirection();
            if (engine.engine_1.getGear() != 9.73) engine.engine_1.setGear(9.73);
            # The engine publishes the requested D/R at 10 Hz.
            if (getprop("/fdm/jsbsim/driveline/in/direction") != dir or
                !getprop("/fdm/jsbsim/driveline/in/motor_on")) return "running";
            me.phase = "drive";
            me.travel = now;
        } elsif (me.driverBrakes()) {
            return me.fail("driver braked");
        }
        if (followme.powerState != "ready" or !engine.engine_1.isRunning() or
            engine.engine_1.getDirection() != dir or autospeed.active)
            return me.fail("power or direction changed");
        foreach (var d; me.doors()) if (d.getpos() > 0.01) return me.fail("door opened");
        if (left <= 0.068) {
            me.hold();
            if (v < 0.05) me.still += dt;
            else me.still = 0;
            if (me.still < 0.32) return "running";
            var off = side and dir > 0;
            if (math.abs(x - (off ? -8.5 : 0)) > 0.30 or math.abs(y - targetY) > 0.35 or
                math.abs(yaw - (off ? -90 : 0)) > 3)
                return me.fail("parking pose outside tolerance");
            me.phase = "arrived";
            return "arrived";
        }
        if (left < me.best - 0.08) {
            me.travel = now;
            me.best = left;
        }
        if (now - me.travel > 5.0) return me.fail("no progress");
        # Rear axle path feedback. The yaw damping changes sign in reverse.
        var curvature = way.bend - 0.275 * rear - 0.94 * dir * way.error;
        var steer = math.atan2(2.49 * curvature, 1) / (0.25 * math.pi);
        var lock = side ? 0.82 : 0.58;
        steer = math.max(-lock, math.min(lock, steer));
        var limit = dir < 0 ? 1.24 : 1.43;
        if (side) limit = math.min(limit,1.08);
        var goal = math.min(limit, math.sqrt(1.32 * math.max(0, left - 0.08)),
                            math.max(0.19, 0.87 * left));
        var err = goal - v;
        me.integral = math.max(-0.025, math.min(0.06, me.integral + err * dt * 0.048));
        if (left < 1.6) me.integral = math.min(0.008, me.integral);
        var mode = getprop("/controls/mode");
        var gain = mode > 0.85 ? 1.0 : (mode > 0.5 ? 1.44 : 2.1);
        var pedal = math.min(0.32, gain * math.max(0, 0.032 + me.integral + 0.19 * err));
        var brake = math.max(0, math.min(0.50, -0.23 * err));
        if (brake > 0.014) pedal = 0;
        else brake = 0;
        me.controls(pedal, brake, steer, 0);
        return "running";
    },
};
