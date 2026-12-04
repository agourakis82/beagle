#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/scripts/lib-kubeconfig.sh
source "${SCRIPT_DIR}/lib-kubeconfig.sh"

default_slurm_node_name() {
  case "$1" in
    r740-proxmox|spark-8e54|spark-3c59) printf 'gpuorangefs-multi-%s\n' "$1" ;;
    dl380-proxmox)  printf 'dl380-dl380-proxmox\n' ;;
    dl380p-proxmox) printf 'dl380p-dl380p-proxmox\n' ;;
    t560-proxmox)   printf 'cpuops-t560-proxmox\n' ;;
    *)              printf 'gpuorangefs-%s\n' "$1" ;;
  esac
}

KUBECTL_BIN="${KUBECTL_BIN:-kubectl}"
NS="${NS:-slurm-pilot}"
NODE="${NODE:-${1:-}}"
SLURM_NODE_NAME="${SLURM_NODE_NAME:-$(default_slurm_node_name "${NODE}")}"
FORCE_REPAIR="${FORCE_REPAIR:-0}"
PROBE_TIMEOUT_SEC="${PROBE_TIMEOUT_SEC:-15}"
REQUIRED_UNHEALTHY_STREAK="${REQUIRED_UNHEALTHY_STREAK:-2}"
if [[ -w /run ]]; then
  STREAK_DIR="${STREAK_DIR:-/run/slurm-gpuorangefs-autoheal}"
else
  STREAK_DIR="${STREAK_DIR:-/tmp/slurm-gpuorangefs-autoheal}"
fi
STREAK_FILE="${STREAK_DIR}/${NODE}.unhealthy_streak"

usage() {
  cat <<'EOF'
Usage:
  69-autoheal-gpuorangefs-worker.sh <k8s-node>

Examples:
  69-autoheal-gpuorangefs-worker.sh r740-proxmox
  FORCE_REPAIR=1 69-autoheal-gpuorangefs-worker.sh r740-proxmox

Behavior:
  - checks whether the node is admitted to the gpuorangefs pool
  - inspects worker pod readiness and Slurm node state
  - if healthy, exits 0 without mutation
  - if unhealthy and idle, runs the canonical repair action
  - if unhealthy but the Slurm node still has active jobs, exits non-zero
    unless FORCE_REPAIR=1 is set
EOF
}

if [[ -z "${NODE}" ]]; then
  usage >&2
  exit 1
fi

read_streak() {
  local val="0"
  if [[ -r "${STREAK_FILE}" ]]; then
    val="$(<"${STREAK_FILE}")"
    [[ "${val}" =~ ^[0-9]+$ ]] || val="0"
  fi
  printf '%s\n' "${val}"
}

write_streak() {
  local val="$1"
  mkdir -p "${STREAK_DIR}" 2>/dev/null || return 0
  printf '%s\n' "${val}" > "${STREAK_FILE}" 2>/dev/null || true
}

current_label() {
  timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} get node "${NODE}" -o jsonpath='{.metadata.labels.sounio\.dev/slurm-worker-gpuorangefs}' 2>/dev/null
}

resolve_login_pod() {
  local out
  out="$(timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" get pods -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)" || return 1
  printf '%s\n' "${out}" | awk '/^slurm-pilot-login-/{print; exit}'
}

worker_pod_name() {
  timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" get pods \
    -l app.kubernetes.io/name=slurmd \
    --field-selector "spec.nodeName=${NODE}" \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null
}

worker_pod_ready() {
  local name phase ready_statuses rc
  set +e
  name="$(worker_pod_name)"
  rc=$?
  set -e
  if [[ "${rc}" -ne 0 ]]; then
    return 2
  fi
  [[ -n "${name}" ]] || return 1

  set +e
  phase="$(timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" get pod "${name}" -o jsonpath='{.status.phase}' 2>/dev/null)"
  rc=$?
  set -e
  if [[ "${rc}" -ne 0 ]]; then
    return 2
  fi
  [[ "${phase}" == "Running" ]] || return 1

  set +e
  ready_statuses="$(timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" get pod "${name}" -o jsonpath='{range .status.containerStatuses[*]}{.ready}{"\n"}{end}' 2>/dev/null)"
  rc=$?
  set -e
  if [[ "${rc}" -ne 0 ]]; then
    return 2
  fi
  [[ -n "${ready_statuses}" ]] || return 1
  if grep -qx 'false' <<<"${ready_statuses}"; then
    return 1
  fi
}

