# 10. One Schedule over three Systems

**Status:** accepted.

A Journey can take the subway to a Metro-North Train, so the LIRR's and the subway's Schedules join Metro-North's in a single packed file, which the phone holds whole (ADR 0004).

**Trains share Patterns.** A Pattern is a list of Stations with the times between them, and a Train is a Pattern and a time to set out. One row per call, as before, would be over 2 million rows for the subway. With Patterns, all three Systems take 4.7 MB, or 0.7 MB compressed, against 23 MB of zips from the MTA (December 2026).

**The subway's Schedule is the [supplemented one](https://www.mta.info/developers)**, which includes planned work for the next 7 days. The regular one leaves that out.

**Station IDs carry their System**, as in `lirr:1`, because the MTA numbers each System alone: 64 of the LIRR's IDs are also Metro-North's. Metro-North's own stay bare, because phones have saved them that way.

**It covers only the days all of its railroads and the subway do.** An answer that silently left out the LIRR would be wrong, not partial. Buses don't count: a county's or a borough's timetable can end weeks sooner, and would cut the railroads short. After a bus company's last day the app says that its buses are missing, to anyone near one of its stops.

**The Bee-Line is a System like the subway** (December 2026). Its times come from [Westchester County](https://planning.westchestercountyny.gov/transportation-planning/gfts-developers-transit-api), whose terms allow only helping people ride it, and none of its logos. It makes the file 2.1 MB bigger, or 0.4 MB compressed.

- Its live times go by trip ID, less the ending that says which day's timetable it is. On 2026-12-27 the Feed had changed that ending on all 57 buses, and without it all 984 of their calls matched the timetable. That Sunday was also the one day whose timetable the county's calendar had wrong, so such a day shows the wrong buses, with no live times.
- Its lines are named "6 bus", because the subway has a 6.
- The two sides of a street are one Station, when they share a name and are within 150 metres. The timetable has no other link between stops, so any others that near are a change, with a guess at the Walk.
- A stop counts in a Reach only for a line that no nearer stop has. The nearest five are often all of one line.
- An address never goes by a bus stop, since one is nearly always nearer than the railroad. The Reach has them, so a bus to the train turns up when it saves enough.

**The city's buses are one System, with scheduled times only** (December 2026). They come as six Schedules, for the boroughs and the MTA Bus Company, which share stops and lines. The MTA gives their live times only to an account with a key, so each says "scheduled" beside its time, even where the Train before it is live.

- They bring 9,653 Stations and 230,000 Trains, and end weeks before the railroads' Schedules do.
- Their trip IDs are left out: they'd take more room than all the rest, and only a Realtime Feed needs them. A bus goes by its line and when it sets out.
- Patterns that call at the same Stations in the same order share that order in the packed file, and times are steps from call to call. The whole file is 12 MB, or 2.9 MB compressed, where every call in full would make it 26 MB.
- The widget goes without them, since they double the memory the Schedule takes. It still gets the lines at your own stops. A long search between two Stations picked at random took 0.3 seconds on average on a Linux server, and up to 1. It tries each minute once, and only the Trains that could still take you.

**Changes between Stations are in the packed file.** The MTA times them within the subway. Between Systems it doesn't, so Stations up to 450 metres apart, with none of the city's rivers between them, get a guess from the distance, and never less than 5 minutes: 5 from Metro-North to the 4 at Grand Central, and over 8 from the LIRR.

**A Station you pick stands for those you could change to from it**, on a Trip that needs the long search. Otherwise a Trip from Metro-North's Grand Central to the East Side rode to 125 St for the 4, which stops downstairs.

**A Trip that uses the subway, or two Systems, has a search of its own** in `Connections.swift`, with up to four Trains. Within one railroad the older search stays, since one change is enough there.

**The LIRR's and the subway's Realtime Feeds are matched to the Schedule**, Train by Train, in `RealtimeMatching.swift`. Metro-North's can be read alone, since it gives each call's time and delay. The subway gives only the new time, and the LIRR gives no times for a Train it cancels. A Train that isn't in the Schedule, such as an extra, is left out.

**The app fetches only the live Feeds it needs**: those with the Trains on screen and the ones you follow. Together they're as old as the oldest of them.

**The long search covers three hours, not two days,** and its answer is kept for up to an hour. Between two Stations it takes up to half a second, so the apps run it off the main actor and show the last answer until it's done.

**One long search covers every Station in Reach of both ends.** Searching pair by pair took up to 3.4 seconds on a Linux server, and all of them at once up to 1.5. Within one railroad the Trip's own Trains are listed at once, for two days, and the search only adds a Train from another Station that saves 10 minutes or more door to door.

**The widget has a Schedule of its own**: the coming week, and only the lines on the Trips the app expects you to make. iOS is reported to end a widget at about 30 MB, and reading the whole file takes about 12 MB and briefly 19. The Watch has [no Schedule at all](0015-the-watch-asks-the-iphone.md).

Consequences:

- The Nearby Train is found only on Trips within one railroad. For the rest it would take a long search every minute.
- The next subway Train on the same line isn't announced when you miss one, unless you'd get in 10 minutes later or more.

- The Schedules in the build are compressed, by `scripts/schedule.sh`, which takes over 13 MB off the installed app. LZFSE rather than LZMA, though its files are about 1.5 MB bigger in all: on a Mac, unpacking the widget's took 4 ms against 34, and reading it peaked at 27 MB, as it did uncompressed, against 32.
- A packed file from an earlier version can't be read. The apps fall back to the one in their build.
- A subway Train has no number. It goes by the end of its trip ID, which is how the Realtime Feed names it. Some Trains there carry a shorter form.
