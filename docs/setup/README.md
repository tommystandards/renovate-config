# Set up the Renovate job

An org owner does this once, in the browser. The [hourly job](../../.github/workflows/run-renovate.yml) then keeps every
repository of `tommystandards` and `tjentic` current, a new one included.

1. Open [this filled-in form](https://github.com/organizations/tommystandards/settings/apps/new?name=tommystandards-renovate&url=https%3A%2F%2Fgithub.com%2Ftommystandards%2Frenovate-config&public=true&webhook_active=false&checks=read&contents=write&issues=write&pull_requests=write&statuses=write&vulnerability_alerts=read&workflows=write)
   and choose **Create GitHub App**. It sets the name, "Any account", no webhook and these repository permissions: read
   and write for Commit statuses, Contents, Issues, Pull requests and Workflows, and read-only for Checks and Dependabot
   alerts. Keep the name: the daily check looks for it.
2. On the app's page, copy the **Client ID**, then choose **Generate a private key**. A `.pem` file downloads.
3. Choose **Install App** on the left. Install it on `tommystandards`, then on `tjentic`, each with **All repositories**.
4. Open [a new environment](https://github.com/tommystandards/renovate-config/settings/environments/new) and name it
   `renovate`. Under **Deployment branches and tags** choose **Selected branches and tags** and add `main`. Add the secret
   `RENOVATE_PRIVATE_KEY`, holding the whole `.pem` file, and the variable `RENOVATE_CLIENT_ID`. Delete the file.
5. Suspend the hosted app, so two Renovates never push to the same branches: open **Renovate** in the installed apps of
   [tommystandards](https://github.com/organizations/tommystandards/settings/installations) and
   [tjentic](https://github.com/organizations/tjentic/settings/installations), and choose **Suspend**.

Then start a run, or wait for the next hour:

```sh
gh workflow run run-renovate.yml -R tommystandards/renovate-config
```

Check that the run is green. A dashboard the hosted app opened stays open, so it doesn't show that this app reaches a
repository. Each organization's `renovate-config` repository must hold `org-inherited-config.json`, as both do, or the run
fails for that organization. The file turns onboarding off and makes a repository's own config optional, so a new repository needs
no "Configure Renovate" pull request.

## When a run fails

GitHub emails whoever last changed the schedule. The log is public, so it shows only a failure to start, such as a
rejected key. The exit code in the run's error says
[which kind of error](https://docs.renovatebot.com/self-hosted-configuration/#exitcodeforerrors) a repository hit. To see which
repository and why, run the same thing on your own machine, where it changes nothing:

```sh
npm ci
LOG_LEVEL=info RENOVATE_TOKEN=$(gh auth token) RENOVATE_DRY_RUN=full RENOVATE_AUTODISCOVER=true \
  RENOVATE_AUTODISCOVER_FILTER='tommystandards/*' RENOVATE_INHERIT_CONFIG=true RENOVATE_IGNORE_PR_AUTHOR=true \
  npx renovate
```

To go back to the hosted app, run `gh workflow disable run-renovate.yml -R tommystandards/renovate-config`, close the pull
requests the job left open and delete their branches, then unsuspend the hosted app in both organizations. It opens them
again as its own.

## Check that it works

- Every repository the app covers has an open "Dependency Dashboard" issue. A repository without one is outside the
  app's repository selection, and none of its pins move: go back to step 3.
- `tommystandards/tommystandards` gets one pull request, "Update tommystandards publisher pins", whenever a publisher's default branch
  moves. GitHub merges it when the checks pass.
- Every pull request merges itself once its required checks pass: minor, patch, pin and pinDigest updates, digest and
  major updates, lock file maintenance and the pin pull request. One whose checks fail waits, and the daily check opens
  an issue here for it after a day. Each public repository needs "Allow auto-merge" turned on in its settings and a
  ruleset that requires at least one test besides `review`, which Renovate posts on its own updates. If an update whose checks pass stays
  open, look for a rule that asks for something else, such as an approving review, which GitHub waits for, or a required
  check that does not run on it. A release from outside the organization also waits three days, with no pull request yet: the update is listed as
  pending on the Dependency Dashboard until then. A repository whose pull requests run no checks, and whose rules require none, merges every update untested, since `review` is then its only status, so give it a test.

## A private repository

On the free plan a private repository has no auto-merge, so the next hourly run merges a passing update. It needs no
setup. The daily check cannot see private repositories, so it reports nothing about them.

## Check the repositories

The `renovate` workflow runs daily, on every change here and on demand. A change here is gated only on what the
change can affect: the preset and each repository's own Renovate config. The checks that depend on the state of
the organization, dashboard coverage, the installation and stuck pull requests, run on the daily schedule and on demand, so a repository
the app has not reached yet fails the daily run and does not block a pull request here. It fails, and names each
repository, when:

- a repository has no open "Dependency Dashboard" issue opened by Renovate. Renovate opens one in every
  repository it covers, so a missing one means the app cannot reach the repository, usually because it was
  installed on selected repositories. The fix is at
  <https://github.com/organizations/tommystandards/settings/installations>: choose **All repositories**;
- the app's installation is not on **All repositories**. This needs a token that can read the organization's
  installations. The workflow's own token cannot, so it skips this part and says so in its log; run the script with
  an owner's token to include it;
- a public repository does not allow auto-merge, or requires no test on its default branch;
- a Renovate pull request has been open more than a day. The check opens an issue in this repository for it, titled
  "Renovate pull request OWNER/REPO#N is stuck", naming the checks that hold it, and closes the issue once the pull
  request is closed or merged. The scheduled and manual runs need `issues: write`, which the workflow grants;
- a repository's own Renovate config extends anything but `github>tommystandards/renovate-config`, turns automerge on or off, turns the dashboard off, sets a release delay option, holds updates for approval (`dependencyDashboardApproval`, `prCreation`) or a limit (`prConcurrentLimit`, `prHourlyLimit`).

A repository gets two days after it is created before it must have a dashboard, because Renovate needs a run or
two to open it. Archived repositories and forks are left out, because Renovate does not process them. The workflow
cannot see private repositories, because it runs with this repository's token.

To run the whole check yourself, from a checkout of this repository, or to trigger the scheduled mode in GitHub:

```sh
GH_TOKEN=$(gh auth token) .github/scripts/check-renovate.sh
gh workflow run renovate.yml -R tommystandards/renovate-config
```

Set `CHECK_COVERAGE=false` to leave the organization checks out, as a pull request run does.
