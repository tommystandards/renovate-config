# Design: the hourly Renovate job

**Status:** Proposed. **Requirements:** [requirements.md](requirements.md)

## High-level design

At 23 minutes past each hour, `run-renovate.yml` here runs the official Renovate image once for each organization. Each run
signs in as our own GitHub App with a one-hour token, finds every repository the app can reach, and applies the presets
that exist today. The hosted app is suspended first, so only one Renovate ever runs.

| Decision | Choice | Why, and what it gives up |
| --- | --- | --- |
| Credential | One GitHub App, owned by `tommystandards` and installed on both organizations. Its key is a secret only `main`'s jobs can read | A personal token acts as the owner and lasts months. GitHub's keyless sign-in stores no key, but it is in preview and needs a private app and a workflow in each organization. The app must be public to install on a second organization; the job asks for tokens only for these two |
| Permissions | Write: contents, pull requests, issues, commit statuses, workflows. Read: checks, Dependabot alerts | Renovate's documented list without administration, members and merge queues, which nothing here uses |
| Where it runs | This public repository: free. A private one would cost about $30 a month and, on the free plan, could not limit the key to `main` | The log is public, so it shows only a failure to start. A repository's problems are on its own Dependency Dashboard |
| Hosted app | Suspended, not removed | Unsuspending it is the rollback. Its open pull requests and dashboards are taken over |
| Our app's rights | No ruleset bypass, which the hosted app has | Its updates must pass every required check |

## Detail

- **Hosted settings were checked first.** Mend's free plan runs active repositories every four hours, one at a time in each
  organization. Only its paid plan is hourly, and no setting changes that.
- **How long a pin takes.** A public repository's pull request opens on the next run and GitHub merges it when its checks
  pass. A private one has no auto-merge on the free plan, so the run after that merges it. A pin reached through another
  pin takes one more round. GitHub can start a scheduled run late.
- **The circle** ([#35](https://github.com/tommystandards/renovate-config/issues/35)). plugin-template and its users move
  each other's pins, which an hourly run would repeat every hour, so plugin-template's own pins move only between 3 and 5 am,
  which gives them two runs a night in case GitHub drops one.
- **Pins that move back** ([#34](https://github.com/tommystandards/renovate-config/issues/34)). Each run starts with an
  empty cache, so it cannot read a head from an earlier run.
- **What shows a failure.** GitHub emails a failed scheduled run to whoever last changed its schedule. The run fails when a
  repository ends in an error. The daily check opens an issue for a pull request open more than a day. Nothing reports a
  schedule GitHub stops starting, or a repository that loses the app but keeps its old dashboard.

## Tests, order and rollback

1. Before merging: a dry run over every repository with these settings.
2. The owner does the [setup steps](../../docs/setup/README.md), suspending the hosted app last. Then this merges and one manual
   run starts.
3. Accept it when that run is green, merges a waiting private pull request, and the next publisher merge is pinned in time.
4. To roll back, follow [the setup guide](../../docs/setup/README.md#when-a-run-fails).

Not verified: a run on GitHub with the app's own token, which needs the setup. Read on 24 Dec 2026.
