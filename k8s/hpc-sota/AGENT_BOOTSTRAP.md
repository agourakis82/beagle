# HPC Agent Bootstrap

This is the shortest safe path for an agent entering the Beagle AI/HPC lab.

Read this before touching the stack.

Then read:

1. [DEV_WORKFLOW.md](/home/devsounio/beagle/k8s/hpc-sota/DEV_WORKFLOW.md)
2. [AGENTS.md](/home/devsounio/beagle/k8s/hpc-sota/AGENTS.md) or [CLAUDE.md](/home/devsounio/beagle/k8s/hpc-sota/CLAUDE.md)
3. [STACK_SEMAPHORE.md](/home/devsounio/beagle/k8s/hpc-sota/STACK_SEMAPHORE.md)
4. [PROJECT_ONBOARDING_BLUEPRINT.md](/home/devsounio/beagle/k8s/hpc-sota/PROJECT_ONBOARDING_BLUEPRINT.md) if the task is about admitting, shaping, or promoting another project
5. the exact track README you are changing
6. if the task touches a personal Tailnet control surface:
   - [TAILNET_DIRECT_CLUSTER_ACCESS.md](/home/devsounio/beagle/k8s/hpc-sota/TAILNET_DIRECT_CLUSTER_ACCESS.md)
7. if the task touches GPU ownership, serving/batch transitions, or Slurm/Kueue
   architecture:
   - [SOTA_CLUSTER_ARCHITECTURE_2026.md](/home/devsounio/beagle/k8s/hpc-sota/SOTA_CLUSTER_ARCHITECTURE_2026.md)
   - [SOTA_REALITY_GAP_2026.md](/home/devsounio/beagle/k8s/hpc-sota/SOTA_REALITY_GAP_2026.md)

## What is actually live

These are real, proven lanes, not design docs:

- `K8s + JobSet + Kueue + OrangeFS`
- `Slurm/Slinky + OrangeFS + K8s`

These workload tracks are green:

- `pbpk`
- `omics`
- `pl-runtime`

These operational proofs are green:

- OrangeFS shared data plane
- Kubernetes training canary
- Slurm QoS proof (`burst > normal`)
- Slurm GPU scheduling
- real CUDA compute in Slurm via PyTorch
- Tailscale node-agnostic access for Sounio workspace and Grafana

## First mental model

Always decide the lane first.

Use Kubernetes when the task is about:

- distributed training
- `JobSet`
- `Kueue`
- cluster-native experiments
- controller behavior

Use Slurm when the task is about:

- HPC batch
- `PBPK`
- `omics`
- `pl-runtime`
- QoS
- partitions
- accounting
- queue semantics

## Cluster Compute, Storage & Accelerator Reference (2026-11-30)

- **Partitions & Nodes (`MpiDefault=pmix`, `PropagateResourceLimitsExcept=MEMLOCK` -> `ulimit -l = unlimited`):**
  - `cpu-hpc` (`OverSubscribe=NO DefMemPerCPU=2048`): `dl380p-dl380p-proxmox` (`96` CPUs, `102400M`, `16Gi` `/dev/shm`), `dl380-dl380-proxmox` (`96` CPUs, `96000M`, `16Gi` `/dev/shm`), `gpuorangefs-multi-r740-proxmox` (`128` CPUs, `307200M`, `32Gi` `/dev/shm`). Note: `cpu-ops` (`t560-proxmox`) is hardware-drained; always submit heavy CPU work to `cpu-hpc`.
  - `gpu-orangefs` (`OverSubscribe=NO DefMemPerCPU=4096`):
    - `gpuorangefs-5860-proxmox`: `--gres=gpu:rtx4000ada:1` (`163840M`, NUMA 0 `0-11`, `16Gi` `/dev/shm`)
    - `gpuorangefs-r770-proxmox`: `--gres=gpu:l4:1` (`57344M`, NUMA 1 odd cores `1,3..127`, `8Gi` `/dev/shm`)
    - `gpuorangefs-multi-r740-proxmox`: `--gres=gpu:a5000:1` (NUMA 0 even) & `--gres=gpu:quadro_rtx_8000:1` (NUMA 1 odd) (`307200M`, `32Gi` `/dev/shm`)
    - `gpuorangefs-multi-spark-8e54`, `gpuorangefs-multi-spark-3c59`: `--gres=gpu:gb10:1` (`124608M` each, ARM64 Grace Blackwell)
  - `spark-pair`: `gpuorangefs-multi-spark-8e54` + `gpuorangefs-multi-spark-3c59` (ARM64, `200G` RoCE `rocep1s0f1` `109.02 Gb/s` peak RDMA, `--mpi=pmix`, native `gcc 13.3.0`/`g++`/`make`/`numactl`/`ib_write_bw`, `4.5 TiB` kernel CephFS `/orangefs/training`).
  - `fpga`: `dl380-dl380-proxmox` (NUMA 1 `24-47,72-95`): `--gres=fpga:u250:1` (Xilinx Alveo U250, XRT `2.23.0` via `TaskProlog`) & `--gres=gpu:radeon:1`.
