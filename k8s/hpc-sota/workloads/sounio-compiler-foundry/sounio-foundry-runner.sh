#!/usr/bin/env bash
set -u -o pipefail

PACKET_PATH="${1:-}"
LANE="${2:-cpu}"
CLEAN_PATH="/usr/local/bin:/usr/bin:/bin"
CLEAN_HOME="/nonexistent"
ENV_POLICY="clean-v1"

die() {
  echo "[sounio-foundry][error] $*" >&2
  exit 1
}

note() {
  echo "[sounio-foundry][info] $*"
}

[[ -n "${PACKET_PATH}" ]] || die "missing run_packet.json path"
[[ -f "${PACKET_PATH}" ]] || die "run packet not found: ${PACKET_PATH}"
[[ "${LANE}" == "cpu" || "${LANE}" == "gpu" ]] || die "invalid lane: ${LANE}"
[[ "${SOUNIO_FOUNDRY_ENV_POLICY:-}" == "${ENV_POLICY}" ]] || die "missing or invalid clean environment marker"

RUN_ID=""
PROFILE=""
ARTIFACT_ROOT=""
SNAPSHOT_PATH=""
SNAPSHOT_SHA256=""
COMPILER_BINARY=""
EXPECTED_UID=""
EXPECTED_GID=""
PACKET_ENV_POLICY=""
PACKET_FIELDS="$(
python3 - "${PACKET_PATH}" <<'PY'
import json
import re
import sys

packet_path = sys.argv[1]

def fail(message):
    print(f"[sounio-foundry][error] {message}", file=sys.stderr)
    raise SystemExit(1)

def string(mapping, key):
    value = mapping.get(key)
    if not isinstance(value, str):
        fail(f"run packet {key} must be a string")
    return value

def positive_int(mapping, key):
    value = mapping.get(key)
    if isinstance(value, bool) or not isinstance(value, int) or not 0 < value <= 4294967294:
        fail(f"run packet execution.{key} must be a positive integer no greater than 4294967294")
    return value

def safe_absolute_path(value, field):
    if not re.fullmatch(r"/[A-Za-z0-9_./-]+", value) or value == "/" or "//" in value:
        fail(f"run packet {field} must be a safe absolute path")
    components = value.split("/")[1:]
    if not components or any(component in ("", ".", "..") for component in components):
        fail(f"run packet {field} must be a normal path")

def safe_relative_path(value):
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_./-]*", value) or "//" in value:
        fail("run packet compiler_binary must be a safe source-relative path")
    components = value.split("/")
    if any(component in ("", ".", "..") for component in components):
        fail("run packet compiler_binary must not traverse the source tree")

try:
    with open(packet_path, encoding="utf-8") as packet_file:
        packet = json.load(packet_file)
except (OSError, json.JSONDecodeError) as error:
    fail(f"unable to parse run packet: {error}")

if not isinstance(packet, dict):
    fail("run packet must be an object")
source = packet.get("source")
execution = packet.get("execution")
if not isinstance(source, dict) or not isinstance(execution, dict):
    fail("run packet source and execution must be objects")

run_id = string(packet, "run_id")
if len(run_id) > 128 or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", run_id) or run_id in (".", ".."):
    fail("run packet run_id must be a safe basename of at most 128 characters")
profile = string(packet, "profile")
if profile not in {"orientation", "corpus-smoke", "current-source-kl16c", "current-source-kl16c-full-suite", "pr2539-chemistry-ab", "pr2539-failures-ab", "full-compiler", "revocable-authority-d10-cpu", "egraph-qmask-selftest"}:
    fail("run packet profile is not admitted")
artifact_root = string(packet, "artifact_root")
snapshot_path = string(source, "snapshot_path")
snapshot_sha256 = string(source, "snapshot_sha256")
compiler_binary = string(packet, "compiler_binary")
environment_policy = string(execution, "environment_policy")
if environment_policy != "clean-v1":
    fail("run packet execution.environment_policy must be clean-v1")
if not re.fullmatch(r"[0-9a-f]{64}", snapshot_sha256):
    fail("run packet source.snapshot_sha256 must be 64 lowercase hexadecimal characters")
safe_absolute_path(artifact_root, "artifact_root")
safe_absolute_path(snapshot_path, "source.snapshot_path")
safe_relative_path(compiler_binary)
expected_uid = positive_int(execution, "expected_uid")
expected_gid = positive_int(execution, "expected_gid")

for key, value in (
    ("RUN_ID", run_id),
    ("PROFILE", profile),
    ("ARTIFACT_ROOT", artifact_root),
    ("SNAPSHOT_PATH", snapshot_path),
    ("SNAPSHOT_SHA256", snapshot_sha256),
    ("COMPILER_BINARY", compiler_binary),
    ("EXPECTED_UID", expected_uid),
    ("EXPECTED_GID", expected_gid),
    ("PACKET_ENV_POLICY", environment_policy),
):
    print(f"{key}={value}")
PY
 )" || die "run packet validation failed"
PARSED_FIELD_COUNT=0
while IFS='=' read -r key value; do
  case "${key}" in
    RUN_ID) RUN_ID="${value}" ;;
    PROFILE) PROFILE="${value}" ;;
    ARTIFACT_ROOT) ARTIFACT_ROOT="${value}" ;;
    SNAPSHOT_PATH) SNAPSHOT_PATH="${value}" ;;
    SNAPSHOT_SHA256) SNAPSHOT_SHA256="${value}" ;;
    COMPILER_BINARY) COMPILER_BINARY="${value}" ;;
    EXPECTED_UID) EXPECTED_UID="${value}" ;;
    EXPECTED_GID) EXPECTED_GID="${value}" ;;
    PACKET_ENV_POLICY) PACKET_ENV_POLICY="${value}" ;;
    *) die "invalid packet validation output" ;;
  esac
  PARSED_FIELD_COUNT=$((PARSED_FIELD_COUNT + 1))
done <<<"${PACKET_FIELDS}"
[[ "${PARSED_FIELD_COUNT}" -eq 9 && -n "${RUN_ID}" && -n "${PROFILE}" && -n "${ARTIFACT_ROOT}" && -n "${SNAPSHOT_PATH}" && -n "${SNAPSHOT_SHA256}" && -n "${COMPILER_BINARY}" && -n "${EXPECTED_UID}" && -n "${EXPECTED_GID}" && -n "${PACKET_ENV_POLICY}" ]] || die "incomplete packet validation output"

