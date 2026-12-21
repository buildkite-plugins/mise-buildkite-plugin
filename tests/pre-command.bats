#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031

setup() {
  TEST_TMPDIR="$(mktemp -d)"
  export TEST_TMPDIR
  export BUILDKITE_BUILD_CHECKOUT_PATH="${TEST_TMPDIR}/checkout"
  export BUILDKITE_ENV_FILE="${TEST_TMPDIR}/env"
  export MISE_DATA_DIR="${TEST_TMPDIR}/mise-data"
  export BUILDKITE_PLUGIN_MISE_VERSION="1.0.0"

  mkdir -p "${BUILDKITE_BUILD_CHECKOUT_PATH}"
  write_mise_mock "${MISE_DATA_DIR}"

  export MISE_MOCK_LOG="${TEST_TMPDIR}/mise.log"
  : > "${MISE_MOCK_LOG}"

  unset BUILDKITE_PLUGIN_MISE_BUILDKITE_CACHE
  unset BUILDKITE_PLUGIN_MISE_CACHE_DIR
  unset BUILDKITE_PLUGIN_MISE_DIR
  unset BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_0
  unset BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_1
  unset BUILDKITE_PLUGIN_MISE_INSTALL_ARGS
  unset BUILDKITE_PLUGIN_MISE_INSTALL_SYSTEM_PACKAGES
  unset BUILDKITE_PLUGIN__DISABLE_TOOLS_0
  unset BUILDKITE_PLUGIN__DISABLE_TOOLS_1
  unset BUILDKITE_PLUGIN__INSTALL_ARGS
  unset BUILDKITE_PLUGIN__INSTALL_SYSTEM_PACKAGES
  unset BUILDKITE_COMPUTE_TYPE
  export BUILDKITE_AGENT_NAME="agent-1"
  unset MISE_INSTALL_BARRIER_COUNT
  unset MISE_INSTALL_BARRIER_DIR
  unset MISE_MOCK_VERSION_OUTPUT
  unset MISE_INSTALL_VERSION_OUTPUT
  unset MISE_MOCK_LATEST_VERSION
  unset MISE_MOCK_CURL_LOG
  unset MISE_MOCK_FAIL_INSTALL
  unset CACHE_MOCK_AGENT_VERSION
  unset CACHE_MOCK_FAIL
  unset CACHE_MOCK_RESTORE
  unset BUILDKITE_COMMAND_EXIT_STATUS
  unset MISE_BUILDKITE_CACHE_DIR
  unset MISE_MOCK_LS_JSON
  unset GOBIN
  unset MISE_GO_SET_GOBIN
  unset MISE_DISABLE_TOOLS
}

write_mise_mock() {
  local data_dir="$1"

  mkdir -p "${data_dir}/bin" "${data_dir}/shims"

  cat > "${data_dir}/bin/mise" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

log_file="${MISE_MOCK_LOG:?}"
cmd="${1:-}"

case "${cmd}" in
  --version|version)
    echo "${MISE_MOCK_VERSION_OUTPUT:-mise v1.0.0}"
    ;;
  install)
    if [ "${MISE_MOCK_FAIL_INSTALL:-0}" = "1" ]; then
      echo "mock install failed" >&2
      exit 42
    fi
    echo "install pwd=${PWD} $*" >> "${log_file}"
    echo "install disabled=${MISE_DISABLE_TOOLS:-}" >> "${log_file}"
    ;;
  system)
    if [ "${2:-}" = "install" ] && [ "${3:-}" = "--yes" ]; then
      echo "system pwd=${PWD} experimental=${MISE_EXPERIMENTAL:-} $*" >> "${log_file}"
    else
      echo "unexpected system command: $*" >&2
      exit 1
    fi
    ;;
  env)
    if [ "${2:-}" = "--shell" ] && [ "${3:-}" = "bash" ]; then
      echo "export TEST_ENV=ok"
      echo "export PATH=\"${MISE_DATA_DIR}/installs/go/1.0.0/bin:\$PATH\""
      echo "env pwd=${PWD} $*" >> "${log_file}"
      echo "env go_set_gobin=${MISE_GO_SET_GOBIN:-}" >> "${log_file}"
      echo "env disabled=${MISE_DISABLE_TOOLS:-}" >> "${log_file}"
    else
      exit 1
    fi
    ;;
  ls)
    if [ "${2:-}" = "--current" ] && [ "${3:-}" = "--json" ]; then
      echo "ls pwd=${PWD} trusted=${MISE_TRUSTED_CONFIG_PATHS:-}" >> "${log_file}"
      cat "${MISE_MOCK_LS_JSON:?}"
    else
      exit 1
    fi
    ;;
  *)
    echo "unexpected command: $*" >&2
    exit 1
    ;;
esac
MOCK
  chmod +x "${data_dir}/bin/mise"
}

teardown() {
  rm -rf "${TEST_TMPDIR}"
}

