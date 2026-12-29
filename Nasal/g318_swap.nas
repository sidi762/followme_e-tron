# FlightGear simulation only. No remote services, orders or vehicle interfaces.
# The controller owns the state and the pilot. The presentation layer only
# reads /sim/followme/swap/* and sends start, pause, resume, cancel and reset.
#
# Whatever interrupts the manoeuvre or the exchange pauses it, and phase tells
# where it goes on. On the move the driver gets the car back and may just drive
# off. In the bay the station keeps it, because the old pack may be out. Only a
# car that is no longer where the station needs it ends in a fault.
io.include("g318_pilot.nas");
io.include("g318_queue.nas");

var g318SwapRoot="/sim/followme/swap/";
var g318Publish=func(k,v) { setprop(g318SwapRoot~k,v); };
var g318Read=func(k) { return getprop(g318SwapRoot~k); };

var G318Swap = {
    new: func {
        var s={parents:[G318Swap], state:"absent", pilot:G318Pilot.new(), queue:G318Queue.new(), queued:nil,
               station:nil, x:0, y:0, yaw:0, v:0, d:1e9,
               last:nil, lastView:0, stateTime:0, stable:0, seconds:0,
               notifiedAt:"", locked:nil, committed:0, holdEnergy:0, sequence:0,
               ready:0, active:0, marker:"", slotReady:0, phase:"", served:0, step:-1, heldAt:nil,
               startX:-8.5, startY:-10.5, startYaw:-90};
        g318Publish("start-x-m",s.startX);
        g318Publish("start-y-m",s.startY);
        g318Publish("start-yaw-deg",s.startYaw);
        # Default handoff faces the access road rather than the outer edge
        # of the forecourt. The optional reverse-path exit is retained.
        if (g318Read("straight-exit")==nil) g318Publish("straight-exit",1);
        foreach(var item; [["visible",0],["progress",0],["remaining-sec",0],["state","absent"],
                ["command",""],["station-key",""],["station-name",""],["x-m",0],["y-m",0],
                ["yaw-deg",0],["speed-kmh",0],["distance-m",-1],["message",""],
                ["pack-changed",0],["cycle",0],["soc-pct",0],["elapsed-sec",0],["can-start",0],
                ["phase",""],["needs",""],["can-cancel",0],["step",-1],["in-service",0],
                ["queue-number",0],["queue-manual",0],["queue-ahead",0],["queue-others",0],["queue-wait-sec",0],
                ["leave-straight",1],["queue-called",0],["queue-left-sec",0],["queue-missed",0],["can-queue",0],["hold",""],["way-blocked",""]])
            g318Publish(item[0],item[1]);
        return s;
    },
    notify: func(next,msg="") {
        me.state=next;
        me.stateTime=0;
        # Another state may need another way free, so look again before moving.
        me.queued=nil;
        me.notifiedAt=me.marker;
        g318Publish("state",next);
        g318Publish("message",msg);
        print("G318_SWAP|",me.sequence,"|",next,"|",me.marker,"|",me.x,"|",me.y,"|",me.yaw,"|",me.v,"|",cSource.getRemainingInkWh(),"|",msg);
    },
    refreshPose: func {
        # The FlightGear visual reference point is near the nose of this
        # vehicle. Position the pack using JSBSim's centre of gravity.
        var lon=getprop("/fdm/jsbsim/position/long-gc-deg");
        var lat=getprop("/fdm/jsbsim/position/lat-geod-deg");
        var heading=getprop("/orientation/heading-deg");
        var altitude=getprop("/position/altitude-ft");
        me.station=nil;me.d=1e9;me.slotReady=0;
        if (lon==nil or lat==nil or heading==nil or altitude==nil) return;
        me.v=math.abs(getprop("/velocities/groundspeed-kt") or 0)*.514444;
        foreach (var s;modelManager.g318Models) {
            if (!s.isPlaced() or s.slot==nil) continue;
            var e=(lon-s.coord.lon())*96775.;
            var n=(lat-s.coord.lat())*110846.;
            var d=math.sqrt(e*e+n*n);
            if (d>me.d or d>1500) continue;
            me.station=s;me.d=d;
            me.x=-s.fy*e+s.fx*n;
            me.y=s.fx*e+s.fy*n;
            me.yaw=math.mod(heading-s.outward+720+180,360)-180;
            var loaded=s.slot.getNode("loaded");
            me.slotReady=(loaded!=nil and loaded.getValue() and
                math.abs(altitude*.3048-s.datum)<1.0 and math.abs(s.level-s.datum)<.12);
        }
        if(me.station!=nil) me.marker=me.station.key;
        else me.marker="";
    },
    contact: func {
        for (var i=0;i<4;i+=1)
            if (!getprop("/gear/gear["~i~"]/wow")) return 0;
        return 1;
    },
    available: func {
        if (me.station==nil or !me.slotReady or me.d>24 or me.v>.095 or
            math.abs(me.x-me.startX)>.55 or math.abs(me.y-me.startY)>.50 or
            math.abs(me.yaw-me.startYaw)>6 or
            !me.contact() or !getprop("/sim/sceneryloaded") or
            getprop("/services/service-truck/connect") or getprop("/controls/is-recharging") or
            getprop("/controls/engines/engine/throttle")>.02 or me.pilot.pedalPressed() or cSource.remaining<=0 or cSource_small.remaining<=0)
            return 0;
        return 1;
    },
    # The station has the car from the first bolt to the final check. The drive
    # stays locked meanwhile, and the old pack counts as gone after step 0.
    setService: func(on) {
        me.step=-1;
        g318Publish("step",-1);
        g318Publish("in-service",on);
    },
    moves: func(state) { return state=="reversing" or state=="exiting"; },
    # A driver who cannot see the page still has to learn why the car waits.
    tell: func(text) {
        if (!g318Read("visible")) gui.popupTip(text,6);
    },
    pause: func(reason) {
        if (me.state=="paused") return;
        me.phase=me.state;
        me.heldAt=nil;
        if (me.moves(me.phase)) {
            me.pilot.abort();
            me.active=0;
        }
        g318Publish("phase",me.phase);
        me.notify("paused",reason);
        me.tell(reason=="Battery exchanged"
            ? "Battery exchanged. Open Battery Management to leave the bay, or drive out yourself."
            : "Battery swap paused: " ~ reason);
    },
    stop: func(reason) {
        # An unfinished exchange gives the original pack back.
        if (me.pilot.armed) me.pilot.abort();
        # Whoever only failed to set off keeps the place in the queue.
        if (me.locked!=nil or !me.queue.manual) me.queue.release();
        me.active=0;me.locked=nil;me.ready=0;me.stable=0;
        me.setService(0);
        g318Publish("remaining-sec",0);
        me.notify("fault",reason);
        me.tell("Battery swap stopped: " ~ reason);
    },
    # Real time, as a paused simulator must not keep other pilots waiting.
    wait: func(cmd) {
        var now=systime();
        var stage=me.state=="paused"?me.phase:me.state;
        var moving=me.moves(stage);
        # Where a car might get in the way matters most while this one moves.
        var pace=moving ? .2 : (g318Read("visible") ? .5 : 1);
        if (me.queued!=nil and now>=me.queued and now-me.queued<pace and cmd=="") return;
        me.queued=now;
        var q=me.queue;
        if (cmd=="queue" and q.canTake(me.station,me.d)) q.take(me.station,1);
        elsif (cmd=="leave" and !me.busy()) q.release();
        var outward=stage=="aligning" or stage=="swapping" or stage=="exiting";
        var way=!outward?"into":(me.pilot.leaveStraight?"out":"back");
        var left=moving?me.pilot.route(me.x,me.y,me.yaw,me.v,outward?-10.5:0).left:1e9;
        var total=me.exchangeTime();
        q.update(now,{station:me.station,x:me.x,y:me.y,yaw:me.yaw,way:way,left:left,total:total,
            serving:me.busy(),remaining:me.committed?0:total-me.served});
        if (q.event=="called") me.tell("It is your turn at the battery swap station. Park in the blue box within 3 minutes.");
        elsif (q.event=="back") gui.popupTip("You missed your turn at the battery swap station and are at the end of the queue now. Miss it again and you leave the queue.",8);
        elsif (q.event=="dropped") gui.popupTip("You missed your turn twice and have left the queue at the battery swap station. Take a new number when you are ready.",8);
        g318Publish("queue-number",q.number);
        g318Publish("queue-manual",q.manual);
        g318Publish("queue-ahead",q.ahead);
        g318Publish("queue-others",size(q.others));
        g318Publish("queue-wait-sec",q.wait);
        g318Publish("queue-called",q.called);
        g318Publish("queue-left-sec",q.left);
        g318Publish("queue-missed",q.missed);
        g318Publish("can-queue",q.canTake(me.station,me.d));
        g318Publish("hold",q.hold());
        g318Publish("way-blocked",q.blocked);
    },
    # From the announcement until the car is outside the station again.
    busy: func {
        return me.state=="checking" or me.state=="reversing" or me.state=="aligning" or
               me.state=="swapping" or me.state=="exiting" or me.state=="paused";
    },
    exchangeTime: func {
        if (me.station==nil) return 180;
        # Optional shortened scene for repeatable QA. The normal installation
        # provides no override and counts real simulated seconds.
        var demo=num(g318Read("duration-sec"));
        if (demo!=nil and demo>=5 and demo<=600) return demo;
        return me.station.generation==4?144:(me.station.generation==2?240:180);
    },
    # What has to be put right at the station or on the car first, or nil.
    hindrance: func {
        if (!me.slotReady or me.marker!=me.locked or !getprop("/sim/sceneryloaded") or !me.contact())
            return "wait for the station";
        foreach (var d;me.pilot.doors()) if (d.getpos()>.005) return "close the doors and the charge port";
        if (getprop("/services/service-truck/connect") or getprop("/controls/is-recharging"))
            return "unplug the charge cable";
        return nil;
    },
    # The same for the driver, before the car may move by itself again.
    driverBusy: func {
        if (me.v>.095) return "stop the car";
        if (getprop("/controls/engines/engine/throttle")>.02 or me.pilot.pedalPressed()) return "release the pedals";
        if (autospeed.active) return "cancel cruise control";
        if (followme.brakeController.aebDemand) return "wait for the emergency brake";
        if (getprop("/systems/BrakeController/handbrake-norm")) return "release the manual handbrake";
        # The frames are too far apart to steer by at a high speed-up.
        if ((getprop("/sim/speed-up") or 1)>4) return "set the simulation speed to normal";
        return nil;
    },
    clear: func {
        if(me.active) return;
        me.stable=0;me.ready=0;me.committed=0;me.served=0;me.locked=nil;
        if (!me.queue.manual) me.queue.release();
        g318Publish("progress",0);g318Publish("remaining-sec",0);
        g318Publish("elapsed-sec",0);g318Publish("pack-changed",0);
        me.notify(me.station==nil?"absent":"approach");
    },
    # A paused manoeuvre waits for the driver, who can also end it by driving off.
    rest: func(cmd) {
        var moving=me.moves(me.phase);
        var needs=me.hindrance();
        if (moving) {
            # The building may be placed again, so a missing station is not an answer yet.
            if (me.marker!=me.locked and me.stateTime<5) cmd="";
            else {
                if (me.heldAt==nil and me.v<.05) me.heldAt=[me.x,me.y];
                var gone=me.marker!=me.locked or (me.heldAt!=nil and
                    (math.abs(me.x-me.heldAt[0])>.6 or math.abs(me.y-me.heldAt[1])>.6));
                if (gone or cmd=="cancel") {
                    if (me.phase=="exiting") me.queue.release();
                    if (me.committed) me.finish();
                    else me.clear();
                    return;
                }
            }
            if (needs==nil) needs=me.driverBusy();
            if (needs==nil and me.queue.blocked!="") needs="wait until the way is clear";
        } else {
            me.pilot.hold();
            if (cmd=="cancel" and (me.step<1 or needs=="wait for the station")) {
                # The old pack is still bolted in, or the building is gone and will
                # not finish. All that is left is the way out.
                me.setService(0);
                me.pilot.abort();
                me.active=0;me.heldAt=nil;me.phase="exiting";
                g318Publish("leave-straight",me.pilot.leaveStraight);
                g318Publish("phase",me.phase);
                g318Publish("progress",0);g318Publish("remaining-sec",0);
                me.notify("paused","Swap cancelled, the old battery stays in");
                return;
            }
        }
        if (cmd=="resume" and needs==nil) {
            if (moving) {
                if (!me.pilot.arm()) { me.stop(me.pilot.reason); return; }
                me.active=1;
            }
            me.notify(me.phase);
            return;
        }
        g318Publish("needs",needs==nil?"":needs);
        g318Publish("can-cancel",moving or me.step<1 or needs=="wait for the station");
    },
    finish: func {
        # The car still stands in the way of the next one.
        if (size(me.queue.others)>0) gui.popupTip("Other cars are waiting. Please drive clear of the station.",6);
        me.queue.release();
        me.notify("done");
    },
    # Two cars may press start at once. With others around, tell them first and
    # see who comes before whom.
    announce: func {
        if (me.state!="ready" or !me.ready or !me.available()) return;
        me.wait("start");
        if (me.queue.hold()!="") return;
        me.queue.take(me.station,0);
        if (size(me.queue.others)==0 and size(me.queue.vehicles)==0) { me.begin(); return; }
        me.served=me.committed=0;
        me.notify("checking");
        me.wait("start");
    },
    check: func(cmd) {
        if (cmd=="pause" or !g318Read("visible") or !me.available()) { me.clear(); return; }
        me.wait("start");
        if (me.queue.ahead>0 or me.queue.blocked!="") {
            # Somebody else was first. The number is worth keeping now.
            me.queue.manual=1;
            me.clear();
            gui.popupTip("Another car was first. You are in the queue now.",6);
        } elsif (me.stateTime>=me.queue.settle) me.begin();
    },
    begin: func {
        if (!me.ready or !me.available()) return;
        me.pilot.side=-1;
        me.pilot.straightExit=g318Read("straight-exit") ? 1 : 0;
        if (!me.pilot.arm()) {me.stop(me.pilot.reason);return;}
        me.sequence+=1;
        me.committed=0;me.stable=0;me.ready=0;me.served=0;
        me.locked=me.station.key;me.active=1;
        me.holdEnergy=cSource.getRemainingInkWh();
        g318Publish("cycle",me.sequence);
        g318Publish("pack-before-kwh",me.holdEnergy);
        g318Publish("pack-changed",0);
        me.seconds=me.exchangeTime();
        me.notify("reversing");
    },
    # The share of the exchange at which each step begins: loosening the bolts,
    # taking the old pack out, putting the new one in, locking and checking it.
    steps: [0,.12,.45,.85],
    operate: func(dt) {
        if (me.moves(me.state)) {
            var inward=me.state=="reversing";
            var needs=me.hindrance();
            # At the start the pilot closes the doors itself and waits for them.
            if (needs!=nil and (!inward or needs=="wait for the station")) {me.pause(needs);return;}
            if (me.queue.blocked!="") {me.pause("another vehicle is in the way");return;}
            var target=inward?0:-10.5;
            var result=me.pilot.tick(me.x,me.y,me.yaw,me.v,target);
            if (result=="error") {
                var reason=me.pilot.reason;
                if (reason!="parking pose outside tolerance" and me.pilot.route(me.x,me.y,me.yaw,me.v,target).lost==nil)
                    me.pause(reason);
                else me.stop(reason);
                return;
            }
            g318Publish("message",me.pilot.prompt);
            if (result=="arrived") {
                if (inward) {
                    me.pilot.hold();
                    me.notify("aligning");
                } else {
                    me.pilot.release();me.active=0;me.locked=nil;
                    me.finish();
                }
            }
            return;
        }
        me.pilot.hold();
        var needs=me.hindrance();
        if (needs!=nil) {me.pause(needs);return;}
        if (math.abs(me.y)>.40 or math.abs(me.x)>.32 or math.abs(me.yaw)>3.5 or me.v>.11) {
            me.stop("Position lost during service");return;
        }
        if (me.state=="aligning" and me.stateTime>=1.2) {
            engine.stopEngine(engine.engine_1);
            me.setService(1);
            g318Publish("remaining-sec",me.seconds);me.notify("swapping");
        } elsif (me.state=="swapping") {
            # The lock refuses every start. Should the drive be live all the same, wait.
            if (engine.mainSwitchStarted or powerState!="off") {
                engine.stopEngine(engine.engine_1);
                return;
            }
            me.served+=dt;
            var share=math.min(1,me.served/me.seconds);
            var step=0;
            forindex (var i;me.steps) if (share>=me.steps[i]) step=i;
            if (step!=me.step) {me.step=step;g318Publish("step",step);}
            g318Publish("elapsed-sec",me.served);
            g318Publish("remaining-sec",math.max(0,me.seconds-me.served));
            g318Publish("progress",share);
            if (share>=1 and !me.committed) {
                # The real FollowMe traction source is the single authority.
                # The new energy arrives with the finished exchange, never before.
                cSource.resetRemainingToFull();
                me.committed=1;
                me.setService(0);
                g318Publish("pack-after-kwh",cSource.getRemainingInkWh());
                g318Publish("pack-changed",1);
                # The next car may already wait in the blue box.
                if (!me.pilot.leaveStraight and me.queue.blocked!="" and me.queue._inTheWay("out",1e9)=="")
                    me.pilot.leaveStraight=1;
                g318Publish("leave-straight",me.pilot.leaveStraight);
                me.notify("exiting");
                # Nobody could stop the car from a page that is not there.
                if (!g318Read("visible")) me.pause("Battery exchanged");
            }
        }
    },
    view: func {
        g318Publish("soc-pct",cSource.getRemainingPercentageFloat());
        g318Publish("can-start",me.ready and me.queue.hold()=="");
        g318Publish("station-key",me.marker);
        g318Publish("station-name",me.station==nil?"":me.station.name);
        g318Publish("distance-m",me.station==nil?-1:me.d);
        g318Publish("x-m",me.x);g318Publish("y-m",me.y);
        g318Publish("yaw-deg",me.yaw);g318Publish("speed-kmh",me.v*3.6);
    },
    run: func {
        var now=me.pilot.clock();
        if (now==nil) return;
        if (me.last==nil) me.last=now;
        var dt=now-me.last;
        var cmd=g318Read("command");
        if (cmd!=nil and cmd!="") g318Publish("command","");
        var draw=now<me.lastView or now-me.lastView>=.18 or cmd!="";
        me.wait(cmd or "");
        # A replay shows other positions than those of the car.
        if (getprop("/sim/freeze/master") or getprop("/sim/freeze/replay-state") or !getprop("/sim/signals/fdm-initialized")) {
            if (cmd=="pause" and me.active) me.pause("Driver stopped the operation");
            if (me.state=="checking") me.clear();
            me.last=now;
            if (draw) me.view();
            return;
        }
        if (!me.active and !draw) return;
        me.last=now;
        # A long frame is no reason to drop a battery: the exchange just takes
        # that much longer. A moving car has gone on without control, so halt it.
        var jumped=dt<0 or dt>1.5;
        dt=math.min(.3,math.max(0,dt));
        me.stateTime+=dt;
        me.refreshPose();
        if (me.state=="paused") me.rest(cmd);
        elsif (me.active) {
            if (cmd=="pause") me.pause("Driver stopped the operation");
            elsif (me.moves(me.state) and jumped) me.pause("Simulation time discontinuity");
            elsif (me.moves(me.state) and !g318Read("visible")) me.pause("Control window closed");
            else me.operate(dt);
        } elsif (me.state=="checking") me.check(cmd);
        else {
            # An earlier result means nothing at another station.
            var finished=me.state=="done" or me.state=="fault";
            if (cmd=="reset" or (finished and me.marker!=me.notifiedAt)) me.clear();
            if (me.d>50) {
                me.stable=0;me.ready=0;
                if (me.state!="absent") me.clear();
                if (me.state!="absent") me.notify("absent");
            } elsif (me.state!="done" and me.state!="fault") {
                me.stable=me.available()?me.stable+dt:0;
                me.ready=me.stable>=.55;
                var next=me.ready?"ready":"approach";
                if (me.state!=next)me.notify(next);
                if (cmd=="start") me.announce();
            }
        }
        if (draw) { me.lastView=now;me.view(); }
    },
};
var g318Swap=G318Swap.new();
# A swap can only be started from a page that shows it, so the controller
# sleeps until one is on screen, and again once it is gone and the station has
# let go of the car. An exchange goes on without the page. So does a place in
# the queue, which needs no more than a look now and then.
var g318ControllerTick=maketimer(.025,func {
    g318Swap.run();
    if (g318Swap.active or g318Read("visible")) return;
    if (g318Swap.queue.number) g318ControllerTick.restart(.5);
    else g318ControllerTick.stop();
});
g318ControllerTick.simulatedTime=0;
setlistener(g318SwapRoot~"visible",func(n) {
    if (!n.getBoolValue() or g318Swap.active) return;
    g318Swap.last=g318Swap.queued=nil;
    g318Swap.refreshPose();
    g318ControllerTick.restart(.025);
    g318Swap.run();
},1,0);
setlistener("/sim/signals/fdm-initialized",func(n) {
    if (!n.getBoolValue() and g318Swap.active) g318Swap.stop("Vehicle reinitialised");
});
# A crash ends a manoeuvre for good, as the car may be damaged. The emergency
# mode also follows hard automatic braking, which only pauses it.
var stopParkingAfterCrash=func {
    if (g318Swap.active and g318Swap.moves(g318Swap.state) and
        (safety.frontAirbagProp.getValue() or safety.sideAirbagProp.getValue())) g318Swap.stop("Collision");
};
