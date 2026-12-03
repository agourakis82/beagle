#!/usr/bin/env bash
# Deploy and verify the DL380 Radeon AI PRO R9700 power-cap & BACO guard on dl380-proxmox.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_HOST="${DL380_SSH_HOST:-root@10.100.100.5}"
LOCAL_HOSTNAME="$(hostname -s 2>/dev/null || hostname)"

run_target() {
  if [[ "${LOCAL_HOSTNAME}" == "dl380-proxmox" ]]; then
    bash -lc "$1"
  else
    ssh -o BatchMode=yes -o ConnectTimeout=10 "${TARGET_HOST}" "$1"
  fi
}

copy_to_target() {
  local src="$1"
  local dst="$2"
  local mode="$3"
  if [[ "${LOCAL_HOSTNAME}" == "dl380-proxmox" ]]; then
    install -m "${mode}" "${src}" "${dst}"
  else
    ssh -o BatchMode=yes -o ConnectTimeout=10 "${TARGET_HOST}" "cat > '${dst}.tmp.$$' && chmod ${mode} '${dst}.tmp.$$' && mv -f '${dst}.tmp.$$' '${dst}'" < "${src}"
  fi
}

copy_to_target "${SCRIPT_DIR}/r9700-power-guard.sh" "/usr/local/sbin/r9700-power-guard.sh" "0755"
copy_to_target "${SCRIPT_DIR}/darwin-dl380-r9700-guard.service" "/etc/systemd/system/darwin-dl380-r9700-guard.service" "0644"
copy_to_target "${SCRIPT_DIR}/darwin-dl380-r9700-guard.timer" "/etc/systemd/system/darwin-dl380-r9700-guard.timer" "0644"

run_target '
  set -euo pipefail
  systemctl daemon-reload
  systemctl enable darwin-dl380-r9700-guard.service darwin-dl380-r9700-guard.timer
  systemctl start darwin-dl380-r9700-guard.service
  systemctl start darwin-dl380-r9700-guard.timer

  ctrl="$(cat /sys/bus/pci/devices/0000:88:00.0/power/control)"
  rt="$(cat /sys/bus/pci/devices/0000:88:00.0/power/runtime_status)"
  hwmon_dir="$(echo /sys/bus/pci/devices/0000:88:00.0/hwmon/hwmon*)"
  cap="$(cat "${hwmon_dir}/power1_cap")"
  timer_enabled="$(systemctl is-enabled darwin-dl380-r9700-guard.timer)"
  prom_line="$(grep "^darwin_dl380_r9700_guard_healthy" /var/lib/node_exporter/textfile/dl380_r9700_guard.prom)"

  echo "control=${ctrl} runtime_status=${rt} power1_cap=${cap} timer=${timer_enabled}"
  echo "${prom_line}"

  [[ "${ctrl}" == "on" ]]
  [[ "${rt}" == "active" ]]
  [[ "${cap}" == "210000000" ]]
  [[ "${timer_enabled}" == "enabled" ]]
  grep -qE "^darwin_dl380_r9700_guard_healthy\{.*\} 1$" /var/lib/node_exporter/textfile/dl380_r9700_guard.prom
  grep -qE "^darwin_dl380_r9700_guard_last_emit_unixtime\{.*\} [0-9]+$" /var/lib/node_exporter/textfile/dl380_r9700_guard.prom
'