setup_install_mocks() {
  export MISE_REAL_MV
  MISE_REAL_MV="$(command -v mv)"
  export MISE_MOCK_MV_LOG="${TEST_TMPDIR}/mv.log"
  : > "${MISE_MOCK_MV_LOG}"

  mkdir -p "${TEST_TMPDIR}/mock-bin"
  export PATH="${TEST_TMPDIR}/mock-bin:${PATH}"

  cat > "${TEST_TMPDIR}/mock-bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ -n "${MISE_MOCK_CURL_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$MISE_MOCK_CURL_LOG"
fi
case "${*: -1}" in
  https://mise.jdx.dev/VERSION) printf '%s\n' "${MISE_MOCK_LATEST_VERSION:-1.0.0}" ;;
  *) printf 'mock archive' ;;
esac
MOCK

  cat > "${TEST_TMPDIR}/mock-bin/tar" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

dest=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -C)
      dest="$2"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

if [ -n "${MISE_INSTALL_BARRIER_COUNT:-}" ]; then
  barrier_dir="${MISE_INSTALL_BARRIER_DIR:?}"
  marker="${barrier_dir}/ready.$$"
  : > "${marker}"

  attempts=0
  while true; do
    ready_count="$(find "${barrier_dir}" -type f -name 'ready.*' | wc -l | tr -d '[:space:]')"
    if [ "${ready_count}" -ge "${MISE_INSTALL_BARRIER_COUNT}" ]; then
      break
    fi
    attempts=$((attempts + 1))
    if [ "${attempts}" -ge 200 ]; then
      echo "timed out waiting for concurrent installs" >&2
      exit 1
    fi
    sleep 0.05
  done
fi

mkdir -p "${dest}/mise/bin"
cat > "${dest}/mise/bin/mise" <<'INNER'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  --version|version)
    echo "${MISE_INSTALL_VERSION_OUTPUT:-mise v1.0.0}"
    ;;
  install)
    ;;
  env)
    if [ "${2:-}" = "--shell" ] && [ "${3:-}" = "bash" ]; then
      echo "export PATH=\"${MISE_DATA_DIR}/installs/go/1.0.0/bin:\$PATH\""
    else
      exit 1
    fi
    ;;
  *)
    echo "unexpected installed command: $*" >&2
    exit 1
    ;;
esac
INNER
chmod +x "${dest}/mise/bin/mise"
MOCK

  cat > "${TEST_TMPDIR}/mock-bin/mv" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "${MISE_MOCK_MV_LOG:?}"
exec "${MISE_REAL_MV:?}" "$@"
MOCK

  chmod +x "${TEST_TMPDIR}/mock-bin/curl" "${TEST_TMPDIR}/mock-bin/tar" "${TEST_TMPDIR}/mock-bin/mv"
}

@test "runs install and exports shell environment from repo config" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "~~~ :mise: Setup mise" <<< "${output}"
  grep -F "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet" "${MISE_MOCK_LOG}"
  grep -F "env pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} env --shell bash" "${MISE_MOCK_LOG}"
  grep -F "export TEST_ENV=ok" "${BUILDKITE_ENV_FILE}"
  grep -F "export PATH=${MISE_DATA_DIR}/bin:\$PATH" "${BUILDKITE_ENV_FILE}"
  grep -F "export PATH=\"${MISE_DATA_DIR}/installs/go/1.0.0/bin:\$PATH\"" "${BUILDKITE_ENV_FILE}"
}

@test "reuses cached mise without downloading" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Downloading mise"* ]]
  "${MISE_DATA_DIR}/bin/mise" --version | grep -F "mise v1.0.0"
}

@test "expands the setup log group when mise install fails" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  export MISE_MOCK_FAIL_INSTALL="1"

  run bash hooks/pre-command

  [ "${status}" -eq 42 ]
  grep -F "~~~ :mise: Setup mise" <<< "${output}"
  grep -F "^^^ +++" <<< "${output}"
  grep -F "mock install failed" <<< "${output}"
}

@test "exports mise environment in the hook shell" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  run bash -c "
    . hooks/pre-command >/dev/null
    env | grep -Fx 'TEST_ENV=ok'
    env | grep -Fx 'MISE_TRUSTED_CONFIG_PATHS=${BUILDKITE_BUILD_CHECKOUT_PATH}'
    env | grep -Fx 'MISE_YES=1'
    case \":\$PATH:\" in
      *\":${MISE_DATA_DIR}/bin:\"*) ;;
      *) exit 1 ;;
    esac
    case \":\$PATH:\" in
      *\":${MISE_DATA_DIR}/installs/go/1.0.0/bin:\"*) ;;
      *) exit 1 ;;
    esac
  "

  [ "${status}" -eq 0 ]
}

