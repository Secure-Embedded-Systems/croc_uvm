# Sourced by run_user.sh and doctor.sh: find the simulator and its UVM.
# Sets XRUN (path to xrun, or empty) and UVMHOME_ARG ("-uvmhome <dir>" or empty).
# Written for bash 4.2.

find_xrun() {
  XRUN=""
  if [ -n "${XRUN_BIN:-}" ] && [ -x "$XRUN_BIN" ]; then XRUN=$XRUN_BIN; return 0; fi
  if command -v xrun > /dev/null 2>&1; then XRUN=$(command -v xrun); return 0; fi
  # not on the PATH: look where Cadence is usually installed
  local c
  for c in ${XCELIUM_HOME:-} ${CDS_ROOT:-} /opt/cadence/XCELIUM* /opt/cadence/installs/XCELIUM* \
           /usr/local/cadence/XCELIUM* /tools/cadence/XCELIUM* /cad/cadence/XCELIUM*; do
    [ -d "$c" ] || continue
    if [ -x "$c/tools/bin/xrun" ]; then XRUN=$c/tools/bin/xrun; fi
    if [ -x "$c/bin/xrun" ]; then XRUN=$c/bin/xrun; fi
  done
  [ -n "$XRUN" ]
}

# UVM that ships with Xcelium: prefer CDNS-1.2 (what the benches were written for)
find_uvm() {
  UVMHOME_ARG=""
  UVM_FOUND=""
  [ -n "$XRUN" ] || return 1
  if [ -n "${UVMHOME:-}" ]; then UVMHOME_ARG="-uvmhome $UVMHOME"; UVM_FOUND=$UVMHOME; return 0; fi
  local root d
  root=$(cd "$(dirname "$(readlink -f "$XRUN")")/.." && pwd)
  for d in "$root/tools/methodology/UVM" "$root/methodology/UVM" "$root/../methodology/UVM" \
           "$root/../tools/methodology/UVM"; do
    if [ -d "$d/CDNS-1.2" ]; then UVMHOME_ARG="-uvmhome CDNS-1.2"; UVM_FOUND=$d/CDNS-1.2; return 0; fi
  done
  for d in "$root/tools/methodology/UVM" "$root/methodology/UVM" "$root/../methodology/UVM"; do
    for v in CDNS-IEEE IEEE CDNS-1.1d; do
      if [ -d "$d/$v" ]; then UVMHOME_ARG="-uvmhome $v"; UVM_FOUND=$d/$v; return 0; fi
    done
  done
  return 1   # xrun will use its default UVM
}
