"""Start a FollowMe EV swap trial without altering the original FlightGear profile."""
import argparse
import json
import os
from pathlib import Path
from xml.etree import ElementTree as ET
import math

HERE=Path(__file__).resolve().parent
CAR=HERE.parents[1]

def discover():
    local=HERE/'scenery.local'
    chosen=os.environ.get('G318_SCENERY') or (local.read_text(encoding='utf-8').strip() if local.is_file() else '')
    if not chosen:
        raise SystemExit("把 G318Drive-WS2 地景的完整路径写进 dev/g318/scenery.local，或设置 G318_SCENERY。")
    scene=Path(chosen).expanduser().resolve()
    for path in ['Objects','Terrain','Models','Start/position.nas']:
        if not (scene/path).exists():
            raise SystemExit(f"{scene} 缺少 {path}。请确认磁盘已连接，并检查 dev/g318/scenery.local。")
    return scene

def origin(site,approach):
    if approach:
        return {k:site['approach'][k] for k in ['lon','lat','z','heading']}
    return {k:site[k] for k in ['lon','lat','z','heading']}

def main():
    p=argparse.ArgumentParser(description='FollowMe • 川藏换电试驾')
    p.add_argument('station',nargs='?',help='站点序号或代号')
    p.add_argument('--list',action='store_true')
    p.add_argument('--approach',action='store_true',help='从站前道路起步')
    p.add_argument('--rain',action='store_true',help='固定降雨')
    p.add_argument('--demo',action='store_true',help='独立演示配置，起步时设为 37% 电量')
    p.add_argument('--dry-run',action='store_true')
    args=p.parse_args()
    stations=json.loads((HERE/'Guide/starts.json').read_text())
    key=args.station
    if not key or args.list:
        print('FollowMe EV     川藏线换电试驾\n')
        for i,site in enumerate(stations,1):
            print(f"{i:2}    {site['title']}    {site['key']}")
        if args.list:return
        key=input("\n输入站点序号或代号，回车选择新都桥    ").strip() or "xinduqiao"
    site=next((v for n,v in enumerate(stations,1) if key in (str(n),v['key'])),None)
    if not site:raise SystemExit('站点不存在。使用 --list 查看完整清单。')
    if CAR.name!='followme_e-tron':raise SystemExit('车辆目录必须名为 followme_e-tron。')
    scene=discover()
    fgroot=Path(os.environ.get("FG_ROOT","/Applications/FGLTS/fgdata_2024_1")).expanduser()
    if not (fgroot/'defaults.xml').is_file():raise SystemExit('找不到 FG_ROOT 指定的数据目录。')
    app=next((str(Path(e).expanduser()) for e in [os.environ.get("FG_BIN"),Path.home()/'Applications/FlightGear-2024.1.8-M4.app/Contents/MacOS/FlightGear','/Applications/FlightGear.app/Contents/MacOS/FlightGear','/Applications/FlightGear.app/Contents/MacOS/fgfs'] if e and Path(e).expanduser().is_file()),None)
    if app is None:raise SystemExit("请通过 FG_BIN 指定 FlightGear 可执行文件。")
    point=origin(site,args.approach)
    home=Path(os.environ.get('G318_HOME',Path.home()/'Library/Caches/FlightGear/G318Drive')).expanduser().resolve()
    if args.demo:
        home=home/'SwapDemo'
    start=ET.Element("PropertyList")
    block=ET.SubElement(ET.SubElement(start,"nasal"),"g318_start")
    program=(HERE/'Guide/position.nas').read_text()
    for k,v in point.items():
        if not math.isfinite(v):raise ValueError(k)
        program=program.replace('START_'+k.upper(),str(v))
    if args.demo:
        program=program.replace('engine.startEngine(engine.engine_1);',
             'followme.cSource.setRemainingFraction(.37);\n        engine.startEngine(engine.engine_1);')
        print('独立试驾配置，初始电量 37%。')
    ET.SubElement(block,'script').text=program
    cfg=home/'g318-bay.xml'
    paths=[scene,Path(os.environ.get("FG_TERRAIN","/Volumes/FGTerraSync")).expanduser(),fgroot/'Scenery']
    cmd=[app,'--no-default-config','--fg-root='+str(fgroot),'--fg-aircraft='+str(CAR.parent),
         '--fg-scenery='+os.pathsep.join(str(d)for d in paths if d.is_dir()),'--aircraft=followme_e-tron-tyre',
         '--disable-terrasync','--disable-real-weather-fetch','--disable-ai-models','--disable-ai-traffic',
         '--enable-ignore-autosave','--disable-sentry','--prop:/sim/error-report/enabled=false',
         '--prop:/sim/rendering/scenery-path-suffix[1]/enabled=false',
         '--prop:/sim/rendering/scenery-path-suffix[2]/enabled=true',
         '--timeofday=noon','--visibility=12000','--vc=0','--in-air','--enable-freeze',
         '--lon='+str(point['lon']),'--lat='+str(point['lat']),'--heading='+str(point['heading']),
         '--altitude='+str((point['z']+.48)/.3048),'--config='+str(cfg)]
    if args.rain:
        cmd+=['--prop:/environment/weather-scenario=Manual input','--prop:/environment/params/metar-updates-environment=true',
              '--metar=ZUUU 270600Z 00000KT 6000 RA OVC030 19/17 Q1013 NOSIG']
    print(site['title'], '从接线出发' if args.approach else '从换电起始区出发',flush=True)
    if args.dry_run:
        print(json.dumps(cmd,ensure_ascii=False));return
    home.mkdir(parents=True,exist_ok=True)
    ET.ElementTree(start).write(cfg,encoding='UTF-8',xml_declaration=True)
    os.execve(app,cmd,dict(os.environ,FG_HOME=str(home)))

if __name__=='__main__':main()
