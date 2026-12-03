#!/usr/bin/env bash
# Enforce safe PCIe runtime PM (disable BACO) and 210W power cap on DL380 Radeon AI PRO R9700.
set -euo pipefail

TARGET_CAP_UW=210000000
GPU_BDF="0000:88:00.0"
PCIE_BDFS=(
  "0000:86:00.0"
  "0000:87:00.0"
  "0000:88:00.0"
  "0000:88:00.1"
)
PROM_DIR="/var/lib/node_exporter/textfile"
PROM_FILE="${PROM_DIR}/dl380_r9700_guard.prom"

for bdf in "${PCIE_BDFS[@]}"; do
  ctrl="/sys/bus/pci/devices/${bdf}/power/control"
  if [[ -w "${ctrl}" ]]; then
    current_ctrl="$(<"${ctrl}")"
    if [[ "${current_ctrl}" != "on" ]]; then
      printf 'on' > "${ctrl}"
    fi
  fi
done

hwmon_dir=""
for _ in $(seq 1 10); do
  for candidate in /sys/bus/pci/devices/"${GPU_BDF}"/hwmon/hwmon*; do
    if [[ -d "${candidate}" && -e "${candidate}/power1_cap" ]]; then
      hwmon_dir="${candidate}"
      break
    fi
  done
  if [[ -n "${hwmon_dir}" ]]; then
    break
  fi
  sleep 0.5
done

cap_uw=0
avg_uw=0
cap_min_uw=0
cap_max_uw=0
applied_target_uw="${TARGET_CAP_UW}"
gpu_present=0
healthy=0

if [[ -d "/sys/bus/pci/devices/${GPU_BDF}" ]]; then
  gpu_present=1
fi

if [[ -n "${hwmon_dir}" ]]; then
  if [[ -r "${hwmon_dir}/power1_cap_min" ]]; then
    cap_min_uw="$(<"${hwmon_dir}/power1_cap_min")"
  fi
  if [[ -r "${hwmon_dir}/power1_cap_max" ]]; then
    cap_max_uw="$(<"${hwmon_dir}/power1_cap_max")"
  fi
  if [[ "${cap_min_uw}" -gt 0 && "${applied_target_uw}" -lt "${cap_min_uw}" ]]; then
    applied_target_uw="${cap_min_uw}"
  fi
  if [[ "${cap_max_uw}" -gt 0 && "${applied_target_uw}" -gt "${cap_max_uw}" ]]; then
    applied_target_uw="${cap_max_uw}"
  fi

  current_cap="$(<"${hwmon_dir}/power1_cap")"
  if [[ "${current_cap}" != "${applied_target_uw}" ]]; then
    printf '%s' "${applied_target_uw}" > "${hwmon_dir}/power1_cap"
  fi
  cap_uw="$(<"${hwmon_dir}/power1_cap")"

  if [[ -r "${hwmon_dir}/power1_average" ]]; then
    avg_uw="$(<"${hwmon_dir}/power1_average")"
  elif [[ -r "${hwmon_dir}/power1_input" ]]; then
    avg_uw="$(<"${hwmon_dir}/power1_input")"
  fi
fi

gpu_ctrl="unknown"
gpu_rt_status="unknown"
if [[ -r "/sys/bus/pci/devices/${GPU_BDF}/power/control" ]]; then
  gpu_ctrl="$(<"/sys/bus/pci/devices/${GPU_BDF}/power/control")"
fi
if [[ -r "/sys/bus/pci/devices/${GPU_BDF}/power/runtime_status" ]]; then
  gpu_rt_status="$(<"/sys/bus/pci/devices/${GPU_BDF}/power/runtime_status")"
fi

if [[ "${gpu_present}" -eq 1 && "${gpu_ctrl}" == "on" && "${gpu_rt_status}" == "active" && "${cap_uw}" -gt 0 && "${cap_uw}" -le "${applied_target_uw}" ]]; then
  healthy=1
fi

now_ts="$(date +%s)"
mkdir -p "${PROM_DIR}"
tmp_prom="${PROM_FILE}.tmp.$$"
cat > "${tmp_prom}" <<EOF
# HELP darwin_dl380_r9700_guard_healthy Whether DL380 R9700 PCIe power/control=on, runtime_status=active, and power1_cap<=210W are enforced.
# TYPE darwin_dl380_r9700_guard_healthy gauge
darwin_dl380_r9700_guard_healthy{bdf="${GPU_BDF}",control="${gpu_ctrl}",runtime_status="${gpu_rt_status}"} ${healthy}
# HELP darwin_dl380_r9700_power_cap_microwatts Enforced AMD R9700 power1_cap in microwatts.
# TYPE darwin_dl380_r9700_power_cap_microwatts gauge
darwin_dl380_r9700_power_cap_microwatts{bdf="${GPU_BDF}"} ${cap_uw}
# HELP darwin_dl380_r9700_power_average_microwatts Observed AMD R9700 power average in microwatts.
# TYPE darwin_dl380_r9700_power_average_microwatts gauge
darwin_dl380_r9700_power_average_microwatts{bdf="${GPU_BDF}"} ${avg_uw}
# HELP darwin_dl380_r9700_guard_last_emit_unixtime Unix timestamp when DL380 R9700 power/BACO guard metrics were last emitted.
# TYPE darwin_dl380_r9700_guard_last_emit_unixtime gauge
darwin_dl380_r9700_guard_last_emit_unixtime{bdf="${GPU_BDF}"} ${now_ts}
EOF
mv -f "${tmp_prom}" "${PROM_FILE}"

echo "[r9700-guard] bdf=${GPU_BDF} control=${gpu_ctrl} runtime_status=${gpu_rt_status} power1_cap=${cap_uw}uW avg=${avg_uw}uW healthy=${healthy}"
if [[ "${gpu_present}" -eq 1 && "${healthy}" -ne 1 ]]; then
  exit 1
fi
