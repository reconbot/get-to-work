# Debugging on a device

## Sending a report

In the iPhone app, tap **Home and work**, then **Debug**, then **Copy debug report**, and paste it with what you saw and when. It holds the app's state, its log, the last three crash logs, and the Watch's last report. It names your stations and trains, but no address or position.

- After a crash, open the app again first: iOS hands over the crash log at the next launch.
- The Watch sends its report when you leave the app there, or from **Debug** at the bottom of its list.
- **Share full crash logs** gives Apple's own JSON, with every thread. **Crash the app** tests that crash logs arrive.

iOS makes no crash log when it ends the app to free memory, and none is certain to come. The log then still says "the last run ended while on screen". The Watch has no MetricKit, so its crash logs are only in Xcode's Organizer or App Store Connect, under TestFlight.

## Reading one

Times in the log are UTC. A crash log's frames are offsets into the build, which that build's dSYMs turn into lines of code. The report's `appBuildVersion` is the number in the artifact's name, kept for 90 days on its run of the release workflow:

```bash
gh api 'repos/reconbot/get-to-work/actions/artifacts?per_page=100' --jq '.artifacts[] | select(.name | startswith("dsyms")) | "\(.id) \(.name)"'
gh api repos/reconbot/get-to-work/actions/artifacts/<id>/zip > dsyms.zip && unzip -q dsyms.zip -d dsyms
scripts/symbolicate.sh dsyms report.txt
```

Builds aren't interchangeable, even at the same commit: wrong dSYMs give wrong lines without an error.
