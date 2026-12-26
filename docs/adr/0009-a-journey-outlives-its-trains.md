# 9. A Journey outlives its Trains

**Status:** accepted. The app switches Trains itself while it runs. Still to come: starting on a schedule, watching from the server, and Journeys over several Systems.

A Journey is you getting somewhere. You start one by hand, or it starts on a schedule, as going to work and going home do. The Trains and where you start are flexible, so they belong to the Journey and not the other way round. A map app can plan the trip; this one also knows when the Trains leave, and reminds you when to.

The app grew the opposite way: you followed a Train, and "End journey" stopped following it. Nothing stood for "I'm going home", so after a missed or canceled Train it stayed on that one, reminders included.

When you can't make your Ride, **the app switches to the next one itself and sends an Alert** with the new Leave-by time. The alternatives were to suggest it and wait for a tap, or only to warn. Both leave the reminders on a Train you can't catch while the phone is in your pocket.

It switches only when it knows: the Train is canceled or Out of reach, it left and you're not Aboard, or you can't make a change. In a tunnel, or with no position, it can't tell, and the Ride stays. A Ride you picked yourself is replaced too. A missed change replaces only what's left of the Ride, since you're still on the first Train.

The next Ride is the one that gets in first, of those that leave after the one you can't make and that you have time to walk to. You've missed a Train only if you're standing or walking near where it starts: further off, you may be on an earlier one, or meeting someone off yours. A second Train counts as missed only once the Realtime Feed has it, since it may wait for the first. A Train you chose too late to walk to stays until it leaves.

**Our server watches the Trains as well**, because iOS can stop the app. The two know different things:

- The server sees the Realtime Feed, so it can say that a Train is canceled, that it's too late for your change, or that a Track is posted.
- Only the phone knows where you are, so only a running app can tell that a Train left without you.
- The phone picks the next Ride whenever it can. A visible push can run a [notification service extension](https://developer.apple.com/documentation/usernotifications/modifying-content-in-newly-delivered-notifications), which can work it out from the Schedule on the device. A silent push won't do: Apple [doesn't guarantee delivery](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app), and advises no more than two or three an hour.

Consequences:

- A Journey can start before any Train is chosen, so it needs somewhere to go and perhaps a time, but not an Option.
- A scheduled Journey needs no server for its first reminder: the phone has the Schedule, so it can hand iOS "leave now" ahead of time. Delays then need the app or the server.
- The phone works alone with no connection (ADR 0004). The server only adds to it, and the phone's alerts stay as ADR 0007 has them.
- The server is told only what it uses. During a Journey that's the Trains to watch, their Stations and an address for Apple's pushes, deleted when the Journey ends. It keeps the days and times of scheduled Journeys. It's never sent your position or addresses. `PRIVACY.md` rules out even this today, so the policy changes first, or in the same PR.
- Pushes need an entitlement in the signed app (ADR 0001).
- Looking at a Train, or meeting someone off one, isn't a Journey.
- A Journey can cross Systems (ADR 0010), with a Walk between, and ends at a Place. Some legs are timed, so you can miss them and the Ride switches. Others, like a rush-hour 4 or 5, are frequent: missing one costs a few minutes, so allow for the wait and don't send an Alert.