- **QOS Hierarchy (`sacctmgr`):** `burst` (`300`, `cpu=256,mem=512G,gres/gpu=4..6`) > `gpuorangefs` (`200`) > `selfcompile` (`150`) > `cpuops` (`100`, `cpu=256,mem=400G`) > `normal` (`50`) > `long` (`25`) > `serving` (`5`).
- **`[GPU-GUARD]` & `TaskProlog`:** `prolog-90-dcgm.sh` rejects Slurm GPU jobs when K8s/host inference holds `> 4096 MiB` VRAM (`r740`, `spark-3c59`); `TaskProlog=/usr/local/bin/darwin-task-prolog.sh` sets `OMP/OPENBLAS/MKL_NUM_THREADS`, XRT `PATH`, `UCX_WARN_UNUSED_ENV_VARS=n`, `NCCL_IB_DISABLE=0`.
- **3-Tier Storage:** `/dev/shm` = genuine RAM `tmpfs` (`8–32 GiB`, Epilog-cleaned); `/tmp` & `/scratch` = node-local NVMe (Epilog-cleaned); `/orangefs/training` = `4.5 TiB` kernel CephFS across all workers.
- **Kueue (`ClusterQueue/sounio-hpc`):** `cpu-any` (`384 CPU / 1024Gi`), `cpu-batch-r770` (`64 / 256Gi`), `cpu-tas` (`64 / 256Gi`), `gpu-any` (`6`), `gpu-l4` (`1`), `gpu-rtx-4000-ada` (`1`), `gpu-rtx-a5000` (`2`), `gpu-quadro-rtx-8000` (`1`), `gpu-gb10` (`2`), `fpga-u250`.

## Current control-plane truths

These are the truths agents should not casually fight:

- machine-level source of truth: `/home/devsounio`
- live lab root: `/home/devsounio/beagle/k8s/hpc-sota`
- current Slurm accounting source of truth: externalized K8s MariaDB candidate via `slurmdbd-mariadb-ext.darwin.lan`
- current worker-safe Kubernetes API endpoint: `https://k8s-api.darwin.lan:6443`
- current worker resolution for that endpoint: `k8s-api.darwin.lan -> 10.100.100.2`
- current Tailnet direct-access strategy for trusted personal machines: advertise
  the Kubernetes underlay `10.100.100.0/24` and keep using
  `https://k8s-api.darwin.lan:6443`
- do not casually revert workers back to `https://192.168.3.169:6443` until that path is repaired
- `192.168.3.169` remains the Proxmox/t560 management IP on `vmbr0`; this workaround does not change the host management surface
- root cause of the earlier worker outage: `t560` was accepting the overlapping Tailscale subnet route `192.168.3.0/24`, which hijacked replies for the management LAN away from `vmbr0`
- current safety setting on `t560`: `tailscale set --accept-routes=false`
- `slurm-pilot-mariadb` remains a dormant migration artifact at `0/0`
- `slurm-pilot-mariadb-ext` is the active live backend:
  - current state is `1/1 Running`
  - stable alias: `slurmdbd-mariadb-ext.darwin.lan`
  - latest preflight against that alias is green
  - `slurmdbd` currently points at that alias
- current Sounio implementation source of truth: `/home/devsounio/sounio`
- current Sounio dev branch: `integration/sounio-dev-ready-base`
- current Sounio workspace surface: `sounio-workspace-control` behind stable service `sounio-workspace`
- current GPU ownership rule: a GPU may be physically present, admitted to
  Slurm, consumed by a Kubernetes pod, or leased for serving/batch; agents must
  report all of those layers before claiming capacity
- official GPU ownership entrypoint:
  - `/home/devsounio/beagle/k8s/hpc-sota/ops/gpu-lease status`
  - `/home/devsounio/beagle/k8s/hpc-sota/ops/gpu-lease refresh`
  - state file: `/home/devsounio/projects/sounio/GPU_LEASES.json`
- if workspace tailnet services ever show `IngressSvcNoBackendsConfigured`
  while the control workspace is healthy, verify the VIP dataplane before touching the
  workspace itself; a known operator churn mode can leave stale workspace
  tailnet `Service` status that is repaired by recreating only:
  - `beagle/sounio-workspace-tailnet-http`
  - `beagle/sounio-workspace-tailnet-ssh`
  - use:
    - `/home/devsounio/beagle/k8s/hpc-sota/ops/repair-workspace-tailnet-services.sh`

## The commands agents should start with

From the lab root:

```bash
cd /home/devsounio/beagle/k8s/hpc-sota
./ops/hpc-bootstrap.sh
./ops/gpu-lease status
./ops/supercomputer-readiness/sota-readiness-doctor.sh
./ops/hpc-route-doctor.sh
./ops/slurmdbd-backend-doctor.sh
./ops/workspace-platform-doctor.sh
source ops/lab-ops.sh
lab_status
lab_slurm_status
lab_orangefs_status
```

That is the minimum safe health check before changing scheduler, workload, or storage behavior.

Note:

