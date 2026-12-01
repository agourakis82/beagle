# Workload Tracks

These are the first promoted workload tracks on top of the current OrangeFS
baseline.

Shared baseline:

- Kubernetes for orchestration
- JobSet + Kueue for distributed and queued batch work
- OrangeFS for durable datasets and checkpoints
- local `emptyDir` or NVMe scratch for transient throughput
- GPU jobs using the `nvidia` runtime class and the current GPU-node policy

Tracks:

- [pbpk](/home/devsounio/beagle/k8s/hpc-sota/workloads/pbpk/README.md)
- [omics](/home/devsounio/beagle/k8s/hpc-sota/workloads/omics/README.md)
- [pl-runtime](/home/devsounio/beagle/k8s/hpc-sota/workloads/pl-runtime/README.md)
- [sounio-compiler-foundry](/home/devsounio/beagle/k8s/hpc-sota/workloads/sounio-compiler-foundry/README.md)

Current first-run status:

- `pbpk`: green
- `omics`: green
- `pl-runtime`: green
- `sounio-compiler-foundry`: dry-run and snapshot smoke green; live full
  compiler submission is intentionally operator-triggered

Current operational note (`2026-12-01` — CephFS + RoCE `10.210` Live):

- Shared datasets & checkpoints live on `4.5 TiB` CephFS (`/var/lib/cephfs-slurm/training/{datasets,checkpoints}` on compute hosts; `/orangefs/training` inside all `7/7` Slurm workers).
- GPU workloads attach to the MTU-9000 RoCE fabric `beagle/gpu-fabric-10-210`.
- Legacy PVFS2 (`orangefs-client-runtime.service` / `/var/lib/orangefs-lab/...`) has been retired.
