#!/usr/bin/env bash
set -euo pipefail

if [[ "${DARWIN_ALLOW_RETIRED_PVFS2:-0}" != "1" ]]; then
  echo "RETIRED: PVFS2/OrangeFS host build, tuning, and island scripts are superseded by the 4.50 TiB kernel CephFS shared data plane (/var/lib/cephfs-slurm/training -> /orangefs/training)." >&2
  echo "Use: /home/devsounio/beagle/k8s/hpc-sota/ops/supercomputer-readiness/orangefs-capacity-doctor.sh" >&2
  echo "(Set DARWIN_ALLOW_RETIRED_PVFS2=1 only for historical inspection.)" >&2
  exit 2
fi

host="${ORANGEFS_HOST:-root@10.100.100.3}"
pass="${ORANGEFS_PASS:?defina ORANGEFS_PASS no ambiente (nunca no script); prefira chave SSH}"
base="${ORANGEFS_BASE:-/var/lib/orangefs-lab}"
repo_url="${ORANGEFS_REPO_URL:-https://github.com/waltligon/orangefs.git}"

ssh_cmd=(
  sshpass -p "$pass"
  ssh
  -o StrictHostKeyChecking=no
  "$host"
)

"${ssh_cmd[@]}" "
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y --no-install-recommends \
  proxmox-headers-\$(uname -r) \
  autoconf \
  autoconf-archive \
  automake \
  libtool \
  bison \
  flex \
  pkg-config \
  git \
  gcc \
  make \
  python3 \
  liblmdb-dev \
  libssl-dev \
  libxml2-dev \
  zlib1g-dev

install -d -m 0755 '$base'

if [ ! -d '$base/orangefs-src/.git' ]; then
  git clone --depth 1 '$repo_url' '$base/orangefs-src'
else
  git -C '$base/orangefs-src' pull --ff-only
fi

git -C '$base/orangefs-src' rev-parse HEAD > '$base/orangefs-src/.current-head'
echo '== source head =='
cat '$base/orangefs-src/.current-head'
echo '== workspace =='
df -h '$base'
"