@test "puts plugin-managed mise binary on PATH before installed tool paths are exported" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  path_line="$(grep -n -F "export PATH=${MISE_DATA_DIR}/bin:\$PATH" "${BUILDKITE_ENV_FILE}" | cut -d: -f1)"
  tool_path_line="$(grep -n -F "export PATH=\"${MISE_DATA_DIR}/installs/go/1.0.0/bin:\$PATH\"" "${BUILDKITE_ENV_FILE}" | cut -d: -f1)"

  [ -n "${path_line}" ]
  [ -n "${tool_path_line}" ]
  [ "${path_line}" -lt "${tool_path_line}" ]
}

@test "uses dir config for monorepos" {
  subdir="${BUILDKITE_BUILD_CHECKOUT_PATH}/backend"
  mkdir -p "${subdir}"
  printf 'go 1.0.0\n' > "${subdir}/.tool-versions"
  export BUILDKITE_PLUGIN_MISE_DIR="${subdir}"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "install pwd=${subdir} install --quiet" "${MISE_MOCK_LOG}"
  grep -F "env pwd=${subdir} env --shell bash" "${MISE_MOCK_LOG}"
}

@test "uses local plugin dir config fallback" {
  subdir="${BUILDKITE_BUILD_CHECKOUT_PATH}/smoke"
  mkdir -p "${subdir}"
  printf 'go 1.0.0\n' > "${subdir}/.tool-versions"
  export BUILDKITE_PLUGIN__DIR="${subdir}"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "install pwd=${subdir} install --quiet" "${MISE_MOCK_LOG}"
  grep -F "env pwd=${subdir} env --shell bash" "${MISE_MOCK_LOG}"
}

@test "exports disable_tools as MISE_DISABLE_TOOLS for mise and commands" {
  printf 'node 24.0.0\npython 3.13.0\ngo 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  export BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_0="node"
  export BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_1="python"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -Fx "install disabled=node,python" "${MISE_MOCK_LOG}"
  grep -Fx "env disabled=node,python" "${MISE_MOCK_LOG}"
  grep -Fx "export MISE_DISABLE_TOOLS=node\\,python" "${BUILDKITE_ENV_FILE}"
}

@test "uses local plugin disable_tools config fallback" {
  printf 'node 24.0.0\ngo 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  export BUILDKITE_PLUGIN__DISABLE_TOOLS_0="node"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -Fx "install disabled=node" "${MISE_MOCK_LOG}"
  grep -Fx "export MISE_DISABLE_TOOLS=node" "${BUILDKITE_ENV_FILE}"
}

@test "passes install_args to mise install" {
  printf 'node 24.0.0\npnpm 10.0.0\nruby 3.4.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  export BUILDKITE_PLUGIN_MISE_INSTALL_ARGS="node pnpm@10"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Running mise install with args: node pnpm@10" <<< "${output}"
  grep -Fx "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet node pnpm@10" "${MISE_MOCK_LOG}"
  grep -Fx "env pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} env --shell bash" "${MISE_MOCK_LOG}"
}

@test "installs system packages before mise install when enabled" {
  printf '[tools]\ngo = "1.0.0"\n\n[system.packages]\n"apt:libssl-dev" = "latest"\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  export BUILDKITE_PLUGIN_MISE_INSTALL_SYSTEM_PACKAGES="true"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Running mise system install --yes" <<< "${output}"
  grep -Fx "system pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} experimental=1 system install --yes" "${MISE_MOCK_LOG}"
  grep -Fx "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet" "${MISE_MOCK_LOG}"

  system_line="$(grep -n -F "system pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} experimental=1 system install --yes" "${MISE_MOCK_LOG}" | cut -d: -f1)"
  install_line="$(grep -n -F "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet" "${MISE_MOCK_LOG}" | cut -d: -f1)"

  [ "${system_line}" -lt "${install_line}" ]
}

@test "uses local plugin install_system_packages config fallback" {
  printf '[tools]\ngo = "1.0.0"\n\n[system.packages]\n"apt:libssl-dev" = "latest"\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  export BUILDKITE_PLUGIN__INSTALL_SYSTEM_PACKAGES="true"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -Fx "system pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} experimental=1 system install --yes" "${MISE_MOCK_LOG}"
}

@test "uses local plugin install_args config fallback" {
  printf 'node 24.0.0\npnpm 10.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  export BUILDKITE_PLUGIN__INSTALL_ARGS="node pnpm"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -Fx "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet node pnpm" "${MISE_MOCK_LOG}"
  grep -Fx "env pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} env --shell bash" "${MISE_MOCK_LOG}"
}

@test "uses cache-dir config when MISE_DATA_DIR is unset" {
  cache_dir="${TEST_TMPDIR}/self-hosted-cache"
  unset MISE_DATA_DIR
  export BUILDKITE_PLUGIN_MISE_CACHE_DIR="${cache_dir}"
  write_mise_mock "${cache_dir}"
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Using mise data dir: ${cache_dir} (plugin cache-dir configuration)" <<< "${output}"
  grep -F "export MISE_DATA_DIR=${cache_dir}" "${BUILDKITE_ENV_FILE}"
}

