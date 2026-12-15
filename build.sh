#!/usr/bin/env bash
# Build ArduPilot (SITL or a flight controller board) with waf.
#
# Reconfigures only when needed: on the first build of a board, when the board differs from the
# last configured one, or when the configure options changed since the last build of that board.
# Run with -h for usage.

set -euo pipefail

orig_args=("$@")

AP_DIR="${ARDUPILOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
VENV="${ARDUPILOT_VENV:-$PWD/.arduenv}"
JOBS="${JOBS:-$(nproc)}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options] [BOARD] [target ...]

Builds ArduPilot targets with waf. Default: SITL board, target 'plane' (includes VTOL / QuadPlane).

Targets (waf build commands; aliases in brackets):
  plane  copter  heli  rover  sub  blimp
  tracker [antennatracker]   periph [AP_Periph]   bootloader
  tests  examples  replay  tool  all [plane copter heli rover sub tracker blimp]
  Any other waf command is passed to waf unchanged; an unknown name is an error.

A bare word that is a board name (see --list-boards) selects the board, same as -b:
  $(basename "$0") MatekF405-Wing copter   ==   $(basename "$0") -b MatekF405-Wing copter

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
      --docker             build inside the ARM toolchain container (docker/Dockerfile). Default for a hardware
                           board when the host has no arm-none-eabi-gcc
      --no-docker          never use the container
      --rebuild-image      rebuild the container image and exit
      --sync-submodules    update every submodule listed in build.submodules to its pinned commit
  -n, --dry-run            print the waf commands without running them
  -h, --help               show this help

Environment:
  ARDUPILOT_DIR   ArduPilot checkout (default: the directory of this script)
  ARDUPILOT_VENV  Python venv with empy==3.3.4, pexpect, future, pymavlink
                  (default: .arduenv in the current directory)
  JOBS            default for --jobs
  ARDUPILOT_DOCKER_IMAGE  container image name (default: ardupilot-build-arm; built on first use)
  SUBMODULES_FILE submodule list (default: build.submodules next to this script)
  SUBMODULE_DEPTH clone depth for submodules (default: 1; 0 = full history)

Submodules: only those listed in build.submodules are fetched (shallow), automatically when
missing. A listed submodule sitting on a different commit than pinned is only warned about;
--sync-submodules resets it.

Examples:
  $(basename "$0")                              SITL plane
  $(basename "$0") plane                        SITL plane only
  $(basename "$0") -d --asan plane              SITL plane, debug + AddressSanitizer
  $(basename "$0") -b MatekH743 plane --upload  build and flash a MatekH743
  $(basename "$0") --disable scripting -r plane SITL plane without Lua scripting
  $(basename "$0") -b MatekH743 bootloader      bootloader for a board (installed in Tools/bootloaders)

Output: \$ARDUPILOT_DIR/build/<board>/bin/ (SITL: arduplane, arducopter, ...; boards: *.apj, *.hex)
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }

board=sitl
targets=()
cfg_args=()
waf_args=()
use_docker=auto rebuild_image=0 sync_sub=0 reconfigure=0 clean=0 distclean=0 upload=0 port="" dry=0 verbose=0
list_boards=0 list_features=0 bootloader=0 debug=0
words=() board_opt=0

need() { [[ $# -ge 2 && -n "$2" ]] || die "option $1 needs a value (see -h)"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -b|--board) need "$@"; board="$2"; board_opt=1; shift ;;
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
        --docker) use_docker=1 ;;
        --no-docker) use_docker=0 ;;
        --rebuild-image) rebuild_image=1 ;;
        --sync-submodules) sync_sub=1 ;;
        --list-boards) list_boards=1 ;;
        --list-features) list_features=1 ;;
        -n|--dry-run) dry=1 ;;
        -*) die "unknown option '$1' (see -h)" ;;
        *) words+=("$1") ;;   # board or target, classified once the checkout is known
    esac
    shift
done

# --- environment checks -----------------------------------------------------------------------
[[ -x "$AP_DIR/waf" ]] || die "No ArduPilot checkout at $AP_DIR (no waf there). Set ARDUPILOT_DIR."
AP_DIR="$(cd "$AP_DIR" && pwd)"

