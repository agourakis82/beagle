#!/usr/bin/env bash
set -euo pipefail

KUBECONFIG_PATH="${KUBECONFIG_PATH:-/etc/kubernetes/admin.conf}"
# Resolvido UMA vez, aqui: dentro de uma função, `${BASH_SOURCE[0]}` aponta para onde a função
# foi definida, e não para este arquivo se alguém a extrair para testá-la.
SCRIPT_DIR="${SCRIPT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
DCGM_MIN_TARGETS="${DCGM_MIN_TARGETS:-3}"
FAILURES=0
WARNINGS=0

pick_kubectl() {
  if kubectl --kubeconfig "$KUBECONFIG_PATH" version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(kubectl --kubeconfig "$KUBECONFIG_PATH")
    return
  fi

  if [[ -r "${HOME}/.kube/config" ]] && kubectl --kubeconfig "${HOME}/.kube/config" version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(kubectl --kubeconfig "${HOME}/.kube/config")
    return
  fi

  if kubectl version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(kubectl)
    return
  fi

  if command -v sudo >/dev/null 2>&1 && sudo -n kubectl --kubeconfig="$KUBECONFIG_PATH" version --request-timeout=5s >/dev/null 2>&1; then
    KCTL=(sudo -n kubectl --kubeconfig="$KUBECONFIG_PATH")
    return
  fi

  echo "FAIL unable to reach Kubernetes API with kubectl or sudo kubectl" >&2
  exit 1
}

pass() {
  printf 'PASS %s\n' "$1"
}

warn() {
  WARNINGS=$((WARNINGS + 1))
  printf 'WARN %s\n' "$1"
}

fail() {
  FAILURES=$((FAILURES + 1))
  printf 'FAIL %s\n' "$1"
}

require_binary() {
  local bin="$1"
  if command -v "$bin" >/dev/null 2>&1; then
    pass "binary present: $bin"
  else
    fail "required binary missing: $bin"
  fi
}

check_object() {
  local kind="$1"
  local namespace="$2"
  local name="$3"

  if "${KCTL[@]}" -n "$namespace" get "$kind" "$name" >/dev/null 2>&1; then
    pass "$kind/$name present in $namespace"
  else
    fail "$kind/$name missing in $namespace"
  fi
}

# 🚨 Existir ≠ entregar. Até 10-ago-2026 este arquivo conferia que o AlertmanagerConfig e o
# darwin-alert-sink EXISTIAM — e os dois existiam, enquanto a raiz roteava para o receptor `"null"`
# e o sink só dava `print()`. Toda a suíte ficava verde com o alarme mudo. Esta função checa as
# duas pernas do caminho: a rota não pode terminar em nulo, e o receptor precisa ter para onde
# mandar.
check_alert_delivery_path() {
  local cfg
  cfg=$("${KCTL[@]}" -n darwin-platform get secret \
    alertmanager-darwin-observability-alertmanager-generated \
    -o jsonpath='{.data.alertmanager\.yaml\.gz}' 2>/dev/null | base64 -d | gunzip 2>/dev/null) || true

  if [ -z "$cfg" ]; then
    fail "config gerado do Alertmanager ilegível — caminho de entrega não verificável"
    return
  fi

  # A raiz é a primeira linha `receiver:` do bloco `route:`.
  local root
  root=$(printf '%s\n' "$cfg" | awk '/^route:/{f=1;next} f&&/^  receiver:/{print $2;exit}')
  case "$root" in
    '"null"'|null|'')
      fail "rota RAIZ do Alertmanager entrega em '${root:-vazio}' — todo alerta sem rota específica é descartado" ;;
    *)
      pass "rota raiz do Alertmanager entrega em ${root}" ;;
  esac

  if printf '%s\n' "$cfg" | grep -q 'darwin-alert-sink.darwin-platform.svc.cluster.local'; then
    pass "receptores apontam para o darwin-alert-sink"
  else
    fail "nenhum receptor aponta para o darwin-alert-sink"
  fi

  # O sink em audit-only aceita tudo e não avisa ninguém — o modo antigo, agora detectável.
  if "${KCTL[@]}" -n darwin-platform get secret ntfy-auth >/dev/null 2>&1; then
    pass "segredo ntfy-auth presente em darwin-platform (sink entrega, não só audita)"
  else
    fail "ntfy-auth ausente em darwin-platform — o sink sobe em audit-only e ninguém é avisado"
  fi
}