@test "fails when no mise config exists" {
  run bash hooks/pre-command

  [ "${status}" -ne 0 ]
  [[ "${output}" == *"No mise config found in"* ]]
}

@test "installs mise without leaking cleanup trap state" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  rm -f "${MISE_DATA_DIR}/bin/mise"
  setup_install_mocks

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [ -x "${MISE_DATA_DIR}/bin/mise" ]
  [[ "${output}" != *"archive: unbound variable"* ]]
}

@test "installs mise safely from five concurrent hooks" {
  local i
  local pid
  local publish_count
  local ready_count
  local staged_count
  local -a pids=()

  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  rm -f "${MISE_DATA_DIR}/bin/mise"
  setup_install_mocks

  export MISE_INSTALL_BARRIER_COUNT=5
  export MISE_INSTALL_BARRIER_DIR="${TEST_TMPDIR}/install-barrier"
  mkdir -p "${MISE_INSTALL_BARRIER_DIR}"

  for i in 1 2 3 4 5; do
    (
      export BUILDKITE_ENV_FILE="${TEST_TMPDIR}/env.${i}"
      export MISE_MOCK_LOG="${TEST_TMPDIR}/mise.${i}.log"
      bash hooks/pre-command > "${TEST_TMPDIR}/output.${i}" 2>&1
    ) &
    pids+=("$!")
  done

  for pid in "${pids[@]}"; do
    wait "${pid}"
  done

  ready_count="$(find "${MISE_INSTALL_BARRIER_DIR}" -type f -name 'ready.*' | wc -l | tr -d '[:space:]')"
  [ "${ready_count}" -eq 5 ]
  [ -x "${MISE_DATA_DIR}/bin/mise" ]
  "${MISE_DATA_DIR}/bin/mise" --version | grep -F "mise v1.0.0"

  publish_count="$(grep -Fc -- "-f ${MISE_DATA_DIR}/bin/.mise." "${MISE_MOCK_MV_LOG}")"
  [ "${publish_count}" -eq 5 ]
  staged_count="$(find "${MISE_DATA_DIR}/bin" -type f -name '.mise.*' | wc -l | tr -d '[:space:]')"
  [ "${staged_count}" -eq 0 ]
}

@test "reinstalls mise when the cached binary cannot execute" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"

  # Simulate a corrupt cached binary that exits 126 ("command invoked
  # cannot execute") whenever it's run — e.g. arch mismatch, partial
  # download, or a permissions issue with a binfmt handler.
  cat > "${MISE_DATA_DIR}/bin/mise" <<'BROKEN'
#!/usr/bin/env bash
exit 126
BROKEN
  chmod +x "${MISE_DATA_DIR}/bin/mise"

  setup_install_mocks

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Downloading mise v1.0.0" <<< "${output}"
  # The reinstalled binary must be the working one written by the tar mock.
  "${MISE_DATA_DIR}/bin/mise" --version | grep -F "mise v1.0.0"
}

@test "downloads musl build when ldd version output exits non-zero" {
  printf 'go 1.0.0\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/.tool-versions"
  rm -f "${MISE_DATA_DIR}/bin/mise"
  setup_install_mocks

  cat > "${TEST_TMPDIR}/mock-bin/uname" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  -s)
    echo "Linux"
    ;;
  -m)
    echo "x86_64"
    ;;
  *)
    exit 1
    ;;
esac
MOCK

  cat > "${TEST_TMPDIR}/mock-bin/ldd" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

echo "musl libc (x86_64)"
exit 1
MOCK

  chmod +x "${TEST_TMPDIR}/mock-bin/uname" "${TEST_TMPDIR}/mock-bin/ldd"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Downloading mise v1.0.0 for linux-x64-musl" <<< "${output}"
}

@test "reuses cached mise with current version-first output" {
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  export BUILDKITE_PLUGIN_MISE_VERSION="v2026.10.17"
  export MISE_MOCK_VERSION_OUTPUT="2026.10.17 macos-arm64 (2026-10-20)"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Downloading mise"* ]]
  grep -F "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet" "${MISE_MOCK_LOG}"
}

@test "default latest replaces an older cache then reuses the selected release" {
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  unset BUILDKITE_PLUGIN_MISE_VERSION
  export MISE_MOCK_VERSION_OUTPUT="2026.10.15 linux-x64 (2026-10-18)"
  export MISE_MOCK_LATEST_VERSION="2026.10.17"
  export MISE_INSTALL_VERSION_OUTPUT="2026.10.17 linux-x64 (2026-10-20)"
  export MISE_MOCK_CURL_LOG="${TEST_TMPDIR}/curl.log"
  setup_install_mocks

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Downloading mise v2026.10.17 for "* ]]

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Downloading mise"* ]]
  [ "$(grep -c 'releases/download/v2026.10.17/' "${MISE_MOCK_CURL_LOG}")" -eq 1 ]
  [ "$(grep -c 'https://mise.jdx.dev/VERSION' "${MISE_MOCK_CURL_LOG}")" -eq 2 ]
}

