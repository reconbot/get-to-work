# 2. Mirror the MTA feeds instead of reading them from the app

**Status:** accepted, and running since 2026-12-24. The first builds went without it ([ADR 0005](0005-no-server-in-the-first-build.md)), and one without its address and key still does ([ADR 0006](0006-read-the-mta-until-the-mirror-exists.md)).

The [MTA terms](https://www.mta.info/developers/terms-and-conditions) forbid an app that reads the MTA's servers directly, so the phone and Watch ask the Mirror, which fetches a Feed from the MTA when asked and keeps it briefly for everyone. This is the one server-side piece of an app meant to have none.

- **The Mirror holds no commute logic.** The terms also forbid modifying the data, so files pass through byte for byte and all filtering happens on the device. This is our reading, not legal advice.
- **Freshness uses the Feed's own timestamp.** The terms require showing the data's time once it lags by more than a minute.
- **All installs share one cached copy**, so the MTA's load doesn't grow with them. Realtime is kept for seconds and the Schedule for an hour.
