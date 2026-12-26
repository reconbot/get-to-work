# 9. A Journey outlives its Trains

**Status:** accepted, not built yet. Until it is, the code's `Journey` is what we now call a Plan, and its `Ride` never changes Trains.

A Journey is you getting somewhere, around a time or on demand, and home and work are the two that repeat. The Trains and where you start are flexible, so they belong to the Journey and not the other way round. A map app can plan the trip; this one also knows when the Trains leave, and reminds you when to.

The app grew the opposite way: you followed a Train, and "End journey" stopped following it. Nothing stood for "I'm going home", so after a missed or canceled Train it stayed on that one, reminders included.

When you can't make your Ride, **the app switches to the next one itself and sends an Alert** with the new Leave-by time. The alternatives were to suggest it and wait for a tap, or only to warn. Both leave the reminders on a Train you can't catch while the phone is in your pocket.

Consequences:

- It switches only when it knows: the Train is canceled or Out of reach, it left and you're not Aboard, or you can't make a change. In a tunnel, or with no position, it can't tell, and the Ride stays.
- Missing a change replaces only what's left of the Ride: you're still on the first Train.
- A Ride you picked yourself is replaced too, once you can't make it.
- Switching needs the app to be running, as a Track Alert does ([ADR 0007](0007-alerts-without-a-server.md)).
- A Journey can start before any Train is chosen, so it needs somewhere to go and perhaps a time, but not an Option.
- Looking at a Train, or meeting someone off one, isn't a Journey.
