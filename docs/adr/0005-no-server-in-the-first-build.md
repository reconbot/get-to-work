# 5. No server in the first build

**Status:** accepted, except that live data now comes straight from the MTA ([ADR 0006](0006-read-the-mta-until-the-mirror-exists.md))

The first build ships with the whole Schedule inside the app and has no server. The Mirror (ADR 0002) waits: its code stays in `infra/`, tested by CI, and nothing deploys it unless someone runs the Infra workflow by hand.

The MTA terms rule out the app reading the MTA's own servers, so with no Mirror there are no live delays, tracks or cancellations. The app says so on every screen, and shows only planned tracks.

- **A Schedule goes out of date.** It covers about five months, but the MTA revises it in between. Each build packs the current one, and the app says when its own runs out.
- **The packed file keeps only the columns the app uses**, which the terms allow ("an app that uses only some of the data"). Values are unchanged. This is our reading, not legal advice.
- **Delays come from GPS instead.** On a Ride, the app compares where the phone is with where the Schedule puts the Train. That works offline, but only while the app is open and above ground.