[[ "${PACKET_ENV_POLICY:-}" == "${ENV_POLICY}" ]] || die "run packet clean environment policy mismatch"
ACTUAL_UID="$(id -u)"
ACTUAL_GID="$(id -g)"
[[ "${ACTUAL_UID}" =~ ^[1-9][0-9]*$ && "${ACTUAL_GID}" =~ ^[1-9][0-9]*$ ]] || die "runner refuses root or invalid effective identity"
[[ "${ACTUAL_UID}" == "${EXPECTED_UID}" ]] || die "effective uid does not match run packet"
[[ "${ACTUAL_GID}" == "${EXPECTED_GID}" ]] || die "effective gid does not match run packet"
JOB_ID="${SLURM_JOB_ID:-}"
[[ -z "${JOB_ID}" || "${JOB_ID}" =~ ^[1-9][0-9]*$ ]] || die "SLURM_JOB_ID must be a positive decimal value when present"

[[ -f "${SNAPSHOT_PATH}" ]] || die "snapshot missing or unavailable: ${SNAPSHOT_PATH}"
ACTUAL_SNAPSHOT_SHA256="$(python3 - "${SNAPSHOT_PATH}" <<'PY'
import hashlib
import sys

digest = hashlib.sha256()
with open(sys.argv[1], "rb") as snapshot_file:
    for chunk in iter(lambda: snapshot_file.read(1024 * 1024), b""):
        digest.update(chunk)
print(digest.hexdigest())
PY
)" || die "unable to hash snapshot: ${SNAPSHOT_PATH}"
[[ "${ACTUAL_SNAPSHOT_SHA256}" == "${SNAPSHOT_SHA256}" ]] || die "snapshot sha256 mismatch"
python3 - "${SNAPSHOT_PATH}" <<'PY' || die "snapshot contains an unsafe archive member"
import pathlib
import tarfile
import sys

def archive_path(name):
    path = pathlib.PurePosixPath(name)
    if path.is_absolute() or any(part == ".." for part in path.parts):
        raise ValueError(f"unsafe member path: {name!r}")
    parts = tuple(part for part in path.parts if part != ".")
    return "/".join(parts)

def resolve_target(base_parts, target, member_name):
    target_path = pathlib.PurePosixPath(target)
    if target_path.is_absolute():
        raise ValueError(f"absolute link target: {member_name!r}")
    resolved = list(base_parts)
    for part in target_path.parts:
        if part in ("", "."):
            continue
        if part == "..":
            if not resolved:
                raise ValueError(f"escaping link target: {member_name!r}")
            resolved.pop()
        else:
            resolved.append(part)
    if not resolved:
        raise ValueError(f"empty link target: {member_name!r}")
    return "/".join(resolved)

try:
    with tarfile.open(sys.argv[1], "r:gz") as archive:
        members = archive.getmembers()
        member_by_path = {}
        for member in members:
            normalized = archive_path(member.name)
            if not normalized:
                continue
            if normalized in member_by_path:
                raise ValueError(f"duplicate member path: {member.name!r}")
            if member.isdev() or member.isfifo():
                raise ValueError(f"special member is not admitted: {member.name!r}")
            member_by_path[normalized] = member

        symlink_paths = {path for path, member in member_by_path.items() if member.issym()}
        for path in member_by_path:
            ancestors = path.split("/")[:-1]
            if any("/".join(ancestors[:index]) in symlink_paths for index in range(1, len(ancestors) + 1)):
                raise ValueError(f"member has a symlink ancestor: {path!r}")

        for path, member in member_by_path.items():
            if not (member.issym() or member.islnk()):
                continue
            base = () if member.islnk() else tuple(path.split("/")[:-1])
            target = resolve_target(base, member.linkname, member.name)
            target_member = member_by_path.get(target)
            if target_member is None or not target_member.isfile():
                raise ValueError(f"link target must be an internal regular file: {member.name!r}")
except (OSError, tarfile.TarError, ValueError) as error:
    print(error, file=sys.stderr)
    raise SystemExit(1)
PY

if [[ "${LANE}" == "gpu" ]]; then
  SUMMARY_FILE="${ARTIFACT_ROOT}/summary-gpu.json"
  RESULTS_FILE="${ARTIFACT_ROOT}/results-gpu.tsv"
  HASHES_FILE="${ARTIFACT_ROOT}/artifact_hashes-gpu.tsv"
  JUNIT_FILE="${ARTIFACT_ROOT}/junit-gpu.xml"
else
  SUMMARY_FILE="${ARTIFACT_ROOT}/summary.json"
  RESULTS_FILE="${ARTIFACT_ROOT}/results.tsv"
  HASHES_FILE="${ARTIFACT_ROOT}/artifact_hashes.tsv"
  JUNIT_FILE="${ARTIFACT_ROOT}/junit.xml"
fi

LOG_DIR="${ARTIFACT_ROOT}/logs"
SCRATCH_ROOT="/tmp/sounio-foundry/${RUN_ID}/${LANE}"
SRC_DIR="${SCRATCH_ROOT}/src"

mkdir -p "${ARTIFACT_ROOT}" "${LOG_DIR}" "${SCRATCH_ROOT}" || die "unable to create runner artifact directories"
if ! python3 - "${PACKET_PATH}" "${ARTIFACT_ROOT}/run_packet.json" <<'PY'
import os
import pathlib
import shutil
import sys

source = pathlib.Path(sys.argv[1])
destination = pathlib.Path(sys.argv[2])
try:
    same_file = os.path.samefile(source, destination)
except FileNotFoundError:
    same_file = False
if not same_file:
    shutil.copyfile(source, destination)
PY
then
  die "unable to copy run packet into artifact root"
fi

RUNTIME_RECEIPT_FILE="${ARTIFACT_ROOT}/runtime-receipt.json"
if ! python3 - "${RUNTIME_RECEIPT_FILE}" "${ACTUAL_UID}" "${ACTUAL_GID}" "${ENV_POLICY}" "${ACTUAL_SNAPSHOT_SHA256}" "${JOB_ID}" <<'PY'
import json
import pathlib
import sys

