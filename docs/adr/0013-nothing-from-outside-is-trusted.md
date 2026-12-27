# 13. Nothing from outside is trusted

**Status:** accepted

Swift ends the app at an index past the end of a list, or a number too big for an `Int`. A bad answer from a server does that once. A bad one that's *saved* does it at every launch, until you delete the app. So what comes from outside is checked once, where it's read, and the rest of the code relies on it:

- **Outside** is a server's answer, a saved file, a message from the other device, a position, and Apple Maps' results. A file the app wrote itself counts, since an older version may have written it.
- **What can't be used is refused whole**: a Schedule with one bad row is dropped and the last good one stays, and a Ride with no Trains is no Ride. The exceptions are lists of yours, destinations and Reminders, which lose only the bad item.
- **What's only out of range is brought into it**, such as a Reminder's time of day.
- An answer longer than any real one is given up on, since iOS ends an app that runs out of memory.

Checking at each use instead would need no rule about where data comes from, but there are hundreds of uses and a new one is easy to miss.

`scripts/fuzz.sh` tests this. It feeds damaged data to each way in, then draws what the screens would. It covers CommuteCore only, as SwiftUI doesn't run on Linux.
