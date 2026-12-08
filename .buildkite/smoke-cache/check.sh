#!/usr/bin/env bash
# Checks that the mise plugin ran with Buildkite Cache, for the smoke steps in
# .buildkite/pipeline.yml. `check.sh save` runs first and leaves a marker in the
# cached installs; `check.sh restore` runs in a later job and expects it back.
set -euo pipefail

root="${MISE_BUILDKITE_CACHE_DIR:-}"
installs="${MISE_DATA_DIR:?}/installs"
marker="${installs}/.buildkite-cache-smoke"

if [ -z "$root" ]; then
  echo "The mise plugin didn't use Buildkite Cache (MISE_BUILDKITE_CACHE_DIR is unset)" >&2
  exit 1
fi

# pre-command links src to `dir` just before it restores.
[ "$(readlink "${root}/src")" = "$(pwd -P)" ] || { echo "No restore from ${root}" >&2; exit 1; }
[ "$(realpath "$installs")" = "${root}/mise/installs" ] || { echo "${installs} isn't in ${root}" >&2; exit 1; }
case "$(realpath "$(command -v shellcheck)")" in
  "${root}/mise/installs/"*) ;;
  *) echo "shellcheck isn't installed under ${root}" >&2; exit 1 ;;
esac
shellcheck --version

case "${1:-}" in
  save)
    # post-command saves this with the installs after the command succeeds.
    date -u > "$marker"
    ;;
  restore)
    if [ ! -f "$marker" ]; then
      # Also happens when the cache registry policy refused the earlier save,
      # so pipeline.yml soft-fails this exit status.
      echo "Nothing was restored: no saved entry for this key" >&2
      exit 2
    fi
    echo "Restored installs saved at $(cat "$marker")"
    ;;
  *)
    echo "usage: $0 save|restore" >&2
    exit 1
    ;;
esac
