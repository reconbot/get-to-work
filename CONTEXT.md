# Get to Work

Answers commute questions at a glance for a Metro-North rider: which train, when to leave, and what to wear.

## Language

### Trains

**Station**:
A Metro-North stop.
_Avoid_: Stop

**Trip**:
The pair of Stations, origin and destination, that an answer is about.
_Avoid_: Route, journey, commute

**Usual Trip**:
The Trip shown first: from home's Station to work's, or its reverse when you start nearer work. Until you set them, work is Grand Central and home is the Stand-in.
_Avoid_: Default trip, default commute

**Way**:
A pair of Stations, one near home and one near work, suggested from the two addresses. The one you pick makes the Usual Trip, and stays until you change it.
_Avoid_: Route, suggestion, commute

**Sighting**:
Which end of the Usual Trip you were last nearer to, and when. The widget starts from there for two hours, then goes by the time of day.
_Avoid_: Last location

**Stand-in**:
The Station taken for home's until you set home: the one nearest you, or the last you picked. At Grand Central the last one stays, as the way back. With none yet, the app asks for a Station.
_Avoid_: Default station, guessed home

**Train**:
One scheduled run that serves a Trip. GTFS calls this a "trip"; we don't.
_Avoid_: Trip, service, departure

**Option**:
One way to make a Trip at a given time: a Train, or two with a change.
_Avoid_: Itinerary, connection, result

**Outlook**:
An Option as it's expected to run: the Schedule, corrected by the Realtime Feed.
_Avoid_: Prediction, estimate

**Ride**:
The Option you're on, with how late it's running. The iPhone and the Watch share it.
_Avoid_: Active trip

**Aboard**:
On the Ride's Train, going by where you are and how you're moving. Following a Train doesn't mean you're Aboard: you may have missed it, or be meeting someone. Only then does the app say "you" about a Train.
_Avoid_: Riding, on board

**Next step**:
The one thing to do next on a Journey, and when: leave, board, get off or walk. The Watch leads with it.
_Avoid_: Stage, status, progress

**Nearby**:
The Option you seem to be on, going by where you are and how you're moving. It becomes the Ride once you choose it.
_Avoid_: Detected train, suggestion

**Selected**:
The Option drawn large in the iPhone's list, with the minutes until you leave: the next Train until you tap another. Selecting follows nothing.
_Avoid_: Pinned, highlighted, chosen

**Planning ahead**:
Listing Options from a day and time you pick, rather than from now.
_Avoid_: Search, future mode

### Door to door

**Place**:
Home or work: an address, and the Station you use for it.
_Avoid_: Location, address

**Walk**:
The way on foot between a Place and its Station. Measured by Apple Maps, or a guess from the distance until it is.

**Journey**:
Door to door: the Walk to the Train, the Option or Ride, and the Walk at the other end.
_Avoid_: Commute, trip

**Leave-by time**:
When to walk out of the door for a Train: the Walk before it leaves, and some minutes to spare.

**Go now**:
A Train before the next one, which you'd catch only by leaving now and giving up your minutes to spare. The widget shows one only when it gets you there sooner, in place of the minutes until you leave.
_Avoid_: Previous train, earlier train

**Out of reach**:
A Train still to leave that you'd miss even by leaving now with no minutes to spare. The lists put it with those gone, unless you're already on your way to the Station or picked it yourself.
_Avoid_: Missed, too late

**Alert**:
A tap on the wrist or a buzz of the phone during a Ride: leave now, a posted Track, or your Station is next.
_Avoid_: Notification, reminder, push

### Data

**Feed**:
A file of train data the MTA publishes. There are two: the Schedule and the Realtime Feed.

**Schedule**:
The Feed of every planned Train for the coming days.
_Avoid_: Timetable, static feed

**Realtime Feed**:
The Feed of current delays, tracks and cancellations.
_Avoid_: Live feed

**Mirror**:
Our unmodified copy of the Feeds, which the apps read in place of the MTA's servers.
_Avoid_: Backend, API, proxy

**Forecast**:
The weather hour by hour around a Station. The last one is kept, and says how old it is.
_Avoid_: Weather, conditions

**Report**:
Whether it was raining at the nearest weather station within the last hour or so. Only a Report lets the app say "raining now"; a Forecast says "likely".
_Avoid_: Observation, current conditions

**Umbrella**:
Whether to carry one: rain measured now, or a 40% chance of it in any hour left in the day, at either end of the Trip. Snow alone doesn't count. Without the need for one, the app says nothing.
_Avoid_: Weather verdict, rain alert

**Freshness**:
How current the data behind an answer is: live, a stated age, or Schedule only. Live goes without saying.
_Avoid_: Staleness, last updated

**Stalled**:
What the Realtime Feed is when you're online but its latest data is over five minutes old, or missing. The app warns you, which it doesn't in a dead spot: there the Freshness says enough.
_Avoid_: Stale, down, offline
