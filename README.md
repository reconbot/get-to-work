# Get to Work

An iPhone and Apple Watch app for getting to work and back on Metro-North, the Long Island Rail Road, the subway, the city's MTA buses and Westchester's Bee-Line: the next trains, when to leave, and whether you need an umbrella.

It works with no connection. All four schedules are inside the app, so any two stations work offline, with changes if needed. For an address it looks at every station within half an hour's walk of both ends, and lists the trains that get you door to door soonest. It opens on trains from the station nearest you to Grand Central, or back again when you're there. Or search for a station, a place, an address or, if you allow it, one of your contacts to go to, start from somewhere else, and star the ones you want to keep. Give a starred one its days and a time to be there by, and the app reminds you to leave and opens on it when it's due. Set your home and work addresses and it counts the walks: when to leave, and when you'll be through the door. It says to take an umbrella when it's raining or will rain later that day, from the last forecast it fetched. It says when to leave, and counts down the minutes to the last moment you can and still make the next train, or any other you tap. On a journey it taps your wrist shortly before that moment if you haven't left. Open any train to see its journey, on a map too, and tap Go on the one you're taking: the app then opens on that journey, its map showing all that's left, or only the part you're at while the steps are open, with the other trains one tap away. With a connection it adds live delays, tracks and cancellations; without one it works out how late you're running by GPS.

Train data comes through our own copy of the MTA's and Westchester County's feeds, the Mirror ([ADR 0002](docs/adr/0002-mirror-the-mta-feeds.md)). That's our only server, and it's never sent your location, stations or addresses ([privacy policy](PRIVACY.md)). A copy built from this code without the Mirror's address and key reads theirs instead ([ADR 0006](docs/adr/0006-read-the-mta-until-the-mirror-exists.md)). [docs/install.md](docs/install.md) says how to put it on a phone, and [docs/debugging.md](docs/debugging.md) how to report what goes wrong there. Needs iOS 18 or watchOS 11.

| Path | Contents |
| --- | --- |
| `App/`, `Watch/`, `Shared/` | The SwiftUI apps |
| `Packages/CommuteCore/` | Commute logic, a plain Swift package |
| `project.yml` | XcodeGen project spec; the `.xcodeproj` is generated |
| `scripts/` | Pack the schedule, take screenshots, read crash logs |
| `docs/adr/` | Decisions |

Train data comes from the MTA, and Bee-Line data from Westchester County. Neither endorses this app, has any part in it, or guarantees the data. Forecasts come from the [National Weather Service](https://www.weather.gov/documentation/services-web-api).

The [privacy policy](PRIVACY.md) says what the app keeps and sends. The code is under the [MIT license](LICENSE).
