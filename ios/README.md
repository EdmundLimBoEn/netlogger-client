# Netlogger Client for iPhone (unofficial)

Open `Netlogger.xcodeproj` in Xcode 27.1. The target requires iOS 26 or later. Select your development team to run on a phone. The project is checked in. To change targets or source membership, edit `project.yml` and run `xcodegen generate --spec ios/project.yml` from the repository root.

The shared Run scheme enables `-fixtures`. Disable it for live data. The app reads NetLogger directly over HTTPS. Devices on one home network probably share NetLogger’s limit. The phone persists its own request times and global 429 deadline, but cannot see traffic from other devices or the web server. A challenge stops requests for the session. Data stays in memory and the log, settings, favourites and seen message IDs persist locally.

The public API does not support checking in, sending chat, subscribing, monitoring or running a net. Turn notices use the latest foreground check-in list. They can miss a short turn. A stale or closed list cannot trigger a turn notice.

## Offline development

Pass `-fixtures` alone for the shared XML samples. Add one of `-loading`, `-empty`, `-offline`, `-stale`, `-limited`, `-captcha`, `-closed` or `-up` to exercise a state. Open the first net for the closed or up scenarios. Fixture mode uses a separate profile and contact file. It seeds K0EDL, who is next in the example roster. The samples cover one live roster and one past roster, reused for every net. `-once` disables repeat polling.

From the repository root:

```sh
swiftc -swift-version 6 ios/Core/*.swift ios/Tests/main.swift -o "$TMPDIR/netlogger-tests"
"$TMPDIR/netlogger-tests"
xcodebuild -project ios/Netlogger.xcodeproj -scheme Netlogger \
  -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO test
```

The core tests compare every synthetic XML response with the shared JSON, treating omitted optionals and JSON null as equivalent. The UI tests use `-fixtures -cleanSamples` to start each case with the sample profile and contacts, regardless of earlier edits. Neither command contacts NetLogger.

The walkthrough attaches screenshots to the test result. To export them, add `-resultBundlePath Walkthrough.xcresult` to the test command, then run `xcrun xcresulttool export attachments --path Walkthrough.xcresult --output-path captures`. The manifest maps each image to its screen name. The [checked-in screenshots](screenshots/) use synthetic data.

Share the log as `Contacts.adi` from the Log tab. The export uses UTC, UTF-8 and Unicode scalar counts for field lengths, so `José` is four characters rather than five bytes. Ambiguous frequencies stay in the local log and are omitted from `FREQ`. The station call and home grid come from Settings at export time.
