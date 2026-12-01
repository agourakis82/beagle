#!/usr/bin/env bash
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-kubeconfig.sh"
NS="${NS:-slurm-pilot}"
export KUBECONFIG="${KUBECONFIG_PATH}"

LOGIN_TARGET="deploy/slurm-pilot-login-slinky"

if ! kubectl -n "${NS}" get "${LOGIN_TARGET}" >/dev/null 2>&1; then
  echo "could not find ${LOGIN_TARGET} in namespace ${NS}" >&2
  exit 1
fi

if [[ -z "${QOS_PROOF_NODE:-}" ]]; then
  idle_nodes="$(kubectl -n "${NS}" exec "${LOGIN_TARGET}" -- sinfo -h -p gpu-orangefs -t idle -N -o "%N" 2>/dev/null | xargs || true)"
  selected_node=""
  for cand in gpuorangefs-5860-proxmox gpuorangefs-r770-proxmox; do
    if grep -qw "${cand}" <<<"${idle_nodes}"; then
      selected_node="${cand}"
      break
    fi
  done
  if [[ -z "${selected_node}" ]]; then
    selected_node="$(awk '{print $1}' <<<"${idle_nodes}")"
  fi
  if [[ -z "${selected_node}" ]]; then
    echo "[SKIP] no completely idle gpu-orangefs worker available; skipping destructive/contending QoS proof"
    exit 0
  fi
  QOS_PROOF_NODE="${selected_node}"
  echo "[auto-select] QOS_PROOF_NODE=${QOS_PROOF_NODE}"
fi

kubectl -n "${NS}" exec "${LOGIN_TARGET}" -- env \
  QOS_PROOF_NODE="${QOS_PROOF_NODE}" \
  QOS_PROOF_GRES="${QOS_PROOF_GRES:-gpu:1}" bash -lc '
  set -euo pipefail
  cleanup_pending_probes() {
    result=$?
    if [ "$result" -ne 0 ]; then
      for job in "${blocker:-}" "${normal:-}" "${burst:-}"; do
        [ -z "$job" ] || scancel --state=PENDING "$job" || true
      done
    fi
  }
  trap cleanup_pending_probes EXIT
  mkdir -p /orangefs/training/slurm-pilot/qos-proof
  cat >/tmp/qos-proof.sbatch <<'"'"'EOF'"'"'
#!/usr/bin/env bash
set -euo pipefail
tag="$1"
sleep_seconds="$2"
out=/orangefs/training/slurm-pilot/qos-proof
mkdir -p "$out"
sleep "$sleep_seconds"
copy_with_retry() {
  local src="$1"
  local dst="$2"
  local tmp_dst="${dst}.tmp"
  local attempt
  for attempt in $(seq 1 15); do
    rm -f "$dst" "$tmp_dst" || true
    if cp -f "$src" "$tmp_dst" && [ -s "$tmp_dst" ] && mv -f "$tmp_dst" "$dst" && [ -s "$dst" ]; then
      return 0
    fi
    sleep 1
  done
  return 1
}
tmp="$(mktemp)"
printf "{\"job_id\":%s,\"job_name\":\"%s\",\"qos\":\"%s\",\"host\":\"%s\",\"timestamp\":%s,\"tag\":\"%s\"}\n" \
  "${SLURM_JOB_ID:-0}" "${SLURM_JOB_NAME:-}" "${SLURM_JOB_QOS:-}" \
  "$(hostname)" "$(date +%s)" "${QOS_PROOF_TAG:-}" >"$tmp"
dest="${out}/${SLURM_JOB_ID}-${tag}.json"
copy_with_retry "$tmp" "$dest" || { echo "error: could not persist $dest" >&2; exit 1; }
cat "$tmp"
rm -f "$tmp"
EOF

  blocker=$(QOS_PROOF_TAG=blocker sbatch --parsable -J qos-blocker -p gpu-orangefs -A plruntime --qos=normal --nodelist="$QOS_PROOF_NODE" --gres="$QOS_PROOF_GRES" --mem=64M --cpus-per-task=1 --time=00:02:00 --export=ALL,QOS_PROOF_TAG=blocker /tmp/qos-proof.sbatch blocker 12)
  sleep 1
  normal=$(QOS_PROOF_TAG=normal sbatch --parsable -J qos-normal -p gpu-orangefs -A plruntime --qos=normal --nodelist="$QOS_PROOF_NODE" --gres="$QOS_PROOF_GRES" --mem=64M --cpus-per-task=1 --time=00:02:00 --export=ALL,QOS_PROOF_TAG=normal /tmp/qos-proof.sbatch normal 2)
  sleep 1
  burst=$(QOS_PROOF_TAG=burst sbatch --parsable -J qos-burst -p gpu-orangefs -A plruntime --qos=burst --nodelist="$QOS_PROOF_NODE" --gres="$QOS_PROOF_GRES" --mem=64M --cpus-per-task=1 --time=00:02:00 --export=ALL,QOS_PROOF_TAG=burst /tmp/qos-proof.sbatch burst 2)

  echo "blocker=$blocker"
  echo "normal=$normal"
  echo "burst=$burst"

  for i in $(seq 1 30); do
    states="$(sacct -n -j ${blocker},${normal},${burst} -X -o JobID,State,Start,End | sed "/^$/d")"
    echo "--- poll $i ---"
    echo "$states"
    b_state=$(sacct -n -j "${burst}" -X -o State | head -n1 | xargs || true)
    n_state=$(sacct -n -j "${normal}" -X -o State | head -n1 | xargs || true)
    if { [ "$b_state" = "COMPLETED" ] || [ "$b_state" = "FAILED" ] || [ "$b_state" = "CANCELLED" ] || [ "$b_state" = "TIMEOUT" ]; } \
      && { [ "$n_state" = "COMPLETED" ] || [ "$n_state" = "FAILED" ] || [ "$n_state" = "CANCELLED" ] || [ "$n_state" = "TIMEOUT" ]; }; then
      break
    fi
    sleep 2
  done

  echo "--- final sacct ---"
  sacct -j ${blocker},${normal},${burst} -o JobID,JobName,QOS,State,Submit,Start,End,NodeList
  for job in "$blocker" "$normal" "$burst"; do
    state=$(sacct -n -X -j "$job" -o State | head -n1 | xargs)
    if [ "$state" != COMPLETED ]; then
      echo "QoS validation incomplete: job=$job state=$state" >&2
      exit 1
    fi
  done
  burst_start=$(sacct -n -X -j "$burst" -o Start | head -n1 | xargs)
  normal_start=$(sacct -n -X -j "$normal" -o Start | head -n1 | xargs)
  if [[ "$burst_start" > "$normal_start" || "$burst_start" == "$normal_start" ]]; then
    echo "QoS priority validation failed: burst=$burst_start normal=$normal_start" >&2
    exit 1
  fi
  for pair in "$blocker:blocker" "$normal:normal" "$burst:burst"; do
    job=${pair%%:*}
    tag=${pair#*:}
    artifact="/orangefs/training/slurm-pilot/qos-proof/$job-$tag.json"
    test -s "$artifact"
    grep -Fq "\"job_id\":$job," "$artifact"
    echo "QOS_ARTIFACT_VERIFIED $artifact"
  done
'