receipt_path, uid, gid, policy, snapshot_sha256, job_id = sys.argv[1:7]
payload = {
    "schema": "sounio.compiler_foundry.runtime_receipt.v1",
    "actual_gid": int(gid),
    "actual_uid": int(uid),
    "environment_policy": policy,
    "snapshot_sha256": snapshot_sha256,
}
if job_id:
    payload["slurm_job_id"] = job_id
pathlib.Path(receipt_path).write_text(
    json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8"
)
PY
then
  die "unable to write runtime receipt"
fi

export SOUNIO_RUN_ID="${RUN_ID}"
export SOUNIO_PROFILE="${PROFILE}"
export SOUNIO_SCRATCH="${SCRATCH_ROOT}"
export SOUNIO_ARTIFACTS="${ARTIFACT_ROOT}"
export SOUNIO_TEST_JUNIT_FILE="${ARTIFACT_ROOT}/test-suite-junit.xml"
export SOUNIO_TEST_RESULTS_DIR="${ARTIFACT_ROOT}/test-results"

PHASE_SOUC_BIN=""
PHASE_SOUNIO_SOUC_BIN=""
PHASE_TEST_SOUC_BIN=""
PHASE_MADAROS_RAW_BIN=""
MADAROS_REBUILD_ROOT=""
MADAROS_ELF=""
MADAROS_BOOTSTRAP_ELF=""
MADAROS_BUILD_SCRIPT=""
MADAROS_LEAN_SOURCE=""
MADAROS_MAIN_SOURCE=""
MADAROS_RECEIPT_FILE=""
MADAROS_SEED_MODE="derive_current_lean_single_requested"
REBUILD_SCRIPT_SHA256=""
REBUILD_LEAN_SHA256=""
REBUILD_MAIN_SHA256=""
REBUILD_BOOTSTRAP_SHA256=""
MADAROS_ELF_SHA256=""

is_elf() {
  local path="$1"
  [[ -f "${path}" && -x "${path}" && "$(head -c 4 "${path}" 2>/dev/null)" == $'\x7fELF' ]]
}

sha256_file() {
  python3 - "$1" <<'PY'
import hashlib
import sys

digest = hashlib.sha256()
with open(sys.argv[1], "rb") as source_file:
    for chunk in iter(lambda: source_file.read(1024 * 1024), b""):
        digest.update(chunk)
print(digest.hexdigest())
PY
}

resolve_madaros_bootstrap() {
  local candidate
  for candidate in \
    "${SOUNIO_SOURCE}/bin/souc-linux-x86_64" \
    "${SOUNIO_SOURCE}/bin/souc-lean-single-x86_64" \
    "${SOUNIO_SOURCE}/bin/souc"; do
    if is_elf "${candidate}"; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  return 1
}

prepare_madaros_rebuild() {
  MADAROS_REBUILD_ROOT="${ARTIFACT_ROOT}/madaros-rebuild"
  MADAROS_ELF="${MADAROS_REBUILD_ROOT}/madaros"
  MADAROS_BUILD_SCRIPT="${SOUNIO_SOURCE}/scripts/ci/build_modular_madaros.sh"
  MADAROS_LEAN_SOURCE="${SOUNIO_SOURCE}/self-hosted/compiler/lean_single.sio"
  MADAROS_MAIN_SOURCE="${SOUNIO_SOURCE}/self-hosted/compiler/main.sio"
  MADAROS_RECEIPT_FILE="${MADAROS_REBUILD_ROOT}/rebuild-receipt.json"

  mkdir -p "${MADAROS_REBUILD_ROOT}" || return 1
  [[ -f "${MADAROS_BUILD_SCRIPT}" ]] || return 1
  [[ -f "${MADAROS_LEAN_SOURCE}" ]] || return 1
  [[ -f "${MADAROS_MAIN_SOURCE}" ]] || return 1
  MADAROS_BOOTSTRAP_ELF="$(resolve_madaros_bootstrap)" || return 1
  [[ -n "${MADAROS_BOOTSTRAP_ELF}" ]] || return 1
  REBUILD_SCRIPT_SHA256="$(sha256_file "${MADAROS_BUILD_SCRIPT}")" || return 1
  REBUILD_LEAN_SHA256="$(sha256_file "${MADAROS_LEAN_SOURCE}")" || return 1
  REBUILD_MAIN_SHA256="$(sha256_file "${MADAROS_MAIN_SOURCE}")" || return 1
  REBUILD_BOOTSTRAP_SHA256="$(sha256_file "${MADAROS_BOOTSTRAP_ELF}")" || return 1
  return 0
}

run_madaros_rebuild() {
  local log_path="${LOG_DIR}/${LANE}-madaros_rebuild.log"
  local start elapsed
  start="$(date +%s)"

  if ! prepare_madaros_rebuild; then
    elapsed="$(( $(date +%s) - start ))"
    {
      echo "Madaros rebuild refused before execution"
      echo "build_script=${MADAROS_BUILD_SCRIPT}"
      echo "lean_source=${MADAROS_LEAN_SOURCE}"
      echo "main_source=${MADAROS_MAIN_SOURCE}"
      echo "bootstrap_elf=${MADAROS_BOOTSTRAP_ELF}"
      echo "output=${MADAROS_ELF}"
      echo "reason=missing build script, lean_single source, compiler source, or canonical ELF bootstrap"
    } >"${log_path}"
    record_phase "madaros_rebuild" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  PHASE_SOUC_BIN=""
  PHASE_SOUNIO_SOUC_BIN=""
  PHASE_TEST_SOUC_BIN=""
  PHASE_MADAROS_RAW_BIN=""
  run_phase "madaros_rebuild" "compiler_rebuild" "required" \
    "bash scripts/ci/build_modular_madaros.sh '${MADAROS_ELF}'" "NATIVE_REFUSAL"
}