# O caminho de entrega é conferido acima, mas só QUANDO alguém roda este script. O que garante
# que ele siga íntegro entre duas execuções é a sonda — e uma sonda ausente é indistinguível de
# uma sonda que nunca achou nada.
check_alert_path_guard() {
  if "${KCTL[@]}" -n beagle get cronjob darwin-alert-path-guard >/dev/null 2>&1; then
    pass "sonda darwin-alert-path-guard instalada (vigia a rota raiz entre execuções deste script)"
  else
    fail "sonda darwin-alert-path-guard AUSENTE — um helm upgrade calaria o alarme sem aviso"
  fi
}

# Toda PrometheusRule viva precisa de arquivo no repo. Seis existiam SÓ no cluster até
# 10-ago-2026 — entre elas as que vigiam nó fora de Ready e Prometheus caído. Regra aplicada à mão
# e não versionada morre com o namespace, e ninguém sabe o que faltou.
check_rules_captured() {
  local dir missing name
  dir="$SCRIPT_DIR"
  missing=0
  while read -r name; do
    [ -z "$name" ] && continue
    if [ ! -f "$dir/$name.yaml" ]; then
      fail "prometheusrule/$name existe no cluster e NÃO está no repo ($dir/$name.yaml)"
      missing=$((missing + 1))
    fi
  done < <("${KCTL[@]}" -n darwin-platform get prometheusrule \
             -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
  if [ "$missing" -eq 0 ]; then
    pass "todas as PrometheusRules do cluster estão versionadas"
  fi
}

check_namespace() {
  local namespace="$1"
  if "${KCTL[@]}" get namespace "$namespace" >/dev/null 2>&1; then
    pass "namespace/$namespace present"
  else
    fail "namespace/$namespace missing"
  fi
}

check_deployment_ready() {
  local namespace="$1"
  local name="$2"
  local desired available

  desired="$("${KCTL[@]}" -n "$namespace" get deploy "$name" -o jsonpath='{.status.replicas}' 2>/dev/null || true)"
  available="$("${KCTL[@]}" -n "$namespace" get deploy "$name" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)"

  if [[ -z "$desired" ]]; then
    fail "deployment/$name missing in $namespace"
    return
  fi

  if [[ "${available:-0}" -ge 1 ]]; then
    pass "deployment/$name available replicas=${available:-0}"
  else
    fail "deployment/$name has no available replicas"
  fi
}

check_statefulset_ready() {
  local namespace="$1"
  local name="$2"
  local ready

  ready="$("${KCTL[@]}" -n "$namespace" get statefulset "$name" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
  if [[ "${ready:-0}" -ge 1 ]]; then
    pass "statefulset/$name ready replicas=${ready:-0}"
  else
    fail "statefulset/$name has no ready replicas"
  fi
}

check_dashboard_configmap() {
  local name="$1"
  local label body

  label="$("${KCTL[@]}" -n darwin-platform get cm "$name" -o jsonpath='{.metadata.labels.grafana_dashboard}' 2>/dev/null || true)"
  if [[ "$label" == "1" ]]; then
    pass "dashboard configmap/$name labeled for Grafana"
  else
    fail "dashboard configmap/$name missing grafana_dashboard=1"
  fi

  body="$("${KCTL[@]}" -n darwin-platform get cm "$name" -o jsonpath='{.data}' 2>/dev/null || true)"
  case "$name" in
    darwin-dashboard-hpc-control-room)
      if grep -q 'dl380-proxmox' <<<"$body" && grep -q 'spark-8e54' <<<"$body"; then
        pass "dashboard $name includes full 7-node compute roster"
      else
        fail "dashboard $name missing dl380-proxmox or spark-8e54 in Compute Nodes Ready"
      fi
      ;;
    darwin-dashboard-sounio-dev-loop|darwin-dashboard-sounio-compiler-pipeline)
      if grep -q 'sounio-workspace-control' <<<"$body"; then
        pass "dashboard $name tracks sounio-workspace-control"
      else
        fail "dashboard $name does not reference sounio-workspace-control"
      fi
      ;;
  esac
}

