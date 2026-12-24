# 1. TestFlight on the paid Apple Developer Program

**Status:** accepted.

blinkengraphs-ios sideloads unsigned IPAs. This app needs push and Time Sensitive notifications, which only the paid program has, so releases go to TestFlight instead: release-please tags them from Conventional Commits, and CI attaches an unsigned archive to each. The owner signs and uploads that, so a release needs no Apple key here.

Nothing holds a signing certificate. The archive is unsigned, and the export signs it with Apple's [cloud-managed certificate](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/) through an App Store Connect API key. The alternative, fastlane match, stores a certificate and profiles to keep renewed.

Consequences:

- The API key has to be an Admin team key: developers report [lesser keys are refused](https://developer.apple.com/forums/thread/690676). Apple doesn't document it.
- An unsigned archive carries no entitlements, and the widget needs one: the App Group it shares with the app. So after archiving, `scripts/entitlements.sh` signs the archive ad hoc with its entitlements, for the export to copy into the real signature, and `entitlements.sh check` fails if the export lost them. `match` is the fallback.
