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

  ensure_qos() {
    local name="$1"
    shift
    if ! sacctmgr -nP list qos format=Name | cut -d"|" -f1 | grep -qx "${name}"; then
      sacctmgr -i add qos "${name}" "$@"
    fi
    sacctmgr -i modify qos where Name="${name}" set "$@"
  }

  ensure_account() {
    local name="$1"
    local parent="$2"
    local descr="$3"

    if ! sacctmgr -nP list account format=Account | cut -d"|" -f1 | grep -qx "${name}"; then
      if [[ -n "${parent}" ]]; then
        sacctmgr -i add account "${name}" Parent="${parent}" Description="${descr}" Organization="sounio"
      else
        sacctmgr -i add account "${name}" Description="${descr}" Organization="sounio"
      fi
    fi
  }

  # Canonical live QOS hierarchy synchronized with live-snapshot-20261127/qos-table.txt
  ensure_qos normal Priority=50 Preempt=serving PreemptMode=cluster
  ensure_qos cpuops Priority=100 Preempt=serving PreemptMode=cluster MaxJobsPU=32 MaxTRESPerUser=cpu=320,mem=640G Flags=DenyOnLimit
  ensure_qos gpuorangefs Priority=200 Preempt=serving PreemptMode=cluster MaxJobsPU=8 GrpTRES=gres/fpga=1,gres/gpu=6 MaxTRESPerUser=cpu=256,gres/fpga=1,gres/gpu=4,mem=512G Flags=DenyOnLimit
  ensure_qos burst Priority=300 Preempt=serving PreemptMode=cluster MaxJobsPU=4 GrpTRES=gres/fpga=1,gres/gpu=6 MaxTRESPerUser=cpu=256,gres/fpga=1,gres/gpu=4,mem=512G Flags=DenyOnLimit
  ensure_qos long Priority=25 Preempt=serving PreemptMode=cluster MaxJobsPU=16 MaxTRESPerUser=cpu=320,mem=640G Flags=DenyOnLimit
  ensure_qos selfcompile Priority=150 Preempt=serving PreemptMode=cluster MaxTRESPerUser=cpu=256,mem=512G MaxWall=12:00:00 Flags=DenyOnLimit
  ensure_qos serving Priority=5 PreemptMode=requeue
  ensure_qos pireus-agent Priority=0 PreemptMode=cluster MaxJobsPU=1 MaxSubmitPU=6 MaxWall=00:30:00 Flags=DenyOnLimit

  ensure_account lab "" "supercomputing lab umbrella account"
  ensure_account pbpk lab "PBPK workloads"
  ensure_account omics lab "Omics preprocessing and analysis"
  ensure_account plruntime lab "Programming language runtime experiments"

  ensure_assoc() {
    local account="$1"
    if ! sacctmgr -nP list assoc format=User,Account | grep -qx "root|${account}"; then
      sacctmgr -i add user root Account="${account}"
    fi
  }

  if ! sacctmgr -nP list user format=User | cut -d"|" -f1 | grep -qx root; then
    sacctmgr -i add user root Account=lab AdminLevel=Administrator
  fi

  ensure_assoc lab
  ensure_assoc pbpk
  ensure_assoc omics
  ensure_assoc plruntime

  sacctmgr -i modify user where Name=root set DefaultAccount=lab

  sacctmgr -i modify account where Name=lab set QOS+=normal DefaultQOS=normal
  sacctmgr -i modify account where Name=pbpk set QOS+=cpuops,long,normal DefaultQOS=cpuops
  sacctmgr -i modify account where Name=omics set QOS+=cpuops,long,normal DefaultQOS=cpuops
  sacctmgr -i modify account where Name=plruntime set QOS+=gpuorangefs,burst,normal DefaultQOS=gpuorangefs

  echo "---QOS---"
  sacctmgr list qos format=Name,Priority,MaxJobsPU,GrpTRES,MaxTRESPerUser,MaxSubmitPU,MaxWall,Flags
  echo "---ACCOUNTS---"
  sacctmgr list account format=Account,ParentName,Descr,Organization,Fairshare,QOS,DefaultQOS
  echo "---USERS---"
  sacctmgr list user format=User,DefaultAccount,Account,AdminLevel,QOS,DefaultQOS
'
