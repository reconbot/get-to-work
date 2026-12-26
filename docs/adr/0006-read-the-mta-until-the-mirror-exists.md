# 6. Read the MTA's feeds directly until the Mirror exists

**Status:** the Mirror has run since 2026-12-24 ([ADR 0002](0002-mirror-the-mta-feeds.md)), so reading the MTA directly is now only for a build without its address and key. How the data is read, matched and refreshed, below, holds for both.

The app fetches the Realtime Feeds from the MTA's own addresses, through `Feeds`, which also knows the Mirror's. Both serve the same bytes, so a build given `MIRROR_HOST` and `MIRROR_CLIENT_KEY` (`Config/Base.xcconfig`) reads the Mirror, and one without them reads the MTA. Only the Mirror has a packed Schedule (ADR 0010), so without it the app keeps the one it was built with, and says so once that's a week old.

**This goes against our reading of the [MTA terms](https://www.mta.info/developers/terms-and-conditions)** (ADR 0002). Item 1 says the "MTA prohibits the development of an app that would make the data available to others directly from MTA's server(s)". The owner accepted that for the short time until the Mirror takes over. At first this ADR also held back testers and built apps until then; since 2026-12-24 it doesn't.

Requests are plain ones: they don't disguise what they are.

- **Realtime** is fetched every 30 s while the app is on screen. The last copy is kept with its own timestamp, still used for an hour, and always shown with its age. When the phone is online but the newest timestamp is over five minutes old, the app warns that the Feed has stalled. If the server gives no answer at all, the app checks that it can reach the National Weather Service and then asks again, so a tunnel sets off no warning. It goes by the timestamp, so it works the same whoever serves the Feed.
- **Trains are matched by number and scheduled time**, because the two Feeds' trip IDs differ. On 2026-12-23 every one of 4,537 stops in two snapshots matched to the second.
- **A track is "planned" until the Realtime Feed posts one.** At Grand Central they often differ.
- **The iPhone also refreshes its Schedule**, at most every six hours, and sends the Watch a smaller one. Its age is the Mirror's `Last-Modified`, which is renewed each time the Mirror checks with the MTA.
