# Battery swap page of the battery window. GPL-2.0-or-later.
# It always concerns the nearest station. The page only reads the swap
# properties and sends commands: it has no FDM inputs and no timer.
io.include("../gui/dialogs/base/page.nas");

var G318SwapPage = {
    _base: "/sim/followme/swap/",
    _alerts: {
        "tyre model unavailable":"请使用带轮胎模型的 FollowMe",
        "disconnect service, release manual handbrake or cancel cruise":"请断开服务车、解除手刹并关闭巡航",
        "outside parking envelope":"车辆超出自动泊车范围",
        "outside side approach":"车辆已偏离侧方泊车路线",
        "outside straight approach":"车辆已偏离直线泊车路线",
        "missing parking input":"缺少车辆定位信息",
        "parking pose outside tolerance":"车身偏离目标，请重新对位",
        "Position lost during service":"车辆离开了换电位，已装回原电池",
        "Vehicle reinitialised":"车辆被重置，自动控制已停止",
        "Collision":"车辆发生碰撞，自动泊车已停止",
        # Why it paused.
        "driver braked":"检测到驾驶员制动，车辆已停下",
        "door opened":"车门或充电口被打开，车辆已停下",
        "drive interlock":"手刹、充电线或紧急制动介入，车辆已停下",
        "motor or door not ready":"车门没有关好，或车辆没有启动",
        "power or direction changed":"电源或挡位被改变，车辆已停下",
        "parking timeout":"泊车用时过长，请检查周围有无障碍",
        "no progress":"车辆没有移动，请检查周围和制动状态",
        "Driver stopped the operation":"已按你的要求停下",
        "Simulation time discontinuity":"画面停顿过久，车辆已停下",
        "Control window closed":"窗口关闭后车辆已停下",
        "Battery exchanged":"换电已完成，车辆仍停在舱内",
        "Swap cancelled, the old battery stays in":"换电已取消，原电池仍在车上",
        "another vehicle is in the way":"路线上有其他车辆，车辆已停下",
        # What to do first.
        "wait for the station":"请等待站房加载，并确认四轮着地",
        "close the doors and the charge port":"请关好车门和充电口",
        "unplug the charge cable":"请先拔下充电线",
        "stop the car":"请先停车",
        "release the pedals":"请松开加速和制动踏板",
        "release the brake pedal":"请松开制动踏板，车辆随后开始移动",
        "cancel cruise control":"请关闭定速巡航",
        "wait for the emergency brake":"紧急制动仍在作用，请稍等",
        "release the manual handbrake":"请放下手动手刹",
        "wait until the way is clear":"请等待其他车辆离开",
        "set the simulation speed to normal":"请把模拟速度调回正常",
        # Why it may not start yet although it stands right.
        "wait for your turn":"还没有轮到你",
        "take a number first":"请先取号排队",
        "the bay or the way to it is occupied":"换电位或倒车路线被占用",
    },
    _phases: {
        absent:    ["附近暂无换电站", "No station nearby",   "驶近换电站后显示停车引导", "Drive closer for parking guidance."],
        approach:  ["驶向待命位", "Approach",             "车头朝外，停在入口前的蓝框内", "Stop inside the blue box, facing out."],
        ready:     ["准备就绪", "Ready",                   "确认车辆周围无人，再开始自动倒车", "Check the bay before reversing automatically."],
        checking:  ["正在确认", "Checking",                "正在确认没有其他车辆同时开始", "Making sure that nobody else starts."],
        reversing: ["自动倒车", "Reversing",               "正在倒入换电舱，请留意周围", "Reversing into the bay. Keep watch."],
        aligning:  ["停车对位", "Aligning",                "正在对齐舱内停车线", "Aligning the vehicle with the bay."],
        swapping:  ["正在换电", "Swapping",                "请保持停车，等待换电完成", "Stay parked while the battery is exchanged."],
        exiting:   ["自动驶出", "Exiting",                 "正在驶回待命位，请留意前方", "Returning to the staging box. Keep watch."],
        done:      ["换电完成", "Complete",                 "确认周围安全后接管车辆", "Check your surroundings and resume driving."],
        paused:    ["已暂停", "Paused",                    "", ""],
        fault:     ["换电中断", "Check vehicle",           "检查对位和车辆状态后复位", "Check the alignment and reset when ready."],
    },

    _steps: [["正在松开电池螺栓", "Loosening the old battery"], ["正在取下旧电池", "Taking the old battery out"],
             ["正在装入新电池", "Putting the new battery in"], ["正在锁紧并自检", "Locking and checking"]],
    _say: func(text) {
        if (hasHanFont and me._alerts[text]!=nil) return me._alerts[text];
        return text=="" ? "" : string.uc(substr(text,0,1))~substr(text,1);
    },
    # What the car waits for: the others before it, or a vehicle in the way.
    _queueText: func(ahead,ticket) {
        if (ahead>0) {
            var minutes=math.ceil(me._read("queue-wait-sec",0)/60);
            return sprintf(me._t("前方 %d 辆",ahead==1?"%d car ahead":"%d cars ahead"),ahead)~
                (minutes>0?sprintf(me._t("，约 %d 分钟",", about %d min"),minutes):"");
        }
        if (!ticket) return me._t("换电位有其他车辆","Another vehicle is in the bay.");
        # The time also runs while the next one in the queue stands there.
        return sprintf(me._t("等待 %s 让开","Waiting for %s to move"),me._read("way-blocked",""))~me._countdown();
    },
    # The time left to begin, once others wait for this car.
    _countdown: func {
        var left=math.max(0,math.ceil(me._read("queue-left-sec",180)));
        return left<180?sprintf(me._t("，剩余 %02d:%02d","  %02d:%02d left"),int(left/60),left-60*int(left/60)):"";
    },

    new: func(page) {
        var v = {parents:[G318SwapPage,VehiclePage], _group:page, _nodes:{}, _cache:{}, _state:"", _layout:nil, _command:nil, _second:nil, _hint:""};
        v._build();
        return v;
    },

    _read: func(name, fallback=nil) {
        var v = getprop(me._base ~ name);
        return v == nil ? fallback : v;
    },
    _send: func(command) {
        var s=me._read("state","absent");
        if (command=="start" and (s!="ready" or !me._read("can-start",1))) return;
        if (command=="reset" and s!="fault" and s!="done") return;
        if (command=="resume" and (s!="paused" or me._read("needs","")!="")) return;
        if (command=="cancel" and (s!="paused" or !me._read("can-cancel",0))) return;
        if (command=="queue" and !me._read("can-queue",0)) return;
        if (command=="leave" and (me._read("queue-number",0)<1 or
            (s!="approach" and s!="ready" and s!="absent"))) return;
        setprop(me._base~"command",command);
    },
    # Coordinates are a fixed plan view looking into the building. +X is
    # screen-left. +Y is up. A car at yaw=0 faces down and -90 faces right.
    # Never mirror the plan when drive direction changes.
    _wrap: func(a) { return a-360*math.floor((a+180)/360); },
    # Project the rear axle onto the same two tangents and R5 arc as the
    # parking controller. During the turn, a 45-degree heading is expected,
    # so the driver should never see a 45-degree alignment warning there.
    _trace: func(x,y,angle) {
        var rad=math.pi/180;
        var rx=x-1.29*math.sin(angle*rad);
        var ry=y+1.29*math.cos(angle*rad);
        var d=0;
        var h=0;
        var length=5*math.pi/2;
        var at=0;
        if (rx < -5) {
            at=rx+5;
            d=ry+10.5;
            h=-90;
        } elsif (ry > -5.5) {
            at=length+ry+5.5;
            d=rx;
        } else {
            var u=rx+5;
            var v=-5.5-ry;
            var turn=math.atan2(u,v);
            at=5*turn;
            d=math.sqrt(u*u+v*v)-5;
            h=turn/rad-90;
        }
        var total=2.21+length+6.79;
        return [d,me._wrap(angle-h),math.clamp(at+2.21,0,total),total];
    },
    _plan: func(sx,sy,sa,straightExit,entryX) {
        var n=me._nodes;
        if (n["plan"]!=nil) n.plan.del();
        var side=math.abs(sx)>1;
        var sign=sx<=0?1:-1;
        # Retain the exact same bay origin when the departure target changes.
        var ox=math.abs(entryX)>1?(entryX<0?77:141):96;
        var oy=56;
        var span=entryX<0?73:97;
        var ppm=math.min(10,math.min(span/math.max(1,math.abs(sx)),117/math.max(1,math.abs(sy))));
        var tx=ox-sx*ppm;
        var ty=oy-sy*ppm;
        var g=me._group.createChild("group","swap-plan").setTranslation(16,76);
        n.plan=g;
        me._layout={sx:sx,sy:sy,sa:sa,ox:ox,oy:oy,ppm:ppm,side:side,
                    straightExit:straightExit,entryX:entryX};
        me._box(g,0,0,192,221,"#142538",12);
        var grid=g.createChild("path").set("fill","none").set("stroke","#263b50").set("stroke-width",0.8);
        for (var x=16;x<192;x+=20) grid.moveTo(x,9).lineTo(x,212);
        for (var y=16;y<220;y+=20) grid.moveTo(9,y).lineTo(183,y);

        # The open bay and power cabinet have their actual left/right order.
        var bay=g.createChild("group","swap-bay").setTranslation(ox,oy);
        me._box(bay,-24,-34,48,67,"#355166",4);
        me._box(bay,-22,-33,44,65,"#15283a",3);
        foreach (var stop; [-13,5]) me._box(bay,stop,-31,8,3,"#f6b761",1);
        foreach (var left; [-23,20]) {
            me._box(bay,left,-31,3,63,"#71bfae",1);
            me._box(bay,left-2,28,7,7,"#f6b761",1);
        }
        foreach (var ry; [-17,13]) foreach (var rx; [-13,4])
            me._box(bay,rx,ry,9,4,"#688698",1);
        var cabinetW=math.min(60,ox-31);
        var cabinetX=ox-25-cabinetW;
        me._box(g,ox+26,31,14,52,"#30485e",2);
        me._box(g,ox+28,34,10,16,"#49647b",1);
        me._box(g,cabinetX,22,cabinetW,66,"#30485e",3);
        if (cabinetW>44) {
            me._box(g,cabinetX+4,26,cabinetW-8,58,"#263c51",2);
            for (var i=1;i<4;i+=1) {
                var xx=cabinetX+i*cabinetW/4;
                me._line(g,xx,28,xx,42,"#49647b");
                me._line(g,xx,68,xx,82,"#49647b");
            }
            me._label(g,cabinetX+cabinetW/2,55,me._t("设备舱","POWER"),11,"#bed2e2",1,"center-center");
        }
        me._label(g,ox,12,me._t("换电舱","BAY"),11,"#85dace",1,"center-center");

        # Plan view of the reference path at the vehicle centre, not the rear
        # axle. The R5 turn starts after 2.21 m and ends 6.79 m from bay centre.
        var curve=g.createChild("path").set("fill","none").set("stroke","#73b6ea").set("stroke-width",2);
        if (side) {
            var radius=math.min(5,math.min(math.abs(sx),math.abs(sy)));
            var axle=math.min(1.29,math.max(0,math.abs(sx)-radius));
            curve.moveTo(tx,ty).lineTo(ox+sign*ppm*(radius+axle),ty);
            for(var i=1;i<=22;i+=1) {
                var t=i*math.pi/44;
                var u=radius*(1-math.sin(t))+axle*math.cos(t);
                var v=radius*(1-math.cos(t))-axle*math.sin(t);
                curve.lineTo(ox+sign*ppm*u,ty-ppm*v);
            }
        } else curve.moveTo(tx,ty);
        curve.lineTo(ox,oy+34);
        n.arrows=g.createChild("group","swap-direction").setTranslation(ox,oy+50);
        n.arrows.setCenter(0,0);
        foreach(var yy;[-4,4])
            n.arrows.createChild("path").moveTo(-5,yy+2).lineTo(0,yy-3).lineTo(5,yy+2)
                .set("fill","none").set("stroke","#78deff").set("stroke-width",2);

        var anchor=g.createChild("group","swap-stage").setTranslation(tx,ty);
        var stage=anchor.createChild("group").setCenter(0,0).setRotation(sa*math.pi/180);
        n.target=me._box(stage,-17,-31,34,62,"#203745",4)
            .set("stroke","#64c5ff").set("stroke-width",1.5);
        me._line(stage,-16,0,16,0,"#477993");
        me._line(stage,0,-29,0,29,"#477993");
        # Heading cue stays visible with the vehicle already in the box.
        stage.createChild("path").moveTo(-5,34).lineTo(0,40).lineTo(5,34)
            .set("fill","none").set("stroke","#79dcff").set("stroke-width",2);
        var caption=straightExit?me._t("出口停车位","EXIT"):me._t("待命位","START");
        n.caption=me._label(g,side?tx:(ox<85?125:47),side?200:ty,caption,11,"#a6d9ff",1,"center-center");
        n.car=g.createChild("group","swap-car");
        var car=n.car.createChild("group");
        n.heading=car;
        car.setCenter(0,0);
        foreach (var x; [-11,8]) foreach (var y; [-17,10]) me._box(car,x,y,3,8,"#0b1723",1);
        me._box(car,-10,-22,20,44,"#eef6fb",5);
        me._box(car,-8,-16,16,28,"#2d4862",4);
        me._box(car,-7,-10,14,15,"#b8d4e6",2);
        foreach (var x; [-8,3]) {
            me._box(car,x,-21,5,2,"#df4c43",1);
            me._box(car,x,18,5,2,"#58aff0",1);
        }
        car.createChild("path").moveTo(-5,24).lineTo(0,29).lineTo(5,24)
            .set("fill","none").set("stroke","#65d6ff").set("stroke-width",2);
        me._cache["car"]=me._cache["x"]=me._cache["y"]=me._cache["headingDeg"]=nil;
        me._state="";
    },
    _build: func {
        var v=me;
        var g=me._group;
        var n=me._nodes;
        n.signal=g.createChild("path").circle(5,22,24).set("fill",me._blue);
        n.phase=me._label(g,36,24,"",21,me._ink,1);
        # The number stands apart, as the Chinese font has only slanted digits.
        n.ticket=me._label(g,107,24,"",21,me._ink,1,"left-center",1);
        n.place=me._label(g,16,53,"",14,me._muted,1);
        n.soc=me._label(g,304,24,"",18,me._ink,1,"right-center",1);
        me._box(g,311,16,33,16,"none",4).set("stroke","#657589").set("stroke-width",1.4);
        me._box(g,345,21,3,6,"#657589",1);
        n.battery=g.createChild("path").set("fill",me._green);
        var labels=[["lat","横向偏差","Lateral offset"],["long","距待命位","To staging box"],
                    ["yaw","车头角度","Heading error"],["speed","当前车速","Vehicle speed"]];
        forindex (var i;labels) {
            var l=labels[i];
            var yy=87+56*i;
            n[l[0]~"Label"]=me._label(g,220,yy,me._t(l[1],l[2]),13,me._muted);
            n[l[0]]=me._label(g,220,yy+24,"",21,me._ink,1,"left-center",1);
            if (i<3) me._line(g,220,yy+42.5,348,yy+42.5,me._gray);
        }
        n.hint=me._label(g,16,316,"",14,me._ink,1);
        n.info=me._label(g,16,339,"",13,me._muted);
        me._box(g,16,355,332,5,"#dce2e9",2);
        n.fill=g.createChild("path").set("fill",me._blue);
        me._action=me._button(g,16,375,189,"swap-action","blue",func v._send(v._command));
        me._stop=me._button(g,215,375,133,"swap-stop","red",func v._send("pause"),1);
        me._cancel=me._button(g,215,375,133,"swap-cancel","slate",func v._send(v._second));
    },
    update: func {
        var n=me._nodes;
        var state=me._read("state","absent");
        var phase=me._phases[state];
        if (phase==nil) {state="fault";phase=me._phases.fault;}
        var absent=state=="absent";
        var ready=state=="ready" and me._read("can-start",1);
        var paused=state=="paused";
        # A pause keeps the picture of the phase that it interrupted.
        var stage=paused?me._read("phase","reversing"):state;
        var swapping=stage=="swapping";
        var inBay=swapping or stage=="aligning";
        var reset=state=="done" or state=="fault";
        var active=state=="checking" or state=="reversing" or state=="aligning" or state=="swapping" or state=="exiting";
        var wait=absent or stage=="approach" or stage=="ready" or stage=="checking" or stage=="exiting" or reset;
        var needs=paused?me._read("needs",""):"";
        var step=me._read("step",-1);
        var sx=me._read("start-x-m",-8.5);
        var sy=me._read("start-y-m",-10.5);
        var sa=me._wrap(me._read("start-yaw-deg",math.abs(sx)<1?0:(sx<0?-90:90)));
        var entryX=sx;
        var straightExit=(stage=="exiting" or state=="done") and me._read("leave-straight",1);
        if (straightExit) { sx=0; sy=-10.5; sa=0; }
        var layout=me._layout;
        if (layout==nil or sx!=layout.sx or sy!=layout.sy or sa!=layout.sa or
            layout.straightExit!=straightExit or layout.entryX!=entryX) {
            me._plan(sx,sy,sa,straightExit,entryX);
            layout=me._layout;
        }
        var cancel=paused and me._read("can-cancel",0);
        # Only a car that is still free to go waits in the queue. A number that
        # the controller took for the start itself is not worth showing.
        var idle=absent or state=="approach" or state=="ready";
        var ticket=idle and me._read("queue-manual",0)?me._read("queue-number",0):0;
        var called=ticket>0 and me._read("queue-called",0);
        var ahead=idle?me._read("queue-ahead",0):0;
        var held=idle and !ready and !called and (ahead>0 or me._read("way-blocked","")!="");
        var canQueue=held and !ticket and me._read("can-queue",0);
        # Before the last call, and after the number was taken away.
        var missed=called or canQueue?me._read("queue-missed",0):0;
        var look=state~"/"~stage~"/"~ready~"/"~step~"/"~(needs=="")~"/"~cancel~
            "/"~ticket~"/"~called~"/"~held~"/"~canQueue~"/"~missed~
            "/"~(paused?me._read("message",""):(reset?me._read("pack-changed",0):""));
        if (me._state!=look) {
            me._state=look;
            var color=state=="fault" ? "#b72a35" : (paused ? "#b4690e" :
                (ready or called or state=="done" ? me._green : (absent?"#798695":me._blue)));
            n.signal.set("fill",color);
            n.fill.set("fill",color);
            n.target.set("stroke",ready?"#56e6bc":"#64c5ff");
            var title=phase[hasHanFont?0:1];
            var hint=phase[hasHanFont?2:3];
            if (state=="approach" and layout.side)
                hint=me._t("停入侧方蓝框，车身与站房平行","Park parallel to the station in the blue box.");
            if (state=="reversing" and layout.side)
                hint=me._t("正在转向倒入换电舱，请留意周围","Reversing along the curve into the bay.");
            if (state=="exiting" and layout.side)
                hint=me._t("正在沿原路驶回侧方待命位","Returning along the curve to the blue box.");
            if (straightExit and state=="exiting")
                hint=me._t("正在直行驶出换电舱，请留意前方","Driving straight out. Keep watch ahead.");
            if (state=="swapping" and step>=0) hint=me._steps[step][hasHanFont?0:1];
            if (state=="done") {
                if (!me._read("pack-changed",0)) {
                    title=me._t("已驶出","Outside");
                    hint=me._t("没有换电，原电池仍在车上","No swap was made. The old battery is still in.");
                } elsif (straightExit)
                    hint=me._t("已在出口驻车，请接管车辆","Parked at the exit. Resume manual control.");
            }
            # The new battery is in by then, only the way out was not finished.
            if (state=="fault" and me._read("pack-changed",0)) title=me._t("驶出中断","Exit stopped");
            if (paused) {
                if (!inBay) hint=me._say(me._read("message",""));
                elsif (step<1) hint=me._t("换电设备已停下，原电池仍在车上","The station has stopped. The old battery is in.");
                else hint=me._t("换电设备已停下，电池未装好，车辆不能启动","The battery is out. The car cannot start.");
            }
            if (called) title=missed?me._t("最后一次叫号","Last call"):me._t("轮到你了","Your turn");
            elsif (ticket) title=me._t("排队号",sprintf("Queue number %d",ticket));
            elsif (missed) title=me._t("过号已退出","Turn missed");
            elsif (held and state=="ready") title=me._t("请稍等","Please wait");
            me._put("phase",title);
            me._put("ticket",hasHanFont and ticket and !called?sprintf("%d",ticket):"");
            me._hint=hint;
            n.arrows.setRotation(stage=="exiting" or state=="done"?math.pi:0);
            var label=reset?me._t("复位","Reset"):(active?me._t("自动控制中","In progress"):me._t("开始换电","Start swap"));
            if (paused) label=stage=="reversing"?me._t("继续泊入","Continue parking"):
                (stage=="exiting"?me._t("自动驶出","Drive out"):me._t("继续换电","Continue swap"));
            if (held) label=ticket?me._t("等待叫号","Waiting"):me._t("取号排队","Take a number");
            me._command=ready?"start":(canQueue?"queue":(reset?"reset":(paused and needs==""?"resume":nil)));
            me._action.configure(label,me._command!=nil);
            me._second=cancel?"cancel":(ticket?"leave":nil);
            me._stop.group.setVisible(me._second==nil);
            me._stop.configure(me._t("紧急停止","Stop"),active);
            me._cancel.group.setVisible(me._second!=nil);
            me._cancel.configure(ticket?me._t("退出排队","Leave queue"):
                (stage=="exiting"?me._t("自己开走","Drive myself"):me._t("取消换电","Cancel swap")),me._second!=nil);
        }
        # The waiting time runs, so these are written without a rebuild.
        var hint=held?me._queueText(ahead,ticket):me._hint;
        if (called) {
            hint=(ready?me._t("确认周围无人后开始","Check the bay, then start."):
                me._t("请停入蓝框并开始换电","Stop in the blue box and start."))~me._countdown();
        }
        me._put("hint",hint);
        var name=me._read("station-name","");
        var key=me._read("station-key","");
        var dist=me._read("distance-m");
        # No building is loaded within range: name the nearest one in the catalogue.
        if (key=="") {
            var nearest=g318Stations.nearby()[0];
            key=nearest.station.key;
            name=nearest.station.name;
            dist=nearest.metres;
        }
        name=g318Stations.name(key,name);
        if (name=="") name=me._t("G318 川藏线","G318   /   Sichuan to Tibet");
        if (me._cache["place"]!=name) {
            var width=hasHanFont ? size(name)/3 : size(name)*0.58;
            n.place.set("character-size",math.min(14,325/math.max(1,width)));
            me._put("place",name);
        }
        var x=me._read("x-m");
        var y=me._read("y-m");
        var angle=me._read("yaw-deg");
        var speed=me._read("speed-kmh");
        var known=!absent and x!=nil and y!=nil and angle!=nil;
        var xx=known?layout.ox-layout.ppm*x:0;
        var yy=known?layout.oy-layout.ppm*y:0;
        var show=known and xx>=30 and xx<=162 and yy>=30 and yy<=190;
        if (me._cache["car"]!=show) {n.car.setVisible(show);me._cache["car"]=show;}
        if (known) {
            angle=me._wrap(angle);
            if (show and (x!=me._cache["x"] or y!=me._cache["y"] or angle!=me._cache["headingDeg"])) {
                n.car.setTranslation(xx,yy);
                n.heading.setRotation(angle*math.pi/180);
                me._cache["x"]=x;me._cache["y"]=y;me._cache["headingDeg"]=angle;
            }
        }
        # Report errors from the target of the current manoeuvre. State
        # changes select either the staging rectangle or the bay centre.
        var dx=known?x-(wait?sx:0):0;
        var dy=known?y-(wait?sy:0):0;
        var da=known?me._wrap(angle-(wait?sa:0)):0;
        var side=wait?me._t("待命位横向偏差","Box X offset"):me._t("换电位横向偏差","Bay X offset");
        var dest=wait?me._t("待命位纵向偏差","Box Y offset"):me._t("换电位纵向偏差","Bay Y offset");
        var heading=me._t("朝向偏差","Heading error");
        if (known and math.abs(dx)>=0.02)
            side=dx>0?me._t("图上偏左","Left of target"):me._t("图上偏右","Right of target");
        if (known and math.abs(dy)>=0.02)
            dest=dy>0?me._t("偏向站内","Past target"):me._t("偏向站外","Outside target");
        if (known and math.abs(da)>=0.1)
            heading=da>0?me._t("顺时针偏差","Clockwise"):me._t("逆时针偏差","Anticlockwise");
        var fraction=nil;
        if (straightExit) {
            side=me._t("出口横向偏差","Exit X offset");
            dest=stage=="exiting"?me._t("剩余行程","Travel left"):me._t("出口纵向偏差","Exit Y offset");
            if (known and stage=="exiting") fraction=math.clamp(y/sy,0,1);
        }
        if (known and (stage=="reversing" or stage=="exiting") and
            math.abs(sx+8.5)<0.01 and math.abs(sy+10.5)<0.01 and math.abs(sa+90)<0.01) {
            var (error,angleError,at,total)=me._trace(x,y,angle);
            dx=error;
            dy=stage=="exiting"?at:total-at;
            da=angleError;
            fraction=1-dy/total;
            side=me._t("距参考轨迹","Path offset");
            dest=me._t("剩余行程","Travel left");
            heading=me._t("朝向偏差","Heading error");
        }
        me._put("latLabel",side);
        me._put("longLabel",dest);
        me._put("yawLabel",heading);
        me._put("lat",known?sprintf("%.2f m",math.abs(dx)):"---");
        me._put("long",known?sprintf("%.2f m",math.abs(dy)):"---");
        me._put("yaw",known?sprintf("%.1f°",math.abs(da)):"---");
        me._put("speed",speed!=nil?sprintf("%.1f km/h",speed):"---");
        var soc=me._read("soc-pct");
        var level=soc==nil ? 0 : math.clamp(math.round(soc),0,100);
        me._put("soc",soc==nil?"--":sprintf("%.0f%%",level));
        if (me._cache["level"]!=level) {
            var length=math.max(0.1,27*level/100);
            n.battery.reset().rect(314,19,length,10,{"border-radius":math.min(2,length/2)})
                .set("fill",level<=15?"#c03a35":me._green);
            n.battery.setVisible(level>0);
            me._cache["level"]=level;
        }
        var progress=math.clamp(me._read("progress",0),0,1);
        var sec=math.max(0,math.ceil(me._read("remaining-sec",0)));
        var msg=me._read("message","");
        if (absent and !ticket) me._put("phase",dist!=nil and dist>=0?me._t("前往换电站","Drive to station"):phase[hasHanFont?0:1]);
        if (paused)
            msg=needs!=""?me._say(needs):(inBay?me._t("可以继续换电","Ready to continue."):
                me._t("可以继续，也可以自己把车开走","Continue, or drive the car yourself."));
        elsif (swapping)
            msg=sprintf(me._t("换电进度  %.0f%%        剩余  %02d:%02d","Exchange   %.0f%%      Remaining   %02d:%02d"),
                        100*progress,int(sec/60),sec-60*int(sec/60));
        elsif (active and msg!="") msg=me._say(msg);
        elsif (held and state=="ready")
            msg=me._say(me._read("hold",""))~(ticket and ahead>0?me._t("，请到蓝框外等候"," outside the blue box"):"");
        elsif (held and state=="approach") msg=ticket and ahead>0?
            me._t("请在蓝框外等候叫号","Wait outside the blue box until called."):
            me._t("请在蓝框外等候，不要占用通道","Wait outside the blue box, clear of the way.");
        elsif (held and !ticket and dist!=nil and dist>G318Queue.reach)
            msg=sprintf(me._t("距换电站 %.0f m，%d m 内可以取号","%.0f m away. Take a number within %d m."),dist,G318Queue.reach);
        elsif (state=="fault") {
            if (hasHanFont and me._alerts[msg]!=nil) msg=me._alerts[msg];
            elsif (size(msg)>48) msg=substr(msg,0,45)~"...";
            if (msg=="") msg=me._t("请确认车辆已停稳","Make sure the vehicle has stopped.");
        } elsif (state=="approach" and known and math.abs(da)>6)
            msg=layout.side?(sa<0?me._t("按图示将车头朝右，对准蓝框箭头","Point the nose right, along the blue arrow."):
                                  me._t("按图示将车头朝左，对准蓝框箭头","Point the nose left, along the blue arrow.")):
                          me._t("车头朝向站外，对准蓝框箭头","Face outwards along the blue arrow.");
        elsif (state=="approach" and known and math.abs(dx)<=0.55 and math.abs(dy)<=0.5)
            msg=me._t("松开踏板，停车并等待确认","Release both pedals and hold still.");
        elsif (dist!=nil and dist>=0)
            msg=me._t("距换电站  ","Station distance   ")~(dist>1000?sprintf("%.1f km",dist/1000):sprintf("%.1f m",dist));
        else msg="G318   /   FollowMe EV";
        me._put("info",msg);
        # In the exchange phase the visible length matches the actual timer.
        var part=swapping?progress:((stage=="exiting" or state=="done")?1:0);
        if (fraction!=nil) part=fraction;
        elsif (known and (stage=="reversing" or stage=="aligning")) part=math.clamp(1-math.sqrt(x*x+y*y)/math.max(1,math.sqrt(sx*sx+sy*sy)),0,1);
        var sizePx=math.round(332*part);
        if (me._cache["sizePx"]!=sizePx) {
            n.fill.reset().rect(16,355,math.max(1,sizePx),5,{"border-radius":math.min(2,sizePx/2)});
            n.fill.setVisible(sizePx>0);
            me._cache["sizePx"]=sizePx;
        }
    },
};
