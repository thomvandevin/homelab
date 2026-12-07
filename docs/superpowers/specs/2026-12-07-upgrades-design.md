# Dependency upgrades

## Problem

Renovate opens update PRs and MRs, and nothing finishes them.

- homelab (GitHub): `.github/workflows/renovate.yaml` runs hourly with automerge on
  for minor, patch, pin and digest updates. PRs that touch `apps/templates/` wait
  on the `placement` check, which GitHub holds as `action_required` for PRs opened
  by `github-actions[bot]`, so they never merge. 11 were open on 2026-12-07.
- The `thomvandevin-projects` group (GitLab): the `renovate` project runs every
  Monday at 06:23 over every project in the group with the shared preset
  `default.json`. Automerge is off, so every MR stays open: 43 on 2026-12-07.
  Failed pipelines on those MRs are the mails the owner gets.
- Majors are manual by design, and nobody picks them up.

## Goal

Safe updates merge without the owner. Red pipelines get fixed. The owner only
sees the risky ones, as a proposal answered with one tap.

The owner chose "safe ones auto": minor, patch, pin, digest and lockfile updates
merge once green; majors and packages that carry data are proposals.

## Part 1: Renovate merges what it can

GitLab, in `thomvandevin-projects/renovate` `default.json`: automerge for the
"all non-major dependencies" group and for lockfile maintenance. Renovate then
merges an MR once its pipeline passes. A project without an MR pipeline has
nothing to wait for, so Renovate merges its MRs straight away (seen on
2026-12-07 in scraper, rotom-ui, end-of-year, workspace and the cardmarket
extension). The build on `main` is their only check until they get an MR
pipeline.

homelab, in `.github/renovate.json`: `ignoreTests: true` on the automerge rule.
The only PR check is `placement`, and a version or digest bump cannot change a
workload's affinity, so the check adds nothing on these PRs. This is already how
PRs outside `apps/templates/` merge today (no check applies, they merge within
seconds). The existing exceptions stay manual: majors, Longhorn minors, UniFi
minors, and the disabled PostgreSQL and MongoDB majors.

The plan verifies both settings against the Renovate docs before changing them.

## Part 2: the `upgrades` schedule

A workspace schedule in this repo, next to `homelab-triage`.

`monitoring/upgrades-check.sh` prints one stable line per open Renovate PR or MR
and nothing when there are none:

    github thomvandevin/homelab#964 major
    gitlab thomvandevin-projects/closet!158 failed

It reads homelab with `gh api` (head branch `renovate/*`) and the GitLab group
with `glab api groups/thomvandevin-projects/merge_requests` (source branch
`renovate/*`). The second field is the state that matters: `major`, `failed`,
`nopipeline` or `waiting`. Green non-majors that Renovate will merge itself are
`waiting` only once they're older than a day, so a normal Monday doesn't start
Claude for work Renovate is about to finish.

`monitoring/upgrades.md` is the prompt. For each line:

- `failed` on a safe update: find the cause in the job log, fix it on the
  Renovate branch in that repo's clone under `~/Projects`, push, and merge when
  the pipeline is green. A failure that is the runner's and not the change's is
  retried once.
- `nopipeline`: run the repo's own build and tests locally. Merge when they pass.
- `waiting`: find out why Renovate didn't merge it (conflict, needs rebase) and
  unblock it.
- `major`, and anything touching PostgreSQL, Longhorn, UniFi or MongoDB: read
  the release notes, make the branch build and pass, then write a proposal in
  `~/.cache/workspace/proposals/<repo>/` with what changes, what was prepared and
  how to undo it. Never merged by the run.
- After merging a homelab PR: wait for ArgoCD to sync, check the app is healthy,
  and revert the merge commit if it is not. The revert and its reason go in the
  summary.

A fix that needs more than the dependency bump and its direct fallout (a rewrite,
a design choice) is not made; it becomes a proposal.

The run keeps `notes.md` with what it tried per item, so a red pipeline it could
not fix is not retried every run. It ends with one summary line per group:
merged, fixed, proposed, stuck. Stuck items make the outcome start with "needs
attention", which sends the Pushover message.

Schedule entry in `apps/values.yaml`:

    upgrades:
      repo: homelab
      cron: "41 9 * * *"
      prompt: monitoring/upgrades.md
      check: monitoring/upgrades-check.sh
      sweep: 168

Daily, because homelab's Renovate opens PRs on any day; the check keeps Claude
from starting when the list is unchanged. The allow list covers `gh api`,
`glab api`, `glab mr`, `git push`, read-only `kubectl` and each project's build
and test commands; the plan lists them exactly.

## Part 3: the backlog

The 54 open PRs and MRs are worked through once, attended, in the homelab
session under the same rules. What breaks there shapes `upgrades.md`. The
schedule is switched on after the backlog is down to the proposals.

## Out of scope

- homelab-media: Watchtower updates it.
- Repos the owner doesn't own (ptcgl.dev, swiss-rounds).
- GitHub repos other than homelab (mangarr, shop-driver, dialoguearr,
  homelab-media): Renovate doesn't run there. Adding them is a separate decision.
- NixOS flake updates: `update-nixos.yaml` owns those, and merging them rebuilds
  all three nodes. Its open PR (#948) is handled in the backlog as a proposal.

## Testing

- `upgrades-check.sh` is run by hand against the live backlog; its output must
  list every open Renovate PR and MR exactly once and be identical on a second
  run.
- Part 1 is verified by the next Renovate run on each side: a green non-major
  merges without anyone touching it.
- The first scheduled run is started by hand with `run-schedule upgrades` and
  its transcript read before the cron is left to it.
