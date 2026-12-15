#!/usr/bin/env bash
# Build ArduPilot (SITL or a flight controller board) with waf.
#
# Reconfigures only when needed: on the first build of a board, when the board differs from the
# last configured one, or when the configure options changed since the last build of that board.
# Run with -h for usage.

set -euo pipefail

AP_DIR="${ARDUPILOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
VENV="${ARDUPILOT_VENV:-$HOME/.venvs/ardupilot}"
JOBS="${JOBS:-$(nproc)}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options] [target ...]

Builds ArduPilot targets with waf. Default: SITL board, targets 'plane copter'.

Targets (waf build commands; aliases in brackets):
  plane  copter  heli  rover  sub  blimp
  tracker [antennatracker]   periph [AP_Periph]   bootloader
  tests  examples  replay  tool  all [plane copter heli rover sub tracker blimp]
  Any other name is passed to waf unchanged.

Board / configuration:
  -b, --board BOARD        target board (default: sitl). See --list-boards.
  -d, --debug              debug build (-O0, symbols), for gdb
      --asan               AddressSanitizer (SITL only)
      --ubsan              undefined-behaviour sanitizer (SITL only)
      --coverage           gcov coverage flags (SITL only)
      --werror             treat warnings as errors
      --enable FEATURE     enable a build option, e.g. --enable EKF3_OPTFLOW (repeatable)
      --disable FEATURE    disable a build option, e.g. --disable scripting (repeatable)
      --define NAME=VALUE  add a C++ define (repeatable)
      --extra-hwdef FILE   extra hwdef file applied on top of the board's
      --default-params F   embed a default parameter file
  -C, --configure-arg ARG  pass ARG to 'waf configure' unchanged (repeatable)
  -r, --reconfigure        force 'waf configure' even if nothing changed

Build:
  -j, --jobs N             parallel jobs (default: \$JOBS or nproc = $JOBS)
  -v, --verbose            verbose waf output (full compiler command lines)
  -W, --waf-arg ARG        pass ARG to the 'waf' build call unchanged (repeatable)
      --upload             upload the firmware to a connected board after building
      --port PORT          serial port for --upload

Maintenance (run instead of building, unless targets are given too):
  -c, --clean              'waf clean' for the board, then build
      --distclean          remove all build output (all boards), then build
      --list-boards        list the boards waf knows and exit
      --list-features      list the --enable/--disable feature names and exit
  -n, --dry-run            print the waf commands without running them
  -h, --help               show this help

Environment:
  ARDUPILOT_DIR   ArduPilot checkout (default: the directory of this script)
  ARDUPILOT_VENV  Python venv with empy==3.3.4, pexpect, future, pymavlink
                  (default: ~/.venvs/ardupilot)
  JOBS            default for --jobs

Examples:
  $(basename "$0")                              SITL plane + copter
  $(basename "$0") plane                        SITL plane only
  $(basename "$0") -d --asan plane              SITL plane, debug + AddressSanitizer
  $(basename "$0") -b MatekH743 plane --upload  build and flash a MatekH743
  $(basename "$0") --disable scripting -r plane SITL plane without Lua scripting
  $(basename "$0") -b MatekH743 bootloader      bootloader for a board

Output: \$ARDUPILOT_DIR/build/<board>/bin/ (SITL: arduplane, arducopter, ...; boards: *.apj, *.hex)
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }

board=sitl
targets=()
cfg_args=()
waf_args=()
reconfigure=0 clean=0 distclean=0 upload=0 port="" dry=0 verbose=0
list_boards=0 list_features=0 bootloader=0 debug=0

need() { [[ $# -ge 2 && -n "$2" ]] || die "option $1 needs a value (see -h)"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -b|--board) need "$@"; board="$2"; shift ;;
        -d|--debug) debug=1; cfg_args+=(--debug) ;;
        --asan) cfg_args+=(--asan) ;;
        --ubsan) cfg_args+=(--ubsan) ;;
        --coverage) cfg_args+=(--coverage) ;;
        --werror) cfg_args+=(--Werror) ;;
        --enable) need "$@"; cfg_args+=("--enable-$2"); shift ;;
        --disable) need "$@"; cfg_args+=("--disable-$2"); shift ;;
        --define) need "$@"; cfg_args+=("--define=$2"); shift ;;
        --extra-hwdef) need "$@"; cfg_args+=("--extra-hwdef=$(realpath "$2")"); shift ;;
        --default-params) need "$@"; cfg_args+=("--default-parameters=$(realpath "$2")"); shift ;;
        -C|--configure-arg) need "$@"; cfg_args+=("$2"); shift ;;
        -r|--reconfigure) reconfigure=1 ;;
        -j|--jobs) need "$@"; JOBS="$2"; shift ;;
        -v|--verbose) verbose=1 ;;
        -W|--waf-arg) need "$@"; waf_args+=("$2"); shift ;;
        --upload) upload=1 ;;
        --port) need "$@"; port="$2"; shift ;;
        -c|--clean) clean=1 ;;
        --distclean) distclean=1 ;;
        --list-boards) list_boards=1 ;;
        --list-features) list_features=1 ;;
        -n|--dry-run) dry=1 ;;
        -*) die "unknown option '$1' (see -h)" ;;
        *)
            case "$1" in
                tracker) targets+=(antennatracker) ;;
                periph) targets+=(AP_Periph) ;;
                bootloader) bootloader=1; targets+=(bootloader) ;;
                all) targets+=(plane copter heli rover sub antennatracker blimp) ;;
                *) targets+=("$1") ;;
            esac ;;
    esac
    shift
