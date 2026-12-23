#!/usr/bin/env bash
set -euo pipefail

dry_run=${1:-false}
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-rice"
shell_config="$config_dir/shell.json"
config="$config_dir/better-lock.json"
preset="$repo_dir/dotfiles/omarchy/better-lock.json"
plugin_id=jmihbay.better-lock
plugin_dir="$config_dir/plugins/$plugin_id"
url=https://github.com/jmihbay/omarchy-better-than-better-lock.git

command -v omarchy >/dev/null && command -v jq >/dev/null
[[ -f $shell_config && ! -L $shell_config ]]
jq -e 'type == "object"' "$shell_config" >/dev/null
jq -e 'type == "object"' "$preset" >/dev/null
if [[ -e $config || -L $config ]]; then
  [[ -f $config && ! -L $config ]]
  jq -e 'type == "object"' "$config" >/dev/null
fi

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT

original_config=/dev/null
if [[ -f $config ]]; then
  original_config="$config"
  jq --slurpfile preset "$preset" '. + $preset[0]' "$config" > "$stage/config.json"
else
  cp "$preset" "$stage/config.json"
fi

if [[ -e $plugin_dir || -L $plugin_dir ]]; then
  jq -e --arg id "$plugin_id" '.id == $id and .omarchy.clonedFrom == "omarchy.lock"' "$plugin_dir/manifest.json" >/dev/null
  echo "Already installed: $plugin_id"
else
  echo "Install: $plugin_id ($url)"
fi

if [[ $dry_run == true ]]; then
  diff -u -- "$original_config" "$stage/config.json" || [[ $? == 1 ]]
  echo "Enable $plugin_id in place of the current lock screen."
  exit 0
fi

# Check IPC request state and compositor lock state before switching the lock service.
require_unlocked() {
  local status compositor_status=0
  omarchy-hyprland-session-locked || compositor_status=$?
  [[ $compositor_status == 1 ]] || return 1
  status=$(omarchy-shell lock status) || return 1
  jq -e '.locked == false and .requested == false and .secure == false and .sessionLocked == false and .pending == false' <<<"$status" >/dev/null
}

require_unlocked || {
  echo "An unlocked session with a responsive lock service is required." >&2
  exit 1
}
catalog=$(omarchy plugin list --json)
previous=$(jq -er '[.[] | select(.enabled and (.id == "omarchy.lock" or .clonedFrom == "omarchy.lock")) | .id] | if length == 1 then .[0] else error("Expected exactly one active lock plugin") end' <<<"$catalog")
if [[ $previous == "$plugin_id" && -f $config ]] &&
   jq -e -s '.[0] == .[1]' "$config" "$stage/config.json" >/dev/null; then
  echo "Lock plugin and preferences are already up to date."
  exit 0
fi

mkdir -p -- "$state_dir"
backup=$(mktemp -d "$state_dir/lock.XXXXXXXX")
cp -p -- "$shell_config" "$backup/shell.json"
if [[ -f $config ]]; then
  cp -p -- "$config" "$backup/better-lock.json"
fi
printf '%s\n' "$previous" > "$backup/previous-plugin"
echo "Backup: $backup"

if [[ ! -f $plugin_dir/manifest.json ]]; then
  omarchy plugin add "$url" --yes
  jq -e --arg id "$plugin_id" '.id == $id and .omarchy.clonedFrom == "omarchy.lock"' "$plugin_dir/manifest.json" >/dev/null
fi
omarchy plugin validate "$plugin_dir"

require_unlocked
temp=$(mktemp "$config_dir/.omarchy-rice-lock.XXXXXXXX")
if ! cat "$stage/config.json" > "$temp" || ! mv -fT -- "$temp" "$config"; then
  rm -f -- "$temp"
  exit 1
fi

restore_previous() {
  echo "Lock setup failed. Restoring the previous configuration." >&2
  local compositor_status=0
  omarchy-hyprland-session-locked || compositor_status=$?
  if [[ $compositor_status != 1 ]]; then
    echo "Cannot confirm that the session is unlocked. Backup: $backup" >&2
    return 1
  fi
  cp -p -- "$backup/shell.json" "$shell_config"
  if [[ -f $backup/better-lock.json ]]; then
    cp -p -- "$backup/better-lock.json" "$config"
  else
    rm -f -- "$config"
  fi
}

if [[ $previous != "$plugin_id" ]]; then
  # Omarchy automatically disables the built-in source when enabling its clone.
  # A different custom clone must be disabled first.
  if [[ $previous != omarchy.lock ]]; then
    omarchy plugin disable "$previous" || { restore_previous; exit 1; }
  fi
  omarchy plugin enable "$plugin_id" || { restore_previous; exit 1; }
fi

# Wait briefly for the new service and confirm that only the intended lock is enabled.
for ((attempt=0; attempt<30; attempt++)); do
  if catalog=$(omarchy plugin list --json) &&
     jq -e --arg id "$plugin_id" '[.[] | select(.enabled and (.id == "omarchy.lock" or .clonedFrom == "omarchy.lock")) | .id] == [$id]' <<<"$catalog" >/dev/null &&
     status=$(omarchy-shell lock status) &&
     jq -e '.locked == false and .requested == false and .passwordPam == true' <<<"$status" >/dev/null; then
    echo "Lock configured. Test password unlocking before relying on it."
    exit 0
  fi
  sleep 0.2
done
restore_previous
exit 1
