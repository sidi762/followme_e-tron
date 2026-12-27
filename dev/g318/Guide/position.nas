# One-time verification of the chosen asphalt tier.
var lon=START_LON;
var lat=START_LAT;
var z=START_Z;
var heading=START_HEADING;
var steps=0;
var stable=0;
var done=0;
var stage=0;
var tick=maketimer(.2,func {
    if(done or !getprop("/sim/sceneryloaded"))return;
    if(stage==0){
        if(getprop("/sim/aero")!="followme_e-tron-tyre" or getprop("/fdm/jsbsim/tyre/par/mu0")==nil)return;
        setprop("/sim/freeze/master",1);
        setprop("/controls/gear/brake-parking",1);
        setprop("/sim/presets/airport-id","");setprop("/sim/presets/runway","");
        setprop("/sim/presets/longitude-deg",lon);setprop("/sim/presets/latitude-deg",lat);
        setprop("/sim/presets/altitude-ft",(z+.48)/.3048);
        setprop("/sim/presets/heading-deg",heading);setprop("/sim/presets/roll-deg",0);setprop("/sim/presets/pitch-deg",0);
        setprop("/sim/presets/onground",0);setprop("/sim/presets/speed-set","UVW");
        foreach(var prop;["uBody-fps","vBody-fps","wBody-fps","airspeed-kt"])setprop("/sim/presets/"~prop,0);
        setprop("/sim/current-view/view-number",0);
        stage=1;fgcommand("reposition");return;
    }
    var h=geodinfo(lat,lon,z+.38);
    if(h!=nil and math.abs(h[0]-z)<.12)stable+=1;else stable=0;
    steps+=1;
    if(stable>=4){
        done=1;tick.stop();
        setprop("/sim/freeze/clock",0);setprop("/sim/freeze/master",0);
        engine.startEngine(engine.engine_1);
        setprop("/controls/gear/brake-parking",1);
        print("G318_START|ready|"~h[0]~"|"~getprop("/sim/aero"));
    }else if(steps>350){
        done=1;tick.stop();
        print("G318_START|surface_missing|expected="~z);
        setprop("/sim/messages/copilot","G318 road not loaded. Check scenery priority.");
    }
});
tick.simulatedTime=0;
tick.start();
