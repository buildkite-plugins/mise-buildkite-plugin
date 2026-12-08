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

## Buildkite Cache

On Buildkite hosted agents, the plugin restores the tools mise installs from
[Buildkite Cache](https://buildkite.com/docs/pipelines/configure/cache) before
`mise install`, and saves them after the command succeeds. Elsewhere it's
opt-in:

```yml
steps:
  - label: ":wrench: Test"
    plugins:
      - mise#v1.1.6:
          cache: true
    command: go test ./...
```

Set `cache: false` to turn it off on hosted agents.

The cache config is [`buildkite-cache.yml`](buildkite-cache.yml) in this
repository, so your repository doesn't need its own. It caches the `installs`
and `plugins` directories of the mise data dir together, since asdf and vfox
tools need their plugins. The key is the agent's OS, architecture, and libc
(musl or not), and a checksum of the mise config and lock files in `dir` (`mise.toml`,
`.mise.toml`, `mise.lock`, `.tool-versions`, and other `*mise*.toml` files).
A config change restores the newest entry for the same OS, architecture, and libc,
and `mise install` adds only what changed.

A restore deletes its target first, so the plugin only caches a directory no
other job can be using:

- Without `MISE_DATA_DIR` or `cache-dir`, the data dir is
  `.mise-buildkite-cache/<agent name>/mise` beside the checkout. That directory
  belongs to the agent: it persists between the agent's jobs, and the agent runs
  one job at a time. Without `BUILDKITE_AGENT_NAME`, the plugin skips the cache.
- Hosted images preset `MISE_DATA_DIR`. Each hosted job has its own instance, so
  the plugin links `$MISE_DATA_DIR/installs` and `$MISE_DATA_DIR/plugins` to
  the agent-private directory, unless the image already has files in either.
- Setting `cache-dir`, or `MISE_DATA_DIR` on a self-hosted agent, turns
  Buildkite Cache off, because those directories may be shared.

Before saving, the plugin deletes installed tool versions and plugins that the
mise config in `dir` doesn't use, according to `mise ls --current`. It also
leaves out an asdf or vfox tool whose plugin is missing, so a restore never
brings back a tool without its plugin. A fallback restore can
bring in other configs' tools, so this stops entries growing with every version
they inherit. Tools the config doesn't list aren't cached, such as a Go that
the setup-go plugin installs into the mise data dir, so list Go in `mise.toml`
or `.tool-versions` to cache it.

mise normally points `GOBIN` at the Go install, so `go install` would write
tools into the cached installs. With Buildkite Cache on, the plugin sets
`MISE_GO_SET_GOBIN=false` and, unless the job sets `GOBIN`, exports `GOBIN` as
`.mise-buildkite-cache/<agent name>/go/bin` and adds it to `PATH`. Tools that
`go install` writes there aren't cached.

Cache misses, failed restores and saves, and cache registry policy refusals
don't fail the build. A failed command skips the save. Use
[cache registry policies](https://buildkite.com/docs/pipelines/configure/cache#manage-cache-registries-configure-a-cache-policy)
to control which builds can save entries that other builds restore.

Buildkite Cache needs clustered agents on Buildkite agent v4.0.3 or later; the
plugin skips it on older agents. Self-hosted agents also need
`BUILDKITE_AGENT_CACHE_STORE_URL`. Tools whose installs record absolute paths,
such as Python virtual environments, may not work when restored on a
self-hosted agent with a different build path.

The [setup-go plugin](https://github.com/buildkite-plugins/setup-go-buildkite-plugin)
reuses the mise this plugin puts on the `PATH`, and doesn't install Go when the
`go` on the `PATH` is already the requested version, so list Go in this plugin's
config to cache it here.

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
- `cache` (default: `true` on Buildkite hosted agents, `false` elsewhere): restore and save installed tools with Buildkite Cache. See [Buildkite Cache](#buildkite-cache).
- `cache-dir` (default: unset): directory to use for `MISE_DATA_DIR`. This is mainly useful on self-hosted agents with a persistent disk.
- `install_args` (default: unset): arguments passed directly to `mise install`, such as `node pnpm` or `node@24 pnpm@10`. These are install-only arguments; command execution still uses the environment exported from the repository mise config.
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
