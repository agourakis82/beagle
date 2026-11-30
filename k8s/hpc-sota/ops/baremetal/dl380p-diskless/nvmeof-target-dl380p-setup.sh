#!/bin/bash
# Persistent NVMe/TCP root target for HPE DL380 Gen10 Plus serial 2M221201BL.
set -euo pipefail

NQN="nqn.2026-10.dev.sounio:boot-dl380p-2m221201bl"
IMAGE="/mnt/hpc-local-nvme/nvmeof-boot-dl380p-2m221201bl.img"
SIZE="128G"
CFG="/sys/kernel/config/nvmet"

modprobe nvmet
modprobe nvmet-tcp
modprobe nvmet-rdma || true

if [[ ! -e "$IMAGE" ]]; then
  fallocate -l "$SIZE" "$IMAGE"
  chmod 0600 "$IMAGE"
fi

mkdir -p "$CFG/subsystems/$NQN/namespaces/1"
echo 1 > "$CFG/subsystems/$NQN/attr_allow_any_host"

if [[ "$(cat "$CFG/subsystems/$NQN/namespaces/1/enable" 2>/dev/null || echo 0)" != 1 ]]; then
  echo -n "$IMAGE" > "$CFG/subsystems/$NQN/namespaces/1/device_path"
  echo 1 > "$CFG/subsystems/$NQN/namespaces/1/enable"
fi

ensure_tcp_port() {
  local id="$1" address="$2"
  local port="$CFG/ports/$id"

  mkdir -p "$port"
  echo ipv4 > "$port/addr_adrfam" 2>/dev/null || true
  echo tcp > "$port/addr_trtype" 2>/dev/null || true
  echo "$address" > "$port/addr_traddr" 2>/dev/null || true
  echo 4420 > "$port/addr_trsvcid" 2>/dev/null || true
  [[ -L "$port/subsystems/$NQN" ]] || \
    ln -s "$CFG/subsystems/$NQN" "$port/subsystems/$NQN"
}

link_existing_port() {
  local id="$1"
  local port="$CFG/ports/$id"

  [[ -d "$port" ]] || return 0
  [[ -L "$port/subsystems/$NQN" ]] || \
    ln -s "$CFG/subsystems/$NQN" "$port/subsystems/$NQN"
}

# Existing storage TCP and RDMA listeners on r740.
link_existing_port 1
link_existing_port 3

# Bootstrap and underlay paths. The storage path remains preferred after boot.
ensure_tcp_port 4 192.168.3.168
ensure_tcp_port 5 10.100.100.4

echo "nvmet root target ready: $NQN"
