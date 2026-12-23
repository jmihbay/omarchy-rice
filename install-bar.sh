#!/usr/bin/env bash
set -euo pipefail

dry_run=${1:-false}
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy"
config="$config_dir/shell.json"
plugins_dir="$config_dir/plugins"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-rice"
layout="$repo_dir/dotfiles/omarchy/bar.json"

plugin_sources=(
  'io.github.poctek.hyprland-submap https://github.com/poctek/omarchy-hyprland-submap-plugin.git'
  'crueber.agent-meters https://github.com/crueber/omarchy-plugin-agent-meters.git'
  'rdf.notes https://github.com/Robindfuller/omarchy-notes.git'
  'jmihbay.amneziavpn https://github.com/jmihbay/omarchy-amneziavpn.git'
  'jmihbay.nerd-active-window https://github.com/jmihbay/omarchy-nerd-active-window.git'
)

command -v omarchy >/dev/null && command -v jq >/dev/null
[[ -f $config && ! -L $config ]] || {
  echo "Expected a regular Omarchy shell config: $config" >&2
  exit 1
}
jq -e 'type == "object"' "$config" >/dev/null

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT

has_superwhisper=false
if [[ -f $plugins_dir/superwhisper-panel/manifest.json ]] &&
   jq -e '.id == "superwhisper.panel"' "$plugins_dir/superwhisper-panel/manifest.json" >/dev/null; then
  has_superwhisper=true
else
  echo "Superwhisper widget unavailable; install Superwhisper and rerun to include it."
fi

render_config() {
  jq --slurpfile target "$layout" --argjson superwhisper "$has_superwhisper" '
    $target[0] as $bar
    | .bar = (((.bar // {}) + $bar) | del(.id))
    | if $superwhisper then . else .bar.layout.tray |= map(select(.id != "superwhisper.panel")) end
    | [.bar.layout[][] | .id] as $ids
    | if has("disabledPlugins") then .disabledPlugins |= map(select(. as $id | $ids | index($id) | not)) else . end
  ' "$config" > "$stage/shell.json"
}

for entry in "${plugin_sources[@]}"; do
  read -r id url <<< "$entry"
  if [[ -f $plugins_dir/$id/manifest.json ]]; then
    jq -e --arg id "$id" '.id == $id' "$plugins_dir/$id/manifest.json" >/dev/null
    echo "Already installed: $id"
  elif [[ -e $plugins_dir/$id || -L $plugins_dir/$id ]]; then
    echo "Invalid existing plugin directory: $id" >&2
    exit 1
  else
    echo "Install: $id ($url)"
  fi
done

render_config
if [[ $dry_run == true ]]; then
  diff -u -- "$config" "$stage/shell.json" || [[ $? == 1 ]]
  exit 0
fi

mkdir -p -- "$state_dir"
backup=$(mktemp -d "$state_dir/bar.XXXXXXXX")
cp -p -- "$config" "$backup/shell.json"
echo "Backup: $backup"

omarchy plugin list --json >/dev/null
for entry in "${plugin_sources[@]}"; do
  read -r id url <<< "$entry"
  if [[ ! -f $plugins_dir/$id/manifest.json ]]; then
    omarchy plugin add "$url" --yes
    jq -e --arg id "$id" '.id == $id' "$plugins_dir/$id/manifest.json" >/dev/null
  fi
done

render_config
if jq -e -s '.[0] == .[1]' "$config" "$stage/shell.json" >/dev/null; then
  echo "Bar is already up to date."
  exit 0
fi

temp=$(mktemp "$config_dir/.omarchy-rice-bar.XXXXXXXX")
if ! chmod --reference="$config" "$temp" ||
   ! cat "$stage/shell.json" > "$temp" ||
   ! mv -fT -- "$temp" "$config"; then
  rm -f -- "$temp"
  exit 1
fi
echo "Bar layout installed. Omarchy reloads it automatically."
