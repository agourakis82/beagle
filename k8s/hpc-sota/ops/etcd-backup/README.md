# `etcd` Disaster-Recovery & Off-Ceph Backup (`clusterops-archive`)

This directory stores the GitOps-captured Kubernetes manifests for the cluster's two-stage `etcd` disaster recovery pipeline in namespace `clusterops-archive`:

1. `CronJob/darwin-etcd-snapshot` (`36 */6 * * *`, pinned to `5860-proxmox`): saves and verifies `etcdutl snapshot status` into the LUKS-encrypted Ceph RBD PVC `darwin-etcd-20261120` (`30Gi`, `ceph-rbd-private-enc-ssd`).
2. `CronJob/darwin-etcd-offceph` (`46 */6 * * *`, pinned to `r740-proxmox`): verifies the latest encrypted snapshot, encrypts it with `age` (`AGE_PUBLIC_RECIPIENT` public key only; no private keys or Secrets stored here), and publishes it off-Ceph onto `/mnt/hpc-local-nvme/etcd-offline`.

Observability and paging for both CronJobs live in [darwin-etcd-backup-monitoring.yaml](file:///home/devsounio/beagle/k8s/hpc-sota/observability/darwin-etcd-backup-monitoring.yaml) and [darwin-infra-cronjob-rules.yaml](file:///home/devsounio/beagle/k8s/hpc-sota/observability/darwin-infra-cronjob-rules.yaml).
