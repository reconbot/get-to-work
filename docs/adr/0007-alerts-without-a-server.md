# 7. Alerts without a server

**Status:** accepted. Not yet tried on a real ride.

With no server there are no pushes, so the iPhone times its own alerts, in two layers:

- **Scheduled ahead.** "Leave now" and "next stop" are local notifications, handed to iOS when you choose a Train and moved as the delay changes. They still come if iOS stops the app or there's no connection, at the last time we knew.
- **Followed live.** During a Ride the app keeps running behind the Lock Screen by using [background location](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates), reading the Realtime Feed and GPS. A posted Track needs this: nothing can schedule it.

The iPhone sends every alert and iOS [passes it to the Watch](https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding) when the iPhone is locked and the Watch is worn. If the Watch app sent its own, you'd get each one twice.

Consequences:

- "While Using" location permission is enough for a Ride (reminders to leave need more, ADR 0011), but the app has to be on screen to start. A Train chosen on the Watch gets its scheduled alerts, and no Track alert until the iPhone app is opened.
- It costs battery and shows iOS's location indicator, from up to three hours before the Train until it arrives.
- `CLLocationUpdate.liveUpdates` [stops while you stand still](https://developer.apple.com/forums/thread/810433), as you do when waiting for a Track, so `RideFollower` uses `CLLocationManager` with automatic pausing off.
- It holds no `CLBackgroundActivitySession`. iOS [keeps one after the app ends](https://developer.apple.com/videos/play/wwdc2023/10180/), and on a phone the indicator outlasted the Ride. Updates started on screen with `allowsBackgroundLocationUpdates` keep the app running without it.
- The indicator can still outlast the Ride, and even the app, when following ends off screen or within a second of starting. iOS gives no way to ask, so `LocationMark` remembers how following last ended, and the next time the app is open it follows nothing for three seconds, which clears it.
- Focus modes can silence alerts. Reminders to leave get through as Time Sensitive notifications, unless you turn that off. The entitlement for it goes into the archive with the App Group's (ADR 0001).
- The debug log's `alert` and `follow` lines say what was scheduled, and when iOS paused the app anyway.
