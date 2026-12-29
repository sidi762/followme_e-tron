# Moving map prototype

Open **Follow Me EV → Vehicle Settings**, choose **404Design 2025** on the **Interior** page and enable **Live OSM map (404Design 2025)** on the **Screens & Sound** page. The map takes over the center display. Uncheck the option to restore the original texture. It starts disabled, and other interiors keep their existing displays.

The map follows the car with north up. The blue arrow points along the car's heading, including in reverse. Use the on-screen + and − buttons or the mouse wheel over the map. The scale bar shows ground distance at the current latitude.

| Property | Default | Purpose |
| --- | --- | --- |
| `/systems/screen-enable` | false | Enable the map when the 2025 cabin is active |
| `/systems/moving-map/zoom` | 16 | Integer XYZ level, limited to 5–18 on the display |
| `/systems/moving-map/online` | true | Allow tile requests on cache misses |

## Data and rendering

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), tiles by [OpenStreetMap France](https://www.openstreetmap.fr/usage/). Enabling online display sends the visible tile coordinates, derived from the simulated car position, to the tile provider. Use this prototype for light interactive use. Keep downloads disabled during repeated tests. Missing tiles can leave gaps when coverage or connectivity is poor. The local cache lives in `$FG_HOME/cache/maps/ev-osmfr/` and has no automatic expiry in this prototype.

The 960 × 540 Canvas matches the cabin's `screen_16_9.png` texture. Nasal projects the vehicle onto the Web Mercator tile grid and moves the tile group at up to 25 Hz. Each grid has 12 reusable image slots. A second grid lets the current map stay visible until the requested zoom is ready. Dragging, route planning and turn instructions are outside this prototype.

## Frame timing

The optional [benchmark](benchmark.nas) starts the car, drives down BIKF runway 11 for 14 seconds and exits FlightGear. Use an isolated FG_HOME and warm the cache by displaying levels 16 and 17 along that runway before comparing runs. Use the same FlightGear binary, window size, scenery, time, view and rendering options for all runs.

Pass these options to FlightGear, setting the aircraft search path to the directory containing this checkout. Repeat with `off`, `follow` and `zoom` in both orders.

```sh
--aircraft=followme_e-tron --airport=BIKF --runway=11 \
--ignore-autosave --prop:/sim/startup/save-on-exit=false \
--geometry=1280x800 --start-date-gmt=2026:06:21:12:00:00 \
--disable-terrasync --disable-sound --disable-real-weather-fetch \
--disable-ai-models --disable-ai-traffic --disable-random-objects \
--disable-clouds --disable-clouds3d --disable-splash-screen --disable-hud \
--prop:/sim/rendering/random-vegetation=false \
--prop:/systems/moving-map/online=false --prop:/sim/map-test/mode=follow \
--prop:/nasal/mapbench/file=Aircraft/followme_e-tron/dev/map/benchmark.nas
```

Look for `MAPBENCH DONE` and check for Nasal errors. The script samples wall time between main-loop frame signals. It reports mean FPS, mean and percentile frame times, the reciprocal of the mean of the slowest 1% of frame intervals, and the number of frames with visible tiles still loading. The zoom run alternates levels 17 and 16 four times. Keep the simulator foregrounded and avoid other graphics workloads.

For a comparison within one simulator session, replace `benchmark.nas` with [paired.nas](paired.nas) in the command above. This test parks the vehicle at BIKF, keeps the camera fixed, and feeds only the map a simulated eastbound trace. It alternates the original screen and map in two balanced blocks, with a 1.6 s settling period and a 6 s sample per phase. Check all eight `MAPTEST phase` lines. Discard results if tiles are missing throughout, the simulator loses focus, or a `MAPTEST FAILED` line appears. Fully exit the test session before driving normally.
