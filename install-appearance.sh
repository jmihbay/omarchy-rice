#!/usr/bin/env bash
set -euo pipefail

section=$1
dry_run=${2:-false}
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}"
backup_root="$state_dir/omarchy-rice"
themes_dir="$config_dir/omarchy/themes"
backgrounds_dir="$config_dir/omarchy/backgrounds"
hooks_dir="$config_dir/omarchy/hooks/theme-set.d"

command -v omarchy >/dev/null
command -v python >/dev/null

# Save the previous contents of any file about to be replaced.
backup_file() {
  local target=$1 relative
  if [[ -e $target || -L $target ]]; then
    relative=${target#/}
    mkdir -p -- "$backup/${relative%/*}"
    cp -a -- "$target" "$backup/$relative"
  fi
}

start_backup() {
  mkdir -p -- "$backup_root"
  backup=$(mktemp -d "$backup_root/$section.XXXXXXXX")
  echo "Backup: $backup"
}

copy_asset() {
  local source=$1 target=$2 mode=$3
  [[ ! -L $target ]] || { echo "Refusing to replace symlink: $target" >&2; return 1; }
  if [[ -f $target ]] && cmp -s -- "$source" "$target"; then
    echo "Already installed: $target"
    return
  fi
  echo "Install: $target"
  if [[ $dry_run != true ]]; then
    backup_file "$target"
    install -Dm"$mode" -- "$source" "$target"
  fi
}

install_themes() {
  local entry name url target temporary
  local sources=(
    'dracula https://github.com/dracula/omarchy.git'
    'flat-dracula https://github.com/OldJobobo/omarchy-flat-dracula-theme.git'
    'dionysus https://github.com/joeyvigil/omarchy-dionysus-theme.git'
    'fsociety https://github.com/prjoni99/omarchy-fsociety-theme.git'
    'daft-punk https://github.com/eliasib13/omarchy-daft-punk-theme.git'
  )
  for entry in "${sources[@]}"; do
    read -r name url <<< "$entry"
    target="$themes_dir/$name"
    if [[ -d $target ]]; then
      echo "Already installed: $name"
    elif [[ -e $target || -L $target ]]; then
      echo "Existing item is not a theme directory: $target" >&2
      return 1
    else
      echo "Install: $name ($url)"
      if [[ $dry_run != true ]]; then
        mkdir -p -- "$themes_dir"
        temporary=$(mktemp -d "$themes_dir/.rice-theme.XXXXXXXX")
        if ! git clone -- "$url" "$temporary" || ! mv -T -- "$temporary" "$target"; then
          rm -rf -- "$temporary"
          return 1
        fi
      fi
    fi
  done

  # The original Dracula repo predates colors.toml. Preserve a user palette
  # if they already supplied one.
  if [[ ! -e $themes_dir/dracula/colors.toml ]]; then
    [[ ! -L $themes_dir/dracula ]] || { echo "Dracula links to another checkout; add its palette manually." >&2; return 1; }
    copy_asset "$repo_dir/themes/omarchy/dracula/colors.toml" "$themes_dir/dracula/colors.toml" 644
  else
    echo "Existing Dracula palette: $themes_dir/dracula/colors.toml"
  fi
  for image in "$repo_dir"/themes/omarchy/nord/*.png; do
    copy_asset "$image" "$backgrounds_dir/nord/${image##*/}" 644
  done
}

