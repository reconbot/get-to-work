# 3. A static client key on the Mirror

**Status:** accepted, deferred by [ADR 0005](0005-no-server-in-the-first-build.md)

The Mirror is public, and a CloudFront Function refuses requests without a client key that ships in the app. Anyone who unpacks the app can read the key; it stops casual scraping, which is all we need while the data is public anyway.

App Attest would prove a genuine app, but widgets, the simulator and CI can't attest, and it needs a token-issuing Lambda. We add it only if abuse shows up.

Several keys can be valid at once, so a rotation overlaps the app release that carries the new one: add an ID to `client_key_ids` in `infra/mirror/variables.tf`, ship a release with its key, then remove the old ID.
