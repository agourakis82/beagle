#!/usr/bin/env bash
# Declarative drift check & snapshot exporter for slurm-pilot (never touches immutable JWT Secret).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib-kubeconfig.sh"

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
    echo "=== Snapshot completeness ==="
    for req in \
      controller-slurm-pilot.yaml \
      nodesets-standalone.yaml \
      cm-slurm-pilot-config-extra.yaml \
      cm-slurm-pilot-prolog-dcgm.yaml \
      cm-slurm-pilot-epilog-dcgm.yaml \
      qos-table.txt
    do
      if [[ ! -s "$SNAP_DIR/$req" ]]; then
        echo "MISSING or empty snapshot file: $SNAP_DIR/$req" >&2
        exit 1
      fi
      echo "OK $SNAP_DIR/$req"
    done
    echo "=== Values sync checksums ==="
    sha256sum "$HOME_VALS" "$REPO_VALS"
    ;;
  --export)
    mkdir -p "$SNAP_DIR"
    export SNAP_DIR NS HOME_VALS REPO_VALS
    kubectl -n "$NS" exec slurm-pilot-controller-0 -c slurmctld -- sacctmgr show qos -P format=Name,Priority,GraceTime,Preempt,PreemptMode,Flags,GrpTRES,MaxTRESPerUser,MaxJobsPerUser,MaxSubmitJobsPerUser,MaxWall > "$SNAP_DIR/qos-table.txt"
    python3 - <<'PY'
import os
import subprocess
import yaml

snap_dir = os.environ["SNAP_DIR"]
ns = os.environ["NS"]

class LiteralStr(str):
    pass

def literal_representer(dumper, data):
    style = "|" if "\n" in data else None
    return dumper.represent_scalar("tag:yaml.org,2002:str", data, style=style)

class CleanDumper(yaml.SafeDumper):
    pass

CleanDumper.add_representer(str, literal_representer)

SERVER_META_KEYS = ("uid", "resourceVersion", "creationTimestamp", "generation", "managedFields")

def sanitize_obj(obj):
    if not isinstance(obj, dict):
        return obj
    meta = obj.get("metadata")
    if isinstance(meta, dict):
        for k in SERVER_META_KEYS:
            meta.pop(k, None)
        ann = meta.get("annotations")
        if isinstance(ann, dict):
            ann.pop("kubectl.kubernetes.io/last-applied-configuration", None)
            if not ann:
                meta.pop("annotations", None)
    obj.pop("status", None)
    if obj.get("kind") == "List" and isinstance(obj.get("items"), list):
        obj["items"] = [sanitize_obj(item) for item in obj["items"]]
    return obj

def export_k8s(args, out_name):
    raw = subprocess.check_output(["kubectl", "-n", ns, "get", *args, "-o", "yaml"], text=True)
    doc = sanitize_obj(yaml.safe_load(raw))
    out_path = os.path.join(snap_dir, out_name)
    with open(out_path, "w", encoding="utf-8") as f:
        yaml.dump(doc, f, Dumper=CleanDumper, sort_keys=False, width=1000)
    return doc

ctrl = export_k8s(["controller", "slurm-pilot"], "controller-slurm-pilot.yaml")
export_k8s(["nodeset"], "nodesets-standalone.yaml")
cm_extra = export_k8s(["cm", "slurm-pilot-config-extra"], "cm-slurm-pilot-config-extra.yaml")
export_k8s(["cm", "slurm-pilot-prolog-dcgm"], "cm-slurm-pilot-prolog-dcgm.yaml")
export_k8s(["cm", "slurm-pilot-epilog-dcgm"], "cm-slurm-pilot-epilog-dcgm.yaml")

for p in (os.environ["HOME_VALS"], os.environ["REPO_VALS"]):
    doc = yaml.safe_load(open(p, encoding="utf-8"))
    doc.setdefault("controller", {})["extraConf"] = ctrl["spec"]["extraConf"].rstrip() + "\n"
    doc["configFiles"] = cm_extra["data"]
    with open(p, "w", encoding="utf-8") as f:
        yaml.safe_dump(doc, f, sort_keys=False, width=1000)
print("SYNCHRONIZED_VALUES_AND_SNAPSHOT")
PY
    ;;
  *)
    echo "Usage: $0 [--status|--verify|--export]" >&2
    exit 1
    ;;
esac