set +e
ADMISSION_LABEL="$(current_label)"
label_rc=$?
set -e
if [[ "${label_rc}" -ne 0 ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: transient Kubernetes API failure reading node (rc=${label_rc}); skipping without mutation" >&2
  exit 3
fi

if [[ "${ADMISSION_LABEL}" != "true" ]]; then
  write_streak 0
  echo "[gpuorangefs-autoheal] ${NODE}: quarantined; nothing to heal"
  exit 0
fi

set +e
LOGIN_POD="$(resolve_login_pod)"
login_rc=$?
set -e
if [[ "${login_rc}" -ne 0 || -z "${LOGIN_POD}" ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: could not resolve login pod in ${NS} (rc=${login_rc}); skipping without mutation" >&2
  exit 3
fi

set +e
NODE_STATE="$(timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" exec "${LOGIN_POD}" -- bash -lc "scontrol show node '${SLURM_NODE_NAME}' 2>/dev/null | tr '\n' ' ' || printf '__UNREGISTERED__'" 2>/dev/null)"
scontrol_rc=$?
set -e
if [[ "${scontrol_rc}" -ne 0 || -z "${NODE_STATE}" ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: transient exec failure querying scontrol on ${LOGIN_POD} (rc=${scontrol_rc}); skipping without mutation" >&2
  exit 3
fi

if [[ "${NODE_STATE}" == *"__UNREGISTERED__"* ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: Slurm node ${SLURM_NODE_NAME} not registered"
  NODE_HEALTHY=0
else
  NODE_HEALTHY=1
  if grep -Eq 'State=[^ ]*NOT_RESPONDING' <<<"${NODE_STATE}"; then
    NODE_HEALTHY=0
  fi
fi

POD_HEALTHY=1
set +e
worker_pod_ready
pod_rc=$?
set -e
if [[ "${pod_rc}" -eq 2 ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: transient Kubernetes API failure inspecting worker pod; skipping without mutation" >&2
  exit 3
elif [[ "${pod_rc}" -ne 0 ]]; then
  POD_HEALTHY=0
fi

if [[ "${NODE_HEALTHY}" -eq 1 && "${POD_HEALTHY}" -eq 1 ]]; then
  write_streak 0
  echo "[gpuorangefs-autoheal] ${NODE}: healthy"
  exit 0
fi

set +e
ACTIVE_JOBS="$(timeout "${PROBE_TIMEOUT_SEC}" ${KUBECTL_BIN} -n "${NS}" exec "${LOGIN_POD}" -- bash -lc "squeue -h -w '${SLURM_NODE_NAME}' -t R,CG -o '%i' | xargs" 2>/dev/null)"
sq_rc=$?
set -e
if [[ "${sq_rc}" -ne 0 && "${FORCE_REPAIR}" != "1" ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: could not verify squeue active jobs (rc=${sq_rc}); refusing repair" >&2
  exit 2
fi
if [[ -n "${ACTIVE_JOBS}" && "${FORCE_REPAIR}" != "1" ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: unhealthy but active jobs still present on ${SLURM_NODE_NAME}: ${ACTIVE_JOBS}" >&2
  echo "[gpuorangefs-autoheal] ${NODE}: refusing repair without FORCE_REPAIR=1" >&2
  exit 2
fi

streak="$(($(read_streak) + 1))"
write_streak "${streak}"
if [[ "${FORCE_REPAIR}" != "1" && "${streak}" -lt "${REQUIRED_UNHEALTHY_STREAK}" ]]; then
  echo "[gpuorangefs-autoheal] ${NODE}: unhealthy streak ${streak}/${REQUIRED_UNHEALTHY_STREAK}; deferring destructive repair until confirmed on next check" >&2
  exit 2
fi

write_streak 0
echo "[gpuorangefs-autoheal] ${NODE}: unhealthy (streak=${streak}); invoking canonical repair"
exec "${SCRIPT_DIR}/68-manage-gpuorangefs-worker.sh" "${NODE}" repair
