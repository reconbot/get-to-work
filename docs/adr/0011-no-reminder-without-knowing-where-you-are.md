# 11. No reminder without knowing where you are

**Status:** accepted. Not yet tried on a device.

When to leave depends on where you are. The first reminders guessed that: you'd set out from the day's last destination, or from home. On a day worked at home, the reminder for an evening class came as if you were at work, which is too late.

So a reminder is sent only when the app would know that you'd moved. That takes ["Always" location](https://developer.apple.com/documentation/corelocation/cllocationmanager/requestalwaysauthorization()), which you're asked for when you want one, and precise location. iOS then [starts the app after a move of 500 meters or more](https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges()), and the app works out the coming week again from there. Without it there are no reminders, and the app says what to change.

We also thought of having you say where you'd set out from. That's still a guess, and it was hard to understand. A Reminder can be for only when you're at some place, which guesses nothing: anywhere else, it doesn't come. A server can't help: only the iPhone knows where it is.

Consequences:

- The week's reminders are all from where you are now. At home there's none to go home, until you've been out.
- A move shorter than 500 meters goes unnoticed, and iOS tells of one at most every five minutes.
- It says nothing when the app can't tell, such as too far from a Station to walk there.
- Background App Refresh has to be on. Apple's documentation has said iOS doesn't start the app for a move without it, and [developers disagree](https://developer.apple.com/forums/thread/652985) on whether that's still so.
- The position is kept in memory only. iOS says where you are each time it starts the app.
- The debug log's `location` and `routine` lines say when you moved and what was worked out.

The widget goes by the app too. It used to ask for a position of its own, which iOS seldom gave. Now the app works out where you'd be going over the next day and a half, whenever it learns where you are, and the widget shows that. When the app wouldn't know that you'd moved, where it last saw you counts for two hours, and after that the time of day decides.
