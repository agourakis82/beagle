#!/usr/bin/env bash
set -euo pipefail

OPS_HOST="${OPS_HOST:-root@10.100.100.2}"
LAB_OPS_MODE="${LAB_OPS_MODE:-auto}"
LAB_SSH_OPTS=(
  -o BatchMode=yes
  -o ConnectTimeout=5
  -o StrictHostKeyChecking=accept-new
  -o ServerAliveInterval=15
  -o ServerAliveCountMax=2
)

resolve_local_kubectl() {
  local candidate
  for candidate in \
    "${KUBECTL:-}" \
    "kubectl" \
    "${HOME:-}/.local/bin/kubectl" \
    "/workspace/.home/openvscode-server/.local/bin/kubectl"
  do
    [[ -n "${candidate}" ]] || continue
    if [[ "${candidate}" == */* ]]; then
      [[ -x "${candidate}" ]] && {
        printf '%s\n' "${candidate}"
        return 0
      }
      continue
    fi
    if command -v "${candidate}" >/dev/null 2>&1; then
      command -v "${candidate}"
      return 0
    fi
  done
  return 1
}

resolve_local_kubeconfig() {
  if [[ -n "${KUBECONFIG:-}" && -r "${KUBECONFIG}" ]]; then
    printf '%s\n' "${KUBECONFIG}"
    return 0
  fi

  if [[ -r "/etc/kubernetes/admin.conf" ]]; then
    printf '%s\n' "/etc/kubernetes/admin.conf"
    return 0
  fi

  if [[ -r "${HOME}/.kube/config" ]]; then
    printf '%s\n' "${HOME}/.kube/config"
    return 0
  fi

  return 1
}

local_kubectl_available() {
  local kubectl_bin
  kubectl_bin="$(resolve_local_kubectl)" || return 1

  local kc
  if kc="$(resolve_local_kubeconfig 2>/dev/null)"; then
    KUBECONFIG="${kc}" "${kubectl_bin}" get --raw=/version >/dev/null 2>&1
    return $?
  fi

  if "${kubectl_bin}" get --raw=/version >/dev/null 2>&1; then
    return 0
  fi

  if command -v sudo >/dev/null 2>&1 && sudo -n "${kubectl_bin}" --kubeconfig=/etc/kubernetes/admin.conf get --raw=/version >/dev/null 2>&1; then
    return 0
  fi

  return 1
}

lab_ops_mode() {
  if [[ "${LAB_OPS_MODE}" == "local" || "${LAB_OPS_MODE}" == "ssh" ]]; then
    printf '%s\n' "${LAB_OPS_MODE}"
    return 0
  fi

  if local_kubectl_available; then
    printf '%s\n' "local"
    return 0
  fi

  printf '%s\n' "ssh"
}

lab_ops_host() {
  printf '%s\n' "$OPS_HOST"
}

lab_usage() {
  cat <<'EOF'
usage: lab-ops.sh <command>

commands:
  help                 Show this help text
  ops-host             Print the configured ops host
  ops-mode             Print the resolved execution mode (local or ssh)
  kubeconfig-path      Print the resolved kubeconfig path, when available
  preflight            Check API/SSH reachability
  status               Show Kubernetes node and Slurm pilot pod status
  slurm-status         Show Slurm controller, queue, and recent accounting
  orangefs-status      Show OrangeFS state for the current execution mode
EOF
}

lab_kubeconfig_path() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    resolve_local_kubeconfig || true
  else
    printf '%s\n' "/etc/kubernetes/admin.conf"
  fi
}

_lab_local_kubectl() {
  local kubectl_bin
  kubectl_bin="$(resolve_local_kubectl)"
  local kc
  kc="$(resolve_local_kubeconfig 2>/dev/null || true)"
  if [[ -n "${kc}" ]]; then
    KUBECONFIG="${kc}" "${kubectl_bin}" "$@"
    return 0
  fi
  if "${kubectl_bin}" config current-context >/dev/null 2>&1; then
    "${kubectl_bin}" "$@"
    return 0
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n "${kubectl_bin}" --kubeconfig=/etc/kubernetes/admin.conf config current-context >/dev/null 2>&1; then
    sudo -n "${kubectl_bin}" --kubeconfig=/etc/kubernetes/admin.conf "$@"
    return 0
  fi
  "${kubectl_bin}" "$@"
}

_lab_remote() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    bash -lc "$(printf '%q ' "$@")"
    return 0
  fi
  local cmd
  printf -v cmd '%q ' "$@"
  ssh "${LAB_SSH_OPTS[@]}" "$OPS_HOST" "bash -lc $cmd"
}

_lab_remote_line() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    bash -lc "$1"
    return 0
  fi
  local line="$1"
  ssh "${LAB_SSH_OPTS[@]}" "$OPS_HOST" "bash -lc $(printf '%q' "$line")"
}

lab_try_host_ssh() {
  local host="$1"
  shift
  if ssh "${LAB_SSH_OPTS[@]}" "${host}" "$@" 2>/dev/null; then
    return 0
  fi
  if command -v sudo >/dev/null 2>&1; then
    sudo -n ssh "${LAB_SSH_OPTS[@]}" "${host}" "$@" 2>/dev/null && return 0
  fi
  return 1
}

lab_preflight() {
  echo "== ops host =="
  echo "$OPS_HOST"
  echo
  echo "== ssh reachability =="
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    echo "PASS: local kubectl mode"
  elif ssh "${LAB_SSH_OPTS[@]}" "$OPS_HOST" true 2>/dev/null; then
    echo "PASS: ssh to $OPS_HOST"
  else
    echo "WARN: cannot reach $OPS_HOST with non-interactive ssh"
    echo "      lab-ops.sh expects key-based ssh to OPS_HOST"
    echo "      if you are on the control-plane host itself, prefer ./ops/hpc-bootstrap.sh"
    return 1
  fi
  echo
  echo "== kubernetes api =="
  lab_kctl get nodes -o wide
}

lab_kctl() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    _lab_local_kubectl "$@"
    return 0
  fi
  _lab_remote KUBECONFIG="$(lab_kubeconfig_path)" kubectl "$@"
}

lab_login_pod() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    _lab_local_kubectl -n slurm-pilot get pod -o name | grep 'pod/slurm-pilot-login' | head -n1 | cut -d/ -f2
    return 0
  fi
  _lab_remote "KUBECONFIG=$(lab_kubeconfig_path) kubectl -n slurm-pilot get pod -o name | grep 'pod/slurm-pilot-login' | head -n1 | cut -d/ -f2"
}

lab_slurm_exec() {
  local pod
  pod="$(lab_login_pod)"
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    _lab_local_kubectl -n slurm-pilot exec "$pod" -- "$@"
    return 0
  fi
  _lab_remote KUBECONFIG="$(lab_kubeconfig_path)" kubectl -n slurm-pilot exec "$pod" -- "$@"
}

lab_copy_and_run() {
  local local_script="$1"
  local remote_path="${2:-/tmp/$(basename "$local_script")}"
  if [[ ! -f "$local_script" ]]; then
    echo "missing local script: $local_script" >&2
    return 2
  fi
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    bash "$local_script"
    return 0
  fi
  scp "${LAB_SSH_OPTS[@]}" "$local_script" "$OPS_HOST:$remote_path" >/dev/null
  _lab_remote bash "$remote_path"
}

lab_orangefs_backend_status_local() {
  echo "== CephFS shared training backend =="
  if lab_try_host_ssh "root@10.100.100.1" \
    "bash -lc 'ceph -s 2>/dev/null | sed -n \"1,12p\"; echo; ceph df 2>/dev/null | sed -n \"1,18p\"'"
  then
    return 0
  fi

  if mountpoint -q /var/lib/cephfs-slurm/training 2>/dev/null || df -Th /var/lib/cephfs-slurm/training >/dev/null 2>&1; then
    df -Th /var/lib/cephfs-slurm/training 2>/dev/null || true
  else
    echo "CephFS backend summary unavailable from this shell (run on t560 with ssh root@10.100.100.1 for cluster health)."
  fi
}

lab_orangefs_status_local() {
  local pods pod pod_name node_name
  echo "== Shared training filesystem (/orangefs/training CephFS) on Slurm workers =="
  pods="$(lab_kctl -n slurm-pilot get pod -l app.kubernetes.io/name=slurmd --field-selector=status.phase=Running -o name 2>/dev/null || true)"
  if [[ -z "${pods}" ]]; then
    echo "no slurmd worker pods found" >&2
    return 1
  fi

  while IFS= read -r pod; do
    [[ -n "${pod}" ]] || continue
    pod_name="${pod#pod/}"
    node_name="$(lab_kctl -n slurm-pilot get pod "${pod_name}" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)"
    echo "-- ${pod_name} (${node_name}) --"
    if ! timeout 15 lab_kctl -n slurm-pilot exec "${pod_name}" -c slurmd -- sh -lc '
      hostname
      timeout 8 df -Th /orangefs/training /scratch 2>/dev/null || timeout 8 df -Th /orangefs 2>/dev/null || true
    ' </dev/null; then
      echo "[warn] timed out inspecting ${pod_name} (${node_name})"
    fi
    echo
  done <<< "${pods}"

  lab_orangefs_backend_status_local
}

lab_status() {
  echo "== Kubernetes nodes =="
  lab_kctl get nodes -o wide
  echo
  echo "== Slurm pilot pods =="
  lab_kctl -n slurm-pilot get pods -o wide
}

lab_slurm_status() {
  echo "== scontrol ping =="
  lab_slurm_exec scontrol ping
  echo
  echo "== sinfo =="
  lab_slurm_exec sinfo
  echo
  echo "== recent sacct =="
  lab_slurm_exec sacct -S now-1day --format=JobID,JobName,Partition,Account,QOS,State,ExitCode,Start,End,NodeList
}

lab_orangefs_status() {
  if [[ "$(lab_ops_mode)" == "local" ]]; then
    lab_orangefs_status_local
    return 0
  fi
  echo "== Shared CephFS mount on t560 =="
  _lab_remote df -Th /var/lib/cephfs-slurm/training
  echo
  echo "== Ceph cluster health (via t560 -> r770) =="
  _lab_remote_line "ssh -o BatchMode=yes -o ConnectTimeout=5 root@10.100.100.1 'ceph -s | sed -n 1,10p' 2>/dev/null || true"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  cmd="${1:-help}"
  shift || true
  case "${cmd}" in
    help|-h|--help)
      lab_usage
      ;;
    ops-host)
      lab_ops_host "$@"
      ;;
    ops-mode)
      lab_ops_mode "$@"
      ;;
    kubeconfig-path)
      lab_kubeconfig_path "$@"
      ;;
    preflight)
      lab_preflight "$@"
      ;;
    status|lab_status)
      lab_status "$@"
      ;;
    slurm-status|lab_slurm_status)
      lab_slurm_status "$@"
      ;;
    orangefs-status|lab_orangefs_status)
      lab_orangefs_status "$@"
      ;;
    *)
      echo "unknown command: ${cmd}" >&2
      echo >&2
      lab_usage >&2
      exit 2
      ;;
  esac
fi