fingerprint_madaros_rebuild() {
  local log_path="${LOG_DIR}/${LANE}-madaros_fingerprint.log"
  local start elapsed
  local current_script_sha current_lean_sha current_main_sha current_bootstrap_sha
  local elf_sha elf_size
  start="$(date +%s)"

  {
    echo "snapshot=${SNAPSHOT_PATH}"
    echo "snapshot_sha256=${SNAPSHOT_SHA256}"
    echo "build_script=${MADAROS_BUILD_SCRIPT}"
    echo "lean_source=${MADAROS_LEAN_SOURCE}"
    echo "main_source=${MADAROS_MAIN_SOURCE}"
    echo "bootstrap_elf=${MADAROS_BOOTSTRAP_ELF}"
    echo "seed_mode=${MADAROS_SEED_MODE}"
    echo "output=${MADAROS_ELF}"
  } >"${log_path}"

  if ! is_elf "${MADAROS_ELF}"; then
    echo "fingerprint refusal: rebuilt output is absent, non-executable, or not ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if [[ ! -x "${SOUNIO_SOURCE}/bin/souc" ]]; then
    echo "fingerprint refusal: extracted bin/souc wrapper is absent or not executable" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  if ! current_script_sha="$(sha256_file "${MADAROS_BUILD_SCRIPT}")"; then
    echo "fingerprint refusal: unable to hash build script" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if ! current_lean_sha="$(sha256_file "${MADAROS_LEAN_SOURCE}")"; then
    echo "fingerprint refusal: unable to hash lean_single source" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if ! current_main_sha="$(sha256_file "${MADAROS_MAIN_SOURCE}")"; then
    echo "fingerprint refusal: unable to hash compiler source" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if ! current_bootstrap_sha="$(sha256_file "${MADAROS_BOOTSTRAP_ELF}")"; then
    echo "fingerprint refusal: unable to hash bootstrap ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if [[ "${current_script_sha}" != "${REBUILD_SCRIPT_SHA256}" \
     || "${current_lean_sha}" != "${REBUILD_LEAN_SHA256}" \
     || "${current_main_sha}" != "${REBUILD_MAIN_SHA256}" \
     || "${current_bootstrap_sha}" != "${REBUILD_BOOTSTRAP_SHA256}" ]]; then
    echo "fingerprint refusal: build inputs drifted during rebuild" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  if ! elf_sha="$(sha256_file "${MADAROS_ELF}")"; then
    echo "fingerprint refusal: unable to hash rebuilt ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if ! elf_size="$(stat -c%s "${MADAROS_ELF}" 2>/dev/null || stat -f%z "${MADAROS_ELF}")"; then
    echo "fingerprint refusal: unable to size rebuilt ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  printf 'elf_sha256=%s\nelf_bytes=%s\n' "${elf_sha}" "${elf_size}" >>"${log_path}"
  MADAROS_ELF_SHA256="${elf_sha}"

  if ! python3 - "${MADAROS_RECEIPT_FILE}" "${RUN_ID}" "${SNAPSHOT_PATH}" "${SNAPSHOT_SHA256}" \
    "${MADAROS_BUILD_SCRIPT}" "${REBUILD_SCRIPT_SHA256}" "${current_script_sha}" \
    "${MADAROS_LEAN_SOURCE}" "${REBUILD_LEAN_SHA256}" "${current_lean_sha}" \
    "${MADAROS_MAIN_SOURCE}" "${REBUILD_MAIN_SHA256}" "${current_main_sha}" \
    "${MADAROS_BOOTSTRAP_ELF}" "${REBUILD_BOOTSTRAP_SHA256}" "${current_bootstrap_sha}" \
    "${MADAROS_SEED_MODE}" \
    "${MADAROS_ELF}" "${elf_sha}" "${elf_size}" "${log_path}" <<'PY'
import json
import pathlib
import sys

(
    receipt_path,
    run_id,
    snapshot_path,
    snapshot_sha256,
    build_script,
    build_script_sha256_before,
    build_script_sha256_after,
    lean_source,
    lean_source_sha256_before,
    lean_source_sha256_after,
    main_source,
    main_source_sha256_before,
    main_source_sha256_after,
    bootstrap_elf,
    bootstrap_elf_sha256_before,
    bootstrap_elf_sha256_after,
    seed_mode,
    elf,
    elf_sha256,
    elf_bytes,
    build_log,
) = sys.argv[1:]

def source_entry(role, path, before, after):
    return {
        "role": role,
        "path": path,
        "sha256": after,
        "sha256_before": before,
        "sha256_after": after,
    }

payload = {
    "schema": "sounio.compiler_foundry.madaros_rebuild_receipt.v1",
    "run_id": run_id,
    "snapshot": {"path": snapshot_path, "sha256": snapshot_sha256},
    "build": {
        "script": source_entry("build_script", build_script, build_script_sha256_before, build_script_sha256_after),
        "sources": [
            source_entry("seed_derivation_source", lean_source, lean_source_sha256_before, lean_source_sha256_after),
            source_entry("modular_compiler", main_source, main_source_sha256_before, main_source_sha256_after),
        ],
        "bootstrap_elf": {
            **source_entry("bootstrap_elf", bootstrap_elf, bootstrap_elf_sha256_before, bootstrap_elf_sha256_after),
        },
        "seed": {
            "mode": seed_mode,
            "derivation_requested": True,
            "source_current": None,
            "generated_seed": {
                "path": "transient:gen_seed.elf",
                "sha256_observed": False,
            },
        },
        "log": build_log,
    },
    "output": {
        "path": elf,
        "sha256": elf_sha256,
        "bytes": int(elf_bytes),
        "executable": True,
        "elf": True,
    },
    "pin": {
        "SOUC_BIN": "extracted scripts/ci/souc-native-wrapper.sh for dependent phases",
        "SOUNIO_SOUC_BIN": elf,
        "SOUNIO_TEST_SOUC_BIN": elf,
        "MADAROS_RAW_BIN": elf,
        "elf_sha256": elf_sha256,
    },
    "status": "verified",
}
pathlib.Path(receipt_path).write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY
  then
    echo "fingerprint refusal: unable to write rebuild receipt" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_fingerprint" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  elapsed="$(( $(date +%s) - start ))"
  record_phase "madaros_fingerprint" "compiler_rebuild" "pass" "${elapsed}" "${log_path}"
  return 0
}

