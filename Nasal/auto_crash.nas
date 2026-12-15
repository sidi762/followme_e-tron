# Road check and auto pilot by ValKmjolnir

# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 2 of the License, or
# (at your option) any later version.

# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.

# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

var dt=0.01;
var intergral=0;
var derivative=0;
var previous_error=0;
var position_change = func(position_val,value){
    if(position_val+value>180)
        position_val += value-360;
    else if(position_val+value<-180)
        position_val += value+360;
    else
        position_val += value;
    return position_val;
}
# A scenery tile can supply elevation before its material is available.
# Return nil for an unknown sample so the controller skips that steering update.
var road_at = func(lat, lon) {
    var hit = geodinfo(lat, lon);
    if (hit == nil or size(hit) < 2 or hit[1] == nil) return nil;
    var names = hit[1]["names"];
    if (names == nil or !size(names)) return nil;
    return names[0] == "Freeway" or names[0] == "Road";
};
var road_check_func = func(){

    var lat = props.getNode("/position/latitude-deg",1).getValue();
    var lon = props.getNode("/position/longitude-deg",1).getValue();
    if(road_at(lat, lon))
    {
        var car_heading = 0;
        var lat_change  = 0;
        var lon_change  = 0;
        var left_range  = 0;
        var right_range = 0;

        for(var i=0;i>-0.00005;i-=0.000001)
        {
            car_heading = props.getNode("/orientation/heading-deg",1).getValue();
            lat_change  = math.sin(D2R*car_heading);
            lon_change  = -math.cos(D2R*car_heading);
            lat = props.getNode("/position/latitude-deg",1).getValue()+0.0001*math.cos(D2R*car_heading);
            lon = props.getNode("/position/longitude-deg",1).getValue()+0.0001*math.sin(D2R*car_heading);
            var on_road = road_at(position_change(lat,i*lat_change),position_change(lon,i*lon_change));
            if (on_road == nil) return;
            if (on_road)
                right_range += 1;
            else
                break;
        }
        for(var i=0;i<0.00005;i+=0.000001)
        {
            car_heading = props.getNode("/orientation/heading-deg",1).getValue();
            lat_change  = math.sin(D2R*car_heading);
            lon_change  = -math.cos(D2R*car_heading);
            lat = props.getNode("/position/latitude-deg",1).getValue()+0.0001*math.cos(D2R*car_heading);
            lon = props.getNode("/position/longitude-deg",1).getValue()+0.0001*math.sin(D2R*car_heading);
            var on_road = road_at(position_change(lat,i*lat_change),position_change(lon,i*lon_change));
            if (on_road == nil) return;
            if (on_road)
                left_range+=1;
            else
                break;
        }
        var error=right_range-left_range;
        intergral+=error*dt;
        derivative=(error-previous_error)/dt;
        var (Kp,Ki,Kd)=(1/900,0.05,0.005);
        # print("change p ",Kp*error*error,' i ',Ki*intergral,' d ',Kd*derivative);
        if(error<0)
            props.getNode("/", 1).setValue("/controls/flight/rudder",-Kp*error*error+Ki*intergral+Kd*derivative);
        else if(error>0)
            props.getNode("/", 1).setValue("/controls/flight/rudder",Kp*error*error+Ki*intergral+Kd*derivative);
        else
            props.getNode("/", 1).setValue("/controls/flight/rudder",0);
        previous_error=error;
    }
};

var road_check_timer = maketimer(0.01,road_check_func);
# Publish both normal and emergency disengagement for the exterior lamps.
var autoCrashActive = props.globals.initNode("/systems/autocrash/active", 0, "BOOL");
var stopAutoPilot = func {
	road_check_timer.stop();
	autoCrashActive.setBoolValue(0);
};
var toggle_auto_pilot = func(){
    if(!road_check_timer.isRunning)
    {
        intergral=0;
		road_check_timer.start();
		autoCrashActive.setBoolValue(1);
        props.getNode("/sim/messages/copilot",1).setValue("ze dong sheng teaan see tong yee tse yung. Auto Sheng Teaan System Activated!");
    }
    else
    {
		stopAutoPilot();
        props.getNode("/sim/messages/copilot",1).setValue("ze dong sheng teaan see tong yee guan bee. Auto Sheng Teaan System is off.");
    }
}
