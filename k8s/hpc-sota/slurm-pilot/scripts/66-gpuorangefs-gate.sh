#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_NODE="${K8S_NODE_NAME:-${TARGET_NODE:-r770-proxmox}}"

default_slurm_node_name() {
  case "$1" in
    r740-proxmox|spark-8e54|spark-3c59) printf 'gpuorangefs-multi-%s\n' "$1" ;;
    dl380-proxmox)  printf 'dl380-dl380-proxmox\n' ;;
    dl380p-proxmox) printf 'dl380p-dl380p-proxmox\n' ;;
    t560-proxmox)   printf 'cpuops-t560-proxmox\n' ;;
    *)              printf 'gpuorangefs-%s\n' "$1" ;;
  esac
}

if [[ -n "${SLURM_NODE_NAME:-}" ]]; then
  expected="$(default_slurm_node_name "${TARGET_NODE}")"
  if [[ "${SLURM_NODE_NAME}" != "${expected}" ]]; then
    echo "warning: SLURM_NODE_NAME=${SLURM_NODE_NAME} does not match expected ${expected}; using TARGET_NODE=${TARGET_NODE}" >&2
  fi
fi

TARGET_NODE="${TARGET_NODE}" exec "${SCRIPT_DIR}/66-validate-gpuorangefs-node.sh"
