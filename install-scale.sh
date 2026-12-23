#!/usr/bin/env bash
set -euo pipefail

dry_run=${1:-false}
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
applications="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
backup_root="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-rice"
wrapper="$HOME/.local/bin/steam-hypr-scale"

command -v python >/dev/null

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
files=()
targets=()
modes=()

queue_file() {
  local source=$1 target=$2 mode=$3
  [[ ! -L $target ]] || { echo "Refusing to replace symlink: $target" >&2; return 1; }
  if [[ -f $target ]] && cmp -s -- "$source" "$target"; then
    echo "Already configured: $target"
    return
  fi
  files+=("$source")
  targets+=("$target")
  modes+=("$mode")
}

prepare_desktop() {
  local name=$1 app=$2
  local system="/usr/share/applications/$name"
  local target="$applications/$name"
  local source="$system"
  if [[ ! -f $system ]]; then
    echo "Application not installed: $app (rerun after installation)"
    return
  fi
  [[ ! -L $target ]] || { echo "Refusing to replace symlink: $target" >&2; return 1; }
  [[ ! -f $target ]] || source="$target"
  python - "$source" "$stage/$name" "$app" "$wrapper" <<'PY'
from pathlib import Path
import re
import sys

source, target = map(Path, sys.argv[1:3])
app, wrapper = sys.argv[3:5]

# The desktop file Exec field has its own quoting rules. Ordinary paths can
# stay unquoted; quote and escape the executable path when necessary.
def desktop_exec_path(path):
    path = path.replace("%", "%%")
    if re.fullmatch(r"[a-zA-Z0-9_./-]+", path):
        return path
    path = re.sub(r'([\\`"$])', r'\\\1', path)
    return '"' + path.replace("\\", "\\\\") + '"'

if app == "steam":
    executable = desktop_exec_path(wrapper)
    allowed = [executable, "/usr/bin/steam", "steam"]
else:
    executable = "env QT_SCALE_FACTOR=2 AmneziaVPN"
    allowed = [executable, "AmneziaVPN", "/usr/local/sbin/AmneziaVPN"]

lines = source.read_text().splitlines(keepends=True)
count = 0
for index, line in enumerate(lines):
    if not line.startswith("Exec="):
        continue
    value = line[5:].rstrip("\r\n")
    for command in allowed:
        if value == command or value.startswith(command + " "):
            lines[index] = "Exec=" + executable + value[len(command):] + "\n"
            count += 1
            break
    else:
        raise SystemExit(f"Unsupported custom Exec in {source}; cannot safely migrate: {value}")
if not count:
    raise SystemExit(f"No Exec entry in {source}")
target.write_text("".join(lines))
PY
  if command -v desktop-file-validate >/dev/null; then
    desktop-file-validate "$stage/$name"
  fi
  if [[ $app == steam ]]; then
    queue_file "$repo_dir/dotfiles/bin/steam-hypr-scale" "$wrapper" 755
  fi
  queue_file "$stage/$name" "$target" 644
}

prepare_desktop steam.desktop steam
prepare_desktop AmneziaVPN.desktop AmneziaVPN

if (( ${#files[@]} == 0 )); then
  echo "Application scaling is already up to date."
  exit 0
fi

if [[ $dry_run == true ]]; then
  for index in "${!files[@]}"; do
    target=${targets[index]}
    source=/dev/null
    [[ ! -f $target ]] || source="$target"
    diff -u -- "$source" "${files[index]}" || [[ $? == 1 ]]
  done
  exit 0
fi

mkdir -p -- "$backup_root"
backup=$(mktemp -d "$backup_root/scale.XXXXXXXX")
for index in "${!files[@]}"; do
  target=${targets[index]}
  if [[ -f $target ]]; then
    relative=${target#/}
    mkdir -p -- "$backup/${relative%/*}"
    cp -p -- "$target" "$backup/$relative"
  fi
done
for index in "${!files[@]}"; do
  install -Dm"${modes[index]}" -- "${files[index]}" "${targets[index]}"
done
if command -v update-desktop-database >/dev/null; then
  update-desktop-database "$applications"
fi
echo "Application scaling installed. Restart the apps to apply it. Backup: $backup"