query_prometheus_targets() {
  local prom_ip
  prom_ip="$("${KCTL[@]}" -n darwin-platform get svc darwin-observability-prometheus -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
  if [[ -z "$prom_ip" ]]; then
    fail "service/darwin-observability-prometheus missing in darwin-platform"
    return 1
  fi

  PROM_TARGETS_JSON="$(curl -fsS "http://${prom_ip}:9090/api/v1/targets")" || {
    fail "unable to query Prometheus targets API at http://${prom_ip}:9090"
    return 1
  }

  pass "Prometheus targets API reachable at http://${prom_ip}:9090"
  return 0
}

check_job_target_health() {
  local job="$1"
  local minimum="$2"
  local total healthy

  total="$(jq --arg job "$job" '[.data.activeTargets[] | select(.labels.job == $job)] | length' <<<"$PROM_TARGETS_JSON")"
  healthy="$(jq --arg job "$job" '[.data.activeTargets[] | select(.labels.job == $job and .health == "up")] | length' <<<"$PROM_TARGETS_JSON")"

  if [[ "$total" -eq 0 ]]; then
    fail "Prometheus has zero active targets for job=$job"
    return
  fi

  if [[ "$healthy" -ge "$minimum" ]]; then
    pass "job=$job healthy targets ${healthy}/${total} (expected >= ${minimum})"
  else
    warn "job=$job healthy targets ${healthy}/${total} (expected >= ${minimum})"
  fi
}

check_textfile_age() {
  local prom_ip="$1"
  local metric="$2"
  local max_age="$3"
  local instance="${4:-10.100.100.2:9100}"
  local q_url age_val
  q_url="http://${prom_ip}:9090/api/v1/query?query=time()-${metric}%7Binstance%3D%22${instance}%22%7D"
  age_val="$(curl -fsS "$q_url" 2>/dev/null | jq -r '.data.result[0].value[1] // empty' || true)"
  if [[ -z "$age_val" ]]; then
    fail "Prometheus missing fresh sample for ${metric}"
    return
  fi
  if awk -v a="$age_val" -v m="$max_age" 'BEGIN { exit !(a >= 0 && a < m) }'; then
    pass "${metric} age=${age_val}s (< ${max_age}s)"
  else
    fail "${metric} is stale (age=${age_val}s >= ${max_age}s)"
  fi
}

check_metric_eq() {
  local prom_ip="$1"
  local metric="$2"
  local expected="$3"
  local instance="$4"
  local q_url val
  q_url="http://${prom_ip}:9090/api/v1/query?query=${metric}%7Binstance%3D%22${instance}%22%7D"
  val="$(curl -fsS "$q_url" 2>/dev/null | jq -r '.data.result[0].value[1] // empty' || true)"
  if [[ -z "$val" ]]; then
    fail "Prometheus missing sample for ${metric}{instance=\"${instance}\"}"
    return
  fi
  if awk -v v="$val" -v e="$expected" 'BEGIN { exit !(v == e) }'; then
    pass "${metric}{instance=\"${instance}\"} == ${expected}"
  else
    fail "${metric}{instance=\"${instance}\"} is ${val} (expected ${expected})"
  fi
}

print_firing_alerts() {
  local prom_ip alerts_json firing_count
  prom_ip="$("${KCTL[@]}" -n darwin-platform get svc darwin-observability-prometheus -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
  alerts_json="$(curl -fsS "http://${prom_ip}:9090/api/v1/query?query=ALERTS%7Balertstate%3D%22firing%22%7D" 2>/dev/null || true)"
  if [[ -z "$alerts_json" ]]; then
    warn "could not query currently firing ALERTS metric"
    return
  fi

  firing_count="$(jq '[.data.result[] | select(.metric.alertname | startswith("Darwin") or startswith("Ceph"))] | length' <<<"$alerts_json")"
  pass "firing alert samples from this layer: ${firing_count}"
}

