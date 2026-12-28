# 12. The Watch shows what the iPhone works out

**Status:** accepted, untested on a wrist.

Only the iPhone knows your Reminders and hears that you've moved, so it works out your Routine and where you're likely going. The Watch is a remote control for it:

- **It keeps a copy**: your destinations, the Journeys of the next two days, the expected Trips, and the Trains for them ([ADR 15](0015-the-watch-asks-the-iphone.md)). It draws from that at once, says when the Reminders in it are from, and works with the iPhone out of reach.
- **What you tap shows at once and is then sent**: Follow, End, a Trip you turn round, a destination, and "Skip". Each carries its time, and the newest wins on both.
- **It still runs the same rules** (`CommuteState`) on its copy, so the list moves on with the iPhone out of reach. Where you're going from is the iPhone's answer.

Asking the iPhone for each screen, and keeping nothing, would show nothing underground or with the iPhone left at home (ADR 0004).

**You can pick a destination on the Watch and on the widget**, so neither ever needs the iPhone app opened to be of use. The app offers one of your destinations wherever it has no guess. The widget runs apart from the app, so its pick waits in the storage they share: the widget goes by it at once for as long as a pick lasts, and the app takes it over when it next runs. The Lock Screen's widgets have no room to ask, and show the Trains to your first destination.

An address you go to without saving it reaches the Watch as its Station, because WatchConnectivity keeps what it's given and `PRIVACY.md` says such an address isn't kept.
