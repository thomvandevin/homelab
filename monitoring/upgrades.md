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
   that never ran) and unblock it. A GitLab MR Renovate can rebase itself is
   left alone until the next Monday run.
4. After merging a homelab PR: wait for ArgoCD to sync and check that the app
   is healthy (`kubectl -n argocd get application <app>`, the pods in its
   namespace). If it is not, revert the merge commit with a new PR, merge that,
   and report it. This repo's CLAUDE.md rules apply.

Merge with `gh api -X PUT repos/thomvandevin/homelab/pulls/<n>/merge -f merge_method=squash`
or `glab mr merge <n> --squash --yes`.

Everything else becomes a proposal (the format is in the run's instructions
below), never a merge:

- `major`: read the release notes, make the branch build and pass, and say in
  the proposal what changes for the owner and how to undo it.
- Anything touching PostgreSQL, Longhorn, UniFi or MongoDB, whatever its size.
- Anything under `nixos/`: merging it rebuilds all three nodes.
- A fix that needs more than the bump and its direct fallout, such as a rewrite
  or a design choice. Say what you found and stop there.

Keep in your notes what you tried per item, so a pipeline you could not fix is
not attempted again every run. End with one line per group: merged, fixed,
proposed, stuck. If anything is stuck, start the outcome with "needs attention".

No emdashes. No AI attribution in commits, PRs or MRs.
