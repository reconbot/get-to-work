# 4. Offline first

**Status:** accepted

The app draws every screen from data on the device and refreshes in the background. It never shows a spinner in place of an answer, even with no connection: TrainTime does, despite having the data cached, and that is the failure this app exists to avoid.

So the phone holds the whole Schedule rather than asking a server for the next trains, the Watch keeps the ones the iPhone last gave it ([ADR 15](0015-the-watch-asks-the-iphone.md)), every answer carries its Freshness unless it's live, and tests cover the stale and offline states as well as the live one.
