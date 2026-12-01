#!/usr/bin/env bash
set -euo pipefail

if [[ "${DARWIN_ALLOW_RETIRED_PVFS2:-0}" != "1" ]]; then
  echo "RETIRED: PVFS2/OrangeFS host build, tuning, and island scripts are superseded by the 4.50 TiB kernel CephFS shared data plane (/var/lib/cephfs-slurm/training -> /orangefs/training)." >&2
  echo "Use: /home/devsounio/beagle/k8s/hpc-sota/ops/supercomputer-readiness/orangefs-capacity-doctor.sh" >&2
  echo "(Set DARWIN_ALLOW_RETIRED_PVFS2=1 only for historical inspection.)" >&2
  exit 2
fi

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_ID="${RUN_ID:-$(date +%s)}"
DATASET_MB="${DATASET_MB:-256}"
CHECKPOINT_MB="${CHECKPOINT_MB:-256}"

echo "[1/3] dataset writer + fanout readers"
RUN_ID="$RUN_ID" SIZE_MB="$DATASET_MB" MODE=fanout \
  "$BASE/run-k8s-orangefs-dataset-repro.sh"

echo "[2/3] concurrent checkpoint repro"
RUN_ID="$RUN_ID" SIZE_MB="$CHECKPOINT_MB" SLEEP_BEFORE_READ=0 MODE=concurrent \
  "$BASE/run-k8s-orangefs-checkpoint-repro.sh"

echo "[3/3] host evidence"
sshpass -p "${PASS:?defina PASS no ambiente (nunca no script); prefira chave SSH}" ssh -o StrictHostKeyChecking=no root@10.100.100.4 \
  "find /var/lib/orangefs-lab/client-runtime/mnt -maxdepth 3 \\( -path '*/dataset-repro-$RUN_ID/*' -o -path '*/checkpoint-repro-$RUN_ID/*' \\) -type f -printf '%P %s\\n' 2>/dev/null | sort"
