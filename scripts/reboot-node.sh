#!/usr/bin/env bash
# Reboots one node and waits until the cluster has recovered: scripts/reboot-node.sh homelab-1
# A node switches to a new kernel only at a reboot. One node at a time: with a worker down, the other
# holds the only copy of every volume, so this refuses to start unless all volumes have both.
set -euo pipefail
node=$1
ip=$(kubectl get node "$node" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
on_node() { ssh -o BatchMode=yes -o ConnectTimeout=5 "homelab@$ip" "$@"; }

unhealthy() {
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
kubectl wait --for=condition=Ready "node/$node" --timeout=300s >/dev/null
until [ -z "$(unhealthy)" ]; do sleep 10; done
echo "$(date +%T) every node Ready, every volume healthy"
