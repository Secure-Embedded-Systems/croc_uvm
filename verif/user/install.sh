#!/usr/bin/env bash
# Copy this kit into a chip repo as <repo>/obi_check and check the environment.
#
#   ./install.sh <repo folder>
#
# Nothing else in the repo is changed, except that obi_check/builds/ is added to the
# repo's .gitignore (builds/ only holds generated files and simulator output).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TO=${1:?usage: ./install.sh <repo folder>}
[ -d "$TO" ] || { echo "$TO is not a folder"; exit 2; }
TO=$(cd "$TO" && pwd)
if [ ! -f "$TO/rtl/croc_pkg.sv" ] && [ -z "$(find "$TO" -maxdepth 3 -path '*/rtl/croc_pkg.sv' | head -1)" ]; then
  echo "warning: no rtl/croc_pkg.sv in $TO; is this a Croc-based chip repo?"
fi
if [ "$HERE" = "$TO/obi_check" ]; then
  echo "already in $TO/obi_check"
else
  mkdir -p "$TO/obi_check"
  ( cd "$HERE" && tar cf - --exclude=./builds . ) | ( cd "$TO/obi_check" && tar xf - )
  [ -d "$TO/obi_check/obi_fabric" ] || cp -r "$HERE/../common/obi_fabric" "$TO/obi_check/obi_fabric"
  echo "copied the kit to $TO/obi_check"
fi
if [ -d "$TO/.git" ] || [ -f "$TO/.gitignore" ]; then
  grep -qx "obi_check/builds/" "$TO/.gitignore" 2>/dev/null || echo "obi_check/builds/" >> "$TO/.gitignore"
fi
cd "$TO/obi_check" && ./doctor.sh
