# SOTA HPC Upgrade Pack

This package turns the current lab into the next-tier HPC/AI platform:

- `JobSet + Kueue` for GPU-aware admission and fairness
- storage classes by workload role (`workspace`, `dataset`, `checkpoint`, `scratch`)
- `GPU Operator + Network Operator` path for GPUDirect RDMA / DMA-BUF
- runbooks to promote the lab from "strong AI cluster" to "serious HPC fabric"
- a hands-on dev playbook for humans and agents:
  - [DEV_WORKFLOW.md](/home/devsounio/beagle/k8s/hpc-sota/DEV_WORKFLOW.md)
  - [AGENTS.md](/home/devsounio/beagle/k8s/hpc-sota/AGENTS.md)
  - [CLAUDE.md](/home/devsounio/beagle/k8s/hpc-sota/CLAUDE.md)
  - [STACK_SEMAPHORE.md](/home/devsounio/beagle/k8s/hpc-sota/STACK_SEMAPHORE.md)
  - [PROJECT_ONBOARDING_BLUEPRINT.md](/home/devsounio/beagle/k8s/hpc-sota/PROJECT_ONBOARDING_BLUEPRINT.md)
  - [TAILNET_DIRECT_CLUSTER_ACCESS.md](/home/devsounio/beagle/k8s/hpc-sota/TAILNET_DIRECT_CLUSTER_ACCESS.md)
  - [SOTA_CLUSTER_ARCHITECTURE_2026.md](/home/devsounio/beagle/k8s/hpc-sota/SOTA_CLUSTER_ARCHITECTURE_2026.md)
  - [SOTA_REALITY_GAP_2026.md](/home/devsounio/beagle/k8s/hpc-sota/SOTA_REALITY_GAP_2026.md)

## Session front door

Before touching the stack, read these in order:

1. [AGENT_BOOTSTRAP.md](/home/devsounio/beagle/k8s/hpc-sota/AGENT_BOOTSTRAP.md)
2. [STACK_SEMAPHORE.md](/home/devsounio/beagle/k8s/hpc-sota/STACK_SEMAPHORE.md)
3. [DEV_WORKFLOW.md](/home/devsounio/beagle/k8s/hpc-sota/DEV_WORKFLOW.md)
4. [PROJECT_ONBOARDING_BLUEPRINT.md](/home/devsounio/beagle/k8s/hpc-sota/PROJECT_ONBOARDING_BLUEPRINT.md)
5. [TAILNET_DIRECT_CLUSTER_ACCESS.md](/home/devsounio/beagle/k8s/hpc-sota/TAILNET_DIRECT_CLUSTER_ACCESS.md)

The semaphore is the shortest honest answer to:

- what is green
- what is yellow
- what is red
- what an agent should re-check before edits

## Design goals

- Keep interactive workspaces isolated from heavy training jobs
- Admit GPU work intentionally instead of first-come/first-served chaos
- Separate storage semantics for:
  - long-lived datasets
  - resumable checkpoints
  - disposable scratch
  - durable workspaces
- Move toward the official NVIDIA path for GPUDirect RDMA

## Directory layout

- `kueue/`
  - cluster queues, local queues, resource flavors, and priority classes
- `storage/`
  - Ceph RBD storage classes specialized by durability and reclaim behavior
- `gpu-operators/`
  - conservative example values/manifests for GPU Operator and Network Operator
- `SUPERCOMPUTING_LAB_ARCHITECTURE_2026.md`
  - target hybrid blueprint for `K8s + Slurm + OrangeFS + Ceph + NVMe`
- `SOTA_CLUSTER_ARCHITECTURE_2026.md`
  - current 2026 SOTA comparison for Slurm/Kueue/GPU leases, and the target
    contract for moving GPUs between serving, batch, maintenance, and
    quarantine
- `SOTA_REALITY_GAP_2026.md`
  - honest operator backlog for the pieces that are live-but-not-SOTA yet:
    DRA, topology-aware Kueue, Slurm topology, RDMA proof, storage growth,
    node lifecycle, and scheduler-native observability
- `GPU_RESOURCE_DOMAINS.yaml`
  - declarative map of the current GPU topology/resource domains; keep this
    aligned with Kueue ResourceFlavors and `gpu-lease` state
- `slurm-pilot/`
  - no-BS pilot for `cert-manager + slurm-operator + Slurm cluster` on top of
    the current lab, with OrangeFS mounted into Slurm login/compute pods,
    `slurmdbd` accounting live, accounts/QoS for the domain tracks, and
    PBPK/omics/PL-runtime batch workloads already proven
