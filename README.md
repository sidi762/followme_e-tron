# Follow Me EV (formerly Follow me e-tron) for FlightGear
The Follow Me EV or Follow me e-tron is a semi-fictional Follow-me vehicle based on Gijs's work, but an electric-powered version with Chinese characteristics. It was made just for fun.    
See More: https://wiki.flightgear.org/Follow_me_e-tron

![Preview](https://github.com/WEIHAOLEE/followme_e-tron/raw/master/preview-etron.png)

## FlightGear Next version
This branch (`fgnext-pbr`) is drawn for the HDR/PBR pipeline of FlightGear Next and needs 2024.2 or later. For 2024.1 use `master`.

* Two-layer car paint: solid, metallic or matte pigment under a clear coat, and bare grained plastic on bumpers and sills.  
* Rounded body with real gaps around doors, hood, bumpers and the sliding door.  
* Lamps with reflectors behind fluted glass, physical brightness, and displays that dim at night.  
* Leather, Alcantara, cloth, brushed metal and glass in all cabins.  
* Rain on physically reflecting windows, and light from the ground that FlightGear's environment map lacks.  

Tyre smoke and spray do not show, as FlightGear Next has no particles in this pipeline yet.  
How the models and textures are built: [dev/next/README.md](dev/next/README.md)

## Features  
Being the very first electric car in FlightGear, the Follow me e-tron features a realistic electric supercar driving experience while having an exterior of the classic Renault Kangoo I Follow me vehicle.  

* Realistic electric engine written in Nasal.  
* Detailed electrical system written in Nasal.  
* Advanced steering helper (experimental)  
* 'AutoCrash' system, which tries its best to keep you on the road.  
* 'AutoSpeed' system, which keeps your speed constant.  
* Auto Hold function  
* Parking radar that detects terrain and alerts driver.  
* Working airbags.  
* Experimental AEB system.  
* Configurable interior with several fully remodelled interior and working switches.  
* Configurable instruments with several styles to choose from.  
* Canvas glass display instrument for certain interior styles.  
* Compositor light support.  
* Selectable license plate in Chinese style.  
* Various of liveries.  
* Various of messages.  
* Full multiplayer support.  
* Multiplayer passenger.  
* Dynamic scenery object placement and management.  
* Limo variant.  
* Tutorials support in different languages.  
* Different interior styles to choose from.  
* Save / Resume function.  
* Remembers the vehicle configuration between sessions.  
* Turn signals that cancel after a turn, which can be switched off in the workshop.  
* Regenerative braking in four levels, with stop lamps to match (tyre model variant).  
* Teleport to multiplayer pilots, airports, battery swap stations, coordinates and places you keep.  
* Live OpenStreetMap map on the center screen of the 404Design 2025 cabin, off by default.  

Authors:     
Sidi Liang(FGPRC-0762, sidi.liang@gmail.com): FDM, Engine, Nasal, Systems, Instruments, Models, Textures, Effects  
Qiyuan Luo(FGPRC-0404): Instruments, Models, Interiors, Textures  
ValKmjolnir(FGPRC-0818): 'Auto Crash' System, Nasal  
Weihao Lee(FGPRC-0405): Models, Textures, Effects   
Marsdolphin(Mars006): Models, Lights, Instruments, Textures, Tutorials  
