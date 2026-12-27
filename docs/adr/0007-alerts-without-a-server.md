# 7. Alerts without a server

**Status:** accepted. Not yet tried on a real ride.

With no server there are no pushes, so the iPhone times its own alerts, in two layers:

- **Scheduled ahead.** "Leave now", "last call" and "next stop" are local notifications, handed to iOS when you choose a Train and moved as the delay changes. They still come if iOS stops the app or there's no connection, at the last time we knew.
- **Followed live.** During a Ride the app keeps running behind the Lock Screen by using [background location](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates), reading the Realtime Feed and GPS. A posted Track needs this: nothing can schedule it.

The iPhone sends every alert and iOS [passes it to the Watch](https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding) when the iPhone is locked and the Watch is worn. If the Watch app sent its own, you'd get each one twice, so it does for only one: the last call. iOS shows an alert on the iPhone alone while you're using it, which is just when you lose track of time. The iPhone works the last call out and sends it to the Watch app, which hands it to watchOS. With the iPhone locked it may tap twice, and when watchOS is slow to wake the Watch app, a change such as you leaving can reach it too late.

Consequences:

- "While Using" location permission is enough for a Ride (reminders to leave need more, ADR 0011), but the app has to be on screen to start. A Train chosen on the Watch gets its scheduled alerts, and no Track alert until the iPhone app is opened.
- It costs battery and shows iOS's location indicator, from up to three hours before the Train until it arrives.
- `CLLocationUpdate.liveUpdates` [stops while you stand still](https://developer.apple.com/forums/thread/810433), as you do when waiting for a Track, so `RideFollower` uses `CLLocationManager` with automatic pausing off.
- It holds no `CLBackgroundActivitySession`. iOS [keeps one after the app ends](https://developer.apple.com/videos/play/wwdc2023/10180/), and on a phone the indicator outlasted the Ride. Updates started on screen with `allowsBackgroundLocationUpdates` keep the app running without it.
- The indicator can still outlast the Ride, and even the app, when following ends off screen or within a second of starting. iOS gives no way to ask, so `LocationMark` remembers how following last ended, and the next time the app is open it follows nothing for three seconds, which clears it.
- "Last call" comes only if you haven't left, two minutes before you'd miss the Train unless you change that. During a Ride, GPS withdraws it once you're 100 metres nearer the Station. For a reminder with no Ride yet, iOS says you've moved only after about 500 metres, so it can come when you've just left.
- Focus modes can silence alerts. Reminders to leave, and the last call, get through as Time Sensitive notifications, unless you turn that off. The entitlement for it goes into the archive with the App Group's (ADR 0001).
- The debug log's `alert` and `follow` lines say what was scheduled, and when iOS paused the app anyway.
