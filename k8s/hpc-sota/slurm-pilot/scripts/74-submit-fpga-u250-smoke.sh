#!/usr/bin/env bash
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-kubeconfig.sh"
NS="${NS:-slurm-pilot}"
export KUBECONFIG="${KUBECONFIG_PATH}"

LOGIN_TARGET="deploy/slurm-pilot-login-slinky"
if ! kubectl -n "${NS}" get "${LOGIN_TARGET}" >/dev/null 2>&1; then
  echo "could not find ${LOGIN_TARGET} in namespace ${NS}" >&2
  exit 1
fi

kubectl -n "${NS}" exec "${LOGIN_TARGET}" -- bash -lc '
  set -euo pipefail
  mkdir -p /orangefs/training/slurm-pilot/fpga
  cat >/tmp/fpga-u250-smoke.sbatch <<'\''EOF'\''
#!/usr/bin/env bash
#SBATCH -J fpga-u250-smoke
#SBATCH -p fpga
#SBATCH --gres=fpga:u250:1
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 4
#SBATCH --time=00:05:00
#SBATCH -D /tmp
#SBATCH -o /orangefs/training/slurm-pilot/fpga/slurm-fpga-%j.out
#SBATCH -e /orangefs/training/slurm-pilot/fpga/slurm-fpga-%j.err
set -euo pipefail

mkdir -p /orangefs/training/slurm-pilot/fpga

python3 - <<'PY'
import glob, json, os, pathlib, shutil, socket, subprocess, time

out = pathlib.Path("/orangefs/training/slurm-pilot/fpga/fpga-u250-smoke-summary.json")
xbutil_bin = shutil.which("xbutil") or ("/opt/xilinx/xrt/bin/xbutil" if os.path.exists("/opt/xilinx/xrt/bin/xbutil") else None)
if xbutil_bin:
    xr = subprocess.run([xbutil_bin, "examine"], capture_output=True, text=True, timeout=15)
    xbutil_rc = xr.returncode
    xbutil_head = xr.stdout.splitlines()[:12]
    xbutil_err = xr.stderr.splitlines()[:6]
else:
    xbutil_rc = None
    xbutil_head = ["xbutil_absent_pending_ondelete_pod_recycle"]
    xbutil_err = []

xilinx_pci = []
for vfile in sorted(glob.glob("/sys/bus/pci/devices/*/vendor")):
    try:
        if pathlib.Path(vfile).read_text().strip().lower() == "0x10ee":
            xilinx_pci.append(pathlib.Path(vfile).parent.name)
    except Exception:
        pass

df_out = subprocess.check_output(["df", "-Th", "/dev/shm", "/scratch", "/orangefs/training"], text=True)
memlock = subprocess.check_output(["bash", "-lc", "ulimit -l"], text=True).strip()

payload = {
    "job_id": int(os.environ.get("SLURM_JOB_ID", "0")),
    "host": socket.gethostname(),
    "partition": os.environ.get("SLURM_JOB_PARTITION"),
    "job_gres": os.environ.get("SLURM_JOB_GRES"),
    "step_gpus": os.environ.get("SLURM_STEP_GPUS"),
    "xrt_path_present": "/opt/xilinx/xrt/bin" in os.environ.get("PATH", ""),
    "xbutil_bin": xbutil_bin,
    "xrt_hostpath_pending_pod_recycle": xbutil_bin is None,
    "xbutil_rc": xbutil_rc,
    "xbutil_head": xbutil_head,
    "xbutil_err": xbutil_err,
    "xilinx_pci_devices": xilinx_pci,
    "fpga_dev_nodes": sorted(glob.glob("/dev/xfpga*") + glob.glob("/dev/xclmgmt*") + glob.glob("/dev/dri/*")),
    "memlock": memlock,
    "df_head": df_out.splitlines(),
    "timestamp": time.time(),
}
out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(json.dumps(payload), flush=True)
PY
EOF
  sbatch /tmp/fpga-u250-smoke.sbatch
  echo ---
  squeue
'
