# 14. The Live Activity starts from the iPhone app

**Status:** accepted. Not yet tried on a device.

A Live Activity shows your Journey on the Lock Screen, in the Dynamic Island and, with no Watch widget, [at the top of the Watch's Smart Stack](https://developer.apple.com/design/human-interface-guidelines/live-activities). iOS lets an app start one only while it's on screen, or from a server's push, and we have no server that knows your Journey (ADR 0005).

- **A Train you follow** gets one at once if it leaves within three hours.
- **A Reminder's Journey** gets one 45 minutes before you have to leave. From iOS 26 the app hands the next two to iOS [ahead of time](https://developer.apple.com/documentation/activitykit/activity/request(attributes:content:pushtype:style:alertconfiguration:start:)), and iOS shows them with the app closed. Before iOS 26 the app has to be open then.
- **It's kept right in the background** while you follow a Train, and when iOS wakes the app because you've moved.

Consequences:

- A Reminder goes by where you are (ADR 0011), so the way home can be handed over only once the app has been open at work. Until then the Reminder's Notice is all you get. Moving wakes the app, but iOS refuses a start from there. A push from a server, or a widget on the Watch, would close this gap.
- iOS sounds an alert when one handed over ahead starts, and gives no way to turn that off in the app.
- With the app closed, iOS draws it again only once, when it goes stale. So it holds two steps, the one now and the next, and is due to go stale between them. The countdown is iOS's own timer.
- iOS limits updates to the Watch, so a check that finds the same delay counts as news only every five minutes.
- One you swipe away stays away for that Journey.
