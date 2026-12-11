#!/usr/bin/env bash
# CI resource compiler adapter. No main/game scene or visual validation.
# Only the pinned static-world resource compiler requires a real mesh backend.
set -euo pipefail

binary="${RUNNER_TEMP:?}/metro2-godot/Godot_v4.3-stable_linux.x86_64"
args=("$@")
compiler=""
for ((i=0; i<${#args[@]}; i++)); do
  if [[ "${args[i]}" == "--script" ]] && ((i + 1 < ${#args[@]})); then
    compiler="${args[i+1]}"
  fi
done

if [[ "${RESOURCE_UNIT:-}" == "support-shared-full_line" &&
      "$compiler" == "res://tools/automated_deploy/static_world/prebuild.gd" ]]; then
  filtered=()
  for argument in "${args[@]}"; do
    if [[ "$argument" != "--headless" ]]; then
      filtered+=("$argument")
    fi
  done
  export LIBGL_ALWAYS_SOFTWARE=1
  export GALLIUM_DRIVER=llvmpipe
  exec xvfb-run --auto-servernum --server-args="-screen 0 1280x720x24" \
    "$binary" --display-driver x11 --rendering-method gl_compatibility \
    --audio-driver Dummy "${filtered[@]}"
fi

# Import, packing and all unrelated resource tools retain their original CLI.
exec "$binary" "${args[@]}"
