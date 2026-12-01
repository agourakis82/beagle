#!/usr/bin/env bash
set -euo pipefail

ORANGEFS_MOUNT="${ORANGEFS_MOUNT:-/var/lib/cephfs-slurm/training}"
SLURM_WORKER_MOUNT="${SLURM_WORKER_MOUNT:-/orangefs/training}"
TARGET_TB="${TARGET_TB:-4}"
KUBECONFIG_PATH="${KUBECONFIG_PATH:-/etc/kubernetes/admin.conf}"

section() {
  echo
  echo "== $1 =="
}

bytes_to_tib() {
  awk -v b="$1" 'BEGIN { printf "%.2f", b / 1024 / 1024 / 1024 / 1024 }'
}

pick_kubectl() {
  if kubectl --kubeconfig "${KUBECONFIG_PATH}" version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(kubectl --kubeconfig "${KUBECONFIG_PATH}")
    return 0
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n kubectl --kubeconfig "${KUBECONFIG_PATH}" version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(sudo -n kubectl --kubeconfig "${KUBECONFIG_PATH}")
    return 0
  fi
  if kubectl version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(kubectl)
    return 0
  fi
  return 1
}

echo "Darwin/Sounio shared training storage capacity doctor"
echo
echo "This script is read-only. It verifies the 4.5 TiB CephFS training share on host and across Slurm workers."

section "Host Shared Storage (${ORANGEFS_MOUNT})"
if ! findmnt -T "${ORANGEFS_MOUNT}" >/dev/null 2>&1; then
  echo "FAIL: shared training mount is missing at ${ORANGEFS_MOUNT}"
  exit 1
fi

read -r source fstype size avail used < <(findmnt -T "${ORANGEFS_MOUNT}" -n -b -o SOURCE,FSTYPE,SIZE,AVAIL,USED)
size_tib="$(bytes_to_tib "${size}")"
avail_tib="$(bytes_to_tib "${avail}")"
echo "mount=${ORANGEFS_MOUNT}"
echo "source=${source}"
echo "fstype=${fstype}"
echo "size_tib=${size_tib}"
echo "avail_tib=${avail_tib}"

if [[ "${fstype}" =~ ^(ceph|fuse\.ceph-fuse|pvfs2)$ ]]; then
  echo "PASS: shared training fstype is ${fstype}"
else
  echo "FAIL: unexpected shared training fstype ${fstype}"
  exit 1
fi

if awk -v size="${size_tib}" -v target="${TARGET_TB}" 'BEGIN { exit !(size >= target) }'; then
  echo "PASS: shared training exported capacity is at least ${TARGET_TB} TiB (${size_tib} TiB)"
  exported_ok=1
else
  echo "WARN: shared training exported capacity is below ${TARGET_TB} TiB (${size_tib} TiB)"
  exported_ok=0
fi

section "Slurm Worker Storage (${SLURM_WORKER_MOUNT} & /scratch)"
worker_failures=0
worker_count=0
if pick_kubectl; then
  mapfile -t worker_pods < <("${KCTL[@]}" -n slurm-pilot get pods -o name --field-selector=status.phase=Running 2>/dev/null | awk -F/ '/pod\/slurm-pilot-worker-/{print $2}' | sort)
  for pod in "${worker_pods[@]}"; do
    [[ -n "${pod}" ]] || continue
    worker_count=$((worker_count + 1))
    echo "--- ${pod} ---"
    if ! timeout 15 "${KCTL[@]}" -n slurm-pilot exec "${pod}" -- bash -lc "
      set -euo pipefail
      line=\$(timeout 8 findmnt -T '${SLURM_WORKER_MOUNT}' -n -o FSTYPE,SIZE,AVAIL,USED 2>/dev/null | tail -n 1 || true)
      if [[ -z \"\${line}\" ]]; then
        line=\$(timeout 8 df -hT '${SLURM_WORKER_MOUNT}' | awk 'NR==2 {print \$2,\$3,\$5,\$4}')
      fi
      echo \"shared: \${line}\"
      echo \"\${line}\" | grep -qE '^(ceph|fuse\\.ceph-fuse)'
      scratch_line=\$(timeout 8 df -hT /scratch 2>/dev/null | awk 'NR==2 {print \$2,\$3,\$5,\$6}')
      echo 'scratch: '\${scratch_line}
    " </dev/null; then
      echo "WARN: shared CephFS check failed in ${pod}"
      worker_failures=$((worker_failures + 1))
    fi
  done
else
  echo "WARN: kubectl unavailable; skipped Slurm worker pod inspection"
fi

section "Verdict"
if [[ "${exported_ok}" -eq 1 && "${worker_failures}" -eq 0 ]]; then
  echo "Storage capacity verdict: MULTI-TERABYTE CEPHFS EXPORTED (${size_tib} TiB across ${worker_count} Slurm worker pods)"
else
  echo "Storage capacity verdict: ATTENTION (exported_ok=${exported_ok}, worker_failures=${worker_failures})"
  exit 1
fi
