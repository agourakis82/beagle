#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG_DIR="${LOG_DIR:-/var/log/slurm-pilot}"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "${LOG_DIR}"
source "${REPO_ROOT}/scripts/lib-kubeconfig.sh"
NS="${NS:-slurm-pilot}"
ready=false
for attempt in {1..24}; do
  if kubectl --request-timeout=10s -n "${NS}" exec deploy/slurm-pilot-login-slinky -- \
      timeout 10 sacct -n -X -S now -o JobID >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 5
done
if [[ "${ready}" != true ]]; then
  echo "Slurm accounting unavailable; no QoS proof jobs submitted" >&2
  exit 1
fi

{
  echo "[$(date --iso-8601=seconds)] starting Slurm QoS validation"
  sudo QOS_PROOF_NODE="${QOS_PROOF_NODE:-gpuorangefs-r770-proxmox}" \
    QOS_PROOF_GRES="${QOS_PROOF_GRES:-gpu:1}" \
    bash "${REPO_ROOT}/scripts/59-prove-burst-priority.sh"
  echo "--- current-run artifacts verified above ---"
  echo "[$(date --iso-8601=seconds)] completed Slurm QoS validation"
} | tee "${LOG_DIR}/qos-validation-${STAMP}.log"