@test "retains an explicitly pinned older cached version" {
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  export BUILDKITE_PLUGIN_MISE_VERSION="2026.10.15"
  export MISE_MOCK_VERSION_OUTPUT="2026.10.15 linux-x64 (2026-10-18)"
  setup_install_mocks
  export MISE_MOCK_CURL_LOG="${TEST_TMPDIR}/curl.log"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Downloading mise"* ]]
  [ ! -e "${MISE_MOCK_CURL_LOG}" ]
}


@test "preserves version suffixes when reusing an explicit pin" {
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  export BUILDKITE_PLUGIN_MISE_VERSION="2026.10.17-rc.1"
  export MISE_MOCK_VERSION_OUTPUT="mise v2026.10.17-rc.1"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [[ "${output}" != *"Downloading mise"* ]]
}

setup_cache_mock() {
  export CACHE_MOCK_LOG="${TEST_TMPDIR}/cache.log"
  : > "${CACHE_MOCK_LOG}"
  CACHE_ROOT="$(cd "${TEST_TMPDIR}" && pwd -P)/.mise-buildkite-cache/${BUILDKITE_AGENT_NAME}"

  mkdir -p "${TEST_TMPDIR}/mock-bin"
  export PATH="${TEST_TMPDIR}/mock-bin:${PATH}"

  # A restore writes into the target relative to its working directory, as the agent does.
  cat > "${TEST_TMPDIR}/mock-bin/buildkite-agent" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail

if [ "$1" = --version ]; then
  echo "buildkite-agent version ${CACHE_MOCK_AGENT_VERSION:-4.10.2+12345.abcdef}"
  exit 0
fi

printf '%s pwd=%s libc=%s %s\n' "$2" "${PWD}" "${MISE_BUILDKITE_CACHE_LIBC:-}" "${*:3}" >> "${CACHE_MOCK_LOG:?}"
printf '%s install_args=[%s] disable_tools=[%s]\n' "$2" "${MISE_BUILDKITE_CACHE_INSTALL_ARGS-unset}" "${MISE_BUILDKITE_CACHE_DISABLE_TOOLS-unset}" >> "${CACHE_MOCK_LOG}.env"
if [ "$2" = restore ] && [ -n "${CACHE_MOCK_RESTORE:-}${CACHE_MOCK_FAIL:-}" ]; then
  mkdir -p mise/installs/go/1.0.0 mise/plugins/zprint
  : > mise/installs/go/1.0.0/restored
  : > mise/plugins/zprint/restored
fi
if [ -n "${CACHE_MOCK_FAIL:-}" ]; then
  exit 1
fi
MOCK
  chmod +x "${TEST_TMPDIR}/mock-bin/buildkite-agent"

  # The cache key includes libc, so don't depend on the test host's (plugin-tester is musl).
  printf '#!/usr/bin/env bash\necho "ldd (GNU libc) 2.39"\n' > "${TEST_TMPDIR}/mock-bin/ldd"
  chmod +x "${TEST_TMPDIR}/mock-bin/ldd"
}

@test "hosted agents restore tools through the agent-private root by default" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  export CACHE_MOCK_RESTORE=1
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  # The agent passes variables the hook shell exports to later hooks.
  run bash -c ". hooks/pre-command >/dev/null && env | grep -Fx 'MISE_BUILDKITE_CACHE_DIR=${CACHE_ROOT}'"

  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}")" = "restore pwd=${CACHE_ROOT} libc=default --cache-config-file ${PWD}/buildkite-cache.yml --name mise" ]
  [ "$(readlink "${MISE_DATA_DIR}/installs")" = "${CACHE_ROOT}/mise/installs" ]
  [ "$(readlink "${MISE_DATA_DIR}/plugins")" = "${CACHE_ROOT}/mise/plugins" ]
  [ -f "${MISE_DATA_DIR}/installs/go/1.0.0/restored" ]
  [ -f "${MISE_DATA_DIR}/plugins/zprint/restored" ]
  [ "$(readlink "${CACHE_ROOT}/src")" = "$(cd "${BUILDKITE_BUILD_CHECKOUT_PATH}" && pwd -P)" ]
  grep -Fx "export MISE_BUILDKITE_CACHE_DIR=${CACHE_ROOT}" "${BUILDKITE_ENV_FILE}"
  grep -Fx "export MISE_BUILDKITE_CACHE_LIBC=default" "${BUILDKITE_ENV_FILE}"
  grep -Fx "export MISE_DATA_DIR=${MISE_DATA_DIR}" "${BUILDKITE_ENV_FILE}"
}