install_appearance() {
  local toggles="$state_dir/omarchy/toggles/hypr"
  local foot="$config_dir/foot/foot.ini"
  local gtk_hook="$hooks_dir/gtk3-omarchy-colors"
  local foot_template="$config_dir/omarchy/themed/foot.ini.tpl"
  local template_source="$foot_template"
  local stage
  [[ -f $template_source ]] || template_source="/usr/share/omarchy/default/themed/foot.ini.tpl"
  [[ -f $foot && ! -L $foot ]] || { echo "Expected Foot config: $foot" >&2; return 1; }
  stage=$(mktemp -d)
  python - "$foot" "$stage/foot.ini" "$template_source" "$stage/foot.ini.tpl" <<'PY'
from pathlib import Path
import re
import sys

def set_alpha(source, target):
    lines = source.read_text().splitlines()
    # Preserve the existing theme include, all other sections and user settings.
    # Put alpha at the end of the last colors-dark section so it wins.
    section = None
    dark_section = None
    output = []
    for line in lines:
        header = re.fullmatch(r"\s*\[([^]]+)\]\s*(?:#.*)?", line)
        if header:
            if section == "colors-dark":
                dark_section = len(output)
            section = header.group(1)
        if section == "colors-dark" and re.match(r"\s*alpha\s*=", line):
            continue
        output.append(line)
    if section == "colors-dark":
        dark_section = len(output)
    if dark_section is None:
        output.extend(["", "[colors-dark]", "alpha=0.65"])
    else:
        output.insert(dark_section, "alpha=0.65")
    target.write_text("\n".join(output) + "\n")

set_alpha(Path(sys.argv[1]), Path(sys.argv[2]))
set_alpha(Path(sys.argv[3]), Path(sys.argv[4]))
PY
  echo "Restore Glassy 4.5 style, Foot alpha=0.65, GTK3 palette, and disable Dock."
  if [[ $dry_run == true ]]; then
    diff -u -- "$foot" "$stage/foot.ini" || [[ $? == 1 ]]
    diff -u -- "$template_source" "$stage/foot.ini.tpl" || [[ $? == 1 ]]
    rm -rf -- "$stage"
    return
  fi
  if [[ $(hyprctl configerrors) != '' ]] || ! hyprctl version >/dev/null; then
    rm -rf -- "$stage"
    echo "Run this from a working Hyprland session with no config errors." >&2
    return 1
  fi
  backup_file "$config_dir/omarchy/shell.json"
  backup_file "$config_dir/gtk-3.0/gtk.css"
  backup_file "$config_dir/gtk-4.0/gtk.css"
  backup_file "$toggles/window-opaque.lua"
  copy_asset "$repo_dir/dotfiles/hypr/window-glassy.lua" "$toggles/window-glassy.lua" 644
  rm -f -- "$toggles/window-opaque.lua"
  copy_asset "$stage/foot.ini" "$foot" 644
  copy_asset "$stage/foot.ini.tpl" "$foot_template" 644
  rm -rf -- "$stage"
  copy_asset "$repo_dir/themes/gtk3/gtk3-omarchy-colors" "$gtk_hook" 755
  # Refresh current theme to regenerate its app palettes and run theme hooks.
  omarchy theme refresh
  omarchy dock visibility off
  [[ $(hyprctl reload) == ok ]]
  local errors
  errors=$(hyprctl configerrors)
  [[ -z $errors ]] || { printf '%s\n' "$errors" >&2; echo "See backup: $backup" >&2; return 1; }
}

install_telegram() {
  echo "Install Telegram palette generator and theme-set hook."
  [[ $dry_run != true ]] || return 0
  backup_file "$HOME/.local/bin/omarchy-telegram-theme"
  backup_file "$data_dir/omarchy-telegram-theme/assets/day-custom-base.palette.gz.b64"
  backup_file "$hooks_dir/omarchy-telegram-theme"
  backup_file "$state_dir/omarchy-telegram-theme/omarchy.tdesktop-palette"
  bash "$repo_dir/themes/telegram/install.sh"
}

install_qbittorrent() {
  local theme
  for theme in "$repo_dir"/themes/qbittorrent/*.qbtheme; do
    copy_asset "$theme" "$data_dir/qBittorrent/themes/${theme##*/}" 644
  done
  echo "Select nord-mono.qbtheme in qBittorrent settings and restart the app."
}

if [[ $dry_run != true ]]; then
  start_backup
fi
case "$section" in
  themes) install_themes ;;
  appearance) install_appearance ;;
  telegram) install_telegram ;;
  qbittorrent) install_qbittorrent ;;
  *) exit 2 ;;
esac
