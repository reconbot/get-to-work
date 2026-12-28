# 15. The Watch asks the iPhone

**Status:** accepted, untested on a wrist.

The Watch had a Schedule of its own: one in its build, and a month at a time from the iPhone, without the city's buses because they'd double its memory. So the two could disagree, and a Trip by bus had no answer on the wrist.

Now the Watch has no Schedule. It asks the iPhone, which wakes for a [message from the Watch](https://developer.apple.com/documentation/watchconnectivity/wcsession/sendmessage(_:replyhandler:errorhandler:)), and is given a **Pocket Schedule**: the Trains the iPhone would list for the Trip on screen, and for where you usually go. It's about 25 KB, where a message may be 64.

- **It's a small Schedule, not a list of answers**, so `CommuteState` runs on it unchanged. Minutes pass, a Train is late or canceled, you turn the Trip round, and the Watch works out what's next with the iPhone out of reach. On the full timetables of December 2026, 123 of 128 lists came out the same as the iPhone's over two and a half hours. In the others the Watch also listed a bus or two that the iPhone had passed over for a slightly better one.
- **It reaches about four hours ahead**, the length of a long search, or to the end of tomorrow for a Trip within one railroad.
- **The iPhone decides where you start from**, since the Stations in a Pocket Schedule aren't all those around you. The Watch sends its position with the question, for an iPhone that hasn't looked lately.
- **It asks** when its app opens, every five minutes while it's on screen, and when you pick, follow or turn something round. The iPhone also sends one unasked when where you're expected to go changes.
- **The Watch still fetches live times itself**, from the Mirror, over whatever connection it has.

A Trip you pick on the Watch with the iPhone out of reach shows no Trains, unless it's one of your usual ones, and says why. That's what was given up for one Schedule, in one place.

A Debug build of the Watch app keeps a Schedule for the screenshots, which have no iPhone to ask. A Release build leaves it out.