@test "cache keeps go install out of the cached installs" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash -c ". hooks/pre-command >/dev/null && [ \"\$GOBIN\" = '${CACHE_ROOT}/go/bin' ] && case \":\$PATH:\" in *':${CACHE_ROOT}/go/bin:'*) ;; *) exit 1 ;; esac"

  [ "${status}" -eq 0 ]
  [ -d "${CACHE_ROOT}/go/bin" ]
  grep -Fx "env go_set_gobin=false" "${MISE_MOCK_LOG}"
  grep -Fx "export MISE_GO_SET_GOBIN=false" "${BUILDKITE_ENV_FILE}"
  grep -Fx "export GOBIN=${CACHE_ROOT}/go/bin" "${BUILDKITE_ENV_FILE}"
  grep -Fx "export PATH=${CACHE_ROOT}/go/bin:\$PATH" "${BUILDKITE_ENV_FILE}"

  # A GOBIN the job sets is kept.
  : > "${BUILDKITE_ENV_FILE}"
  export GOBIN="${TEST_TMPDIR}/my-gobin"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  grep -Fx "export MISE_GO_SET_GOBIN=false" "${BUILDKITE_ENV_FILE}"
  run grep -F "GOBIN=" "${BUILDKITE_ENV_FILE}"
  [ "${output}" = "export MISE_GO_SET_GOBIN=false" ]
}

@test "the cache key includes install_args, \"all\" when unset" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}.env")" = "restore install_args=[all] disable_tools=[none]" ]
  grep -Fx "export MISE_BUILDKITE_CACHE_INSTALL_ARGS=all" "${BUILDKITE_ENV_FILE}"

  : > "${CACHE_MOCK_LOG}.env"
  : > "${BUILDKITE_ENV_FILE}"
  export BUILDKITE_PLUGIN_MISE_INSTALL_ARGS="node pnpm"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}.env")" = "restore install_args=[node pnpm] disable_tools=[none]" ]
  grep -Fx 'export MISE_BUILDKITE_CACHE_INSTALL_ARGS=node\ pnpm' "${BUILDKITE_ENV_FILE}"
}

@test "the cache key includes the effective disable_tools, \"none\" when unset" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  grep -Fx "export MISE_BUILDKITE_CACHE_DISABLE_TOOLS=none" "${BUILDKITE_ENV_FILE}"

  # A MISE_DISABLE_TOOLS from the step env changes what's saved, so it's in the key.
  : > "${CACHE_MOCK_LOG}.env"
  : > "${BUILDKITE_ENV_FILE}"
  export MISE_DISABLE_TOOLS="go"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}.env")" = "restore install_args=[all] disable_tools=[go]" ]
  grep -Fx "export MISE_BUILDKITE_CACHE_DISABLE_TOOLS=go" "${BUILDKITE_ENV_FILE}"

  # The plugin's disable_tools wins over the env.
  : > "${CACHE_MOCK_LOG}.env"
  : > "${BUILDKITE_ENV_FILE}"
  export BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_0="node"
  export BUILDKITE_PLUGIN_MISE_DISABLE_TOOLS_1="python"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}.env")" = "restore install_args=[all] disable_tools=[node,python]" ]
  grep -Fx "export MISE_BUILDKITE_CACHE_DISABLE_TOOLS=node\\,python" "${BUILDKITE_ENV_FILE}"
}

@test "musl agents restore with their own cache key" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock
  printf '#!/usr/bin/env bash\necho "musl libc (x86_64)"\nexit 1\n' > "${TEST_TMPDIR}/mock-bin/ldd"
  chmod +x "${TEST_TMPDIR}/mock-bin/ldd"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "restore pwd=${CACHE_ROOT} libc=musl " "${CACHE_MOCK_LOG}"
  grep -Fx "export MISE_BUILDKITE_CACHE_LIBC=musl" "${BUILDKITE_ENV_FILE}"
}

@test "cache false turns Buildkite Cache off on hosted agents" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  export BUILDKITE_PLUGIN_MISE_BUILDKITE_CACHE="false"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  [ ! -s "${CACHE_MOCK_LOG}" ]
  [ ! -e "${MISE_DATA_DIR}/installs" ]
  run grep -F MISE_BUILDKITE_CACHE_DIR "${BUILDKITE_ENV_FILE}"
  [ "${status}" -eq 1 ]
}

@test "cache true on self-hosted agents uses the agent-private root as the data dir" {
  unset MISE_DATA_DIR
  export BUILDKITE_PLUGIN_MISE_BUILDKITE_CACHE="true"
  export BUILDKITE_PLUGIN_MISE_DIR="${BUILDKITE_BUILD_CHECKOUT_PATH}/backend"
  mkdir -p "${BUILDKITE_PLUGIN_MISE_DIR}"
  printf 'go 1.0.0\n' > "${BUILDKITE_PLUGIN_MISE_DIR}/.tool-versions"
  setup_cache_mock
  write_mise_mock "${CACHE_ROOT}/mise"

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Using mise data dir: ${CACHE_ROOT}/mise (agent-private Buildkite Cache root)" <<< "${output}"
  grep -F "restore pwd=${CACHE_ROOT} " "${CACHE_MOCK_LOG}"
  [ "$(readlink "${CACHE_ROOT}/src")" = "$(cd "${BUILDKITE_PLUGIN_MISE_DIR}" && pwd -P)" ]
  grep -Fx "export MISE_DATA_DIR=${CACHE_ROOT}/mise" "${BUILDKITE_ENV_FILE}"
}

