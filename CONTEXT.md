# Get to Work

Answers commute questions at a glance for someone riding Metro-North, the LIRR, the subway or a bus: which train, when to leave, and whether to take an umbrella.

## Language

### Trains

**Station**:
A place where one System's Trains stop. Grand Central is a Station of all three, so it's three Stations. Within the subway, platforms that share a name and a way to walk between them are one, and so are bus stops of one name a few steps apart. A bus stop is a Station too, but never the one an address goes by.
_Avoid_: Stop, for the place

**System**:
What has its own Schedule and Realtime Feed: Metro-North, the LIRR, the subway, the Bee-Line, which is Westchester's buses, or the city's MTA buses, whose Realtime Feed the app doesn't read.
_Avoid_: Agency, network, mode

**Trip**:
The pair of Stations, origin and destination, that an answer is about.
_Avoid_: Route, journey, commute

**Usual Trip**:
From home's Station to work's, or its reverse. Until you set them, work is Grand Central and home is the Stand-in.
_Avoid_: Default trip, default commute

**Last guess**:
Where the app takes you to be going when you've picked nothing and no Reminder is near: home from work or anywhere else, and to work from home between 4 and 10 AM. At home later in the day there's none, and the app asks, with the Departures below. When it can't tell where you are, it's work between 4 and 10 AM and home the rest of the day.
_Avoid_: Default destination

**Expected Trip**:
Where the app takes you to be going from some time on: what you picked, a Reminder's destination when it's near, or else the Last guess. The app works out the coming day's for the widget, which has no location of its own, and for the Watch. The widget and the Watch ask where to when it has none.
_Avoid_: Prediction, Sighting

**Stand-in**:
The Station taken for home's until you set home: the one nearest you, or the last you picked. At Grand Central the last one stays, as the way back. With none yet, the app asks for a Station.
_Avoid_: Default station, guessed home

**Pocket Schedule**:
What the Watch has in place of the Schedule: the Trains the iPhone gives it for the Trip on screen and the usual ones, over the next hours. Named after the folded timetable you'd carry.
_Avoid_: Cache, snapshot, slice

**Train**:
One scheduled run that serves a Trip, by rail or by bus. On screen one by bus is a "bus", and a tag in its line's color says which it is: "40 bus", "4 train" or "Train". GTFS calls this a "trip"; we don't.
_Avoid_: Trip, service, departure

**Call**:
One Train's stop at one Station, with its times. On screen it's a "stop": "3 stops left" counts Calls.
_Avoid_: Stop, in code

**Track**:
Where a Train leaves from at a Station. It's planned until the Realtime Feed posts one, and the two can differ.
_Avoid_: Platform, gate

**Option**:
One way to make a Trip at a given time: a Train, or up to four with changes between them.
_Avoid_: Itinerary, connection, result

**Leg**:
The part of an Option on one Train, from where you get on to where you get off. The Train itself may start before and go on after.
_Avoid_: Segment, Ride

**Outlook**:
An Option as it's expected to run: the Schedule, corrected by the Realtime Feed.
_Avoid_: Prediction, estimate

**Follow**:
To choose an Option as your Journey's Ride, which starts a Journey if you're not on one. It doesn't say you're on the Train: that's Aboard. On screen the button is "Go".
_Avoid_: Board, take, start

**Ride**:
The Option your Journey counts on right now, with how late it's running. Another takes its place when you Follow that one, or can't make this one.
_Avoid_: Active trip, journey

**Aboard**:
On the Ride's Train, going by where you are and how you're moving. You can Follow a Train without being Aboard: it may not have come yet, or you may have missed it. The app says "you" about a Train only when you're Aboard.
_Avoid_: Riding, on board

**Next step**:
The one thing to do next on your Journey, and when: leave, board, get off or walk, or pick another Train once yours is canceled. The Watch leads with it.
_Avoid_: Stage, status, progress

**Stretch**:
A part of a Journey that can fill the map: the Walk to the first Train, one Train, a change between two Stations, or the Walk at the end. While the steps are open it's the one you're at, or one you tap. Closed, the map shows all that's left.
_Avoid_: Stage, step, segment

**Nearby**:
The Option you seem to be on, going by where you are and how you're moving. It becomes the Ride once you Follow it.
_Avoid_: Detected train, suggestion

