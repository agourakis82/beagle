# Retired `sounio-workspace` Manifests

The legacy `Deployment/sounio-workspace` and `ConfigMap` here have been retired and replaced by the promoted `StatefulSet/sounio-workspace-control` managed under [beagle/k8s/workspace-platform/](/home/devsounio/beagle/k8s/workspace-platform/README.md).

`no-ssh-password-auth-policy.yaml` remains active at the parent directory (`sounio-workspace/`). Do not reapply `retired/` manifests against live `beagle` (`sounio-workspace-contract-doctor.sh` forbids resurrecting `Deployment/sounio-workspace`).
