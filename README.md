# hoppin — iOS app

The hoppin iPhone app: SwiftUI, iOS 18+, Swift 6 concurrency. Messages are
end-to-end encrypted and travel over the local network, a Bluetooth mesh, or
the relay in the `server` repo.

Part of the [hoppin](https://github.com/hoppin-app/hoppin) project; clone that
parent repo to get every part side by side.

## Build and run

Open `HopChat-1.xcodeproj` in Xcode 26 and run the `HopChat-1` scheme on an
iPhone simulator or device.

When a new person messages you, their chat offers **Save Contact**. They appear
in the People list and contact pickers only after you save them. Existing
contacts are unaffected.

Your profile name and photo are shared encrypted with contacts and with people
who message you directly, including new contacts.

## Push notifications

After phone verification, allow notifications when iOS asks. You can also
enable them in Settings > Notifications. A signed device build needs the Push
Notifications capability on its App ID and an Apple provisioning profile
containing `aps-environment`. Enable the capability in the Apple developer
account and refresh the profile in Xcode.

The relay must have an APNs authentication key for the same Apple team and an
`APNS_TOPIC` matching the app's bundle ID. For the local `gwind.hoppin` build,
use a separately configured development relay; changing the topic on a relay
used by other builds stops their notifications. Development profiles use the
APNs sandbox. The relay sends an alert when a message arrives; background
refresh alone cannot provide prompt delivery. Network outages, iOS settings,
Focus or Scheduled Summary, and APNs may still delay or suppress alerts, so
delivery within a fixed time cannot be guaranteed.

Voice messages can be recorded for up to 60 seconds in individual and group
chats. A recording indicator shows the elapsed time; after stopping, you can
send, discard or record again. Voice message bubbles
show their duration and playback progress. They use the same end-to-end
encryption as text and wait for Wi-Fi or
mobile data when direct delivery is unavailable. Recipients need a version of
hoppin that supports voice messages; older versions cannot receive them. The
relay can see delivery metadata such as sender, recipient, timing and size,
but cannot listen to the recording.

## Tests

```bash
# Unit + UI tests. The cross-language tests need the lib repo's fixtures:
# ../lib (parent checkout) or ./lib (as CI checks it out).
xcodebuild test -project HopChat-1.xcodeproj -scheme HopChat-1 \
  -destination 'platform=iOS Simulator,name=iPhone 17'

# Everything, against a real local server (from the parent checkout):
lib/run_tests.sh
```

## More

- Code map and conventions: [`HopChat-1/CLAUDE.md`](HopChat-1/CLAUDE.md)
- Protocol spec: `DESIGN_CONTRACT.md` in the `docs` repo
- App Store text, screenshots and compliance: `app-store/` in the `docs` repo
- Screenshots: `scripts/capture_screenshots.sh OUT` signs in to a local dev
  server on the simulator and saves the App Store set (`OUT/store`, light) and
  the website's (`OUT/web-light`, `OUT/web-dark`, Aurora background)
- Store screenshot frames: `swift scripts/make_store_shots.swift OUT/store`
  (writes `../docs/app-store/screenshots/store`); website shots:
  `python3 ../website/scripts/make-shots.py OUT`, then `make-glows.py`
