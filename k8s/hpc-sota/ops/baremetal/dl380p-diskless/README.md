# DL380 Gen10 Plus diskless bootstrap

This lane is for HPE serial `2M221201BL`, iLO `192.168.3.154`. It must not be
confused with the live `dl380-proxmox` node, serial `2M290403R2`.

## Root namespace

- target host: `r740-proxmox`
- backing image: `/mnt/hpc-local-nvme/nvmeof-boot-dl380p-2m221201bl.img`
- reserved size: 128 GiB
- NQN: `nqn.2026-10.dev.sounio:boot-dl380p-2m221201bl`
- active bootstrap endpoint: `10.100.100.4:4420` over NVMe/TCP
- management endpoint: `192.168.3.168:4420` over NVMe/TCP, retained as a fallback
- storage endpoint: `10.200.0.4:4420` over NVMe/TCP, with RDMA available

The backing image is independent from Ceph OSDs and from the existing
`scratch-t560` NVMe-oF namespace.

## Safety boundary

Never install to an unverified local `/dev/sd*` device. During installation,
connect only the NQN above and verify its capacity is exactly 128 GiB before
partitioning it.

The server has no persistent local boot device. Its kernel and initramfs must
therefore remain available through PXE/HTTP boot or an iLO virtual boot image.
The initramfs must include `nvme-core`, `nvme-fabrics`, `nvme-tcp`, the network
driver, and an early userspace connection to the root namespace.

The single Broadcom 100 GbE port is cabled to native VLAN 100. PXE assigns
only MAC `e4:3d:1a:b3:bf:90` the fixed bootstrap address `10.100.100.6`; the
initramfs keeps that address while connecting the root namespace on
`10.100.100.4`.

## Current live state

- hostname: `dl380p-proxmox`
- Proxmox cluster: `pve100g`, node ID `6`
- active Corosync link: link 1 on `10.100.100.6`
- placeholder Corosync link 0: dummy interface `corosync0` on
  `10.255.255.6/32`; it is intentionally disconnected from the other nodes
- link speed: 100 Gb/s, full duplex
- root: NVMe/TCP from `10.100.100.4:4420`
- no local disk and no Ceph OSD have been admitted from this host

The BCM57504 firmware `231.1.162.1` reproducibly hit a `bnxt_en` TX watchdog
reset when Corosync link 0 used tagged VLAN 130 on the same physical port as
the NVMe/TCP root. Keep link 0 on the dummy interface until the adapter
firmware is upgraded and the tagged path is canary-tested again. The
initramfs also starts the NIC at MTU 9000, disables large-packet offloads, and
limits the root NVMe/TCP connection to one I/O queue. Cluster KNET uses manual
MTU 1400 (1285-byte data MTU after overhead).