@test "skips Buildkite Cache where a restore could replace tools other jobs use" {
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  # Self-hosted MISE_DATA_DIR may be shared between agents.
  export BUILDKITE_PLUGIN_MISE_BUILDKITE_CACHE="true"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  grep -F "Skipping Buildkite Cache: MISE_DATA_DIR is set" <<< "${output}"

  # A hosted image's preset data dir that already has tools installed.
  unset BUILDKITE_PLUGIN_MISE_BUILDKITE_CACHE
  export BUILDKITE_COMPUTE_TYPE="hosted"
  mkdir -p "${MISE_DATA_DIR}/installs/node/24.0.0"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  grep -F "Skipping Buildkite Cache: ${MISE_DATA_DIR}/installs isn't empty" <<< "${output}"
  [ -d "${MISE_DATA_DIR}/installs/node/24.0.0" ]

  # A hosted image that ships plugins: installs restored without them could be broken.
  rm -rf "${MISE_DATA_DIR}/installs"
  mkdir -p "${MISE_DATA_DIR}/plugins/zprint"
  run bash hooks/pre-command
  [ "${status}" -eq 0 ]
  grep -F "Skipping Buildkite Cache: ${MISE_DATA_DIR}/plugins isn't empty" <<< "${output}"
  [ -d "${MISE_DATA_DIR}/plugins/zprint" ]
  [ ! -L "${MISE_DATA_DIR}/installs" ]

  [ ! -s "${CACHE_MOCK_LOG}" ]
}

@test "skips Buildkite Cache without an agent name" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  unset BUILDKITE_AGENT_NAME
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Skipping Buildkite Cache: BUILDKITE_AGENT_NAME is not set" <<< "${output}"
  [ ! -s "${CACHE_MOCK_LOG}" ]
}

@test "skips Buildkite Cache on agents older than v4.0.3" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  export CACHE_MOCK_AGENT_VERSION="3.119.0+1.abc"
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Skipping Buildkite Cache: buildkite-agent cache needs agent v4.0.3 or later" <<< "${output}"
  [ ! -s "${CACHE_MOCK_LOG}" ]
}

@test "a failed restore installs tools from an empty directory without failing" {
  export BUILDKITE_COMPUTE_TYPE="hosted"
  export CACHE_MOCK_FAIL=1
  printf '[tools]\n' > "${BUILDKITE_BUILD_CHECKOUT_PATH}/mise.toml"
  setup_cache_mock

  run bash hooks/pre-command

  [ "${status}" -eq 0 ]
  grep -F "Buildkite Cache restore failed" <<< "${output}"
  [ -d "${CACHE_ROOT}/mise/installs" ]
  [ -z "$(ls -A "${CACHE_ROOT}/mise/installs")" ]
  [ -d "${CACHE_ROOT}/mise/plugins" ]
  [ -z "$(ls -A "${CACHE_ROOT}/mise/plugins")" ]
  grep -F "install pwd=${BUILDKITE_BUILD_CHECKOUT_PATH} install --quiet" "${MISE_MOCK_LOG}"
}

# Sets up the cache root as pre-command leaves it: data dir, installs, and src.
setup_post_command() {
  setup_cache_mock
  export MISE_DATA_DIR="${CACHE_ROOT}/mise"
  write_mise_mock "${MISE_DATA_DIR}"
  mkdir -p "${MISE_DATA_DIR}/installs"
  ln -s "$(cd "${BUILDKITE_BUILD_CHECKOUT_PATH}" && pwd -P)" "${CACHE_ROOT}/src"
  export MISE_BUILDKITE_CACHE_DIR="${CACHE_ROOT}"
  export MISE_BUILDKITE_CACHE_LIBC=default
  export MISE_MOCK_LS_JSON="${TEST_TMPDIR}/ls.json"
}

install_version() {
  mkdir -p "${MISE_DATA_DIR}/installs/$1/$2"
}

@test "post-command saves from the cache root only after a successful command" {
  setup_post_command
  install_version go 1.0.0
  printf '{"go":[{"version":"1.0.0","install_path":"%s"}]}\n' "${MISE_DATA_DIR}/installs/go/1.0.0" > "${MISE_MOCK_LS_JSON}"

  export BUILDKITE_COMMAND_EXIT_STATUS=1
  run bash hooks/post-command
  [ "${status}" -eq 0 ]
  [ ! -s "${CACHE_MOCK_LOG}" ]
  [ ! -s "${MISE_MOCK_LOG}" ]

  export BUILDKITE_COMMAND_EXIT_STATUS=0
  run bash hooks/post-command
  [ "${status}" -eq 0 ]
  [ "$(cat "${CACHE_MOCK_LOG}")" = "save pwd=${CACHE_ROOT} libc=default --cache-config-file ${PWD}/buildkite-cache.yml --name mise" ]

  export CACHE_MOCK_FAIL=1
  run bash hooks/post-command
  [ "${status}" -eq 0 ]
  grep -F "Buildkite Cache save failed" <<< "${output}"
}