- `ops/`
  - operator-facing shell helpers for remote control-plane access through `t560`
  - includes [ops/hpc-bootstrap.sh](/home/devsounio/beagle/k8s/hpc-sota/ops/hpc-bootstrap.sh) for a read-only agent bootstrap snapshot
  - includes [ops/darwin-control-plane-status.sh](/home/devsounio/beagle/k8s/hpc-sota/ops/darwin-control-plane-status.sh) for the fast live inventory that agents should run before making cluster/project-control decisions
  - includes [ops/gpu-lease](/home/devsounio/beagle/k8s/hpc-sota/ops/gpu-lease) for the official serving/Slurm GPU ownership contract; use `ops/gpu-lease status` before claiming GPU capacity and `ops/gpu-lease refresh` to update `/home/devsounio/projects/sounio/GPU_LEASES.json`
  - Project Cockpit exposes the same contract at `GET /api/cluster/ops/gpu-leases`
    and gates transitions through `POST /api/cluster/ops/gpu-leases/<node>/preview`
    followed by Action Ledger-confirmed `POST /api/cluster/ops/gpu-leases/<node>/apply`
  - `darwin-control-plane-status.sh` intentionally queries Slurm through the
    `slurm-pilot` login pod; the old host-local Slurm services on `t560` are
    stopped and masked so they cannot be mistaken for the live scheduler
- `workloads/`
  - domain tracks for `pbpk`, `omics`, and `pl-runtime`
- `PROJECT_ONBOARDING_BLUEPRINT.md`
  - canonical phase/checklist for bringing a new Darwin/Sounio project into the
    cluster with lane choice, workspace choice, canary, rollback, and handoff

## Rollout order

1. Apply `storage/` classes
2. Install Kueue CRDs/controller, then apply `kueue/`
3. Move distributed training jobs from raw `JobSet` to `suspend + Kueue admission`
4. Promote GPU networking from the current pilot to the official operator path
5. Validate GPUDirect RDMA on `10.210`

## Current cluster fit (`2026-11-30` — Phases 1–9 Live)

This pack reflects the live 8-node hybrid Kubernetes (`v1.35.5`) + Slurm (`slurm-pilot`, `25.11`) + CephFS (`4.5 TiB`) + RoCE fabric:

- K8s underlay on `10.100.100.0/24` (`k8s-api.darwin.lan:6443`)
- Dedicated MTU-9000 RoCE GPU fabric on `10.210.0.0/24` (`21.84 Gbps` socket TX, `0%` loss) + `200G` Spark RoCE (`rocep1s0f1`, `109.02 Gb/s` peak RDMA)
- Service/egress fabric on `10.30.0.0/24`
- Shared training storage: `4.5 TiB` kernel `ceph` at `/orangefs/training` across all `7/7` active Slurm workers (`dl380`, `dl380p`, `5860`, `r770`, `r740`, `spark-8e54`, `spark-3c59`) + RAM `tmpfs` `/dev/shm` (`8–32 GiB`) + node-local NVMe `/scratch`
- Compute & accelerator nodes (`[GPU_RESOURCE_DOMAINS.yaml](/home/devsounio/beagle/k8s/hpc-sota/GPU_RESOURCE_DOMAINS.yaml)`):
  - `r770-proxmox` -> `NVIDIA L4` (`--gres=gpu:l4:1`, NUMA 1)
  - `r740-proxmox` -> `NVIDIA RTX A5000` (`--gres=gpu:a5000:1`, NUMA 0) + `NVIDIA Quadro RTX 8000` (`--gres=gpu:quadro_rtx_8000:1`, NUMA 1)
  - `5860-proxmox` -> `NVIDIA RTX 4000 Ada` (`--gres=gpu:rtx4000ada:1`, NUMA 0)
  - `spark-8e54` & `spark-3c59` -> `2x NVIDIA GB10` Grace Blackwell ARM64 (`--gres=gpu:gb10:1`, partition `spark-pair` + `gpu-orangefs`)
  - `dl380-proxmox` -> `AMD Radeon` (`--gres=gpu:radeon:1`) + `Xilinx Alveo U250` (`--gres=fpga:u250:1`, partition `fpga` + `cpu-hpc`, `96` CPUs)
  - `dl380p-proxmox` -> `96` CPUs, `102400M` Slurm (`partition cpu-hpc`)
  - `t560-proxmox` -> hardware-drained (`DIMM B1` + `/dev/sde` pending physical swap; software-isolated via `memmap` + `AllowedMemoryNodes=0`)

## Why this is the next right step

What we have now is strong. What this adds is operational discipline:

- GPU queues and flavors instead of ad hoc placement
- storage contracts by workload role
- official GPU/RDMA operator path instead of one-off substrate tuning
