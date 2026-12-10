set -eu
brew install xcodegen
mkdir -p ReviewTests
cat >> project.yml <<'YAML'
  ReviewTests:
    type: bundle.ui-testing
    platform: iOS
    deploymentTarget: "17.0"
    sources: [ReviewTests]
    dependencies:
      - target: Waterline
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.epioneer.waterline.reviewtests
        GENERATE_INFOPLIST_FILE: YES
schemes:
  Waterline:
    build:
      targets:
        Waterline: all
    test:
      targets: [ReviewTests]
YAML
cat > ReviewTests/OfferTests.swift <<'SWIFT'
import XCTest
import StoreKitTest
final class OfferTests:XCTestCase {
    func testFirstDrinkOffer() throws {
        let session=try SKTestSession(contentsOf:Bundle(for:Self.self).url(forResource:"Waterline",withExtension:"storekit")!)
        session.disableDialogs=true
        let app=XCUIApplication()
        app.launch()
        let bottle=app.textFields.firstMatch
        XCTAssertTrue(bottle.waitForExistence(timeout:10))
        bottle.tap();bottle.typeText("32")
        app.buttons["Save full bottle"].tap()
        let target=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@", "Bottle, 32")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout:10))
        target.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.65)).tap()
        app.buttons["Save drink"].tap()
        XCTAssertTrue(app.staticTexts["Keep logging with Waterline"].waitForExistence(timeout:15))
        sleep(4)
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Waterline Subscription";shot.lifetime = .keepAlways;add(shot)
        app.buttons["Not now"].tap()
        app.buttons["Take a bottle photo"].tap()
        XCTAssertTrue(app.staticTexts["Keep logging with Waterline"].waitForExistence(timeout:5))
    }
}
SWIFT
xcodegen generate
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys;print(next(d["udid"] for k,v in json.load(sys.stdin)["devices"].items() if "iOS" in k for d in v if d["name"]=="iPhone 17 Pro Max"))')
xcodebuild -quiet test -scheme Waterline -destination "id=$device" -parallel-testing-enabled NO -resultBundlePath /tmp/review.xcresult CODE_SIGNING_ALLOWED=NO
mkdir -p shots
xcrun xcresulttool export attachments --path /tmp/review.xcresult --output-path shots
