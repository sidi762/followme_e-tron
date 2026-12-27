# Read-only building catalogue for FollowMe EV. GPL-2.0-or-later.
# Included by Nasal/service.nas, in the same namespace as ModelManager.
# Keep user-created entries and the vehicle-supplied catalogue separate.
var g318Root = "/sim/followme/buildings/g318";
var g318AircraftModel = {
    parents: [AdditionalModel],
    new: func(entry) {
        var m = AdditionalModel.new();
        m.parents = [g318AircraftModel];
        m.loadFromNode(entry);
        m.key = entry.getNode("key").getValue();
        m.fx = entry.getNode("forward-e").getValue();
        m.fy = entry.getNode("forward-n").getValue();
        m.outward = entry.getNode("outward-deg").getValue();
        m.generation = entry.getNode("generation").getValue();
        m.datum = m.coord.alt();
        m.slot = nil;
        m.level = nil;
        m.sample = nil;
        m.agree = 0;
        return m;
    },
    release: func() {
        if (me.slot != nil) {
            var parent = me.slot.getParent();
            if (parent != nil and me.slot.getName()=="model" and
                me.slot.getNode("path") != nil and me.slot.getNode("path").getValue()==me.getPath()) {
                parent.removeChild(me.slot.getName(), me.slot.getIndex());
            }
            print("G318_BUILDING|remove|",me.key);
        }
        me.slot = nil;
        me._isPlaced = 0;
        me.agree = 0;
        me.level = nil;
        me.sample = nil;
    },
    placeModel: func(elevation) {
        # add-model has the same placement convention as geo.put_model.
        # Request a handle for unloading and explicitly exclude the visible
        # building from HOT queries so the tyre model never rides its roof.
        var p = props.Node.new({
            "name": "followme-g318-" ~ me.key,
            "path": me.getPath(),
            "latitude-deg": me.coord.lat(),
            "longitude-deg": me.coord.lon(),
            "elevation-m": elevation,
            "heading-deg": me.hdg,
        });
        p.getNode("enable-hot",1).setBoolValue(0);
        if (!fgcommand("add-model",p) or p.getNode("property")==nil) return;
        me.slot = props.globals.getNode(p.getNode("property").getValue());
        if (me.slot==nil) return;
        me._isPlaced = 1;
        me.level = elevation;
        print("G318_BUILDING|add|",me.key,"|",elevation,"|",me.slot.getPath());
    },
    refresh: func(distance, enabled) {
        if (!enabled or distance>2200) {
            if (me._isPlaced or me.sample!=nil) me.release();
            return;
        }
        if (me.slot!=nil and me.slot.getParent()==nil) me.release();
        if (distance>1550 or !getprop("/sim/sceneryloaded")) return;
        # Native scenery pages can arrive after the coarse base. Never
        # persist a transient terrain altitude into service.xml.
        var z = geo.elevation(me.coord.lat(),me.coord.lon(),me.datum+2.0);
        if (z==nil) return;
        var exact = math.abs(z-me.datum)<.075;
        if (me.sample==nil or math.abs(z-me.sample)>.035) {
            me.agree=0;
            me.sample=z;
        }
        me.agree+=1;
        if (!exact and me.agree<5) return;
        var target=exact ? me.datum : z;
        if (me.level!=nil and math.abs(target-me.level)<.04) return;
        if (me._isPlaced) me.release();
        me.placeModel(target);
    },
};

# Register directly with the vehicle's existing building manager. Its
# addModels() method also serialises entries to the driver's personal file.
# This catalogue must instead remain portable, replaceable and read-only.
ModelManager.updateG318 = func() {
    var lat = getprop("/position/latitude-deg");
    var lon = getprop("/position/longitude-deg");
    if (lat==nil or lon==nil) return;
    var enabled=getprop(g318Root~"/enabled");
    var active=0;
    var loaded=0;
    var which="";
    foreach (var station; me.g318Models) {
        var dx=(station.coord.lon()-lon)*96300;
        var dy=(station.coord.lat()-lat)*110900;
        if (math.abs(dx)>2400 or math.abs(dy)>2400) {
            if (station._isPlaced or station.sample!=nil) station.release();
            continue;
        }
        station.refresh(math.sqrt(dx*dx+dy*dy),enabled);
        if (station.slot!=nil) {
            active+=1;
            which=station.key;
            var flag=station.slot.getNode("loaded");
            if (flag!=nil and flag.getValue()) loaded+=1;
        }
    }
    setprop(g318Root~"/active",active);
    setprop(g318Root~"/loaded",loaded);
    setprop(g318Root~"/site",which);
};
ModelManager.loadG318 = func() {
    var catalogue=getprop("/sim/aircraft-dir")~"/Models/Service-Station/G318/catalogue.xml";
    var src=io.read_properties(catalogue,nil,1);
    if (src==nil) return;
    if (contains(me,"g318Timer")) {
        me.g318Timer.stop();
        foreach(var old;me.g318Models) old.release();
    }
    var entries=[];
    var known={};
    foreach(var source;src.getChildren("models")) {
        var key=source.getNode("key").getValue();
        if (contains(known,key)) continue;
        known[key]=1;
        append(entries,g318AircraftModel.new(source));
    }
    me.g318Models=entries;
    var manager=me;
    if (getprop(g318Root~"/enabled")==nil)
        props.globals.getNode(g318Root~"/enabled",1).setBoolValue(1);
    setprop(g318Root~"/count",size(entries));
    var timer=maketimer(.75,func {manager.updateG318();});
    timer.simulatedTime=0;
    me.g318Timer=timer;
    timer.start();
    print("G318_BUILDING|catalogue|",size(entries));
};
modelManager.loadG318();
if (contains(modelManager,"g318Models") and getprop("/sim/aero")=="followme_e-tron-tyre")
    io.include("g318_swap.nas");
else {
    var showG318Swap=func {
        setprop("/sim/messages/copilot","Battery Swap requires followme_e-tron-tyre and the G318 building catalogue.");
    };
}