- `ops/lab-ops.sh` assumes non-interactive SSH access to `OPS_HOST`
- if that SSH trust is not in place, prefer the local read-only entrypoints first

If you want one combined read-only entrypoint from anywhere on the machine:

```bash
/home/devsounio/bootstrap-dev-plane.sh
```

What the bootstrap/doctor pair now answers quickly:

- whether you are talking to the cluster locally or through the remote ops host
- whether `k8s-api.darwin.lan` still resolves and routes to `10.100.100.2`
- whether the Kubernetes API is answering `/readyz`
- whether Kueue, Slurm, OrangeFS, Grafana, and the Sounio workspace surface are visible
- whether the current `slurmdbd` backend still has a viable read and rollback path
- whether the workspace platform catalog and promoted workspace surfaces are healthy enough to admit another project

If you only want one read-only command to orient yourself, start with:

```bash
cd /home/devsounio/beagle/k8s/hpc-sota
./ops/hpc-bootstrap.sh
./ops/gpu-lease status
./ops/supercomputer-readiness/sota-readiness-doctor.sh
./ops/hpc-route-doctor.sh
./ops/slurmdbd-backend-doctor.sh
./ops/workspace-platform-doctor.sh
```

## The commands agents should prefer

### Slurm lane

```bash
source ops/lab-ops.sh
lab_copy_and_run slurm-pilot/scripts/55-submit-pbpk-cpuops.sh
lab_copy_and_run slurm-pilot/scripts/57-submit-omics-cpuops.sh
lab_copy_and_run slurm-pilot/scripts/58-submit-plruntime-gpuorangefs.sh
lab_copy_and_run slurm-pilot/scripts/64-submit-plruntime-torch-gpucompute.sh
lab_copy_and_run slurm-pilot/scripts/73-submit-spark-pair-roce-smoke.sh
lab_copy_and_run slurm-pilot/scripts/74-submit-fpga-u250-smoke.sh
```

### Kubernetes lane

```bash
bash orangefs-hybrid/run-k8s-orangefs-training-canary.sh
bash orangefs-hybrid/run-k8s-orangefs-cuda-pilot.sh
bash orangefs-hybrid/run-k8s-orangefs-artifact-probe.sh
```

## Golden rules

1. Prefer proven scripts over ad hoc commands.
2. Use local scratch first; promote durable outputs to OrangeFS.
3. Do not use OrangeFS as shared scratch by default.
4. For Sounio compile/run pipelines, do not trust PVFS2 for active `.sio`
   inputs, `.stdout` aggregation trees, or intermediate readback unless the
   exact path has been re-proven locally. Stage inputs locally, run locally,
   then publish results.
5. Do not run heavy Slurm GPU jobs and heavy K8s GPU jobs on the same nodes unless contention is intentional.
6. Do not touch `slurmdbd` migration artifacts during unrelated work.
7. If local `kubectl` is uncertain, use `ops/lab-ops.sh` rather than improvising.
8. If Sounio workspace behavior matters, read [WORKSPACE_K8S.md](/home/devsounio/projects/sounio/WORKSPACE_K8S.md) before editing workspace infrastructure.

## Observability and verification

Official Grafana endpoint:

- `http://darwin-grafana.tail21cbc4.ts.net`

Current top-tier dashboards:

- `Darwin HPC Control Room`
- `Darwin Sounio Dev Loop`
- `Darwin Slurm Ops`
- `Darwin Sounio Compiler Pipeline`

If something looks wrong, verify in this order:

1. `lab_status`
2. `lab_slurm_status`
3. `lab_orangefs_status`
4. [STACK_SEMAPHORE.md](/home/devsounio/beagle/k8s/hpc-sota/STACK_SEMAPHORE.md)
5. the exact submit script or manifest used
6. Grafana dashboards
7. only then infrastructure edits

## Agent checklist before edits

1. Identify the lane: K8s or Slurm.
2. Confirm source-of-truth docs for the target area.
3. Run the health checks.
4. Use the smallest proven workload or smoke first.
5. Keep artifacts and evidence.

## Agent checklist after edits

1. Re-run health checks.
2. Re-run the smallest relevant proven workload.
3. Confirm artifacts or metrics moved as expected.
4. Update the nearest README if behavior changed.
5. Call out any yellow-zone risk explicitly.

## Yellow zones

These files are not casual edit targets:

- [slurm-pilot/SLURMDBD_EVOLUTION.md](/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/SLURMDBD_EVOLUTION.md)
- [slurm-pilot/values/mariadb-values.yaml](/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/values/mariadb-values.yaml)
- [slurm-pilot/values/slurm-pilot-values.external-db.example.yaml](/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/values/slurm-pilot-values.external-db.example.yaml)
- [beagle/k8s/sounio-workspace/configmap.yaml](/home/devsounio/beagle/k8s/sounio-workspace/configmap.yaml)
- [projects/sounio/WORKSPACE_K8S.md](/home/devsounio/projects/sounio/WORKSPACE_K8S.md)

Only touch them when the task is explicitly about migration, workspace bootstrap, or platform resilience.