verify_madaros_pin() {
  local dependent_phase="$1"
  local log_path="${LOG_DIR}/${LANE}-${dependent_phase}-madaros_pin.log"
  local start elapsed current_sha
  start="$(date +%s)"
  {
    echo "dependent_phase=${dependent_phase}"
    echo "elf=${MADAROS_ELF}"
    echo "expected_sha256=${MADAROS_ELF_SHA256}"
  } >"${log_path}"

  if ! is_elf "${MADAROS_ELF}"; then
    echo "pin refusal: rebuilt output is absent, non-executable, or not ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_pin_${dependent_phase}" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  if ! current_sha="$(sha256_file "${MADAROS_ELF}")"; then
    echo "pin refusal: unable to hash rebuilt ELF" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_pin_${dependent_phase}" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi
  echo "actual_sha256=${current_sha}" >>"${log_path}"
  if [[ "${current_sha}" != "${MADAROS_ELF_SHA256}" ]]; then
    echo "pin refusal: rebuilt ELF drifted after fingerprint" >>"${log_path}"
    elapsed="$(( $(date +%s) - start ))"
    record_phase "madaros_pin_${dependent_phase}" "compiler_rebuild" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  elapsed="$(( $(date +%s) - start ))"
  record_phase "madaros_pin_${dependent_phase}" "compiler_rebuild" "pass" "${elapsed}" "${log_path}"
  return 0
}

STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf 'lane\tphase\tlayer\tstatus\tseconds\tlog\n' >"${RESULTS_FILE}"

PHASE_ROWS="${SCRATCH_ROOT}/phase_rows.tsv"
: >"${PHASE_ROWS}"

record_phase() {
  local phase="$1"
  local layer="$2"
  local status="$3"
  local seconds="$4"
  local log_path="$5"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
    "${LANE}" "${phase}" "${layer}" "${status}" "${seconds}" "${log_path}" | tee -a "${RESULTS_FILE}" >>"${PHASE_ROWS}"
}

extract_snapshot() {
  local log_path="${LOG_DIR}/${LANE}-snapshot.log"
  local start elapsed
  start="$(date +%s)"
  {
    echo "run_id=${RUN_ID}"
    echo "lane=${LANE}"
    echo "snapshot=${SNAPSHOT_PATH}"
    echo "scratch=${SCRATCH_ROOT}"
  } >"${log_path}"

  if [[ -z "${SNAPSHOT_PATH}" || ! -f "${SNAPSHOT_PATH}" ]]; then
    elapsed="$(( $(date +%s) - start ))"
    echo "snapshot missing or unavailable" >>"${log_path}"
    record_phase "snapshot" "snapshot" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  rm -rf "${SRC_DIR}"
  mkdir -p "${SRC_DIR}"
  if tar -xzf "${SNAPSHOT_PATH}" -C "${SRC_DIR}" >>"${log_path}" 2>&1; then
    elapsed="$(( $(date +%s) - start ))"
    record_phase "snapshot" "snapshot" "pass" "${elapsed}" "${log_path}"
    return 0
  fi

  elapsed="$(( $(date +%s) - start ))"
  record_phase "snapshot" "snapshot" "fail" "${elapsed}" "${log_path}"
  return 1
}

run_phase() {
  local phase="$1"
  local layer="$2"
  local required="$3"
  local command_text="$4"
  local refusal_marker="${5:-}"
  local log_path="${LOG_DIR}/${LANE}-${phase}.log"
  local start elapsed

  start="$(date +%s)"
  {
    echo "run_id=${RUN_ID}"
    echo "lane=${LANE}"
    echo "phase=${phase}"
    echo "layer=${layer}"
    echo "source=${SOUNIO_SOURCE}"
    echo "scratch=${SOUNIO_SCRATCH}"
    echo "artifacts=${SOUNIO_ARTIFACTS}"
    echo "command=${command_text}"
    echo
  } >"${log_path}"

  if [[ -n "${MADAROS_ELF_SHA256}" && "${phase}" != "madaros_rebuild" ]]; then
    if ! verify_madaros_pin "${phase}"; then
      return 1
    fi
  fi

  env -i \
    PATH="${CLEAN_PATH}" \
    HOME="${CLEAN_HOME}" \
    LANG=C \
    LC_ALL=C \
    SOUNIO_FOUNDRY_ENV_POLICY="${ENV_POLICY}" \
    SOUNIO_RUN_ID="${RUN_ID}" \
    SOUNIO_PROFILE="${PROFILE}" \
    SOUNIO_SCRATCH="${SCRATCH_ROOT}" \
    SOUNIO_ARTIFACTS="${ARTIFACT_ROOT}" \
    SOUNIO_SOURCE="${SOUNIO_SOURCE}" \
    SOUNIO_TEST_JUNIT_FILE="${SOUNIO_TEST_JUNIT_FILE}" \
    SOUNIO_TEST_RESULTS_DIR="${SOUNIO_TEST_RESULTS_DIR}" \
    SOUC_BIN="${PHASE_SOUC_BIN}" \
    SOUNIO_SOUC_BIN="${PHASE_SOUNIO_SOUC_BIN}" \
    SOUNIO_TEST_SOUC_BIN="${PHASE_TEST_SOUC_BIN}" \
    MADAROS_RAW_BIN="${PHASE_MADAROS_RAW_BIN}" \
    SOUNIO_PHASE_COMMAND="${command_text}" \
    /bin/bash --noprofile --norc -c '
      cd -- "${SOUNIO_SOURCE}" || exit 97
      exec /bin/bash --noprofile --norc -c "${SOUNIO_PHASE_COMMAND}"
    ' >>"${log_path}" 2>&1
  local rc=$?
  elapsed="$(( $(date +%s) - start ))"

  if [[ -n "${refusal_marker}" ]] && grep -Fq -- "${refusal_marker}" "${log_path}"; then
    echo "phase refusal marker found: ${refusal_marker}" >>"${log_path}"
    record_phase "${phase}" "${layer}" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  if [[ "${rc}" -eq 0 ]]; then
    record_phase "${phase}" "${layer}" "pass" "${elapsed}" "${log_path}"
    return 0
  fi

  if [[ "${required}" == "required" ]]; then
    record_phase "${phase}" "${layer}" "fail" "${elapsed}" "${log_path}"
    return 1
  fi

  record_phase "${phase}" "${layer}" "not_run" "${elapsed}" "${log_path}"
  return 0
}

