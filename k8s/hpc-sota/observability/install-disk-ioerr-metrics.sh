#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

SUDO=()
if [[ "${EUID}" -ne 0 ]]; then
  SUDO=(sudo -n)
fi

"${SUDO[@]}" install -d -m 0755 /var/lib/node_exporter/textfile
"${SUDO[@]}" install -m 0755 "${SCRIPT_DIR}/disk-ioerr-metrics.sh" /usr/local/bin/disk-ioerr-metrics.sh
"${SUDO[@]}" install -m 0644 "${SCRIPT_DIR}/disk-ioerr-metrics.service" /etc/systemd/system/disk-ioerr-metrics.service
"${SUDO[@]}" install -m 0644 "${SCRIPT_DIR}/disk-ioerr-metrics.timer" /etc/systemd/system/disk-ioerr-metrics.timer

"${SUDO[@]}" systemctl daemon-reload
"${SUDO[@]}" systemctl enable --now disk-ioerr-metrics.timer
"${SUDO[@]}" systemctl start disk-ioerr-metrics.service

echo "installed disk-ioerr-metrics timer/service"