@test "post-command prunes installs the mise config doesn't use before saving" {
  setup_post_command
  checkout="$(cd "${BUILDKITE_BUILD_CHECKOUT_PATH}" && pwd -P)"
  installs="${MISE_DATA_DIR}/installs"
  install_version go 1.27.3
  install_version go 1.26.3
  ln -s ./1.27.3 "${installs}/go/1.27"
  ln -s ./1.26.3 "${installs}/go/1.26"
  : > "${installs}/go/.mise.backend.toml"
  install_version node 24.0.0
  install_version shellcheck 0.12.0
  : > "${installs}/.mise-installs.toml"
  plugins="${MISE_DATA_DIR}/plugins"
  # An asdf tool the config uses, with its plugin, and a plugin it doesn't use.
  install_version asdf-mise-plugins-mise-zprint 1.2.9
  printf 'full = "asdf:mise-plugins/mise-zprint"\n' > "${installs}/asdf-mise-plugins-mise-zprint/.mise.backend.toml"
  mkdir -p "${plugins}/asdf-mise-plugins-mise-zprint" "${plugins}/asdf-mise-plugins-mise-dotnet"
  # mise reports install paths through the data dir, which may be a symlink on hosted agents.
  cat > "${MISE_MOCK_LS_JSON}" <<JSON
{
  "go": [{"version": "1.27.3", "install_path": "${installs}/go/1.27.3", "installed": true}],
  "shellcheck": [{"version": "0.12.0", "install_path": "${installs}/shellcheck/0.12.0", "installed": true}],
  "asdf:mise-plugins/mise-zprint": [{"version": "1.2.9", "install_path": "${installs}/asdf-mise-plugins-mise-zprint/1.2.9", "installed": true}]
}
JSON
  export BUILDKITE_COMMAND_EXIT_STATUS=0

  run bash hooks/post-command

  [ "${status}" -eq 0 ]
  grep -Fx "ls pwd=${checkout} trusted=${checkout}" "${MISE_MOCK_LOG}"
  [ -d "${installs}/go/1.27.3" ]
  [ -L "${installs}/go/1.27" ]
  [ -f "${installs}/go/.mise.backend.toml" ]
  [ -d "${installs}/shellcheck/0.12.0" ]
  [ -f "${installs}/.mise-installs.toml" ]
  [ ! -e "${installs}/go/1.26.3" ]
  [ ! -L "${installs}/go/1.26" ]
  [ ! -e "${installs}/node" ]
  grep -F "Not caching node/24.0.0: the mise config doesn't use it" <<< "${output}"
  [ -d "${installs}/asdf-mise-plugins-mise-zprint/1.2.9" ]
  [ -d "${plugins}/asdf-mise-plugins-mise-zprint" ]
  [ ! -e "${plugins}/asdf-mise-plugins-mise-dotnet" ]
  grep -F "save pwd=${CACHE_ROOT} " "${CACHE_MOCK_LOG}"
}

@test "post-command doesn't cache an asdf or vfox install without its plugin" {
  setup_post_command
  installs="${MISE_DATA_DIR}/installs"
  install_version zprint 1.2.9
  printf 'full = "asdf:mise-plugins/mise-zprint"\n' > "${installs}/zprint/.mise.backend.toml"
  install_version go 1.27.3
  printf 'full = "core:go"\n' > "${installs}/go/.mise.backend.toml"
  cat > "${MISE_MOCK_LS_JSON}" <<JSON
{
  "zprint": [{"install_path": "${installs}/zprint/1.2.9"}],
  "go": [{"install_path": "${installs}/go/1.27.3"}]
}
JSON
  export BUILDKITE_COMMAND_EXIT_STATUS=0

  run bash hooks/post-command

  [ "${status}" -eq 0 ]
  grep -F "Not caching zprint: its plugin isn't in ${MISE_DATA_DIR}/plugins" <<< "${output}"
  [ ! -e "${installs}/zprint" ]
  [ -d "${installs}/go/1.27.3" ]
  grep -F "save pwd=${CACHE_ROOT} " "${CACHE_MOCK_LOG}"
}

@test "post-command keeps installs and skips the save when mise reports no tools" {
  setup_post_command
  install_version go 1.27.3
  printf '{}\n' > "${MISE_MOCK_LS_JSON}"
  export BUILDKITE_COMMAND_EXIT_STATUS=0

  run bash hooks/post-command

  [ "${status}" -eq 0 ]
  grep -F "Skipping mise Buildkite Cache save" <<< "${output}"
  [ -d "${MISE_DATA_DIR}/installs/go/1.27.3" ]
  [ ! -s "${CACHE_MOCK_LOG}" ]
}