run_optional_script() {
  local phase="$1"
  local layer="$2"
  local script="$3"
  local command_text="${4:-bash ${script}}"
  if [[ ! -f "${SOUNIO_SOURCE}/${script}" ]]; then
    record_phase "${phase}" "${layer}" "not_run" "0" "${LOG_DIR}/${LANE}-${phase}.log"
    printf 'optional script not present: %s\n' "${script}" >"${LOG_DIR}/${LANE}-${phase}.log"
    return 0
  fi
  run_phase "${phase}" "${layer}" "required" "${command_text}"
}

run_bootstrap_fixed_point() {
  local log_path="${LOG_DIR}/${LANE}-bootstrap_fixed_point.log"
  if [[ ! -f "${SOUNIO_SOURCE}/scripts/ci/bootstrap_chain_gate.sh" ]]; then
    record_phase "bootstrap_fixed_point" "bootstrap_fixed_point" "not_run" "0" "${log_path}"
    printf 'optional script not present: %s\n' "scripts/ci/bootstrap_chain_gate.sh" >"${log_path}"
    return 0
  fi

  if ! command -v cc >/dev/null 2>&1; then
    record_phase "bootstrap_fixed_point" "bootstrap_fixed_point" "not_run" "0" "${log_path}"
    {
      echo "bootstrap fixed-point gate requires a host C compiler."
      echo "cc was not found on this Slurm lane, so the phase was not run."
      echo "This is a lane dependency gap, not a compiler fixed-point failure."
    } >"${log_path}"
    return 0
  fi

  run_phase "bootstrap_fixed_point" "bootstrap_fixed_point" "required" \
    "bash scripts/ci/bootstrap_chain_gate.sh"
}

run_required_script() {
  local phase="$1"
  local layer="$2"
  local script="$3"
  local command_text="${4:-bash ${script}}"
  if [[ ! -f "${SOUNIO_SOURCE}/${script}" ]]; then
    record_phase "${phase}" "${layer}" "fail" "0" "${LOG_DIR}/${LANE}-${phase}.log"
    printf 'required script not present: %s\n' "${script}" >"${LOG_DIR}/${LANE}-${phase}.log"
    return 1
  fi
  run_phase "${phase}" "${layer}" "required" "${command_text}"
}

write_summary() {
  local summary_path="$1"
  local status_override="${2:-}"
  local finished_at
  finished_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  python3 - "${summary_path}" "${PHASE_ROWS}" "${RUN_ID}" "${LANE}" "${PROFILE}" "${STARTED_AT}" "${finished_at}" "${status_override}" <<'PY'
import json
import pathlib
import sys

summary_path, rows_path, run_id, lane, profile, started, finished, status_override = sys.argv[1:9]
counts = {"pass": 0, "fail": 0, "not_run": 0, "partial": 0}
phases = []
failed_layers = []
partial_layers = []

for line in pathlib.Path(rows_path).read_text(encoding="utf-8").splitlines():
    if not line.strip():
        continue
    lane_value, phase, layer, status, seconds, log = line.split("\t", 5)
    counts[status] = counts.get(status, 0) + 1
    phases.append({
        "lane": lane_value,
        "phase": phase,
        "layer": layer,
        "status": status,
        "seconds": int(seconds) if seconds.isdigit() else seconds,
        "log": log,
    })
    if status == "fail" and layer not in failed_layers:
        failed_layers.append(layer)
    if status in ("not_run", "partial") and layer not in partial_layers:
        partial_layers.append(layer)

if status_override:
    status = status_override
elif counts.get("fail", 0):
    status = "fail"
elif counts.get("not_run", 0) or counts.get("partial", 0):
    status = "partial"
else:
    status = "pass"

payload = {
    "schema": "sounio.compiler_foundry.summary.v1",
    "run_id": run_id,
    "lane": lane,
    "profile": profile,
    "status": status,
    "counts": counts,
    "failed_layers": failed_layers,
    "partial_layers": partial_layers,
    "started_at_utc": started,
    "finished_at_utc": finished,
    "artifacts": {
        "artifact_root": str(pathlib.Path(summary_path).parent),
        "results": "results-gpu.tsv" if lane == "gpu" else "results.tsv",
        "junit": "junit-gpu.xml" if lane == "gpu" else "junit.xml",
        "test_suite_junit": "test-suite-junit.xml",
        "test_results": "test-results/",
        "logs": "logs/",
    },
    "phases": phases,
}
pathlib.Path(summary_path).write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
PY
}

write_junit() {
  python3 - "${JUNIT_FILE}" "${PHASE_ROWS}" "${RUN_ID}" "${LANE}" <<'PY'
import html
import pathlib
import sys

junit_path, rows_path, run_id, lane = sys.argv[1:5]
rows = []
for line in pathlib.Path(rows_path).read_text(encoding="utf-8").splitlines():
    if line.strip():
        rows.append(line.split("\t", 5))
failures = sum(1 for row in rows if row[3] == "fail")
skipped = sum(1 for row in rows if row[3] in ("not_run", "partial"))
parts = [f'<testsuite name="sounio-foundry-{html.escape(lane)}" tests="{len(rows)}" failures="{failures}" skipped="{skipped}">']
for _, phase, layer, status, seconds, log in rows:
    parts.append(f'  <testcase classname="sounio_foundry.{html.escape(layer)}" name="{html.escape(phase)}" time="{html.escape(seconds)}">')
    if status == "fail":
        parts.append(f'    <failure message="{html.escape(layer)} failure">{html.escape(log)}</failure>')
    elif status in ("not_run", "partial"):
        parts.append(f'    <skipped message="{html.escape(status)}">{html.escape(log)}</skipped>')
    parts.append('  </testcase>')
parts.append('</testsuite>')
pathlib.Path(junit_path).write_text("\n".join(parts) + "\n", encoding="utf-8")
PY
}

write_hashes() {
  python3 - "${ARTIFACT_ROOT}" "${HASHES_FILE}" <<'PY'
import hashlib
import pathlib
import sys

artifact_root = pathlib.Path(sys.argv[1])
hashes_file = pathlib.Path(sys.argv[2])
rows = ["sha256\tbytes\tpath"]
for path in sorted(artifact_root.rglob("*")):
    if not path.is_file() or path == hashes_file:
        continue
    if path.name == "source.tar.gz" or len(path.relative_to(artifact_root).parts) > 2:
        continue
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    rows.append(f"{digest}\t{path.stat().st_size}\t{path}")
hashes_file.write_text("\n".join(rows) + "\n", encoding="utf-8")
PY
}

