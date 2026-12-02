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

k get pv | egrep 'local-nvme-r740|local-zfast-t560' || true
echo ---
k -n beagle get pvc | egrep 'local-nvme-r740|local-data' || true
echo ---
k -n beagle get pod | egrep 'local-nvme-r740-canary|local-zfast-t560-canary|beagle-workspace|sounio-workspace|beagle-core' || true