**Selected**:
The Option drawn large in the iPhone's list, with the minutes until you leave: the next Train until you tap another. Selecting follows nothing.
_Avoid_: Pinned, highlighted, chosen

**Departures**:
The next Trains at the Stations in Reach of where you'd start, by Station and which way they go, while there's nowhere to go yet. Tapping one asks where you're getting off, which becomes the destination.
_Avoid_: Nearby, which is a Train you're on; timetable

**Planning ahead**:
Listing Options from a day and time you pick, rather than from now.
_Avoid_: Search, future mode

### Door to door

**Place**:
An address you searched for or saved, and its own Station. One can be your home and one your work, whatever you call them.
_Avoid_: Location, address

**Reach**:
The Stations up to half an hour's walk from a Place, or from where you are. The Trains decide which of them to use, each time. A Station you picked as a Spot is the only one.
_Avoid_: Ways, nearby stations

**Spot**:
Anywhere you can pick to go to or start from: a Station or a Place. Until you pick, the app goes by your Routine, or else the Last guess. A star saves one, and you can give those you saved a name. On screen it's a "destination", or "From".
_Avoid_: Location, stop, favorite

**Recent**:
A Spot you picked lately and haven't saved. A Place is kept only as Apple's Place ID, and looked up again when it's shown.
_Avoid_: History

**Walk**:
The way on foot between a Place, or where you are, and a Station in its Reach. Measured by Apple Maps, or a guess from the distance until it is. From where you are it stays a guess.

**Journey**:
You getting somewhere, until you arrive or end it. You start one yourself, or your Routine starts it. Its Ride can change; the Journey stays the same. The iPhone and the Watch share it, and open on it. They share what you pick too, and the newest wins.
_Avoid_: Commute, trip

**Routine**:
All your Reminders. The app mentions the next Journey they call for, and takes it to be where you're going from two hours before you have to leave.
_Avoid_: Schedule, scheduled journey, commute

**Reminder**:
Tells you when to leave for a Spot you saved, to be there by a time you set: once, daily or weekly. It goes by the last Train that gets you there from where you are, never from where you might be. It can be for only when you're at one Spot. You can skip it for a day, and it comes again after. It's skipped when you're already where it would send you, and none come when the app wouldn't know that you'd moved.
_Avoid_: Visit, alert

**Notice**:
What a Reminder puts on your screen, when it's time to leave, some minutes before, or near the Last call.
_Avoid_: Notification, push

**Live Activity**:
A Journey as iOS keeps it in view with the app closed: on the Lock Screen, in the Dynamic Island and on the Watch. It counts down to the next step, from when you follow a Train or from 45 minutes before a Reminder has you leave, until you arrive.
_Avoid_: Widget, notification

**Plan**:
One Option door to door: the Walk to the Train, the Option, and the Walk at the other end. It says when to leave and when you'd arrive, whether or not you're on a Journey, and those two times lead each row of the lists.
_Avoid_: Journey, itinerary

**Minutes to spare**:
How long before a Train leaves you like to be at its Station. You set it once, for every Train.
_Avoid_: Buffer, margin, slack

**Leave-by time**:
When to walk out of the door for a Train: the Walk before it leaves, and your Minutes to spare. On screen it's "Leave", with the time.

**Last call**:
The last minute you can leave and still make the Train: the Walk before it leaves, with no Minutes to spare. The minutes on every screen count down to it.
_Avoid_: Deadline, last chance

**Go now**:
A Train before the next one, which you'd catch only by leaving now and giving up Minutes to spare. The widget shows one only when it gets you there sooner, in place of the next one.
_Avoid_: Previous train, earlier train

**Out of reach**:
A Train still to leave that you'd miss even by leaving now with no Minutes to spare. The lists put it with those gone, unless you're already on your way to the Station or picked it yourself.
_Avoid_: Missed, too late

**Alert**:
A tap on the wrist or a buzz of the phone during a Journey: leave now, the Last call if you haven't, a posted Track, your Station is next, or a different Ride.
_Avoid_: Notification, reminder, push

### Data

**Feed**:
A file of train data that the MTA publishes, or Westchester County for the Bee-Line. Each System has two kinds: the Schedule and the Realtime Feed.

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