# Bare words: board names (as waf list_boards gives them) select the board, aliases map to waf
# commands, other waf commands pass through, anything else is an error.
if (( ${#words[@]} )); then
    wafpy="$VENV/bin/python3"; [[ -x "$wafpy" ]] || wafpy=python3
    board_list_err="$(mktemp)"
    known_boards=" $(cd "$AP_DIR" && "$wafpy" ./waf list_boards 2>"$board_list_err" | grep -v "finished successfully" | tr -s ' \n' ' ') "
    if [[ "$known_boards" == "  " ]]; then
        # empty list: waf failed, show why instead of calling every word an unknown board
        board_list_msg="$(cat "$board_list_err")"
        rm -f "$board_list_err"
        die "'waf list_boards' printed no boards using $wafpy:
$board_list_msg"
    fi
    rm -f "$board_list_err"
    waf_cmds=" $(cd "$AP_DIR" && "$wafpy" ./waf --help 2>/dev/null \
        | sed -nE 's/^  ([A-Za-z_][A-Za-z0-9_-]*) +: .*/\1/p' | tr '\n' ' ') "
    for w in "${words[@]}"; do
        # a board name in the wrong case is accepted when it matches exactly one board
        ci="$(tr ' ' '\n' <<<"$known_boards" | grep -ixF -- "$w" || true)"
        [[ -n "$ci" && "$ci" != *$'\n'* && "$waf_cmds" != *" $w "* ]] && w="$ci"
        case "$w" in
            tracker) targets+=(antennatracker); continue ;;
            periph) targets+=(AP_Periph); continue ;;
            bootloader) bootloader=1; targets+=(bootloader); continue ;;
            all) targets+=(plane copter heli rover sub antennatracker blimp); continue ;;
        esac
        if [[ "$known_boards" == *" $w "* ]]; then
            (( board_opt )) && die "board given twice: -b $board and '$w'"
            board="$w"; board_opt=1
        elif [[ "$waf_cmds" == *" $w "* ]]; then
            targets+=("$w")
        else
            hint="$(tr ' ' '\n' <<<"$known_boards" | grep -iF -- "$w" | head -5 | tr '\n' ' ' || true)"
            die "'$w' is neither a board nor a waf target.${hint:+ Boards matching: $hint}
  Targets: plane copter heli rover sub blimp tracker periph bootloader tests examples replay tool all
  Boards: $(basename "$0") --list-boards"
        fi
    done
fi
DOCKER_IMAGE="${ARDUPILOT_DOCKER_IMAGE:-ardupilot-build-arm}"
if [[ "$use_docker" == auto ]]; then
    use_docker=0
    if [[ "$board" != sitl* && "$board" != linux && "$board" != native && -z "${BUILD_IN_DOCKER:-}" ]] \
        && ! command -v arm-none-eabi-gcc >/dev/null && command -v docker >/dev/null; then
        use_docker=1
    fi
fi
[[ -z "${BUILD_IN_DOCKER:-}" ]] || use_docker=0
if (( use_docker || rebuild_image )); then
    command -v docker >/dev/null || die "docker not found."
    if (( rebuild_image )) || ! docker image inspect "$DOCKER_IMAGE" >/dev/null 2>&1; then
        echo "==> building container image $DOCKER_IMAGE"
        docker build -t "$DOCKER_IMAGE" - < "$AP_DIR/docker/Dockerfile"
    fi
    (( rebuild_image )) && exit 0
fi
PY="$VENV/bin/python3"
(( use_docker )) || [[ -x "$PY" ]] || die "No Python venv at $VENV. Create it:
  python3 -m venv $VENV
  $VENV/bin/pip install empy==3.3.4 pexpect future pymavlink intelhex setuptools"
(( use_docker )) || "$PY" -c "import em, future, pymavlink" 2>/dev/null \
    || die "$VENV lacks empy/future/pymavlink. Run: $VENV/bin/pip install empy==3.3.4 pexpect future pymavlink"
# intelhex is needed only to build STM32 board firmware on the host (the container has it)
if (( ! use_docker )) && [[ "$board" != sitl* && "$board" != linux && "$board" != native ]]; then
    "$PY" -c "import intelhex" 2>/dev/null || die "$VENV lacks intelhex (needed for board builds). Run: $VENV/bin/pip install intelhex"
fi

export PATH="$VENV/bin:$PATH"   # waf and its generators pick up the venv python
cd "$AP_DIR"

run() {
    echo "==> $*"
    (( dry )) || "$@"
}

# --- submodules -------------------------------------------------------------------------------
# Fetch only the submodules listed in build.submodules, shallow. Missing ones are fetched
# automatically; ones on an unexpected commit are updated only with --sync-submodules.
SUBMODULES_FILE="${SUBMODULES_FILE:-$AP_DIR/build.submodules}"
SUBMODULE_DEPTH="${SUBMODULE_DEPTH:-1}"
[[ -f "$SUBMODULES_FILE" ]] || die "Submodule list $SUBMODULES_FILE not found."
mapfile -t wanted < <(sed -E 's/#.*//; s/^[[:space:]]+|[[:space:]]+$//g; /^$/d' "$SUBMODULES_FILE")
todo=()
for m in "${wanted[@]}"; do
    st="$(git submodule status -- "$m" 2>/dev/null | cut -c1)" || st=""
    [[ -n "$st" ]] || die "'$m' in $SUBMODULES_FILE is not a submodule of this repo."
    case "$st" in
        -) todo+=("$m") ;;
        +) if (( sync_sub )); then todo+=("$m"); else echo "WARNING: $m is not at the pinned commit (use --sync-submodules)" >&2; fi ;;
        *) (( sync_sub )) && todo+=("$m") ;;
    esac
