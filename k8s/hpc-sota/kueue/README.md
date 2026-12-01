# Kueue Admission Layer

This is the admission/governance layer for serious GPU usage.

## What this gives us

- named GPU flavors by SKU
- explicit quota per GPU class
- local queues per namespace/project
- priority classes for interactive, training, and batch work

## Apply order

1. Install Kueue controller:

```bash
/home/devsounio/beagle/k8s/hpc-sota/kueue/install-kueue.sh
```

This install path also reapplies the source-of-truth scheduling patch in:

- [/home/devsounio/beagle/k8s/hpc-sota/kueue/controller-manager-scheduling-patch.yaml](/home/devsounio/beagle/k8s/hpc-sota/kueue/controller-manager-scheduling-patch.yaml)

The intent is to keep the Kueue controller on healthy `heavy` nodes instead of
implicitly drifting back to `t560-proxmox`.

2. Apply priority classes:

```bash
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/priorityclasses.yaml
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/workloadpriorityclasses.yaml
```

3. Label the GPU fabric topology domain and apply the topology object:

```bash
kubectl label node r770-proxmox r740-proxmox 5860-proxmox \
  sounio.dev/gpu-fabric-domain=10-210 --overwrite

kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/topology.example.yaml
```

4. Apply the example Kueue objects after confirming CRDs are available:

```bash
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/resourceflavors.example.yaml
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/clusterqueue.example.yaml
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/localqueues.example.yaml
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/admissionchecks.example.yaml
```

5. Only after the operator-side reconciler is running, attach the admission
   check to GPU flavors:

```bash
kubectl apply -f /home/devsounio/beagle/k8s/hpc-sota/kueue/clusterqueue.with-admissioncheck.example.yaml
```

The reconciler/runbook is:

- [/home/devsounio/beagle/k8s/hpc-sota/ops/scheduler-readiness/FABRIC_STORAGE_ADMISSION.md](/home/devsounio/beagle/k8s/hpc-sota/ops/scheduler-readiness/FABRIC_STORAGE_ADMISSION.md)

## Notes (`2026-12-01` — 10 ResourceFlavors / 3 ResourceGroups Live)

- The manifests match the live 8-node cluster (`384` CPUs / `1024Gi`, `6` NVIDIA GPUs + `6000` RDMA slots across `r770`, `r740`, `5860`, `spark-8e54`, `spark-3c59`, plus `1` Xilinx Alveo U250 FPGA `sounio.dev/u250` on `dl380-proxmox`).
- Pair this with `JobSet` for distributed training.
- Kueue is the authority for Kubernetes workloads only. It does not admit,
  cancel, reserve, or preempt Slurm jobs in the current lab.
- Kueue `Topology/gpu-fabric-10-210` records current GPU fabric locality, but
  it is not a substitute for the `gpu-lease` Slurm/Kubernetes ownership guard.
- `AdmissionCheck/fabric-storage-readiness` is a seed object for the next
  controller. It is intentionally not referenced from `ClusterQueue/sounio-hpc`
  yet; adding it to `spec.admissionChecksStrategy` before the reconciler timer is
  enabled would hold GPU workloads indefinitely.
- The staged attachment manifest scopes the check to NVIDIA GPU flavors only (`gpu-any`, `gpu-l4`, `gpu-rtx-a5000`, `gpu-quadro-rtx-8000`, `gpu-rtx-4000-ada`, `gpu-gb10`). CPU-only
  and FPGA Kueue work do not wait on GPU fabric lease gates.
- The common GPU truth surface is:
  - `/home/devsounio/beagle/k8s/hpc-sota/ops/gpu-lease status`
  - `/home/devsounio/projects/sounio/GPU_LEASES.json`
- Keep Kueue `ResourceFlavor`s aligned with the physical lease domains:
  - `gpu-l4` -> `r770-proxmox`
  - `gpu-rtx-a5000` -> `r740-proxmox`
  - `gpu-quadro-rtx-8000` -> `r740-proxmox`
  - `gpu-rtx-4000-ada` -> `5860-proxmox`
  - `gpu-gb10` -> `spark-8e54` & `spark-3c59` (ARM64 Grace Blackwell)
  - `fpga-u250` -> `dl380-proxmox` (`sounio.dev/u250`)
  - `cpu-any` / `cpu-batch-r770` / `cpu-tas` -> CPU batch pools
- The heterogeneous GPU ResourceFlavors are bound to `Topology/gpu-fabric-10-210` through
  `spec.topologyName`, so Kueue has an explicit locality model for the MTU-9000 RoCE mesh.
- Do not increase Kueue GPU quota just because Slurm has admitted a node; the
  bridge between Kueue quota and Slurm lease state does not exist yet.
- The current heterogeneous training lane uses:
  - `cpu-any`
  - `gpu-any`
- Those flavors deliberately target the whole `gpu-batch` fleet so mixed-SKU
  multi-node smokes can be admitted.
- The first concrete JobSet example in this repo is:
  - `/home/devsounio/beagle/k8s/sounio-distributed-training/jobset-gpu-ddp-smoke-kueue.yaml`
- The matching helper script is:
  - `/home/devsounio/beagle/k8s/sounio-distributed-training/run-kueue-jobset-smoke.sh`
