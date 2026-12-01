#!/usr/bin/env bash
set -euo pipefail

if [[ "${DARWIN_ALLOW_RETIRED_PVFS2:-0}" != "1" ]]; then
  echo "RETIRED: PVFS2/OrangeFS host build, tuning, and island scripts are superseded by the 4.50 TiB kernel CephFS shared data plane (/var/lib/cephfs-slurm/training -> /orangefs/training)." >&2
  echo "Use: /home/devsounio/beagle/k8s/hpc-sota/ops/supercomputer-readiness/orangefs-capacity-doctor.sh" >&2
  echo "(Set DARWIN_ALLOW_RETIRED_PVFS2=1 only for historical inspection.)" >&2
  exit 2
fi

TARGET_HOST="${TARGET_HOST:-root@10.100.100.2}"

SSH_BASE=(ssh -o StrictHostKeyChecking=no)
if [[ -n "${SSHPASS:-}" ]]; then
  SSH_BASE=(sshpass -p "${SSHPASS}" ssh -o StrictHostKeyChecking=no)
fi

echo "==> Proving OrangeFS kernel client path on ${TARGET_HOST}"

"${SSH_BASE[@]}" "${TARGET_HOST}" "bash -s" <<'REMOTE'
set -euo pipefail

echo "== kernel version =="
uname -r

echo "== modinfo orangefs =="
modinfo orangefs | sed -n '1,40p'

echo "== load module =="
modprobe orangefs

echo "== lsmod =="
lsmod | grep -i orangefs || true

echo "== filesystems =="
grep -i orangefs /proc/filesystems || true

echo "== unload module =="
modprobe -r orangefs
lsmod | grep -i orangefs || true
REMOTE
