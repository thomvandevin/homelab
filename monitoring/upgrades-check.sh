#!/bin/bash
# Pre-check for the upgrades schedule: one line per open Renovate PR or MR, or weekly
# node update (update-nixos.yaml), that needs a Claude run, nothing while Renovate has it in hand. run-schedule starts
# Claude only when this output changes.
set -o pipefail

# Reads one JSON object per PR or MR: {host, ref, title, created, pipeline}.
# A green or still-running non-major is Renovate's to merge for the first day.
classify() {
  jq -r --argjson now "${NOW:-$(date +%s)}" '
    (.created | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) as $created
    | (if (.title | test("\\(major\\)$| to v[0-9]+$")) then "major"
       elif .pipeline == "failed" then "failed"
       elif .host == "gitlab" and .pipeline == "none" then "nopipeline"
       elif $now - $created > 86400 then "waiting"
       else empty end) as $state
    | "\(.host) \(.ref) \($state)"' | sort
}

github() {
  gh api 'repos/thomvandevin/homelab/pulls?state=open&per_page=100' --jq '
    .[] | select(.head.ref | startswith("renovate/") or . == "nix/flake-update")
    | {host: "github", ref: "thomvandevin/homelab#\(.number)", title, created: .created_at, pipeline: "none"}'
}

# The group listing leaves out the pipeline, so each MR is read on its own
gitlab() {
  glab api --paginate 'groups/thomvandevin-projects/merge_requests?state=opened&per_page=100' \
    | jq -r '.[] | select(.source_branch | startswith("renovate/")) | "\(.project_id) \(.iid)"' \
    | while read -r project iid; do
        glab api "projects/$project/merge_requests/$iid" \
          | jq -c '{host: "gitlab", ref: .references.full, title, created: .created_at, pipeline: (.head_pipeline.status // "none")}' || exit 1
      done
}

selftest() {
  local got want
  got=$(NOW=1796637600 classify <<'JSON'
{"host":"gitlab","ref":"g/a!1","title":"chore(deps): update storybook monorepo to v11 (major)","created":"2026-12-07T06:00:00.000Z","pipeline":"success"}
{"host":"gitlab","ref":"g/a!2","title":"fix(deps): update all non-major dependencies","created":"2026-12-07T06:00:00.000Z","pipeline":"failed"}
{"host":"gitlab","ref":"g/a!3","title":"chore(deps): lock file maintenance","created":"2026-12-07T06:00:00.000Z","pipeline":"none"}
{"host":"gitlab","ref":"g/a!4","title":"chore(deps): lock file maintenance","created":"2026-12-07T06:00:00.000Z","pipeline":"running"}
{"host":"gitlab","ref":"g/a!5","title":"chore(deps): lock file maintenance","created":"2026-12-01T06:00:00.000Z","pipeline":"success"}
{"host":"github","ref":"o/h#6","title":"chore(deps): update helm release kube-prometheus-stack to v94","created":"2026-12-07T06:00:00Z","pipeline":"none"}
{"host":"github","ref":"o/h#7","title":"chore(deps): update helm release argo-cd to v10.20.4","created":"2026-12-07T06:00:00Z","pipeline":"none"}
{"host":"github","ref":"o/h#8","title":"chore(deps): update nixos/flake.lock","created":"2026-11-23T06:00:00Z","pipeline":"none"}
JSON
)
  want='github o/h#6 major
github o/h#8 waiting
gitlab g/a!1 major
gitlab g/a!2 failed
gitlab g/a!3 nopipeline
gitlab g/a!5 waiting'
  [ "$got" = "$want" ] && echo ok || { diff <(echo "$want") <(echo "$got"); exit 1; }
}

if [ "$1" = "--selftest" ]; then selftest; exit; fi
items=$(github && gitlab) || exit 1
classify <<< "$items"
