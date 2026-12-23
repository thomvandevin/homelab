#!/usr/bin/env bash
# Reboots one node and waits until the cluster has recovered: scripts/reboot-node.sh homelab-1
# A node switches to a new kernel only at a reboot. One node at a time: with a worker down, the other
# holds the only copy of every volume, so this refuses to start unless all volumes have both.
set -euo pipefail
node=$1
# The IPv4 address; a node lists its public IPv6 address as internal too
ip=$(kubectl get node "$node" -o json | jq -r '[.status.addresses[] | select(.type == "InternalIP").address | select(test(":") | not)][0]')
on_node() { ssh -o BatchMode=yes -o ConnectTimeout=5 "homelab@$ip" "$@"; }

unhealthy() {
  # With homelab-0 down there is no API, and no answer is not good news
  kubectl get --raw /readyz >/dev/null 2>&1 || { echo "the API server does not answer"; return; }
  kubectl get nodes --no-headers | awk '$2 != "Ready" {print "node " $1 " is " $2}'
  kubectl -n longhorn-system get volumes.longhorn.io -o json \
    | jq -r '.items[] | select(.status.state == "attached" and .status.robustness != "healthy") | "volume \(.status.kubernetesStatus.pvcName) is \(.status.robustness)"'
}

problems=$(unhealthy)
[ -z "$problems" ] || { echo "not rebooting $node:"; echo "$problems"; exit 1; }

boot=$(on_node cat /proc/sys/kernel/random/boot_id)
echo "$(date +%T) rebooting $node ($(on_node uname -r))"
on_node sudo systemctl reboot || true

until now=$(on_node cat /proc/sys/kernel/random/boot_id 2>/dev/null) && [ "$now" != "$boot" ]; do sleep 5; done
echo "$(date +%T) $node is up ($(on_node uname -r))"
until kubectl wait --for=condition=Ready "node/$node" --timeout=60s >/dev/null 2>&1; do sleep 5; done
until [ -z "$(unhealthy)" ]; do sleep 10; done
echo "$(date +%T) every node Ready, every volume healthy"
