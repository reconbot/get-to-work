# Setting up the Mirror

Not needed yet: the first build has no server (ADR 0005). These steps put the Mirror in the personal AWS account when it's time. Everything is Terraform; you run the first stack once by hand, because it makes the state bucket and the roles CI signs in with.

In the personal account, with admin credentials in your shell and Terraform at the version in `infra/.terraform-version`:

```bash
aws sts get-caller-identity   # check it's the personal account
cd infra/bootstrap
terraform init
terraform apply
```

If the account already has the GitHub OIDC provider, the apply says `EntityAlreadyExists`; run it with `-var create_github_oidc_provider=false`.

Keep `infra/bootstrap/terraform.tfstate` somewhere safe. It's git-ignored, and it's the only record of what this stack made.

Add the three outputs as repository **variables**, under the same names: `TF_STATE_BUCKET`, `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`.

Then run the **Infra** workflow on `main` from the Actions tab. It creates the mirror. Read what the app needs from it:

```bash
cd ../mirror
npm --prefix ../lambdas ci && npm --prefix ../lambdas run build
terraform init -backend-config="bucket=<TF_STATE_BUCKET>"
terraform output mirror_host
terraform output -json client_keys
```

Check it. The first line should print 200 and the second 403:

```bash
curl -s -o /dev/null -w '%{http_code}\n' -H "x-client-key: <key>" https://<mirror_host>/realtime/mnr.pb
curl -s -o /dev/null -w '%{http_code}\n' https://<mirror_host>/realtime/mnr.pb
```

`static/gtfsmnr.zip` appears after the schedule Lambda's first run, at 01:45, 07:45, 13:45 or 19:45 New York time. To have it now: `aws lambda invoke --region us-east-1 --function-name gettowork-mirror-static /dev/stdout`.

Then point the apps at it: in `Shared/FeedStore.swift`, change `Feeds.mta` to `Feeds.mirror(host:clientKey:)`. The client key still needs a way into the build from a CI secret.
