#!/usr/bin/env bash
# Declarative drift check & snapshot exporter for slurm-pilot (never touches immutable JWT Secret).
set -euo pipefail

NS="slurm-pilot"
SNAP_DIR="/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/live-snapshot-20261127"
HOME_VALS="/home/devsounio/slurm-pilot-values/values.yaml"
REPO_VALS="/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/values/slurm-pilot-values.yaml"
MODE="${1:---status}"

case "$MODE" in
  --status|--verify)
    echo "=== Live Controller extraConf ==="
    kubectl -n "$NS" get controller slurm-pilot -o jsonpath='{.spec.extraConf}'
    echo ""
    echo "=== Live Nodes ==="
    kubectl -n "$NS" exec slurm-pilot-controller-0 -c slurmctld -- sinfo -N -o "%28N %15P %12T %10C %10m %28G %f"
    echo "=== Live Topology ==="
    kubectl -n "$NS" exec slurm-pilot-controller-0 -c slurmctld -- scontrol show topology
    echo "=== Values sync checksums ==="
    sha256sum "$HOME_VALS" "$REPO_VALS"
    ;;
  --export)
    mkdir -p "$SNAP_DIR"
    kubectl -n "$NS" get controller slurm-pilot -o yaml > "$SNAP_DIR/controller-slurm-pilot.yaml"
    kubectl -n "$NS" get nodeset -o yaml > "$SNAP_DIR/nodesets-standalone.yaml"
    kubectl -n "$NS" exec slurm-pilot-controller-0 -c slurmctld -- sacctmgr show qos -P format=Name,Priority,GraceTime,Preempt,PreemptMode,Flags,GrpTRES,MaxTRESPerUser,MaxJobsPerUser,MaxSubmitJobsPerUser,MaxWall > "$SNAP_DIR/qos-table.txt"
    python3 - <<'PY'
import yaml
ctrl = yaml.safe_load(open('/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/live-snapshot-20261127/controller-slurm-pilot.yaml'))
cm = yaml.safe_load(__import__('subprocess').check_output(['kubectl', '-n', 'slurm-pilot', 'get', 'cm', 'slurm-pilot-config-extra', '-o', 'yaml'], text=True))
for p in ('/home/devsounio/slurm-pilot-values/values.yaml', '/home/devsounio/beagle/k8s/hpc-sota/slurm-pilot/values/slurm-pilot-values.yaml'):
    doc = yaml.safe_load(open(p))
    doc.setdefault('controller', {})['extraConf'] = ctrl['spec']['extraConf'].rstrip() + '\n'
    doc['configFiles'] = cm['data']
    with open(p, 'w') as f:
        yaml.safe_dump(doc, f, sort_keys=False, width=1000)
print('SYNCHRONIZED_VALUES_AND_SNAPSHOT')
PY
    ;;
  *)
    echo "Usage: $0 [--status|--verify|--export]" >&2
    exit 1
    ;;
esac
