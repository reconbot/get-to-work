# Installing

The schedule is built into the app. The iPhone downloads changes to it, when you open the app and now and then in the background, and gives the Watch the next hours of the trips you take. Once a copy is a week old, both apps say so.

## Without the paid Apple membership

A free Apple ID signs an app for 7 days at a time. After that it stops opening until you install or refresh it.

You need a Mac with Xcode 27.

```bash
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your team
scripts/schedule.sh
xcodegen generate
open GetToWork.xcodeproj
```

## TestFlight

With a paid membership in the [Apple Developer Program](https://developer.apple.com/programs/):

1. In [Identifiers](https://developer.apple.com/account/resources/identifiers/list), register the App Group `group.net.rbrtr.gettowork`, then three explicit App IDs: `net.rbrtr.gettowork`, `net.rbrtr.gettowork.watchkitapp` and `net.rbrtr.gettowork.widget`. On the first and last, tick **App Groups**, click **Configure** and pick that group. On the first, tick **Time Sensitive Notifications** too.
2. In [App Store Connect](https://appstoreconnect.apple.com/apps), add a new iOS app with bundle ID `net.rbrtr.gettowork`. Ours is named "Get Me To Work", since names are unique on the App Store; the phone still shows "Get to Work".
3. Under **Users and Access → Integrations → App Store Connect API**, create a **team** key with the **Admin** role (ADR 0001 says why). Download the `.p8`: Apple offers it once.

This repo has no Apple key, and its CI uploads nothing. To put your own build on TestFlight, use your own bundle IDs and App Group and make an unsigned archive with `bundle exec fastlane archive`. Give it a build number App Store Connect hasn't seen, sign it with `xcodebuild -exportArchive` and the key, then run `scripts/entitlements.sh check` on the IPA before uploading it.

## GitHub

Under **Settings → Actions → General → Workflow permissions**, tick **Allow GitHub Actions to create and approve pull requests**. release-please opens its release PRs with it.
