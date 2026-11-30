# Local NVMe Tier on `r740-proxmox`

This layer is the fast local tier for April 2026 cluster work:

- very high IOPS scratch
- dataset shard cache close to GPU
- checkpoint spill and resume cache
- image and wheel cache near the training node

It is intentionally **node-local**, not a durable shared replacement for Ceph.

## NVMe-oF (2026-09-14)

There is a live NVMe-oF export of a 200G XFS image on this same Intel P4510:

- target: `r740-proxmox` `nvmet` NQN `nqn.2026-08.dev.sounio:scratch-t560`
- backing: `/mnt/hpc-local-nvme/nvmeof-scratch.img`
- ports: TCP `10.200.0.4:4420`, TCP `10.210.0.4:4420`, **RDMA `10.200.0.4:4420`**
- RoCE is on the mlx5 PF (`nic4`/`nic3`/`nic7`/`ens5f1np1`), not on `vmbr200`. Host `10.200.0.x` lives on the PF so IPv4 GIDs exist. `vmbr200`/`vmbr1` kept as empty bridges. k8s macvlan altname `gpufabricbr0` follows the PF.
- persistent target: `nvmeof-target.service`
- working initiator + mount: `r770-proxmox:/mnt/nvmeof-scratch` (`nvmeof-initiator.service`)
- working initiator, **do not mount** (XFS is not clustered): `dl380-proxmox` via 10.210
- initiators on `t560` and `5860` via `10.200` (connected 2026-09-14 after VLAN 200)
- Arista `vlan 200 STORAGE-FABRIC` is native on GPU/storage 100G ports (`Et11/1`, `Et19/1`, `Et31/1`, `Et32/1`, `Po13`). Saved in `projects/darwin-cluster/arista-running-20260914-vlan200.cfg`

Do not mount the same XFS namespace on two hosts.

## Live host path

- node: `r740-proxmox`
- mount: `/mnt/hpc-local-nvme`
- filesystem: `xfs`

Subdirectories created on the host:

- `/mnt/hpc-local-nvme/scratch`
- `/mnt/hpc-local-nvme/datasets-cache`
- `/mnt/hpc-local-nvme/checkpoints-cache`
- `/mnt/hpc-local-nvme/images-cache`
- `/mnt/hpc-local-nvme/exports`

## Kubernetes objects

- [StorageClass](/home/devsounio/beagle/k8s/hpc-sota/storage/local-nvme/storageclass-local-nvme-r740.yaml)
- [PersistentVolume](/home/devsounio/beagle/k8s/hpc-sota/storage/local-nvme/pv-local-nvme-r740-scratch.yaml)
- [example PVC](/home/devsounio/beagle/k8s/hpc-sota/storage/local-nvme/pvc-local-nvme-r740-scratch.example.yaml)

## Design intent

Use this tier for:

- preprocessing
- shard-local dataset copies
- checkpoint staging before pushing to durable storage
- bursty training artifacts that do not belong on the durable tier

Do not treat this as the only copy of important data.
