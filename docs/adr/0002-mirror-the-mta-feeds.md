# 2. Mirror the MTA feeds instead of reading them from the app

**Status:** accepted, deferred by [ADR 0005](0005-no-server-in-the-first-build.md); the first install reads the MTA directly ([ADR 0006](0006-read-the-mta-until-the-mirror-exists.md))

The [MTA terms](https://www.mta.info/developers/terms-and-conditions) forbid an app that reads the MTA's servers directly, so two Lambdas copy the Metro-North Feeds to S3 and CloudFront serves them to the phone and Watch. This is the one server-side piece of an app meant to have none.

- **The Mirror holds no commute logic.** The terms also forbid modifying the data, so files are stored byte for byte and all filtering happens on the device. This is our reading, not legal advice.
- **Freshness uses the Feed's own timestamp.** The terms require showing the data's time once it lags by more than a minute.
- **The Lambdas are TypeScript**, not Swift: with no logic to share with CommuteCore, the quicker toolchain wins.
- **Realtime is copied every 30 s.** Schedules fire at most once a minute, so one run copies twice and sleeps in between.
