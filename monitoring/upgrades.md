# Upgrades

Standing request from the owner: finish what Renovate starts. Safe updates get
merged, red pipelines get fixed, and the owner only sees the risky ones as a
proposal. This runs unattended from the homelab workspace (`workspace.schedules`
in this repo) when `monitoring/upgrades-check.sh` reports a change.

What the check reports, one line per open Renovate PR or MR:

- `github thomvandevin/homelab#<n> <state>` and
  `gitlab thomvandevin-projects/<repo>!<n> <state>`
- `failed`: the pipeline is red. `nopipeline`: the project has no MR pipeline.
  `waiting`: open for more than a day although nothing is red. `major`: a major
  version.

Each repo is cloned in `~/Projects/<repo>`. Work on the Renovate branch in a git
worktree there, never in the main checkout. Compare with your notes first: an
item you already handled needs nothing unless its state changed.

Safe updates are minor, patch, pin, digest and lockfile updates. For those,
without asking:

1. `failed`: read the failed job's log. A `runner_system_failure` is retried
   once (`glab api -X POST projects/<project>/jobs/<id>/retry`). Otherwise fix
   the cause on the Renovate branch (a changed API, a snapshot, a lockfile),
   push, and merge when the pipeline is green.
2. `nopipeline`: run the repo's own build and tests locally (its README or
   CLAUDE.md says how). Merge when they pass.
3. `waiting`: find out why it is still open (conflict, needs a rebase, a check
   that never ran) and unblock it. A GitLab MR that only needs a rebase is
   Renovate's to rebase: start a Renovate run (below) and leave the branch alone.
4. After merging a homelab PR: wait for ArgoCD to sync and check that the app
   is healthy (`kubectl get application <app> -n argocd`, `kubectl get pods -n <ns>` for its
   namespace). If it is not, revert the merge commit with a new PR, merge that,
   and report it. This repo's CLAUDE.md rules apply.

Merge with `gh api -X PUT repos/thomvandevin/homelab/pulls/<n>/merge -f merge_method=squash`
or `glab mr merge <n> --squash --yes`.

Everything else becomes a proposal (the format is in the run's instructions
below), never a merge:

- `major`: at most two per run, oldest first, so a backlog of majors does not
  use up a whole run. Read the release notes, make the branch build and pass, and say in
  the proposal what changes for the owner and how to undo it.
- Anything touching PostgreSQL, Longhorn, UniFi or MongoDB, whatever its size.
- Anything under `nixos/`, the weekly `nix/flake-update` PR included: merging it rebuilds all three nodes. Say which
  versions change (kernel, k3s: `nix eval` on a node over SSH) and whether a new kernel needs a reboot. After the owner
  approves and the rollout is green, reboot with `scripts/reboot-node.sh`, one node at a time, the workspace's own node last.
- A fix that needs more than the bump and its direct fallout, such as a rewrite
  or a design choice. Say what you found and stop there.

What the first pass through the backlog (2026-12-07) showed:

- scraper, rotom-ui, end-of-year, workspace and the cardmarket extension got an MR
  check job on 2026-12-08. Renovate merges
  an MR with no pipeline by itself, so a `nopipeline` line means a new project
  without a check job: test it locally and add one.
- After a non-major MR merges, the same repo's lockfile MR conflicts. Renovate
  rebases it on its next run; start one with
  `glab api -X POST projects/thomvandevin-projects%2Frenovate/pipeline_schedules/<id>/play`
  and don't resolve lockfiles by hand.
- homelab's Renovate merges about one PR per hourly run, so several `waiting`
  homelab lines right after a batch are normal. A merge to `main` does not start
  the workflow; dispatch it with
  `gh api -X POST repos/thomvandevin/homelab/actions/workflows/renovate.yaml/dispatches -f ref=main`.
- The workspace has no JDK or Maven: for the Kotlin projects (closet, pokemon-bot,
  pokemon-api, pokemon-ai) the MR pipeline is the test. Their builds
  use `-Werror`, so a Kotlin bump can fail on new warnings such as an unused
  `runCatching` result.
- closet: never have two `test:server` jobs running at once (they froze a
  worker node twice). Merge its MRs one at a time and wait for `main` between.
- scraper uses yarn 1 without a `yarn` binary: `npx --yes yarn@1 install --frozen-lockfile`.
- `@thomvandevin/*` and `@pokemon/*` packages come from private GitLab
  registries; `npm ci` needs an auth token for them in a temporary npmrc.
- spotify-qr's `e2e` job fails with `runner_external_dependency_failure` now and
  then; retry the pipeline once.

Keep in your notes what you tried per item, so a pipeline you could not fix is
not attempted again every run. End with one line per group: merged, fixed,
proposed, stuck. If anything is stuck, start the outcome with "needs attention".

No emdashes. No AI attribution in commits, PRs or MRs.
