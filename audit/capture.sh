set -eu
brew install xcodegen
xcodegen generate
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=[d for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if "iPhone" in d["name"]]; d=next((d for d in ds if d["name"]=="iPhone 17 Pro Max"),ds[0]); print(d["udid"]);print(d["name"],file=sys.stderr)')
xcrun simctl boot "$device"
xcodebuild -quiet -project Waterline.xcodeproj -scheme Waterline -configuration Debug -destination "id=$device" -derivedDataPath /tmp/wlbuild CODE_SIGNING_ALLOWED=NO build
xcrun simctl bootstatus "$device" -b
app=com.epioneer.waterline
xcrun simctl install "$device" /tmp/wlbuild/Build/Products/Debug-iphonesimulator/Waterline.app
dir=$(xcrun simctl get_app_container "$device" "$app" data)
python3 - "$dir" <<'PY'
import json,sys,pathlib,datetime,uuid
p=pathlib.Path(sys.argv[1])/'Library/Application Support/Waterline/journal.json';p.parent.mkdir(parents=True,exist_ok=True)
u=str(uuid.uuid4());now=datetime.datetime.now().replace(hour=9,minute=41,second=0,microsecond=0)
p.write_text(json.dumps(dict(capacity=32,level=24,goal=64,fill=u,drinks=[dict(id=str(uuid.uuid4()),date=now.timestamp()-978307200,ounces=8,fill=u,version=1,uploaded=0)],sync=False,removed=[],setup=True)))
PY
python3 -m venv /tmp/wlpy
/tmp/wlpy/bin/pip -q install pillow
mkdir -p shots
for screen in today calendar settings; do
 for mode in reference light dark; do
  appearance=$mode
  if [ "$mode" = reference ]; then appearance=light; fi
  xcrun simctl ui "$device" appearance "$appearance"
  xcrun simctl launch --terminate-running-process "$device" "$app" "$mode" "$screen"
  for attempt in {1..15}; do
   sleep 2
   xcrun simctl io "$device" screenshot "shots/$screen-$mode.png"
   /tmp/wlpy/bin/python -c 'from PIL import Image;import sys; im=Image.open(sys.argv[1]).convert("RGB"); im.thumbnail((150,320)); pixels=list(im.crop((0,40,im.width,im.height-20)).getdata());sys.exit(sum(1 for r,g,b in pixels if g-r>12 and b-r>10)<500)' "shots/$screen-$mode.png" && break
   if [ "$attempt" = 15 ]; then exit 1; fi
  done
  sleep 2
  xcrun simctl io "$device" screenshot "shots/$screen-$mode.png"
 done
done
/tmp/wlpy/bin/python - <<'PY'
from PIL import Image,ImageDraw
import base64,io
for screen in ('today','calendar','settings'):
 out=Image.new('RGB',(990,755),'white')
 for i,mode in enumerate(('reference','light','dark')):
  im=Image.open(f'shots/{screen}-{mode}.png'); im.thumbnail((330,720));out.paste(im,(330*i,30));ImageDraw.Draw(out).text((330*i+8,7),mode,fill='black')
 out.save(f'shots/{screen}.jpg',quality=86)
PY
