# 12. The Watch shows what the iPhone works out

**Status:** accepted, untested on a wrist.

Only the iPhone knows your Reminders and hears that you've moved, so it works out your Routine and where you're likely going. The Watch is a remote control for it:

- **It keeps a copy**: your destinations, the Journeys of the next two days, the expected Trips, and a Schedule. It draws from that at once, says when the Reminders in it are from, and works with the iPhone out of reach.
- **What you tap shows at once and is then sent**: Follow, End, a Trip you turn round, a destination, and "Skip". Each carries its time, and the newest wins on both.
- **It still runs the same rules** (`CommuteState`) on its copy, so with a position of its own it comes to the iPhone's answer. Without one it takes the iPhone's.

Asking the iPhone for each screen would keep one copy, but show nothing underground or with the iPhone left at home (ADR 0004).

An address you go to without saving it reaches the Watch as its Station, because WatchConnectivity keeps what it's given and `PRIVACY.md` says such an address isn't kept.