finalize_and_exit() {
  local rc="$1"
  local status_override="${2:-}"
  write_junit || die "unable to write JUnit receipt"
  write_summary "${SUMMARY_FILE}" "${status_override}" || die "unable to write summary receipt"
  write_hashes || die "unable to write artifact hashes"
  exit "${rc}"
}

  if ! extract_snapshot; then
  finalize_and_exit 2 "fail"
fi

export SOUNIO_SOURCE="${SRC_DIR}"

if [[ "${SOUNIO_SOURCE}" == "/workspace/sounio"* ]]; then
  record_phase "safety" "harness" "fail" "0" "${LOG_DIR}/${LANE}-safety.log"
  printf 'refusing to execute against live workspace: %s\n' "${SOUNIO_SOURCE}" >"${LOG_DIR}/${LANE}-safety.log"
  finalize_and_exit 3 "fail"
fi

if [[ "${PROFILE}" == "full-compiler" || "${PROFILE}" == "revocable-authority-d10-cpu" || "${PROFILE}" == "egraph-qmask-selftest" ]]; then
  if ! run_madaros_rebuild; then
    finalize_and_exit 1 "fail"
  fi
  if ! fingerprint_madaros_rebuild; then
    finalize_and_exit 1 "fail"
  fi
  PHASE_SOUC_BIN="${SOUNIO_SOURCE}/scripts/ci/souc-native-wrapper.sh"
  PHASE_SOUNIO_SOUC_BIN="${MADAROS_ELF}"
  PHASE_TEST_SOUC_BIN="${MADAROS_ELF}"
  PHASE_MADAROS_RAW_BIN="${MADAROS_ELF}"
fi

