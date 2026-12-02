#!/usr/bin/env bash
set -euo pipefail

if [[ "${DARWIN_ALLOW_RETIRED_CUTOVER:-0}" != "1" ]]; then
  echo "RETIRED: pre-control workspace cutover scripts targeting sounio-workspace / sounio-workspace-habitat / zfast-t560 are superseded by StatefulSet/sounio-workspace-control." >&2
  echo "Use: /home/devsounio/beagle/k8s/hpc-sota/ops/sounio-workspace-contract-doctor.sh" >&2
  echo "(Set DARWIN_ALLOW_RETIRED_CUTOVER=1 only for historical inspection.)" >&2
  exit 2
fi

if kubectl --kubeconfig /etc/kubernetes/admin.conf get ns >/dev/null 2>&1; then
  k() { kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
elif sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get ns >/dev/null 2>&1; then
  k() { sudo kubectl --kubeconfig /etc/kubernetes/admin.conf "$@"; }
else
  echo "unable to find a working admin kubeconfig" >&2
  exit 1
fi

backup_root="/zfast/workspaces/live"

mkdir -p \
  "$backup_root/beagle-core" \
  "$backup_root/beagle-workspace" \
  "$backup_root/sounio-workspace"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

echo "syncing beagle-core -> $backup_root/beagle-core"
k -n beagle exec deploy/beagle-core -- tar cf - -C /var/lib/beagle . | tar xf - -C "$backup_root/beagle-core"

echo "syncing beagle-workspace -> $backup_root/beagle-workspace"
k -n beagle exec beagle-workspace-0 -- tar cf - -C /workspace . | tar xf - -C "$backup_root/beagle-workspace"

echo "syncing sounio-workspace -> $backup_root/sounio-workspace"
k -n beagle exec sounio-workspace-habitat-0 -- tar cf - -C /workspace . | tar xf - -C "$backup_root/sounio-workspace"

chown -R 1000:1000 \
  "$backup_root/beagle-workspace" \
  "$backup_root/sounio-workspace"

du -sh \
  "$backup_root/beagle-core" \
  "$backup_root/beagle-workspace" \
  "$backup_root/sounio-workspace"
