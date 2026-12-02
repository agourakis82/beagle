#!/bin/bash
# Exporta /sys/block/*/device/ioerr_cnt (hex) para o textfile collector do node_exporter.
set -u
OUT=/var/lib/node_exporter/textfile/disk_ioerr.prom
TMP=$(mktemp "${OUT}.XXXXXX")
{
echo "# HELP node_disk_ioerr_total SCSI/ATA I/O error count from /sys/block/<dev>/device/ioerr_cnt (resets on reboot)."
echo "# TYPE node_disk_ioerr_total counter"
echo "# HELP node_disk_iotmo_total SCSI/ATA I/O timeout count from /sys/block/<dev>/device/iotmo_cnt (resets on reboot)."
echo "# TYPE node_disk_iotmo_total counter"
for d in /sys/block/sd* /sys/block/nvme*; do
  [ -e "$d" ] || continue
  dev=$(basename "$d")
  for kind in ioerr iotmo; do
    f="$d/device/${kind}_cnt"
    [ -r "$f" ] || continue
    v=$(cat "$f" 2>/dev/null) || continue
    echo "node_disk_${kind}_total{device=\"$dev\"} $((v))"
  done
done
} > "$TMP" && chmod 644 "$TMP" && mv -f "$TMP" "$OUT"
