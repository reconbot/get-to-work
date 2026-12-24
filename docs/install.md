# Installing

For the owner's devices only until the mirror is deployed: [ADR 0006](adr/0006-read-the-mta-until-the-mirror-exists.md) says why. In TestFlight, don't add other testers.

The timetable is built into the app. The iPhone downloads changes to it, when you open the app and now and then in the background, and sends the Watch the next 30 days. Once a copy is a week old, both apps say so.

## Without the paid Apple membership

A free Apple ID signs an app for 7 days at a time. After that it stops opening until you install or refresh it.

You need a Mac with Xcode. No built app is published here (ADR 0006).

```bash
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # then set your team
scripts/schedule.sh
xcodegen generate
open GetToWork.xcodeproj
```

## TestFlight

With a paid membership in the [Apple Developer Program](https://developer.apple.com/programs/):

1. In [Identifiers](https://developer.apple.com/account/resources/identifiers/list), register the App Group `group.net.rbrtr.gettowork`, then three explicit App IDs: `net.rbrtr.gettowork`, `net.rbrtr.gettowork.watchkitapp` and `net.rbrtr.gettowork.widget`. On the first and last, tick **App Groups**, click **Configure** and pick that group.
2. In [App Store Connect](https://appstoreconnect.apple.com/apps), add a new iOS app with bundle ID `net.rbrtr.gettowork`. Ours is named "Get Me To Work", since names are unique on the App Store; the phone still shows "Get to Work".
3. Under **Users and Access → Integrations → App Store Connect API**, create a **team** key with the **Admin** role (ADR 0001 says why). Download the `.p8`: Apple offers it once.
4. In the repository's **Settings → Environments**, create one named `publish`, limit its deployment branches to `main`, and add these to it:

| Name | Kind | Value |
| --- | --- | --- |
| `ASC_KEY_ID` | variable | the key's ID |
| `ASC_ISSUER_ID` | variable | the issuer ID above the key list |
| `ASC_KEY_P8` | secret | the whole `.p8` file, BEGIN and END lines included |
| `DEVELOPMENT_TEAM` | variable | the team ID, under [Membership details](https://developer.apple.com/account) |

Then run the **release** workflow on `main` from the Actions tab. It uploads a build to TestFlight without cutting a release.

## GitHub

Under **Settings → Actions → General → Workflow permissions**, tick **Allow GitHub Actions to create and approve pull requests**. release-please opens its release PRs with it.
