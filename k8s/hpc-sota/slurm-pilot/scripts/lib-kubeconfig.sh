#!/usr/bin/env bash
set -euo pipefail

resolve_default_kubeconfig() {
  if [[ -n "${KUBECONFIG:-}" && -r "${KUBECONFIG}" ]]; then
    printf '%s\n' "${KUBECONFIG}"
    return 0
  fi

  local candidate
  for candidate in \
    "/etc/kubernetes/admin.conf" \
    "/etc/kubernetes/super-admin.conf" \
    "${HOME:-/root}/.kube/config" \
    "/root/.kube/config" \
    "/home/devsounio/.kube/config"
  do
    if [[ -r "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done

  if [[ -r "/home/devsounio/.kube/config" ]]; then
    printf '%s\n' "/home/devsounio/.kube/config"
  else
    printf '%s\n' "/etc/kubernetes/admin.conf"
  fi
}

KUBECONFIG_PATH="${KUBECONFIG_PATH:-$(resolve_default_kubeconfig)}"
export KUBECONFIG="${KUBECONFIG_PATH}"
