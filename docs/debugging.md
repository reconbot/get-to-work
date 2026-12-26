# Debugging on a device

## Sending a report

In the iPhone app, tap **Home and work**, then **Debug**, then **Copy debug report**, and paste it with what you saw and when. It holds the app's state, its log and the widget's, the last three crash logs, and the Watch's last report. It names your stations and trains, but no address or position.

- After a crash, open the app again first: iOS hands over the crash log at the next launch.
- The Watch sends its report when you leave the app there, or from **Debug** at the bottom of its list.
- **Share full crash logs** gives Apple's own JSON, with every thread. **Crash the app** tests that crash logs arrive.

iOS makes no crash log when it ends the app to free memory, and none is certain to come. The log then still says "the last run ended while on screen". The Watch has no MetricKit, so its crash logs are only in Xcode's Organizer or App Store Connect, under TestFlight.

## Reading one

Times in the log are UTC. When iOS shows that location is in use and shouldn't, compare the time with the iPhone log's `follow` lines and the widget log's `location` lines.

A crash log's frames are offsets into the build, which that build's dSYMs turn into lines of code. The report's `appBuildVersion` is the build number. A release's archive has its dSYMs, and signing it doesn't change them:

```bash
curl -fL https://github.com/reconbot/get-to-work/releases/download/v<version>/GetToWork.xcarchive.tgz | tar -xz
scripts/symbolicate.sh GetToWork.xcarchive/dSYMs report.txt
```

Builds aren't interchangeable, even at the same commit: wrong dSYMs give wrong lines without an error.