done
if (( ${#todo[@]} )); then
    depth=(); (( SUBMODULE_DEPTH > 0 )) && depth=(--depth "$SUBMODULE_DEPTH")
    run git submodule update --init --recursive "${depth[@]}" -- "${todo[@]}"
fi
[[ -f modules/waf/waf-light ]] || (( dry )) || die "modules/waf is not checked out; is it listed in $SUBMODULES_FILE?"

if (( use_docker )); then
    tty=(); [[ -t 1 ]] && tty=(-t)
    echo "==> running in container $DOCKER_IMAGE"
    (( dry )) && echo "    (dry run: the container prints its waf commands)"
    usb=()
    if (( upload )); then
        # live /dev (the board re-enumerates when it reboots into the bootloader), access limited to
        # serial (ACM 166, USB-serial 188) and raw USB (189, for dfu-util); serial group for permissions
        usb=(-v /dev:/dev --device-cgroup-rule='c 166:* rmw' --device-cgroup-rule='c 188:* rmw'
             --device-cgroup-rule='c 189:* rmw')
        for g in dialout uucp; do   # the serial-port group is dialout on Debian/Ubuntu, uucp on Arch
            gid="$(getent group "$g" | cut -d: -f3)"
            [[ -z "$gid" ]] || usb+=(--group-add "$gid")
        done
    fi
    # a git worktree keeps its repository data outside the checkout: mount it too, or git fails in the container
    gitdir_mount=()
    git_common="$(cd "$AP_DIR" && cd "$(git rev-parse --git-common-dir)" && pwd)"
    [[ "$git_common" == "$AP_DIR"/* ]] || gitdir_mount=(-v "$git_common:$git_common")
    exec docker run --rm "${tty[@]}" "${usb[@]}" -u "$(id -u):$(id -g)" -e HOME=/tmp -e BUILD_IN_DOCKER=1 -e JOBS="$JOBS" \
        -e ARDUPILOT_VENV=/opt/venv -v "$AP_DIR:$AP_DIR" "${gitdir_mount[@]}" -w "$AP_DIR" "$DOCKER_IMAGE" \
        "$AP_DIR/$(basename "${BASH_SOURCE[0]}")" "${orig_args[@]}"
fi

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
# plane includes VTOL (QuadPlane, tilt-rotor): there is no separate VTOL target
(( ${#targets[@]} )) || targets=(plane)

# --- bootloader -------------------------------------------------------------------------------
# The firmware build embeds Tools/bootloaders/<board>_bl.bin. A board that has a hwdef-bl.dat but no
# such file yet (e.g. a new board) gets its bootloader built and installed first.
stamp="build/.build_ardupilot.$board.args"
hwdef_dir="libraries/AP_HAL_ChibiOS/hwdef/$board"
if (( ! bootloader )) && [[ -f "$hwdef_dir/hwdef-bl.dat" ]] && [[ ! -f "Tools/bootloaders/${board}_bl.bin" ]]; then
    echo "==> Tools/bootloaders/${board}_bl.bin is missing: building the bootloader first"
    run "$PY" Tools/scripts/build_bootloaders.py "$board"
    # build_bootloaders.py leaves waf configured as a bootloader build: force a normal reconfigure
    rm -f "$stamp"
    (( dry )) || [[ -f "Tools/bootloaders/${board}_bl.bin" ]] || die "bootloader build for $board failed"
fi

# --- clean ------------------------------------------------------------------------------------
if (( distclean )); then
    run "$PY" ./waf distclean
fi

# --- configure --------------------------------------------------------------------------------
cfg_args+=(--no-submodule-update)   # submodules are managed above, shallow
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

# install the bootloader where the firmware build and the other tooling expect it (as build_bootloaders.py does)
if (( bootloader )) && [[ -f "$hwdef_dir/hwdef-bl.dat" ]]; then
    mkdir -p Tools/bootloaders
    cp "build/$board/bin/AP_Bootloader.bin" "Tools/bootloaders/${board}_bl.bin"
    cp "build/$board/bootloader/AP_Bootloader" "Tools/bootloaders/${board}_bl.elf"
    "$PY" Tools/scripts/bin2hex.py --offset 0x08000000 "Tools/bootloaders/${board}_bl.bin" "Tools/bootloaders/${board}_bl.hex"
    echo "==> installed Tools/bootloaders/${board}_bl.{bin,hex,elf}"
fi

echo "==> built in $((SECONDS - start)) s ($board, debug=$debug): $AP_DIR/build/$board/bin/"
ls -l --time-style=+%F\ %T "build/$board/bin/" 2>/dev/null | tail -n +2 | awk '{print "    " $6 " " $7 "  " $NF}'
