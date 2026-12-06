# mise Buildkite Plugin

Install [mise](https://mise.jdx.dev/), run `mise install`, and export the tool environment into the Buildkite step.

This plugin is intentionally small:

- `mise` is installed if missing or at the wrong version
- `mise install --quiet` always runs
- `mise system install --yes` can run before `mise install` when explicitly enabled
- the plugin-managed `mise` binary is added to the command environment `PATH`
- `mise env --shell bash` is sourced in the hook and appended to `$BUILDKITE_ENV_FILE`
- command execution uses the active repository mise config exported by `mise env`

## Example

```yml
steps:
  - label: ":wrench: Test"
    plugins:
      - mise#v1.1.6:
          version: 2026.10.17
    command: go test ./...
```

## Monorepo Example

```yml
steps:
  - label: ":wrench: Test backend"
    plugins:
      - mise#v1.1.6:
          dir: backend
    command: go test ./...
```

## Install Args

For steps that only need part of a shared mise config, use `install_args` to pass
arguments directly to `mise install`:

```yml
steps:
  - label: ":react: Frontend"
    plugins:
      - mise#v1.1.6:
          install_args: node pnpm
    command: pnpm test
```

Bare tool names use versions from the repository config when present. Versioned
arguments such as `node@24 pnpm@10` are also valid `mise install` arguments,
but they only affect what gets installed. Later commands still use the
environment exported by `mise env --shell bash`, so the active versions come
from the repository mise config. When `install_args` is omitted, the existing
behavior is preserved: `mise install` runs with no arguments and installs
everything in the config file.

## System Packages

mise can install machine-global packages declared in `[system.packages]` with
`mise system install --yes`. This plugin keeps that behavior opt-in because
system packages can mutate the agent host or container.

```toml
[system.packages]
"apt:libssl-dev" = "latest"
```

```yml
steps:
  - label: ":wrench: Test"
    plugins:
      - mise#v1.1.6:
          install_system_packages: true
    command: go test ./...
```

When enabled, the hook runs `mise system install --yes` with `MISE_EXPERIMENTAL=1`
before the normal `mise install`. On CI containers that run as root this
installs without prompts; on non-root Linux agents, mise may use `sudo`
according to its normal system package behavior.

## Hosted Agent Cache Volumes

```yml
cache: ".buildkite/cache-volume"

steps:
  - label: ":wrench: Test"
    plugins:
      - mise#v1.1.6: ~
    command: go test ./...
```

When running on Buildkite hosted agents, the plugin automatically uses `/cache/bkcache/mise` as `MISE_DATA_DIR` if a cache volume is attached. Buildkite only mounts that volume when the pipeline or step defines `cache`, so you still need to request one in `pipeline.yml`.

## Buildkite Cache

On agents without a cache volume, set `buildkite-cache: true` to keep the mise
data dir in [Buildkite Cache](https://buildkite.com/docs/pipelines/configure/cache):

```yml
steps:
  - label: ":wrench: Test"
    plugins:
      - mise#v1.1.6:
          buildkite-cache: true
    command: go test ./...
```

The hook restores the data dir before installing mise or any tools, and the
`post-command` hook saves it after the command exits 0. The cache key includes
the OS, architecture, mise version, `install_args`, and a checksum of the
repository's mise config and lockfile, and falls back to the newest entry for
the same OS and architecture. It needs Buildkite agent v4.0.3 or later; older
agents skip it. It is skipped when the hosted cache volume already holds the
data dir.

Saved entries contain executables that later jobs run, so use a cache registry
policy that stops untrusted builds, such as pull requests from forks, from
saving entries that trusted builds restore.

## Concurrent Jobs

Jobs using the same mise version can safely bootstrap the plugin-managed binary
in a shared `MISE_DATA_DIR`. Downloads are staged there and moved into place
atomically.

There is still only one mise binary at `$MISE_DATA_DIR/bin/mise`. Jobs using
different versions can replace it while another job is running. The plugin
doesn't lock `mise install`, either, so concurrent tool installs depend on mise
and the tool backend. Use separate data directories if you need isolation.

## Configuration

- `version` (default: `latest`): mise version to install. `latest` is resolved on each hook invocation; a cached binary is replaced when its version differs. Explicit pins are honored, including older versions.
- `dir` (default: checkout directory): directory where `mise install` and `mise env` run.
- `cache-dir` (default: unset): directory to use for `MISE_DATA_DIR`. This is mainly useful on self-hosted agents with a persistent disk.
- `install_args` (default: unset): arguments passed directly to `mise install`, such as `node pnpm` or `node@24 pnpm@10`. These are install-only arguments; command execution still uses the environment exported from the repository mise config.
- `buildkite-cache` (default: `false`): restore and save the mise data dir with Buildkite Cache. See [Buildkite Cache](#buildkite-cache).
- `install_system_packages` (default: `false`): run `mise system install --yes` before `mise install`.

The agent’s host `curl` and CA trust must be kept up to date for bootstrap downloads.
The plugin does not upgrade explicitly pinned mise versions or audit tools selected
by your repository’s mise configuration.

## Repo Requirements

The target directory must contain one of:

- `mise.toml`
- `.mise.toml`
- `.tool-versions`

`MISE_DATA_DIR` still takes precedence over plugin configuration. Advanced `mise` behavior should otherwise be configured with normal step environment variables such as `MISE_LOG_LEVEL` or `MISE_EXPERIMENTAL`.

## Development

Run plugin checks locally:

```bash
mise install
docker run --rm -v "$PWD:/plugin" -w /plugin buildkite/plugin-linter --id mise --path /plugin
docker run --rm -v "$PWD:/plugin" -w /plugin buildkite/plugin-tester
"$(mise where shellcheck@0.11.0)/shellcheck-v0.11.0/shellcheck" hooks/pre-command tests/pre-command.bats
```
