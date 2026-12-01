# Supercomputing Lab Architecture 2026

## Goal

This is the strongest realistic architecture for the current lab if the target
is not merely "Kubernetes with GPUs" but a real hybrid AI/HPC platform.

It assumes:

- Kubernetes remains the platform control plane
- OrangeFS remains the shared AI/HPC data plane
- local NVMe remains the hot ephemeral tier
- Slurm is added as the classical HPC scheduling plane

## Core design

### 1. Platform plane

Use Kubernetes for:

- cluster lifecycle
- service discovery
- observability
- operators
- multi-tenant application plumbing
- ingress, auth, dashboards, APIs, notebooks, and internal services

Keep using:

- `JobSet`
- `Kueue`
- `RuntimeClass nvidia`
- Multus GPU fabric

This is the right substrate for cloud-native AI work.

### 2. HPC scheduling plane

Add Slurm for:

- partitioned HPC queues
- reservations
- fair-share / accounting
- `sbatch`, `srun`, `squeue`
- classical MPI/HPC workflows
- node-exclusive long-running training or simulation jobs

Best target model:

- Slurm on Kubernetes through the SchedMD Kubernetes path
- Slurm as an HPC scheduler beside Kubernetes-native batch, not a full
  replacement for Kubernetes

### 3. Shared storage plane

Use OrangeFS for:

- datasets
- checkpoints
- shared AI/HPC artifacts
- cross-node durable job state

Current architecture note (`2026-11-30` — Phases 1–9 Live):

- the legacy `933G` two-server PVFS2 OrangeFS island has been retired in favor of the `4.5 TiB` CephFS subvolume (`/volumes/slurm/training/50385ce0-74ed-41d9-9563-36b88318683b`) mounted at `/orangefs/training` via kernel `ceph` across all `7/7` active Slurm workers (`dl380`, `dl380p`, `5860`, `r770`, `r740`, `spark-8e54`, `spark-3c59`) and `/var/lib/cephfs-slurm/training` on hosts
- every Slurm worker provides genuine RAM `tmpfs` `/dev/shm` (`8–32 GiB`, Epilog-cleaned) for NCCL/IPC/DataLoader and node-local NVMe `/scratch` & `/tmp` (`125 GiB–3.7 TiB`, Epilog-cleaned)
- `CronJob/clusterops-health-watch` verifies and self-heals `/orangefs/training` mounts, `MEMLOCK=unlimited`, `pireus-nss`, `TaskProlog`, and Spark ARM64 toolchains every 30 minutes

Use Ceph for:

- generic platform PVCs
- durable services that want CSI semantics
- boring storage that should stay boring

Use local NVMe for:

- scratch
- caches
- shard staging
- fast transient per-node data

### 4. Network plane

Keep the fabric split explicit:

- management / underlay
- service / cluster traffic
- GPU / RDMA fabric

The ideal long-term shape is:

- Kubernetes CNI for ordinary pod networking
- dedicated high-performance fabric for distributed training and HPC traffic
- explicit policy around which workloads get the fast fabric

### 5. Workload model

Use three workload classes:

#### Cloud-native AI jobs

Use:

- Kubernetes
- JobSet
- Kueue
- `torchrun`

Storage:

- OrangeFS datasets/checkpoints
- local scratch

#### Classical HPC jobs

Use:

- Slurm
- containerized executors where helpful
- direct node allocations where needed

Storage:

- OrangeFS shared HPC namespace
- local scratch

#### Platform services

Use:

- Kubernetes Deployments / StatefulSets
- Ceph-backed PVCs

Storage:

- Ceph
- local host storage only when intentionally simple

## Recommended topology

### Kubernetes remains the source of truth for:

- node registration
- GPU runtime plumbing
- network attachments
- metrics
- dashboards
- secrets/config

### Slurm becomes the source of truth for:

- HPC queue semantics
- reservations
- user-facing batch policy for supercomputing-style jobs

### OrangeFS becomes the source of truth for:

- shared training data
- checkpoints
- shared HPC artifact directories

## Why this is the "most badass" architecture

Because it avoids fake purity.

It does not try to force one tool to do every job:

- Kubernetes is better at platform operations
- Slurm is better at classical HPC scheduling
- OrangeFS is better at shared AI/HPC data paths than generic PVC thinking
- Ceph is better at boring CSI-backed service storage
- NVMe is better at hot transient locality

That division of labor is what makes the lab feel like a real supercomputing
platform instead of a patched-together GPU cluster.

## Rollout order

1. Keep OrangeFS as the shared AI/HPC data plane
2. Keep the current `JobSet + Kueue` path green
3. Add a Slurm pilot beside Kubernetes, not instead of it
4. Bind one or two real HPC-style workloads to Slurm
5. Keep Ceph as the service/PVC plane
6. Make local NVMe the official scratch/cache tier

The repo path for that pilot is now:

- [slurm-pilot/README.md](/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/README.md)

As of `2026-04-05`, that pilot is no longer just planned:

- `cert-manager` is installed
- `slurm-operator` is installed
- the Slurm pilot namespace is live
- the `gpu-orangefs`, `cpu-hpc` (`dl380`, `dl380p`, `r740`), `spark-pair` (`spark-8e54`, `spark-3c59`), and `fpga` (`dl380` U250) partitions are active across `7/7` Slurm workers backed by `4.50 TiB` kernel `ceph` `/orangefs/training` (`2026-12` SOTA state)
- an `sbatch` smoke job has successfully written into `/orangefs/training`
- `slurmdbd` is live with host-local MariaDB on `t560`
- the `cpu-ops` partition on `t560` is intentionally hardware-drained (`DIMM B1` + `/dev/sde`); PBPK, omics, and `long` CPU batch jobs submit to `cpu-hpc`
- a PBPK-style CPU batch job has completed through Slurm and written into
  OrangeFS
- an omics-style CPU batch job has completed through Slurm and written into
  OrangeFS
- a PL-runtime-style GPU batch job has completed through Slurm and written into
  OrangeFS
- Slurm accounts/QoS now encode the domain tracks:
  - `pbpk -> cpuops`
  - `omics -> cpuops`
  - `plruntime -> gpuorangefs`
- `PriorityWeightQOS = 10000` is now active, so QoS affects scheduling for
  real
- QoS tiers now exist for operations:
  - `burst`
  - `normal`
  - `long`
- the host MariaDB behind `slurmdbd` now has versioned hardening and daily
  backups
- the next resilience blueprint is captured in:
  - [SLURMDBD_EVOLUTION.md](/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/SLURMDBD_EVOLUTION.md)

## Official direction references

- PyTorch elastic / `torchrun`:
  - https://docs.pytorch.org/docs/stable/elastic/quickstart
  - https://docs.pytorch.org/docs/stable/elastic/train_script.html
- PyTorch distributed:
  - https://docs.pytorch.org/docs/stable/distributed.html
- Kueue:
  - https://kueue.sigs.k8s.io/
- JobSet:
  - https://kubernetes.io/blog/2025/03/23/introducing-jobset/
- Kubernetes Services / discovery:
  - https://kubernetes.io/docs/concepts/services-networking/service/
- SchedMD Slurm on Kubernetes / Slinky:
  - https://slurm.schedmd.com/kubernetes.html
  - https://slinky.schedmd.com/
