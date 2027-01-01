# Station map page of the battery window. GPL-2.0-or-later.
# A schematic: the line joins the stations in route order and does not follow
# the road. Nothing is downloaded, and nothing runs while the page is hidden:
# distances are worked out when a page on screen asks, at most once a second.
# Groups are kept shallow because FlightGear doubles its notifications with
# every level when elements are deleted.

io.include("../gui/dialogs/base/page.nas");

# Every catalogue station, nearest first, with the straight-line distance.
var g318Ranking = func(stations) {
    var here = geo.aircraft_position();
    var ranking = [];
    foreach (var s; stations)
        append(ranking, {station:s, metres:here.distance_to(s.coord), course:here.course_to(s.coord)});
    return sort(ranking, func(a,b) a.metres < b.metres ? -1 : a.metres > b.metres);
};

# The catalogue as the pages see it.
var g318Stations = {
    _ranking: nil, _ranked: 0,
    _names: {
        mengding:"Ya'an / Mengdingshan",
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
    nearby: func {
        if (me._ranking==nil or systime()-me._ranked>=1) {
            me._ranking=g318Ranking(modelManager.g318Models);
            me._ranked=systime();
        }
        return me._ranking;
    },
    name: func(key,name) {
        if (!isChinese or name=="") return me._names[key]==nil?key:me._names[key];
        # Every catalogue name ends in the same five characters.
        var cut=size(name)-size("蔚来换电站");
        return cut>0 and substr(name,cut)=="蔚来换电站" ? substr(name,0,cut) : name;
    },
};

var G318Map = {
    _w: 332, _h: 222, _maxZoom: 7, _rows: 4,
    _labels: {
        mengding:["蒙顶山","Mengdingshan"], panda:["雅安","Ya'an"],
        tianquanbus:["天全","Tianquan"], tianquan:["天全服务区","Tianquan service area"],
        xinduqiao:["新都桥","Xinduqiao"], litang:["理塘","Litang"], batang:["巴塘","Batang"],
        rumei:["如美","Rumei"], zuogong:["左贡","Zuogong"], basu:["八宿","Basu"],
        bomi:["波密","Bomi"], nyingchi:["林芝","Nyingchi"], bangjietang:["邦杰塘","Bangjietang"],
        jiaoyucheng:["拉萨教育城","Lhasa Education City"], cijuelin:["慈觉林","Cijuelin"],
        sangzhuzi:["日喀则","Shigatse"], dingri:["定日","Tingri"],
    },
    _compass: [["北","N"],["东北","NE"],["东","E"],["东南","SE"],["南","S"],["西南","SW"],["西","W"],["西北","NW"]],

    new: func(page) {
        var m = {parents:[G318Map,VehiclePage], _zoom:0, _follow:1, _centre:nil, _stations:nil,
                 _nearest:nil, _cache:{}, _nextWheel:0, _shown:nil, _car:nil, _listed:nil};
        m._group = page;
        m._panel = page.createChild("group");
        m._box(m._panel,0,0,m._w,m._h,"#142538",12);
        # Everything that moves is one layer, clipped to the panel around it.
        m._layer = m._panel.createChild("group");
        m._layer.setClipByBoundingBox([3,3,m._w-3,m._h-3]);
        m._route = m._layer.createChild("path").set("fill","none")
            .set("stroke","#47759a").set("stroke-width",2.5).set("stroke-linejoin","round");
        m._target = m._layer.createChild("path").circle(6).set("fill","#ffc24b").set("stroke","#142538").set("stroke-width",1.5).set("z-index",1);
        m._arrow = m._layer.createChild("group","swap-map-car").set("z-index",2);
        m._arrow.createChild("path").circle(10).set("fill","#ffffff");
        m._heading = m._arrow.createChild("path").moveTo(0,-7).lineTo(5.5,5.5).lineTo(0,3)
            .lineTo(-5.5,5.5).close().set("fill","#0078f1");
        m._scale = m._panel.createChild("path").set("fill","none").set("stroke","#bed2e2").set("stroke-width",1.5);
        m._scaleText = m._label(m._panel,14,m._h-24,"",11,"#bed2e2",0,"left-center",1);

        m._panel.addEventListener("drag",func(e) m.pan(e.deltaX,e.deltaY));
        m._key(m._h-100,"+",func m.zoomBy(1));
        m._key(m._h-68,"−",func m.zoomBy(-1));
        m._locate = m._key(m._h-36,"",func m.recentre());
        m._locate.createChild("path").circle(5.5,14,14).moveTo(14,5).vert(4).moveTo(14,19).vert(4)
            .moveTo(5,14).horiz(4).moveTo(19,14).horiz(4)
            .set("fill","none").set("stroke","#ffffff").set("stroke-width",1.5).setBool("capture-events",0);

        m._label(m._group,0,240,m._t("最近的换电站（直线距离）","Nearest stations (straight line)"),13,m._muted);
        m._list = [];
        for (var i=0; i<m._rows; i+=1) m._row(i);
        return m;
    },

    _key: func(y, text, action) {
        var g = me._panel.createChild("group").setTranslation(me._w-36,y);
        var face = me._box(g,0,0,28,28,"#30485e",7);
        me._label(g,14,13.5,text,18,"#ffffff",1,"center-center",1);
        g.addEventListener("mouseenter",func face.set("fill","#40607c"));
        g.addEventListener("mouseleave",func face.set("fill","#30485e"));
        g.addEventListener("drag",func(e) e.stopPropagation());
        g.addEventListener("click",func(e) { if (e.button == 0) action(); });
        return g;
    },

    # Clicking a row shows that station on the map.
    _row: func(i) {
        var m = me;
        var g = me._group.createChild("group").setTranslation(0,254+39*i);
        var row = {entry:nil, face:m._box(g,-6,1,me._w+12,37,m._bg,7)};
        if (i > 0) m._line(g,0,0,me._w,0,m._gray);
        g.createChild("path").circle(4,5,19.5).set("fill",i == 0 ? m._blue : "#9aa7b5");
        row.name = m._label(g,18,19.5,"",14,m._ink,1);
        row.direction = m._label(g,me._w-76,19.5,"",13,m._muted,0,"right-center");
        row.distance = m._label(g,me._w,19.5,"",14,m._ink,1,"right-center",1);
        g.addEventListener("mouseenter",func row.face.set("fill","#e8ecf1"));
        g.addEventListener("mouseleave",func row.face.set("fill",m._bg));
        g.addEventListener("click",func(e) {
            if (e.button == 0 and row.entry != nil) m.show(row.entry.station.coord);
        });
        append(me._list,row);
    },

    # Equirectangular around the middle of the route: 16 degrees of longitude
    # but under two of latitude, so the distortion is not visible here.
    _begin: func(ranking) {
        var south = 90; var north = -90; var west = 180; var east = -180;
        foreach (var r; ranking) {
            var c = r.station.coord;
            south = math.min(south,c.lat()); north = math.max(north,c.lat());
            west = math.min(west,c.lon()); east = math.max(east,c.lon());
        }
        me._middle = [(south+north)/2,(west+east)/2];
        me._bounds = [south-1,north+1,west-1,east+1];
        me._squeeze = math.cos(me._middle[0]*D2R);
        me._fit = math.min((me._w-56)/math.max(0.01,(east-west)*me._squeeze),
                           (me._h-70)/math.max(0.01,north-south));
        # The ranking is by distance. The line needs the route's own order,
        # which is from east to west for the whole catalogue.
        me._stations = [];
        foreach (var r; sort(ranking,func(a,b) a.station.coord.lon() > b.station.coord.lon() ? -1 : 1)) {
            # One element each: overlapping circles in a single path cancel out.
            var pin = {station:r.station, dot:me._layer.createChild("path").circle(5)
                .set("fill","#6ad8c3").set("stroke","#142538").set("stroke-width",1.5)};
            var names = contains(me._labels,r.station.key) ? me._labels[r.station.key] : [r.station.key,r.station.key];
            pin.text = me._t(names[0],names[1]);
            pin.width = isChinese ? size(pin.text)/3*11 : size(pin.text)*5.8;
            pin.label = me._label(me._layer,0,0,pin.text,11,"#dcebf6",0,"center-center");
            append(me._stations,pin);
        }
    },
    _perDegree: func { return me._fit*math.pow(2,me._zoom); },
    _place: func(lat,lon) {
        var k = me._perDegree();
        return [(lon-me._middle[1])*me._squeeze*k,(me._middle[0]-lat)*k];
    },

    zoomBy: func(step) {
        var zoom = math.clamp(me._zoom+step,0,me._maxZoom);
        if (zoom == me._zoom or me._stations == nil) return;
        me._zoom = zoom;
        if (zoom == 0) me._follow = 1;
        me.draw();
    },
    # One trackpad gesture arrives as a burst of wheel events.
    wheel: func(step) {
        var now = systime();
        if (now < me._nextWheel) return;
        me._nextWheel = now+0.12;
        me.zoomBy(step);
    },
    pan: func(dx,dy) {
        if (me._centre == nil) return;
        var k = me._perDegree();
        me._follow = 0;
        me._centre = [math.clamp(me._centre[0]+dy/k,me._bounds[0],me._bounds[1]),
                      math.clamp(me._centre[1]-dx/(k*me._squeeze),me._bounds[2],me._bounds[3])];
        me.scroll();
    },
    recentre: func {
        me._follow = 1;
        if (me._zoom == 0) me._zoom = 4;
        me.draw();
    },
    show: func(coord) {
        me._follow = 0;
        me._centre = [coord.lat(),coord.lon()];
        me._zoom = math.max(me._zoom,5);
        me.draw();
    },

    # The overview shows the whole route. Closer in, the map follows the car,
    # or the nearest station while the car is nowhere near the route.
    scroll: func {
        if (me._follow) {
            if (me._zoom == 0) me._centre = me._middle;
            elsif (me._nearest.metres < 300000) me._centre = [me._car[0],me._car[1]];
            else me._centre = [me._nearest.station.coord.lat(),me._nearest.station.coord.lon()];
        }
        var p = me._place(me._centre[0],me._centre[1]);
        var x = math.round(me._w/2-p[0]);
        var y = math.round(me._h/2-p[1]);
        if (me._shown != nil and me._shown[0] == x and me._shown[1] == y) return;
        me._shown = [x,y];
        me._layer.setTranslation(x,y);
    },

    # Positions depend on the zoom only. Panning moves the finished layer.
    draw: func {
        me._route.reset();
        forindex (var i; me._stations) {
            var pin = me._stations[i];
            var p = pin.at = me._place(pin.station.coord.lat(),pin.station.coord.lon());
            if (i == 0) me._route.moveTo(p[0],p[1]);
            else me._route.lineTo(p[0],p[1]);
            pin.dot.setTranslation(p[0],p[1]);
            if (pin.station.key == me._nearest.station.key) me._target.setTranslation(p[0],p[1]);
        }
        # Nearest first, then along the route: a label is dropped when neither
        # the space below nor the space above its dot is free of labels and dots.
        var order = [];
        foreach (var pin; me._stations)
            order = pin.station.key == me._nearest.station.key ? [pin]~order : order~[pin];
        var taken = [];
        foreach (var pin; order) {
            var p = pin.at;
            # In the overview a long name moves in from the edge.
            var x = p[0];
            if (me._zoom == 0) {
                var most = math.max(0,(me._w-pin.width)/2-6);
                x = math.clamp(x,-most,most);
            }
            var side = nil;
            foreach (var dy; [15,-15]) {
                var free = 1;
                foreach (var t; taken)
                    if (math.abs(x-t[0]) < (pin.width+t[2])/2+6 and math.abs(p[1]+dy-t[1]) < 14) free = 0;
                foreach (var other; me._stations)
                    if (math.abs(x-other.at[0]) < pin.width/2+5 and math.abs(p[1]+dy-other.at[1]) < 11) free = 0;
                if (free) { side = dy; break; }
            }
            pin.label.setVisible(side != nil);
            if (side == nil) continue;
            pin.label.setTranslation(x,p[1]+side);
            append(taken,[x,p[1]+side,pin.width]);
        }
        var perKm = me._perDegree()/111.2;
        var km = 0.1;
        foreach (var step; [0.2,0.5,1,2,5,10,20,50,100,200,500]) if (step*perKm <= 80) km = step;
        me._scale.reset().moveTo(14,me._h-16).vert(4).horiz(km*perKm).vert(-4);
        me._scaleText.setText(sprintf("%g km",km));
        me._shown = nil;
        me._cache = {};
        me.moveCar();
        me.scroll();
    },
    moveCar: func {
        var p = me._place(me._car[0],me._car[1]);
        var x = math.round(p[0]*2)/2;
        var y = math.round(p[1]*2)/2;
        var heading = math.round(me._car[2]);
        if (me._cache["x"] == x and me._cache["y"] == y and me._cache["heading"] == heading) return;
        me._cache = {x:x, y:y, heading:heading};
        me._arrow.setTranslation(x,y);
        me._heading.setRotation(heading*D2R);
    },

    distanceText: func(metres) {
        if (metres < 1000) return sprintf("%.0f m",metres);
        return sprintf(metres < 100000 ? "%.1f km" : "%.0f km",metres/1000);
    },
    update: func {
        var ranking = g318Stations.nearby();
        me._car = [getprop("/position/latitude-deg"),getprop("/position/longitude-deg"),
                   getprop("/orientation/heading-deg")];
        if (me._car[0] == nil or me._car[1] == nil or me._car[2] == nil) return;
        var first = me._stations == nil;
        if (first) me._begin(ranking);
        var changed = first or me._nearest.station.key != ranking[0].station.key;
        me._nearest = ranking[0];
        if (changed) me.draw();
        else { me.moveCar(); me.scroll(); }
        if (me._listed == ranking) return;
        me._listed = ranking;
        forindex (var i; me._list) {
            var row = me._list[i];
            row.entry = i < size(ranking) ? ranking[i] : nil;
            if (row.entry == nil) continue;
            var compass = me._compass[math.mod(int((row.entry.course+22.5)/45),8)];
            var name = g318Stations.name(row.entry.station.key,row.entry.station.name);
            var width = isChinese ? size(name)/3*14 : size(name)*7.7;
            row.name.set("character-size",math.min(14,14*208/math.max(1,width)));
            var shown = [name,me._t(compass[0],compass[1]),me.distanceText(row.entry.metres)];
            forindex (var j; shown) {
                if (row["shown"] != nil and row.shown[j] == shown[j]) continue;
                [row.name,row.direction,row.distance][j].setText(shown[j]);
            }
            row.shown = shown;
        }
    },
};
