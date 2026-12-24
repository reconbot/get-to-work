# Get to Work

An iPhone and Apple Watch app for getting to work and back on Metro-North: the next trains, when to leave, and whether you need an umbrella.

It works with no connection. The whole Metro-North timetable is inside the app, so any two stations work offline, with one change if needed. It opens on trains from the station nearest you to Grand Central, or back again when you're there. Set your home and work addresses, pick one of the ways it suggests between them, and it counts the walks: when to leave, and when you'll be through the door. It says to take an umbrella when it's raining or will rain later that day, from the last forecast it fetched. It counts down the minutes until you have to leave for the next train, or for any other you tap. Follow the one you're taking to see the journey, on a map too. With a connection it adds live delays, tracks and cancellations; without one it works out how late you're running by GPS.

**Status:** first build, no server ([ADR 0005](docs/adr/0005-no-server-in-the-first-build.md)). For its owner's use only until the mirror is deployed ([ADR 0006](docs/adr/0006-read-the-mta-until-the-mirror-exists.md)). [docs/install.md](docs/install.md) says how to put it on a phone, and [docs/debugging.md](docs/debugging.md) how to report what goes wrong there. Needs iOS 18 or watchOS 11.

| Path | Contents |
| --- | --- |
| `App/`, `Watch/`, `Shared/` | The SwiftUI apps |
| `Packages/CommuteCore/` | Commute logic, a plain Swift package |
| `infra/lambdas/` | For later: TypeScript Lambdas that copy the MTA feeds to S3 |
| `infra/mirror/` | For later: Terraform for the bucket, CloudFront and the Lambdas |
| `infra/bootstrap/` | For later: Terraform run once by hand, for the state bucket and CI roles |
| `project.yml` | XcodeGen project spec; the `.xcodeproj` is generated |
| `scripts/` | Pack the timetable, take screenshots, read crash logs |
| `docs/adr/` | Decisions |

Train data comes from the MTA. The MTA doesn't endorse this app or guarantee the data. Forecasts come from the [National Weather Service](https://www.weather.gov/documentation/services-web-api).

The code is under the [MIT license](LICENSE).
