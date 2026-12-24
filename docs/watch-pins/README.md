# Watch a repository's pins

The hosted Renovate app runs a repository on its own events and otherwise when Mend gets to it, which can be hours
later. A publisher's merge is not an event in the repository that pins it. The
[pin watcher](../../.github/workflows/watch-pins.yml) closes that gap: on a schedule, each repository looks at its own
pins and asks Renovate to run when one waits.

## Add the watcher

Add `.github/workflows/watch-pins.yml` to every repository that pins `tommystandards` or `tjentic` content:

```yaml
name: Watch Pins

on:
  schedule:
    - cron: '7,37 * * * *'
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: ${{ github.workflow }}
  cancel-in-progress: false

jobs:
  watch:
    name: Watch pins
    permissions:
      contents: read # the pins
      issues: write # the dashboard's checkbox
      pull-requests: read # a pull request that passes and has not merged
    uses: tommystandards/renovate-config/.github/workflows/watch-pins.yml@<commit SHA>
```

Write the commit with no comment after it: Renovate's preset then moves it like any other pin.

It needs the Renovate app on the repository and Renovate's open issue titled `Dependency Dashboard`, with its box to run
again. GitHub starts a schedule only once the file is on the default branch, and can start a run late or drop one when it
is busy. It turns a public repository's schedules off after 60 days without activity.

### A private repository

On the free plan a private repository has no auto-merge, so a passing update waits for Renovate's next run. The same
caller asks for that run as soon as a workflow passes on an update. Name each workflow that runs on an update under
`workflows`:

```yaml
on:
  schedule:
    - cron: '17 */2 * * *'
  workflow_dispatch:
  workflow_run: # zizmor: ignore[dangerous-triggers] checks out nothing and runs nothing from the branch
    workflows: [CI]
    types: [completed]
    branches: ['renovate/**']

# A failed update queues apart, so it cannot cancel an ask that is waiting.
concurrency:
  group: ${{ github.workflow }}-${{ github.event_name }}-${{ github.event.workflow_run.conclusion }}
  cancel-in-progress: false
```

The rest is the same. Each run is billed at least a minute, and the free plan gives an organization 2,000 a month across
its private repositories: every two hours is about 360 a month for each repository, besides the runs after updates.

## What it does

| It finds, on a schedule or a manual run | It asks Renovate to run | The run fails |
| --- | --- | --- |
| A `tommystandards` pin, or in a `tjentic` repository a `tjentic` one, whose repository has merged since | yes, unless a pin pull request was pushed in the last ten minutes | after two hours |
| A Renovate pull request that passes, or is behind or conflicted, ten minutes after opening | yes | when it passes and has been open two hours |
| A pinned repository the run cannot read, such as a private one | yes, on every run | never: it only warns |

It reads the pins in marketplace files, workflows, actions and uv's sources, outside the folders Renovate leaves alone,
such as `tests/`. After a passing update, a `workflow_run` run only asks. Asking ticks the box on the repository's Dependency Dashboard.
The watcher merges nothing and changes no pin. A failed scheduled run notifies whoever last changed the schedule.

`stall-after-minutes` changes the two hours.

## plugin-template

Call it once a day there, with `stall-after-minutes: 1800`. plugin-template pins the marketplace's plugin list and the
documentation checker, and both repositories pin plugin-template, so each move calls for the next. Asking at every merge
would run that circle all day.

## When a run fails

- `merged N minutes ago and ... still pins`: open the repository's Dependency Dashboard and the run log at
  <https://developer.mend.io>. An open pin pull request whose checks fail also holds the pin: fix what fails.
- `passes and has been open`: nothing merged it. A public repository needs auto-merge allowed and its tests required. A
  private one needs the `workflow_run` trigger naming every workflow that runs on the update.
- A run that fails to start, with "workflow file issue": the pinned commit does not have the workflow or an input the
  file names. Renovate's next run moves the pin to the head.
- `The dashboard has no run-again box to tick`: Renovate writes it back on its next run.
