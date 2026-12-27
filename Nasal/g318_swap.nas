# FlightGear simulation only. No remote services, orders or vehicle interfaces.
# The controller owns the state and the pilot. The presentation layer only
# reads /sim/followme/swap/* and sends start, abort and reset.
io.include("g318_pilot.nas");
io.include("g318_canvas.nas");
io.include("g318_map.nas");

var g318SwapRoot="/sim/followme/swap/";
var g318Publish=func(k,v) { setprop(g318SwapRoot~k,v); };
var g318Read=func(k) { return getprop(g318SwapRoot~k); };

var G318Swap = {
    new: func {
        var s={parents:[G318Swap], state:"absent", pilot:G318Pilot.new(),
               screen:nil, station:nil, x:0, y:0, yaw:0, v:0, d:1e9,
               last:nil, lastView:0, stateTime:0, stable:0, seconds:0, showing:0,
               notifiedAt:"", locked:nil, committed:0, holdEnergy:0, sequence:0,
               ready:0, active:0, marker:"", slotReady:0, ended:0,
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
                ["pack-changed",0],["cycle",0],["soc-pct",0],["elapsed-sec",0],["can-start",0]])
            g318Publish(item[0],item[1]);
        return s;
    },
    notify: func(next,msg="") {
        me.state=next;
        me.stateTime=0;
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
    stop: func(reason,manual=0) {
        if (me.pilot.armed) me.pilot.abort();
        me.active=0;me.locked=nil;me.ready=0;me.stable=0;
        g318Publish("remaining-sec",0);
        me.notify(manual?"aborted":"fault",reason);
    },
    clear: func {
        if(me.active) return;
        me.stable=0;me.ready=0;me.committed=0;
        g318Publish("progress",0);g318Publish("remaining-sec",0);
        g318Publish("elapsed-sec",0);g318Publish("pack-changed",0);
        me.notify(me.station==nil?"absent":"approach");
    },
    begin: func {
        if (me.state!="ready" or !me.ready or !me.available()) return;
        me.pilot.side=-1;
        me.pilot.straightExit=g318Read("straight-exit") ? 1 : 0;
        if (!me.pilot.arm()) {me.stop(me.pilot.reason);return;}
        me.sequence+=1;
        me.committed=0;me.stable=0;me.ready=0;
        me.locked=me.station.key;me.active=1;
        me.holdEnergy=cSource.getRemainingInkWh();
        g318Publish("cycle",me.sequence);
        g318Publish("pack-before-kwh",me.holdEnergy);
        g318Publish("pack-changed",0);
        g318Publish("visible",1);
        var gen=me.station.generation;
        me.seconds=gen==4?144:(gen==2?240:180);
        # Optional shortened scene for repeatable QA. The normal installation
        # provides no override and counts real simulated seconds.
        var demo=num(g318Read("duration-sec"));
        if (demo!=nil and demo>=5 and demo<=600) me.seconds=demo;
        me.notify("reversing");
    },
    operate: func(dt) {
        if (!me.active)return;
        if (!me.slotReady or me.marker!=me.locked or !getprop("/sim/sceneryloaded") or
            !me.contact() or getprop("/services/service-truck/connect") or getprop("/controls/is-recharging")) {
            me.stop("Station, power or control interlock");return;
        }
        if (me.state=="reversing" or me.state=="exiting") {
            var inward=me.state=="reversing";
            var result=me.pilot.tick(me.x,me.y,me.yaw,me.v,inward?0:-10.5);
            if (result=="error") {me.stop(me.pilot.reason,me.pilot.takeover);return;}
            g318Publish("message",me.pilot.prompt);
            if (result=="arrived") {
                if (inward) {
                    me.pilot.hold();
                    me.notify("aligning");
                } else {
                    me.pilot.release();me.active=0;me.locked=nil;
                    me.notify("done");
                }
            }
            return;
        }
        me.pilot.hold();
        if (math.abs(me.y)>.40 or math.abs(me.x)>.32 or math.abs(me.yaw)>3.5 or me.v>.11) {
            me.stop("Position lost during service");return;
        }
        if (me.state=="aligning" and me.stateTime>=1.2) {
            engine.stopEngine(engine.engine_1);
            g318Publish("remaining-sec",me.seconds);me.notify("swapping");
        } elsif (me.state=="swapping") {
            if (engine.mainSwitchStarted or powerState!="off") {me.stop("Drive must remain off");return;}
            g318Publish("elapsed-sec",me.stateTime);
            g318Publish("remaining-sec",math.max(0,me.seconds-me.stateTime));
            g318Publish("progress",math.min(1,me.stateTime/me.seconds));
            if (me.stateTime>=me.seconds and !me.committed) {
                # The real FollowMe traction source is the single authority.
                # A handoff is atomic: aborting before it does not add energy.
                cSource.resetRemainingToFull();
                me.committed=1;
                g318Publish("pack-after-kwh",cSource.getRemainingInkWh());
                g318Publish("pack-changed",1);
                me.notify("exiting");
            }
        }
    },
    view: func {
        g318Publish("soc-pct",cSource.getRemainingPercentageFloat());
        g318Publish("can-start",me.ready);
        g318Publish("station-key",me.marker);
        g318Publish("station-name",me.station==nil?"":me.station.name);
        g318Publish("distance-m",me.station==nil?-1:me.d);
        g318Publish("x-m",me.x);g318Publish("y-m",me.y);
        g318Publish("yaw-deg",me.yaw);g318Publish("speed-kmh",me.v*3.6);
        if (g318Read("visible")) {
            if (me.screen==nil) me.screen=G318Canvas.new(modelManager.g318Models);
            if (!me.screen.is_open()) me.screen.open();
            me.showing=1;
            me.screen.update();
        } elsif (me.showing and me.screen!=nil) {
            me.screen.close();
            me.showing=0;
        }
    },
    run: func {
        var now=me.pilot.clock();
        if (now==nil) return;
        if (me.last==nil) me.last=now;
        var dt=now-me.last;
        var cmd=g318Read("command");
        if (cmd!=nil and cmd!="") g318Publish("command","");
        var draw=now<me.lastView or now-me.lastView>=.18 or cmd!="" or g318Read("visible")!=me.showing;
        if (me.active and (dt<0 or dt>1.5)) me.stop("Simulation time discontinuity");
        if (cmd=="abort" and me.active)me.stop("Driver stopped the operation",1);
        if (getprop("/sim/freeze/master") or !getprop("/sim/signals/fdm-initialized")) {
            me.last=now;
            if (draw) me.view();
            return;
        }
        if (!me.active and !draw) return;
        me.last=now;me.stateTime+=math.min(.3,math.max(0,dt));
        me.refreshPose();
        if (!me.active) {
            # An earlier result means nothing at another station.
            var finished=me.state=="done" or me.state=="aborted" or me.state=="fault";
            if (cmd=="reset" or (finished and me.marker!=me.notifiedAt)) me.clear();
            if (me.d>50) {
                me.stable=0;me.ready=0;
                if (me.state!="absent") me.clear();
                if (me.state!="absent") me.notify("absent");
            } elsif (me.state!="done" and me.state!="aborted" and me.state!="fault") {
                me.stable=me.available()?me.stable+math.min(.25,math.max(0,dt)):0;
                me.ready=me.stable>=.55;
                var next=me.ready?"ready":"approach";
                if (me.state!=next)me.notify(next);
                if (cmd=="start") me.begin();
            }
        }
        if (me.active and !g318Read("visible"))me.stop("Control window closed",1);
        if (me.active)me.operate(dt);
        if (draw) { me.lastView=now;me.view(); }
    },
};
var g318Swap=G318Swap.new();
var showG318Swap=func { g318Publish("visible",1); };
# A swap can only be started from the window, so the controller sleeps until
# the window opens and again once it is closed and the car has been released.
var g318ControllerTick=maketimer(.025,func {
    g318Swap.run();
    if (!g318Swap.active and !g318Swap.showing and !g318Read("visible")) g318ControllerTick.stop();
});
g318ControllerTick.simulatedTime=0;
setlistener(g318SwapRoot~"visible",func(n) {
    if (!n.getBoolValue() or g318ControllerTick.isRunning) return;
    g318Swap.last=nil;
    g318ControllerTick.start();
},1,0);
setlistener("/sim/signals/fdm-initialized",func(n) {
    if (!n.getBoolValue() and g318Swap.active) g318Swap.stop("Vehicle reinitialised");
});
