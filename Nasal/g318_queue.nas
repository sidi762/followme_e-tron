# Order between multiplayer pilots at a battery swap station. GPL-2.0-or-later.
# There is no server and no shared clock. Every car that waits or is served says
# so in one multiplayer text: "g318 <station> <number> <w or s> <seconds>". All
# of them work out the same order from these texts: whoever is served, then the
# lowest number, then the callsign. A new number is the highest one heard plus
# one, so two cars may briefly get the same. A car that disconnects is gone.
#
# Vehicles without this update send no text. They still count when they stand
# in the bay or on the route, as every position is checked against the path.
var G318Queue = {
    slot: "/sim/multiplay/generic/string[8]",
    reach: 200,     # metres from the bay to take a number
    gone: 300,      # metres at which it is given back
    grace: 180,     # seconds to begin once called, if others wait
    calls: 2,       # calls in a row to miss before the number is taken away
    last: 9999,     # highest number
    # Seconds to announce a start before the car moves. FlightGear shows what it
    # hears from others one to three seconds late.
    settle: 5,
    # Metres from the position that the FollowMe reports, its nose, to its middle.
    behind: 1.9,

    new: func {
        return {parents:[G318Queue], number:0, station:nil, manual:0, serving:0, left:G318Queue.grace, missed:0,
                others:[], vehicles:[], ahead:0, wait:0, called:0, blocked:"", event:"",
                _announced:0, _time:nil, _text:""};
    },

    # Everybody FlightGear hears. Tests replace this.
    pilots: func {
        var found=[];
        if (!contains(multiplayer.model,"list")) return found;
        foreach (var entry;multiplayer.model.list) {
            var n=entry.node;
            var lat=n.getValue("position/latitude-deg");
            var lon=n.getValue("position/longitude-deg");
            var path=n.getValue("sim/model/path") or "";
            # A passenger sits in the driver's car but is shown a second or two
            # behind it. A pilot ignored in FlightGear's list counts for nothing,
            # which also helps against a car left in the bay for good.
            if (!n.getValue("valid") or lat==nil or lon==nil or find("followme-PAX",path)>=0 or
                contains(multiplayer.ignore,entry.callsign)) continue;
            append(found,{callsign:entry.callsign,text:n.getValue(substr(me.slot,1)) or "",lat:lat,lon:lon,
                alt:(n.getValue("position/altitude-ft") or 0)*.3048,
                heading:n.getValue("orientation/true-heading-deg") or 0,
                car:find("followme",path)>=0});
        }
        return found;
    },
    callsign: func { return getprop("/sim/multiplay/callsign") or ""; },

    # Poses of the car along the three ways, as [x, y, yaw, metres left]: into the
    # bay, straight out and back out to the box. The same two tangents and R5
    # arc as G318Pilot.sidePath, which guides the rear axle.
    _ways: func {
        var (into,back,out)=[[],[],[]];
        var turn=2.5*math.pi;
        var total=2.21+turn+6.79;
        for (var i=0;i<=17;i+=1) {
            var at=total*i/17;
            var (rx,ry,yaw)=[-7.21+at,-10.5,-90];
            if (at>2.21+turn) (rx,ry,yaw)=[0,-5.5+at-2.21-turn,0];
            elsif (at>2.21) {
                var a=(at-2.21)/5;
                (rx,ry,yaw)=[-5+5*math.sin(a),-5.5-5*math.cos(a),a*180/math.pi-90];
            }
            var h=yaw*math.pi/180;
            var (x,y)=[rx+1.29*math.sin(h),ry-1.29*math.cos(h)];
            append(into,[x,y,yaw,total-at]);
            append(back,[x,y,yaw,at]);
        }
        for (var i=0;i<=10;i+=1) append(out,[0,-1.05*i,0,10.5-1.05*i]);
        return {into:into,back:back,out:out};
    }(),
    # How close the middle lines of a vehicle and of this car at a pose come.
    # Three circles of 1.13 m cover a car, so 2.45 m leave 0.2 m between two.
    _between: func(v,x,y,yaw) {
        var h=yaw*math.pi/180;
        var least=1e9;
        foreach (var a;[-1.1,0,1.1]) foreach (var c;v.circles) {
            var dx=x+a*math.sin(h)-c[0];
            var dy=y-a*math.cos(h)-c[1];
            least=math.min(least,math.sqrt(dx*dx+dy*dy));
        }
        return least;
    },
    _apart: func(v,x,y) { return math.sqrt((x-v.x)*(x-v.x)+(y-v.y)*(y-v.y)); },
    # The callsign of a vehicle on the rest of the way, or "". Cars can stand
    # inside each other here, as when two drivers choose the same blue box. One
    # that touches this car already is only in the way if the car has to pass it.
    _inTheWay: func(way,left) {
        foreach (var v;me.vehicles) foreach (var p;me._ways[way]) {
            if (p[3]>left+.1) continue;
            var apart=me._apart(v,p[0],p[1]);
            if (apart<v.gap+2.2 and (!v.touches or apart<v.apart-.2) and
                me._between(v,p[0],p[1],p[2])<v.gap) return v.callsign;
        }
        return "";
    },

    _metres: func(station) {
        var lon=getprop("/fdm/jsbsim/position/long-gc-deg");
        var lat=getprop("/fdm/jsbsim/position/lat-geod-deg");
        # The position reads zero for a few frames while the car is being moved.
        if (lon==nil or lat==nil or !getprop("/sim/sceneryloaded")) return 0;
        var e=(lon-station.coord.lon())*96775.;
        var n=(lat-station.coord.lat())*110846.;
        return math.sqrt(e*e+n*n);
    },
    _listen: func(place,car) {
        me.others=[];
        me.vehicles=[];
        foreach (var p;me.pilots()) {
            var e=(p.lon-place.coord.lon())*96775.;
            var n=(p.lat-place.coord.lat())*110846.;
            var away=math.sqrt(e*e+n*n);
            var words=split(" ",p.text);
            # Believe only what a car at this station could say.
            if (away<me.gone+100 and size(words)==5 and words[0]=="g318" and words[1]==place.key) {
                var number=num(words[2]);
                if (number!=nil and number>=1 and number<=me.last and number==int(number))
                    append(me.others,{callsign:p.callsign,number:number,serving:words[3]=="s" and away<60,
                                      seconds:math.min(3600,math.max(0,num(words[4]) or 0))});
            }
            if (away>60 or math.abs(p.alt-place.datum)>5) continue;
            var x=-place.fy*e+place.fx*n;
            var y=place.fx*e+place.fy*n;
            var h=(p.heading-place.outward)*math.pi/180;
            var (fx,fy)=[math.sin(h),-math.cos(h)];
            # The size of anything but this car is unknown.
            var v={callsign:p.callsign,x:x,y:y,circles:[[x,y]],gap:4};
            if (p.car) {
                (v.x,v.y,v.gap,v.circles)=[x-me.behind*fx,y-me.behind*fy,2.45,[]];
                foreach (var a;[-1.1,0,1.1]) append(v.circles,[v.x+a*fx,v.y+a*fy]);
            }
            v.touches=car.station==place and me._between(v,car.x,car.y,car.yaw)<v.gap;
            v.apart=me._apart(v,car.x,car.y);
            append(me.vehicles,v);
        }
    },
    _before: func(o) {
        if (!me.number) return 1;
        if (o.serving!=me.serving) return o.serving;
        if (o.number!=me.number) return o.number<me.number;
        return cmp(o.callsign,me.callsign())<0;
    },
    _next: func {
        var highest=0;
        foreach (var o;me.others) highest=math.max(highest,o.number);
        return math.min(me.last,highest+1);
    },
    _publish: func(seconds=0) {
        var text=me.number ? sprintf("g318 %s %d %s %d",me.station.key,me.number,me.serving?"s":"w",seconds) : "";
        if (text==me._text) return;
        me._text=text;
        setprop(me.slot,text);
    },

    # manual: the driver asked for the number, so it outlives an attempt to start.
    take: func(station,manual) {
        if (me.number) { me.manual=me.manual or manual; return; }
        me.station=station;
        me.number=me._next();
        me.manual=manual;
        me.left=me.grace;
        me._announced=me.missed=0;
        me._publish();
    },
    release: func {
        me.number=me.manual=me.serving=me.called=me._announced=me.missed=0;
        me.station=nil;
        me.left=me.grace;
        me._publish();
    },
    canTake: func(station,metres) {
        return !me.number and station!=nil and metres<=me.reach and (size(me.others)>0 or me.blocked!="");
    },
    # Why this car may not start now, or "".
    hold: func {
        if (me.ahead>0) return me.number?"wait for your turn":"take a number first";
        return me.blocked!=""?"the bay or the way to it is occupied":"";
    },

    # t is real time, so a paused simulator cannot keep the others waiting.
    # car: station (the nearest, or nil), x, y, yaw (in its axes), serving (from the
    # announcement until the car is outside), remaining and total (seconds of an
    # exchange here), way (into, out or back) and left (metres still to go on it).
    # event tells once that the car was "called", sent "back" to the end or
    # "dropped". missed keeps the count after that, until the next number.
    update: func(t,car) {
        var dt=me._time==nil?0:math.min(5,math.max(0,t-me._time));
        me._time=t;
        me.event="";
        if (me.number and me._metres(me.station)>me.gone) me.release();
        var place=me.number?me.station:car.station;
        me.serving=me.number and car.serving?1:0;
        me.ahead=me.wait=me.called=0;
        me.blocked="";
        if (place==nil) { me.others=[]; me.vehicles=[]; return; }
        me._listen(place,car);
        foreach (var o;me.others) if (me._before(o)) {
            me.ahead+=1;
            me.wait+=o.serving?o.seconds+45:car.total+90;
        }
        # In the blue box, the way in begins where the car stands.
        var left=car.left;
        if (car.way=="into" and math.abs(car.x+8.5)<.6 and math.abs(car.y+10.5)<.6)
            left=math.min(left,me._ways.into[0][3]-car.x-8.5);
        me.blocked=me._inTheWay(car.way,left);
        # The next car may already stand in the blue box. It must not stop the
        # clock of the one it is waiting for, or both would wait for ever.
        var pushed=0;
        foreach (var o;me.others) if (o.callsign==me.blocked) pushed=1;
        if (me.number) {
            me.called=!me.serving and me.ahead==0 and me.blocked=="";
            if (me.serving) me.missed=0;
            if (me.ahead>0) me._announced=0;
            if (me.ahead>0 or me.serving or size(me.others)==0) me.left=me.grace;
            elsif (me.called or pushed) me.left-=dt;
            if (me.called and !me._announced) {
                me._announced=1;
                if (me.manual) me.event="called";
            }
            if (me.left<=0) {
                var missed=me.missed+1;
                if (missed<me.calls) {
                    me.number=me._next();
                    me.left=me.grace;
                    me.called=me._announced=0;
                    me.event="back";
                } else {
                    # Nobody seems to be there. The others need not wait again.
                    me.release();
                    me.event="dropped";
                }
                me.missed=missed;
                me.ahead=size(me.others);
            }
        }
        me._publish(5*math.ceil(car.remaining/5));
    },
};
