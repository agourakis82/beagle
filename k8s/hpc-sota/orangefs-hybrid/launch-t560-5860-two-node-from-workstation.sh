#!/usr/bin/env bash
set -euo pipefail

if [[ "${DARWIN_ALLOW_RETIRED_PVFS2:-0}" != "1" ]]; then
  echo "RETIRED: PVFS2/OrangeFS host build, tuning, and island scripts are superseded by the 4.50 TiB kernel CephFS shared data plane (/var/lib/cephfs-slurm/training -> /orangefs/training)." >&2
  echo "Use: /home/devsounio/beagle/k8s/hpc-sota/ops/supercomputer-readiness/orangefs-capacity-doctor.sh" >&2
  echo "(Set DARWIN_ALLOW_RETIRED_PVFS2=1 only for historical inspection.)" >&2
  exit 2
fi

T560_HOST=10.100.100.2
T560_PASS="${T560_PASS:?defina T560_PASS no ambiente (nunca no script); prefira chave SSH}"
SCRIPT_LOCAL=/home/devsounio/beagle/k8s/hpc-sota/orangefs-hybrid/prove-t560-5860-two-node.sh
SCRIPT_REMOTE=/root/prove-t560-5860-two-node.sh

sshpass -p "$T560_PASS" scp -o StrictHostKeyChecking=no "$SCRIPT_LOCAL" "root@$T560_HOST:$SCRIPT_REMOTE"
sshpass -p "$T560_PASS" ssh -o StrictHostKeyChecking=no "root@$T560_HOST" "chmod +x '$SCRIPT_REMOTE' && bash '$SCRIPT_REMOTE'"
