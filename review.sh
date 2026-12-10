set -euo pipefail
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen
cp ReviewTests/Waterline.storekit /tmp/Waterline.storekit
git fetch --depth=1 origin 5f79fe5abf6d7073a6662bb104d55baee9897cd4
git checkout FETCH_HEAD -- Waterline project.yml
cp /tmp/Waterline.storekit Waterline/
python3 - <<'PY'
from pathlib import Path
p=Path('Waterline/Waterline.swift')
s=p.read_text()
anchor='struct Home: View {'
assert anchor in s
s='import StoreKitTest\n'+s.replace(anchor,anchor+'''
    @State private var captureSession: SKTestSession?
''')
anchor='}.font(.system(size:16)).background(page)'
assert anchor in s
s=s.replace(anchor,'''}
        .task {
            do {
                let session = try SKTestSession(configurationFileNamed: "Waterline")
                session.clearTransactions()
                captureSession = session
                store.offerRequested = true
            } catch { print("Capture setup failed: ", error) }
        }.font(.system(size:16)).background(page)''',1)
p.write_text(s)
PY
xcodegen generate
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if d["name"]=="iPhone 17 Pro Max"))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b
xcodebuild -quiet -scheme Waterline -configuration Debug -destination "id=$device" -derivedDataPath /tmp/wl-derived CODE_SIGNING_ALLOWED=NO build
xcrun simctl install "$device" /tmp/wl-derived/Build/Products/Debug-iphonesimulator/Waterline.app
xcrun simctl status_bar "$device" override --time '9:41'
xcrun simctl launch "$device" com.epioneer.waterline
sleep 12
mkdir -p shots
xcrun simctl io "$device" screenshot shots/Waterline-Monthly.png