main() {
  require_binary curl
  require_binary jq
  require_binary kubectl
  pick_kubectl

  echo "== Namespaces =="
  check_namespace darwin-platform
  check_namespace darwin-observability-system
  check_namespace beagle

  echo
  echo "== Rule bundles and alert routing =="
  check_object prometheusrule darwin-platform darwin-gpu-ceph-storage-rules
  check_object prometheusrule darwin-platform darwin-hpc-control-room-rules
  check_object prometheusrule darwin-platform darwin-sounio-slurm-ops-rules
  check_object prometheusrule darwin-platform darwin-tailscale-route-rules
  check_object prometheusrule darwin-platform darwin-slurmdbd-backend-rules
  check_object prometheusrule darwin-platform darwin-sounio-hardware-health-rules
  check_object alertmanagerconfig darwin-platform darwin-alert-routing
  check_deployment_ready darwin-platform darwin-alert-sink
  check_rules_captured
  check_alert_delivery_path
  check_alert_path_guard

  echo
  echo "== Dashboards =="
  check_dashboard_configmap darwin-dashboard-gpu-ceph-storage
  check_dashboard_configmap darwin-dashboard-hpc-control-room
  check_dashboard_configmap darwin-dashboard-sounio-dev-loop
  check_dashboard_configmap darwin-dashboard-slurm-ops
  check_dashboard_configmap darwin-dashboard-sounio-compiler-pipeline

  echo
  echo "== ServiceMonitors and workloads =="
  check_object servicemonitor darwin-observability-system darwin-dcgm-exporter
  check_object servicemonitor darwin-observability-system ceph-mgr-prometheus
  check_statefulset_ready beagle sounio-workspace-control

  echo
  echo "== Prometheus target health =="
  if query_prometheus_targets; then
    local prom_ip
    prom_ip="$("${KCTL[@]}" -n darwin-platform get svc darwin-observability-prometheus -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)"
    check_job_target_health darwin-dcgm-exporter "$DCGM_MIN_TARGETS"
    check_job_target_health ceph-mgr-prometheus 1
    if jq -e '.data.result | type=="array"' <<<"$(curl -fsS "http://${prom_ip}:9090/api/v1/query?query=darwin_slurmdbd_current_backend_healthy")" >/dev/null 2>&1; then
      pass "Prometheus query for darwin_slurmdbd_current_backend_healthy is reachable"
    else
      warn "could not query darwin_slurmdbd_current_backend_healthy from Prometheus"
    fi
    check_textfile_age "$prom_ip" "darwin_tailscale_route_metrics_last_emit_unixtime" 600
    check_textfile_age "$prom_ip" "darwin_sounio_abide_runner_metrics_last_emit_unixtime" 900
    check_textfile_age "$prom_ip" "darwin_dl380_r9700_guard_last_emit_unixtime" 600 "10.100.100.5:9100"
    check_metric_eq "$prom_ip" "darwin_dl380_r9700_guard_healthy" 1 "10.100.100.5:9100"
    check_textfile_age "$prom_ip" "darwin_slurm_gpuorangefs_autoheal_last_run_unixtime" 1800
    check_metric_eq "$prom_ip" "darwin_slurm_gpuorangefs_autoheal_last_run_success" 1 "10.100.100.2:9100"
    print_firing_alerts
  fi

  echo
  if [[ "$FAILURES" -gt 0 ]]; then
    echo "Observability verification finished with ${FAILURES} failure(s) and ${WARNINGS} warning(s)."
    exit 1
  fi

  if [[ "$WARNINGS" -gt 0 ]]; then
    echo "Observability verification finished with ${WARNINGS} warning(s)."
  else
    echo "Observability verification passed cleanly."
  fi
}

main "$@"
