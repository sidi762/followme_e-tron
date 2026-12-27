# FollowMe G318 battery exchange. GPL-2.0-or-later.
# This view has no FDM inputs or background timers. The swap controller owns
# visibility and dispatches update() at 5 Hz while a view is attached. The
# window opens from the menu only and has two pages: the station map and the
# operations panel, which always concerns the nearest station.
io.include("../gui/dialogs/base/window.nas");

var G318Canvas = {
    _base: "/sim/followme/swap/",
    _regular: "LiberationFonts/LiberationSans-Regular.ttf",
    _bold: "LiberationFonts/LiberationSans-Bold.ttf",
    _han: "LiberationFonts/LiberationSans-BoldItalic.ttf",
    _width: 364, _height: 470,
    _ink: "#16283a", _muted: "#515d6e", _blue: "#005bc4",
    _bg: "#f5f5f7", _gray: "#d7dce3", _green: "#027b65",
    _names: {
        mengding:"Ya'an / Mengdingshan, Xinxing Road",
        panda:"Ya'an / Panda Avenue",
        tianquanbus:"Tianquan / Coach station",
        tianquan:"G4218 / Tianquan service area",
        xinduqiao:"G318 / Xinduqiao, Anliangba",
        litang:"G318 / Litang, Sky City",
        batang:"G318 / Batang, Zhubalong",
        rumei:"Mangkang / Rumei Hot Spring Hotel",
        zuogong:"Zuogong / Yuexi Resort Hotel",
        basu:"Basu / Duola Mountain Hot Spring Hotel",
        bomi:"Bomi / Geladandong Hotel",
        nyingchi:"Nyingchi / Sinopec, Nanyue Avenue",
        bangjietang:"Bangjietang / Towards Lhasa",
        jiaoyucheng:"Lhasa / Education City",
        cijuelin:"Lhasa / Cijuelin Avenue",
        sangzhuzi:"Shigatse / Samzhubze Ring Road",
        dingri:"Tingri / Everest",
    },
    _alerts: {
        "tyre model unavailable":"请使用带轮胎模型的 FollowMe",
        "disconnect service, release manual handbrake or cancel cruise":"请断开服务车、解除手刹并关闭巡航",
        "outside parking envelope":"车辆超出自动泊车范围",
        "outside side approach":"车辆已偏离侧方泊车路线",
        "outside straight approach":"车辆已偏离直线泊车路线",
        "drive interlock":"请检查手刹、充电连接及制动状态",
        "missing parking input":"缺少车辆定位信息",
        "parking timeout":"泊车超时，请检查周围有无障碍",
        "motor or door not ready":"请关闭所有车门，确认车辆已启动",
        "power or direction changed":"车辆电源或行驶方向已改变",
        "door opened":"请关闭所有车门",
        "parking pose outside tolerance":"车身偏离目标，请重新对位",
        "no progress":"车辆没有移动，请检查制动状态",
        "Station, power or control interlock":"请检查站房加载、车辆接地及充电连接",
        "Position lost during service":"车辆已偏离换电位",
        "Drive must remain off":"换电时请保持车辆动力关闭",
        "driver braked":"驾驶员已制动，自动泊车已停止",
        "release the brake pedal":"请松开制动踏板，车辆随后开始移动",
        "Driver stopped the operation":"驾驶员已停止本次操作",
        "Simulation time discontinuity":"模拟时间跳变，已中止操作",
        "Control window closed":"关闭窗口后本次操作已中止",
        "Vehicle reinitialised":"车辆已重新初始化",
    },
    _phases: {
        absent:    ["附近暂无换电站", "No station nearby",   "驶近换电站后显示停车引导", "Drive closer for parking guidance."],
        approach:  ["驶向待命位", "Approach",             "车头朝外，停在入口前的蓝框内", "Stop inside the blue box, facing out."],
        ready:     ["准备就绪", "Ready",                   "确认车辆周围无人，再开始自动倒车", "Check the bay before reversing automatically."],
        reversing: ["自动倒车", "Reversing",               "正在倒入换电舱，请留意周围", "Reversing into the bay. Keep watch."],
        aligning:  ["停车对位", "Aligning",                "正在对齐舱内停车线", "Aligning the vehicle with the bay."],
        swapping:  ["正在换电", "Swapping",                "请保持停车，等待换电完成", "Stay parked while the battery is exchanged."],
        exiting:   ["自动驶出", "Exiting",                 "正在驶回待命位，请留意前方", "Returning to the staging box. Keep watch."],
        done:      ["换电完成", "Complete",                 "确认周围安全后接管车辆", "Check your surroundings and resume driving."],
        aborted:   ["已停止", "Stopped",                   "检查车辆位置，确认安全后复位", "Check the vehicle position before resetting."],
        fault:     ["换电中断", "Check vehicle",           "检查对位和车辆状态后复位", "Check the alignment and reset when ready."],
    },

    new: func(stations) {
        var v = {parents:[G318Canvas], _stations:stations, _ranking:nil, _ranked:0, _window:nil, _canvas:nil, _root:nil,
                 _position:nil, _zh:0, _cache:{}, _state:"absent", _page:nil, _near:nil, _active:0};
        # This FG build provides CJK glyphs in the extended Liberation font.
        # A stock FG installation has only Latin in that file. No new font or
        # system path is needed, and such installations use the English UI.
        var file = resolvepath("Fonts/" ~ v._han);
        if (file != nil and file != "") {
            var info = io.stat(file);
            v._zh = info != nil and info[7] > 4000000;
        }
        return v;
    },

    _t: func(zh,en) { return me._zh ? zh : en; },
    _read: func(name, fallback=nil) {
        var v = getprop(me._base ~ name);
        return v == nil ? fallback : v;
    },
    is_open: func { return me._root != nil; },

    open: func {
        if (me._window != nil) { me._window.raise(); return; }
        if (me._root != nil) return;
        var v=me;
        # The driver may open this while still moving. Keep the mouse targets live without taking FG's steering/brake keys.
        var win=canvas.Window.new([me._width,me._height],"dialog","followme-g318-swap",0);
        me._window=win;
        win.setTitle("G318   /   Battery Swap");
        win.onClose=func v.close();
        var (x,y)=win.getPosition();
        # centerOnScreen() has already measured the logical desktop. Keep
        # the driving view clear, including on narrow or short displays.
        var w=2*x+me._width+2;
        var h=2*y+me._height+24;
        var k=math.min(1,math.min((w-12)/me._width,(h-62)/me._height));
        var cw=int(k*me._width);
        var ch=int(k*me._height);
        var start=me._position == nil ? [w-cw-20,54] : me._position;
        win.setSize(cw,ch);
        win.setPosition(math.clamp(start[0],4,w-cw-4),math.clamp(start[1],34,h-ch-10));
        var display=win.createCanvas();
        me._canvas=display;
        display.set("background",me._bg)
            .setInt("size[0]",2*cw).setInt("size[1]",2*ch)
            .setInt("view[0]",me._width).setInt("view[1]",me._height)
            .setBool("mipmapping",1);
        styleVehicleWindow(win);
        me.mount(display.createGroup());
        me._disconnectWheel=bindVehicleScroll(win,me._map._panel,
            {_max_scroll:[0,1], _size:[k*me._map._w,k*me._map._h], scrollBy:func(x,y) v._map.wheel(y<0?1:-1)},
            1,func v._page=="map");
        display.update();
    },
    close: func {
        var win=me._window;
        me._window=nil;
        if (win != nil) {
            me._position=win.getPosition();
            me._disconnectWheel();
        }
        me.unmount();
        if (win != nil) win.del();
        if (me._read("visible",0)) setprop(me._base~"visible",0);
    },

    _box: func(g,x,y,w,h,fill,r=0) {
        return g.createChild("path").rect(x,y,w,h,r>0?{"border-radius":r}:nil).set("fill",fill);
    },
    _line: func(g,x,y,u,v,color,width=1) {
        return g.createChild("path").moveTo(x,y).lineTo(u,v).set("fill","none")
            .set("stroke",color).set("stroke-width",width);
    },
    _label: func(g,x,y,text,px,color,bold=0,align="left-center",latin=0) {
        var font=me._zh and !latin ? me._han : (bold ? me._bold : me._regular);
        return g.createChild("text").setText(text).setFont(font).setAlignment(align)
            .set("character-size",px).set("font-resolution",2*px)
            .set("fill",color).setTranslation(x,y).setBool("capture-events",0);
    },
    _put: func(name,text) {
        if (me._cache[name] != text) {
            me._nodes[name].setText(text);
            me._cache[name]=text;
        }
    },
    _send: func(command) {
        var s=me._read("state","absent");
        if (command=="start" and (s!="ready" or !me._read("can-start",1))) return;
        if (command=="reset" and s!="fault" and s!="aborted" and s!="done") return;
        if (me._root != nil) setprop(me._base~"command",command);
    },
    _button: func(x,w,stop) {
        var v=me;
        var g=me._swap.createChild("group",stop?"swap-stop":"swap-action").setTranslation(x,375);
        var b={down:0,hover:0,enabled:stop,sent:0,command:stop?"abort":"start"};
        var face=me._box(g,0,0,w,43,"#e2e6eb",9);
        var title=me._label(g,w/2+(stop?9:0),21.5,stop?me._t("紧急停止","Stop"):"",16,"#ffffff",1,"center-center");
        if (stop) me._box(g,20,16,11,11,"#ffffff",2).setBool("capture-events",0);
        b.paint=func {
            var c=stop ? ["#be2838","#a91d2c","#851427"] : [v._blue,"#004fa9","#003d86"];
            face.set("fill",b.enabled ? c[b.down?2:(b.hover?1:0)] : "#dfe4ea");
            title.set("fill",b.enabled?"#ffffff":"#687584");
        };
        b.configure=func(command,label) {
            b.command=command;
            b.enabled=command!=nil;
            b.down=0;
            title.setText(label);
            b.paint();
        };
        g.addEventListener("mouseenter",func {b.hover=1;b.paint();});
        g.addEventListener("mouseleave",func {b.down=0;b.hover=0;b.sent=0;b.paint();});
        b.press=func(e) {
            if (e.button!=0 or !b.enabled) return;
            b.down=1;b.paint();
            if (stop) { b.sent=1; v._send("abort"); }
        };
        b.release=func {b.down=0;b.paint();};
        b.click=func(e) {
            if (!b.sent and b.enabled and e.button==0) v._send(b.command);
            b.sent=0;
        };
        g.addEventListener("mousedown",b.press);
        g.addEventListener("mouseup",b.release);
        g.addEventListener("click",b.click);
        b.paint();
        return b;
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
        var ox=math.abs(entryX)>1?(entryX<0?51:141):96;
        var oy=56;
        var ppm=math.min(10,math.min(97/math.max(1,math.abs(sx)),117/math.max(1,math.abs(sy))));
        var tx=ox-sx*ppm;
        var ty=oy-sy*ppm;
        var g=me._swap.createChild("group","swap-plan").setTranslation(16,76);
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
        me._box(bay,-19,-31,38,3,"#6ad8c3",1);
        foreach (var left; [-23,20]) {
            me._box(bay,left,-31,3,63,"#71bfae",1);
            me._box(bay,left-2,28,7,7,"#f6b761",1);
        }
        foreach (var ry; [-17,13]) foreach (var rx; [-13,4])
            me._box(bay,rx,ry,9,4,"#688698",1);
        var cabinetX=ox+25;
        var cabinetW=math.min(91,182-cabinetX);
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
    # Distances to every station, worked out when the page on screen asks for
    # them and at most once a second. A closed window or another page costs nothing.
    _nearby: func {
        if (me._ranking==nil or systime()-me._ranked>=1) {
            me._ranking=g318Ranking(me._stations);
            me._ranked=systime();
        }
        return me._ranking;
    },
    stationName: func(key,name) {
        if (!me._zh or name=="") return me._names[key]==nil?key:me._names[key];
        # Every catalogue name ends in the same five characters.
        var cut=size(name)-size("蔚来换电站");
        return cut>0 and substr(name,cut)=="蔚来换电站" ? substr(name,0,cut) : name;
    },

    # Two equal tabs above the pages.
    _tabs: func {
        var v=me;
        me._box(me._root,16,8,332,30,"#e2e6eb",8);
        me._tab={};
        foreach (var t; [["map",18,"地图","Map"],["swap",182,"换电","Swap"]]) (func {
            var page=t[0];
            var g=me._root.createChild("group","swap-tab-"~page).setTranslation(t[1],10);
            var tab={face:me._box(g,0,0,164,26,"#ffffff",7)};
            tab.title=me._label(g,82,13,me._t(t[2],t[3]),14,me._ink,1,"center-center");
            # The Stop button is on the swap page, so stay there while the car moves itself.
            g.addEventListener("click",func(e) {
                if (e.button!=0 or v._active) return;
                v.select(page);
                v.update();
            });
            me._tab[page]=tab;
        })();
    },
    select: func(page) {
        if (page==me._page) return;
        me._page=page;
        me._swap.setVisible(page=="swap");
        me._map.setVisible(page=="map");
        foreach (var name; keys(me._tab)) {
            me._tab[name].face.set("fill-opacity",name==page?1:0);
            me._tab[name].title.set("fill",name==page?me._ink:me._muted);
        }
    },

    # A future in-car display can supply a scaled parent instead of a Window.
    mount: func(parent) {
        if (me._root!=nil) return;
        me._root=parent.createChild("group","g318-exchange");
        me._box(me._root,0,0,me._width,me._height,me._bg);
        me._swap=me._root.createChild("group","swap-page").setTranslation(0,36);
        me._map=G318Map.new(me,me._root.createChild("group","map-page").setTranslation(16,46));
        me._tabs();
        me._page=me._near=nil;
        var g=me._swap;
        me._nodes={};
        me._cache={};
        me._state="";
        var n=me._nodes;
        n.signal=g.createChild("path").circle(5,22,24).set("fill",me._blue);
        n.phase=me._label(g,36,24,"",21,me._ink,1);
        n.place=me._label(g,16,53,"",14,me._muted,1);
        n.soc=me._label(g,304,24,"",18,me._ink,1,"right-center",1);
        me._box(g,311,16,33,16,"none",4).set("stroke","#657589").set("stroke-width",1.4);
        me._box(g,345,21,3,6,"#657589",1);
        n.battery=g.createChild("path").set("fill",me._green);
        me._layout=nil;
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
        me._action=me._button(16,189,0);
        me._stop=me._button(215,133,1);
        me.update();
    },
    unmount: func {
        if (me._root==nil) return;
        me._root.del();
        me._root=me._canvas=me._nodes=me._action=me._stop=me._swap=me._map=me._tab=me._ranking=nil;
        me._cache={};
    },
    update: func {
        if (me._root==nil) return;
        var n=me._nodes;
        var state=me._read("state","absent");
        var phase=me._phases[state];
        if (phase==nil) {state="fault";phase=me._phases.fault;}
        var absent=state=="absent";
        var ready=state=="ready" and me._read("can-start",1);
        var swapping=state=="swapping";
        var reset=state=="done" or state=="fault" or state=="aborted";
        var active=state=="reversing" or state=="aligning" or swapping or state=="exiting";
        me._active=active;
        # Arriving at a station or leaving it turns the page; the driver can turn it back.
        if (me._near!=!absent) {
            me._near=!absent;
            me.select(absent?"map":"swap");
        }
        if (me._page=="map") {
            me._map.update(me._nearby());
            return;
        }
        var wait=absent or state=="approach" or state=="ready" or state=="exiting" or reset;
        var sx=me._read("start-x-m",-8.5);
        var sy=me._read("start-y-m",-10.5);
        var sa=me._wrap(me._read("start-yaw-deg",math.abs(sx)<1?0:(sx<0?-90:90)));
        var entryX=sx;
        var straightExit=(state=="exiting" or state=="done") and me._read("straight-exit",1);
        if (straightExit) { sx=0; sy=-10.5; sa=0; }
        var layout=me._layout;
        if (layout==nil or sx!=layout.sx or sy!=layout.sy or sa!=layout.sa or
            layout.straightExit!=straightExit or layout.entryX!=entryX) {
            me._plan(sx,sy,sa,straightExit,entryX);
            layout=me._layout;
        }
        if (me._state!=state or me._cache["ready"]!=ready) {
            me._state=state;
            me._cache["ready"]=ready;
            var color=state=="fault" or state=="aborted" ? "#b72a35" :
                (ready or state=="done" ? me._green : (absent?"#798695":me._blue));
            n.signal.set("fill",color);
            n.fill.set("fill",color);
            n.target.set("stroke",ready?"#56e6bc":"#64c5ff");
            me._put("phase",phase[me._zh?0:1]);
            var hint=phase[me._zh?2:3];
            if (state=="approach" and layout.side)
                hint=me._t("停入侧方蓝框，车身与站房平行","Park parallel to the station in the blue box.");
            if (state=="reversing" and layout.side)
                hint=me._t("正在转向倒入换电舱，请留意周围","Reversing along the curve into the bay.");
            if (state=="exiting" and layout.side)
                hint=me._t("正在沿原路驶回侧方待命位","Returning along the curve to the blue box.");
            if (straightExit and state=="exiting")
                hint=me._t("正在直行驶出换电舱，请留意前方","Driving straight out. Keep watch ahead.");
            if (straightExit and state=="done")
                hint=me._t("已在出口驻车，请接管车辆","Parked at the exit. Resume manual control.");
            me._put("hint",hint);
            n.arrows.setRotation(state=="exiting" or state=="done"?math.pi:0);
            var label=reset?me._t("复位","Reset"):(active?me._t("自动控制中","In progress"):me._t("开始换电","Start swap"));
            me._action.configure(ready?"start":(reset?"reset":nil),label);
        }
        var name=me._read("station-name","");
        var key=me._read("station-key","");
        var dist=me._read("distance-m");
        # No building is loaded within range: name the nearest one in the catalogue.
        if (key=="" and size(me._nearby())) {
            key=me._ranking[0].station.key;
            name=me._ranking[0].station.name;
            dist=me._ranking[0].metres;
        }
        name=me.stationName(key,name);
        if (name=="") name=me._t("G318 川藏线","G318   /   Sichuan to Tibet");
        if (me._cache["place"]!=name) {
            var width=me._zh ? size(name)/3 : size(name)*0.58;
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
            dest=state=="exiting"?me._t("剩余行程","Travel left"):me._t("出口纵向偏差","Exit Y offset");
            if (known and state=="exiting") fraction=math.clamp(y/sy,0,1);
        }
        if (known and (state=="reversing" or state=="exiting") and
            math.abs(sx+8.5)<0.01 and math.abs(sy+10.5)<0.01 and math.abs(sa+90)<0.01) {
            var (error,angleError,at,total)=me._trace(x,y,angle);
            dx=error;
            dy=state=="exiting"?at:total-at;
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
        if (absent) me._put("phase",dist!=nil and dist>=0?me._t("前往换电站","Drive to station"):phase[me._zh?0:1]);
        if (swapping)
            msg=sprintf(me._t("换电进度  %.0f%%        剩余  %02d:%02d","Exchange   %.0f%%      Remaining   %02d:%02d"),
                        100*progress,int(sec/60),sec-60*int(sec/60));
        elsif (active and msg!="") msg=me._zh and me._alerts[msg]!=nil?me._alerts[msg]:msg;
        elsif (state=="fault" or state=="aborted") {
            if (me._zh and me._alerts[msg]!=nil) msg=me._alerts[msg];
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
        var step=swapping?progress:((state=="exiting" or state=="done")?1:0);
        if (fraction!=nil) step=fraction;
        elsif (known and (state=="reversing" or state=="aligning")) step=math.clamp(1-math.sqrt(x*x+y*y)/math.max(1,math.sqrt(sx*sx+sy*sy)),0,1);
        var sizePx=math.round(332*step);
        if (me._cache["sizePx"]!=sizePx) {
            n.fill.reset().rect(16,355,math.max(1,sizePx),5,{"border-radius":math.min(2,sizePx/2)});
            n.fill.setVisible(sizePx>0);
            me._cache["sizePx"]=sizePx;
        }
    },
};
