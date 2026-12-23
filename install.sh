#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'Usage: %s [--dry-run] <hotkeys|windows|bar|lock|themes|appearance|telegram|qbittorrent|scale>\n' "${0##*/}"
}

dry_run=false
if [[ ${1:-} == --help ]]; then
  usage
  exit 0
fi
if [[ ${1:-} == --dry-run ]]; then
  dry_run=true
  shift
fi
if [[ $# != 1 || ( $1 != hotkeys && $1 != windows && $1 != bar && $1 != lock && $1 != themes && $1 != appearance && $1 != telegram && $1 != qbittorrent && $1 != scale ) ]]; then
  usage >&2
  exit 2
fi
section=$1
if [[ $section == bar || $section == lock || $section == scale ]]; then
  bash "$(dirname -- "${BASH_SOURCE[0]}")/install-$section.sh" "$dry_run"
  exit $?
fi
if [[ $section == themes || $section == appearance || $section == telegram || $section == qbittorrent ]]; then
  bash "$(dirname -- "${BASH_SOURCE[0]}")/install-appearance.sh" "$section" "$dry_run"
  exit $?
fi
names=(bindings.lua looknfeel.lua)
if [[ $section == hotkeys ]]; then
  names=(input.lua bindings.lua)
fi

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-rice"
begin="-- BEGIN omarchy-rice $section"
end="-- END omarchy-rice $section"

command -v omarchy >/dev/null && command -v hyprctl >/dev/null || {
  printf 'Omarchy and Hyprland are required.\n' >&2
  exit 1
}

stage=$(mktemp -d)
trap 'rmdir --ignore-fail-on-non-empty -- "$stage" 2>/dev/null || true; rm -rf -- "$stage"' EXIT
changed=()
for name in "${names[@]}"; do
  target="$config_dir/$name"
  source="$repo_dir/dotfiles/hypr/$name"
  if [[ $section == windows && $name == bindings.lua ]]; then
    source="$repo_dir/dotfiles/hypr/windows.lua"
  fi
  if [[ ! -f $target || -L $target ]]; then
    printf 'Expected a regular Omarchy config file: %s\n' "$target" >&2
    exit 1
  fi

  if ! awk -v begin="$begin" -v end="$end" '
    $0 == begin { if (seen++ || inside) exit 1; inside = 1; next }
    $0 == end   { if (!inside) exit 1; inside = 0; next }
    !inside     { print }
    END         { if (inside) exit 1 }
  ' "$target" > "$stage/$name"; then
    printf 'Invalid rice markers in %s\n' "$target" >&2
    exit 1
  fi

  if { [[ $section == hotkeys && $name == input.lua ]] && grep -qE '^[^\-]*kb_options[[:space:]]*=.*altwin:swap_alt_win' "$stage/$name"; } ||
     { [[ $section == hotkeys && $name == bindings.lua ]] && grep -q 'local dictation_shift_down' "$stage/$name"; } ||
     { [[ $section == windows && $name == bindings.lua ]] && grep -qE '^[[:space:]]*hl\.define_submap\("(resize|group)"' "$stage/$name"; } ||
     { [[ $section == windows && $name == looknfeel.lua ]] && grep -qE '^[[:space:]]*[^-[:space:]].*"w\[tv1\]"' "$stage/$name"; }; then
    printf 'Existing unmanaged rice settings in %s. Remove or migrate that block first.\n' "$target" >&2
    exit 1
  fi

  {
    printf '%s\n' "$begin"
    cat "$source"
    printf '%s\n' "$end"
  } > "$stage/block"
  awk -v begin="$begin" -v end="$end" -v block="$stage/block" '
    function emit(    line) {
      while ((getline line < block) > 0) print line
      close(block)
    }
    $0 == begin { emit(); seen = inside = 1; next }
    $0 == end { inside = 0; next }
    !inside { print }
    END { if (!seen) emit() }
  ' "$target" > "$stage/$name"
  if ! cmp -s -- "$target" "$stage/$name"; then
    changed+=("$name")
  fi
done

if (( ${#changed[@]} == 0 )); then
  printf '%s are already up to date.\n' "${section^}"
  exit 0
fi
if $dry_run; then
  for name in "${changed[@]}"; do
    diff -u -- "$config_dir/$name" "$stage/$name" || [[ $? == 1 ]]
  done
  exit 0
fi

if [[ $(hyprctl configerrors) != '' ]] || ! hyprctl version >/dev/null; then
  printf 'Run this from a working Hyprland session with no config errors.\n' >&2
  exit 1
fi

mkdir -p -- "$state_dir"
backup=$(mktemp -d "$state_dir/$section.XXXXXXXX")
for name in "${changed[@]}"; do
  cp -p -- "$config_dir/$name" "$backup/$name"
done

replace_config() {
  local source=$1 target=$2 temp
  temp=$(mktemp "$config_dir/.omarchy-rice.XXXXXXXX") || return
  if ! chmod --reference="$target" "$temp" ||
     ! cat -- "$source" > "$temp" ||
     ! mv -fT -- "$temp" "$target"; then
    rm -f -- "$temp"
    return 1
  fi
}

applied=()
apply_section() {
  local name errors
  for name in "${changed[@]}"; do
    replace_config "$stage/$name" "$config_dir/$name" || return 1
    applied+=("$name")
  done
  [[ $(hyprctl reload) == ok ]] || return 1
  errors=$(hyprctl configerrors) || return 1
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" >&2
    return 1
  fi
}

if ! apply_section; then
  for name in "${applied[@]}"; do
    replace_config "$backup/$name" "$config_dir/$name" ||
      printf 'Could not restore %s from %s\n' "$name" "$backup" >&2
  done
  hyprctl reload >/dev/null || true
  printf '%s installation failed. Backup: %s\n' "${section^}" "$backup" >&2
  exit 1
fi
printf '%s installed. Backup: %s\n' "${section^}" "$backup"
