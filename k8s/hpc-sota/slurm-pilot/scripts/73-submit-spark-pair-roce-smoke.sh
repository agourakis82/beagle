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
  mkdir -p /orangefs/training/slurm-pilot/spark-pair
  cat >/tmp/spark-pair-roce-smoke.sbatch <<'\''EOF'\''
#!/usr/bin/env bash
#SBATCH -J spark-pair-smoke
#SBATCH -p spark-pair
#SBATCH -N 2
#SBATCH -n 2
#SBATCH -w gpuorangefs-multi-spark-8e54,gpuorangefs-multi-spark-3c59
#SBATCH --time=00:05:00
#SBATCH -D /tmp
#SBATCH -o /orangefs/training/slurm-pilot/spark-pair/slurm-spark-pair-%j.out
#SBATCH -e /orangefs/training/slurm-pilot/spark-pair/slurm-spark-pair-%j.err
set -euo pipefail

mkdir -p /orangefs/training/slurm-pilot/spark-pair
src_dir=$(mktemp -d /tmp/spark-pair-smoke.XXXXXX)
trap "rm -rf \"${src_dir}\"" EXIT

cat >"${src_dir}/probe.c" <<'\''CEOF'\''
#include <stdio.h>
#include <unistd.h>
int main(void) {
  char host[128] = {0};
  gethostname(host, sizeof(host) - 1);
  printf("c_probe_ok host=%s\n", host);
  return 0;
}
CEOF
gcc -O2 "${src_dir}/probe.c" -o "${src_dir}/probe"
cp -f "${src_dir}/probe" "/orangefs/training/slurm-pilot/spark-pair/probe-${SLURM_JOB_ID}"

srun --mpi=pmix -N 2 -n 2 bash -lc "
  set -euo pipefail
  echo \"=== \$(hostname) (\$(uname -m)) ===\"
  ulimit -l
  df -Th /orangefs/training | tail -n 1
  /orangefs/training/slurm-pilot/spark-pair/probe-${SLURM_JOB_ID}
  gcc --version | head -n 1
  command -v ib_write_bw numactl
  ibv_devinfo -d rocep1s0f1 | grep -E \"hca_id|state\" | tr \"\n\" \" \" ; echo
" | tee "/orangefs/training/slurm-pilot/spark-pair/spark-pair-smoke-${SLURM_JOB_ID}.log"

rm -f "/orangefs/training/slurm-pilot/spark-pair/probe-${SLURM_JOB_ID}"

python3 - <<'PY'
import json, os, pathlib, time
jid = os.environ["SLURM_JOB_ID"]
out = pathlib.Path("/orangefs/training/slurm-pilot/spark-pair/spark-pair-smoke-summary.json")
log_path = pathlib.Path(f"/orangefs/training/slurm-pilot/spark-pair/spark-pair-smoke-{jid}.log")
payload = {
    "job_id": int(jid),
    "partition": os.environ.get("SLURM_JOB_PARTITION"),
    "nodelist": os.environ.get("SLURM_JOB_NODELIST"),
    "mpi_default": "pmix",
    "log_file": str(log_path),
    "timestamp": time.time(),
}
out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
print(json.dumps(payload), flush=True)
PY
EOF
  sbatch /tmp/spark-pair-roce-smoke.sbatch
  echo ---
  squeue
'
