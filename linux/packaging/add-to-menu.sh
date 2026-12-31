#!/bin/sh
# Adds NOTORYX Independent to this account's app menu, pointing at the folder
# this script is in. Run it again after moving the folder. It needs no
# administrator rights and changes nothing outside your home folder.
set -eu

id=com.bastionmesh.notoryx_core
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
menu="$apps/$id.desktop"

mkdir -p "$apps"
while IFS= read -r line; do
  case "$line" in
    Exec=*) printf 'Exec="%s/notoryx_independent"\n' "$here" ;;
    Icon=*) printf 'Icon=%s/data/%s.png\n' "$here" "$id" ;;
    *) printf '%s\n' "$line" ;;
  esac
done < "$here/$id.desktop" > "$menu"

echo "Added to the menu: $menu"