done

# --- environment checks -----------------------------------------------------------------------
[[ -x "$AP_DIR/waf" ]] || die "No ArduPilot checkout at $AP_DIR (no waf there). Set ARDUPILOT_DIR."
AP_DIR="$(cd "$AP_DIR" && pwd)"
PY="$VENV/bin/python3"
[[ -x "$PY" ]] || die "No Python venv at $VENV. Create it:
  python3 -m venv $VENV
  $VENV/bin/pip install empy==3.3.4 pexpect future pymavlink setuptools"
"$PY" -c "import em, pexpect, future" 2>/dev/null \
    || die "$VENV lacks empy/pexpect/future. Run: $VENV/bin/pip install empy==3.3.4 pexpect future pymavlink"
[[ -f "$AP_DIR/modules/waf/waf-light" ]] \
    || die "Submodules not checked out. Run: git -C $AP_DIR submodule update --init --recursive"

export PATH="$VENV/bin:$PATH"   # waf and its generators pick up the venv python
cd "$AP_DIR"

run() {
    echo "==> $*"
    (( dry )) || "$@"
}

if (( list_boards )); then
    "$PY" ./waf list_boards | tr ' ' '\n' | grep -v '^$' | column; exit 0
fi
if (( list_features )); then
    "$PY" -c "
import sys; sys.path.insert(0, 'Tools/scripts')
import build_options
for o in sorted(build_options.BUILD_OPTIONS, key=lambda o: (o.category, o.label)):
    print(f'{o.config_option()[len(\"enable-\"):]:<32} {o.category:<12} {o.description}')
"; exit 0
fi

if [[ "$board" != sitl* && "$board" != linux && "$board" != native ]]; then
    command -v arm-none-eabi-gcc >/dev/null \
        || echo "WARNING: arm-none-eabi-gcc not on PATH; board '$board' will likely fail to configure." \
                "Install the ARM toolchain (Tools/environment_install/install-prereqs-*.sh)." >&2
fi
for a in "${cfg_args[@]}"; do
    case "$a" in --asan|--ubsan|--coverage)
        [[ "$board" == sitl* ]] || die "$a works only for SITL boards" ;;
    esac
done
(( bootloader )) && cfg_args+=(--bootloader)

maint_only=0
(( (clean || distclean) && ${#targets[@]} == 0 )) && maint_only=1
(( ${#targets[@]} )) || targets=(plane copter)

# --- clean ------------------------------------------------------------------------------------
stamp="build/.build_ardupilot.$board.args"
if (( distclean )); then
    run "$PY" ./waf distclean
fi

# --- configure --------------------------------------------------------------------------------
cfg_line="--board=$board ${cfg_args[*]}"
current_board=""
[[ -f build/c4che/_cache.py ]] && current_board="$(sed -nE "s/^BOARD = '(.*)'/\1/p" build/c4che/_cache.py)"
if (( reconfigure )) || [[ ! -f "build/c4che/${board}_cache.py" ]] || [[ "$current_board" != "$board" ]] \
    || [[ ! -f "$stamp" ]] || [[ "$(cat "$stamp")" != "$cfg_line" ]]; then
    run "$PY" ./waf configure --board="$board" "${cfg_args[@]}"
    (( dry )) || echo "$cfg_line" > "$stamp"
else
    echo "==> configure up to date ($cfg_line)"
fi

if (( clean )); then
    run "$PY" ./waf clean
fi
(( maint_only )) && exit 0

# --- build ------------------------------------------------------------------------------------
build=("$PY" ./waf -j "$JOBS")
(( verbose )) && build+=(-v)
(( upload )) && build+=(--upload)
[[ -n "$port" ]] && build+=(--upload-port="$port")
build+=("${waf_args[@]}" "${targets[@]}")
start=$SECONDS
run "${build[@]}"
(( dry )) && exit 0

echo "==> built in $((SECONDS - start)) s ($board, debug=$debug): $AP_DIR/build/$board/bin/"
ls -l --time-style=+%F\ %T "build/$board/bin/" 2>/dev/null | tail -n +2 | awk '{print "    " $6 " " $7 "  " $NF}'