if [[ "${LANE}" == "cpu" ]]; then
  if ! run_phase "orientation" "harness" "required" \
    "hostname; pwd; test -x './${COMPILER_BINARY}'; './${COMPILER_BINARY}' info || './${COMPILER_BINARY}' --version || './${COMPILER_BINARY}' --help"; then
    finalize_and_exit 1 "fail"
  fi
  if [[ "${PROFILE}" == "orientation" ]]; then
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "corpus-smoke" ]]; then
    if ! run_required_script "corpus_smoke" "check_corpus" "scripts/run_sio_test_suite.sh" \
      "SOUNIO_TEST_JOBS=2 bash scripts/run_sio_test_suite.sh --filter basic_math --format junit --jobs 2"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "current-source-kl16c" ]]; then
    run_required_script "current_source_kl16c" "epistemic_section" "scripts/ci/lean_single_kl16c_regression_gate.sh" \
      "mkdir -p '${SOUNIO_SCRATCH}/current-source' && './${COMPILER_BINARY}' self-hosted/compiler/lean_single.sio '${SOUNIO_SCRATCH}/current-source/souc' && chmod +x '${SOUNIO_SCRATCH}/current-source/souc' && SOUC_BIN='${SOUNIO_SCRATCH}/current-source/souc' bash scripts/ci/lean_single_kl16c_regression_gate.sh"
    run_required_script "current_source_kl16c_companion" "epistemic_section" "scripts/ci/lean_single_kl16c_companion_gate.sh" \
      "SOUC_BIN='${SOUNIO_SCRATCH}/current-source/souc' bash scripts/ci/lean_single_kl16c_companion_gate.sh"
    run_phase "current_source_reported_failures" "check_corpus" "required" \
      "export SOUNIO_SOUC_ENGINE=lean_single SOUNIO_TEST_SOUC_BIN='${SOUNIO_SCRATCH}/current-source/souc' SOUNIO_TEST_JOBS=1; status=0; for test_name in medlang_pk_model.sio site_screening_selftest.sio valley_chain_epistemic_selftest.sio test_gri30_h2.sio test_bigframe_ops_stdlib.sio test_pinn_training_d6.sio test_beta.sio test_igamma_bessel.sio test_hypothesis.sio test_scipy_e2e_vertical.sio interpolation.sio; do printf '\\n===== %s =====\\n' \"\${test_name}\"; bash scripts/run_sio_test_suite.sh --filter-exact \"\${test_name}\" --format junit --jobs 1 || status=1; done; exit \"\${status}\""
    run_phase "current_source_chemistry_rep_adiabatic" "epistemic_section" "required" \
      "export SOUNIO_STDLIB_PATH='${SOUNIO_SOURCE}/stdlib'; sha256sum '${SOUNIO_SCRATCH}/current-source/souc'; time -p timeout 1800 env SOUNIO_SOUC_ENGINE=lean_single SOUNIO_SOUC_BIN='${SOUNIO_SCRATCH}/current-source/souc' scripts/ci/souc-native-wrapper.sh run examples/chemistry/rep_adiabatic_bug.sio"
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "current-source-kl16c-full-suite" ]]; then
    run_required_script "current_source_full_suite" "check_corpus" "scripts/run_sio_test_suite.sh" \
      "mkdir -p '${SOUNIO_SCRATCH}/current-source' && './${COMPILER_BINARY}' self-hosted/compiler/lean_single.sio '${SOUNIO_SCRATCH}/current-source/souc' && chmod +x '${SOUNIO_SCRATCH}/current-source/souc' && export SOUNIO_SOUC_ENGINE=lean_single SOUNIO_TEST_SOUC_BIN='${SOUNIO_SCRATCH}/current-source/souc' SOUNIO_TEST_JOBS=4; bash scripts/run_sio_test_suite.sh --format junit --jobs 4"
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "pr2539-chemistry-ab" ]]; then
    run_phase "chemistry_rep_adiabatic" "epistemic_section" "required" \
      "export SOUNIO_STDLIB_PATH='${SOUNIO_SOURCE}/stdlib'; sha256sum './${COMPILER_BINARY}' bin/souc-lean-single-x86_64 bin/souc-linux-x86_64 2>/dev/null || true; time -p timeout 1800 env SOUNIO_SOUC_ENGINE=lean_single './${COMPILER_BINARY}' run examples/chemistry/rep_adiabatic_bug.sio"
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "pr2539-failures-ab" ]]; then
    run_phase "reported_failures" "check_corpus" "required" \
      "export SOUNIO_SOUC_ENGINE=lean_single SOUNIO_TEST_JOBS=1; status=0; for test_name in medlang_pk_model.sio site_screening_selftest.sio valley_chain_epistemic_selftest.sio test_gri30_h2.sio test_bigframe_ops_stdlib.sio test_pinn_training_d6.sio test_beta.sio test_igamma_bessel.sio test_hypothesis.sio test_scipy_e2e_vertical.sio interpolation.sio; do printf '\\n===== %s =====\\n' \"\${test_name}\"; bash scripts/run_sio_test_suite.sh --filter-exact \"\${test_name}\" --format junit --jobs 1 || status=1; done; exit \"\${status}\""
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "revocable-authority-d10-cpu" ]]; then
    run_required_script "revocable_authority_d10" "epistemic_section" "scripts/ci/proof_carrying_deployment_validity_revocable_authority_gate.sh" \
      "mkdir -p '${SOUNIO_SCRATCH}/zig-global-cache' '${SOUNIO_SCRATCH}/zig-local-cache' && export SOUNIO_STDLIB_PATH='${SOUNIO_SOURCE}/stdlib' SOUNIO_D10_SOUC_BIN='${SOUNIO_SOURCE}/scripts/ci/souc-native-wrapper.sh' SOUNIO_D10_SOURCE_DERIVED=1 SOUNIO_SOUC_BIN='${MADAROS_ELF}' CXX='${SOUNIO_SOURCE}/toolchains/c++' ZIG_GLOBAL_CACHE_DIR='${SOUNIO_SCRATCH}/zig-global-cache' ZIG_LOCAL_CACHE_DIR='${SOUNIO_SCRATCH}/zig-local-cache'; bash scripts/ci/proof_carrying_deployment_validity_revocable_authority_gate.sh"
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  if [[ "${PROFILE}" == "egraph-qmask-selftest" ]]; then
    run_required_script "egraph_qmask_selftest" "epistemic_section" "scripts/ci/epistemic_egraph_rewrite_gate.sh" \
      "ulimit -s 524288 2>/dev/null || { echo 'egraph-qmask stack refusal: cannot set 524288 KiB' >&2; exit 98; }; SOUNIO_EPISTEMIC_EGRAPH_MADAROS='${MADAROS_ELF}' bash scripts/ci/epistemic_egraph_rewrite_gate.sh"
    if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
      finalize_and_exit 1 "fail"
    fi
    finalize_and_exit 0 ""
  fi
  run_required_script "corpus" "check_corpus" "scripts/run_sio_test_suite.sh" \
    "SOUNIO_TEST_JOBS=4 bash scripts/run_sio_test_suite.sh --format junit --jobs 4"
  run_required_script "native_trust" "native_abi" "scripts/ci/native_v2_driver_self_compile_gate.sh" \
    "mkdir -p '${ARTIFACT_ROOT}/native-trust' && SOUNIO_NATIVE_V2_DRIVER_SELF_COMPILE_DIR='${ARTIFACT_ROOT}/native-trust' bash scripts/ci/native_v2_driver_self_compile_gate.sh"
  run_required_script "science_spine" "epistemic_section" "scripts/ci/native_v2_epistemic_science_spine_gate.sh" \
    "mkdir -p '${ARTIFACT_ROOT}/science-spine' && SOUNIO_NATIVE_V2_SCIENCE_SPINE_DIR='${ARTIFACT_ROOT}/science-spine' bash scripts/ci/native_v2_epistemic_science_spine_gate.sh"
  run_required_script "semantic_hardening" "native_abi" "scripts/ci/native_v2_semantic_hardening_gate.sh" \
    "mkdir -p '${ARTIFACT_ROOT}/semantic-hardening' && SOUNIO_NATIVE_V2_SEMANTIC_HARDENING_DIR='${ARTIFACT_ROOT}/semantic-hardening' bash scripts/ci/native_v2_semantic_hardening_gate.sh"
  run_required_script "f64_ladder" "isa_microarch" "scripts/ci/native_v2_f64_ladder_gate.sh" \
    "mkdir -p '${ARTIFACT_ROOT}/f64-ladder' && SOUNIO_NATIVE_V2_F64_LADDER_DIR='${ARTIFACT_ROOT}/f64-ladder' bash scripts/ci/native_v2_f64_ladder_gate.sh"
  run_required_script "gum_primitives" "epistemic_section" "scripts/ci/native_v2_gum_primitives_gate.sh" \
    "mkdir -p '${ARTIFACT_ROOT}/gum-primitives' && SOUNIO_NATIVE_V2_GUM_DIR='${ARTIFACT_ROOT}/gum-primitives' bash scripts/ci/native_v2_gum_primitives_gate.sh"
  run_bootstrap_fixed_point
else
  if ! command -v nvidia-smi >/dev/null 2>&1; then
    record_phase "gpu_lane_probe" "gpu_runtime" "not_run" "0" "${LOG_DIR}/${LANE}-gpu_lane_probe.log"
    printf 'nvidia-smi not available in gpu lane\n' >"${LOG_DIR}/${LANE}-gpu_lane_probe.log"
    finalize_and_exit 0 "partial"
  fi
  if ! run_phase "orientation" "harness" "required" \
    "hostname; pwd; nvidia-smi; test -x './${COMPILER_BINARY}'; './${COMPILER_BINARY}' info || './${COMPILER_BINARY}' --version || './${COMPILER_BINARY}' --help"; then
    finalize_and_exit 1 "fail"
  fi
  if [[ "${PROFILE}" == "orientation" ]]; then
    finalize_and_exit 0 ""
  fi
  run_required_script "accel_spine" "epistemic_section" "scripts/ci/native_v2_epistemic_accel_spine_gate.sh"
  run_optional_script "gpu_ptx_codegen" "gpu_ptx" "tests/gpu/gate_ptx_codegen.sh"
  run_required_script "gpu_runtime_parity" "gpu_runtime" "scripts/ci/native_v2_epistemic_gpu_runtime_parity_gate.sh"
fi

if awk -F '\t' 'NR > 1 && $4 == "fail" { found = 1 } END { exit found ? 0 : 1 }' "${RESULTS_FILE}"; then
  finalize_and_exit 1 "fail"
fi

finalize_and_exit 0 ""
