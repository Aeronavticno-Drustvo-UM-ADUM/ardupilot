# ADUM ArduPilot

ADUM's fork of [ArduPilot](https://github.com/ArduPilot/ardupilot), branch `adum-master`, based on the stable
release `Plane-4.7.3` (branch rules: [ADUM_FORK.md](ADUM_FORK.md)). The target is a
fixed-wing aircraft with VTOL (a three-rotor tilt-rotor, ArduPlane's QuadPlane) on an STM32F405 flight
controller (1 MB flash), tested in SITL against the [LabFlight](../labflight) simulator.

The upstream README is kept in [docs/ardupilot_readme.md](docs/ardupilot_readme.md). The rest of this file is
about building this fork with `build.sh`.

## Requirements

- Linux with `git` and Python 3.10+.
- A Python venv with the build tools (default location: `.arduenv` in the directory you run the script from,
  or set `ARDUPILOT_VENV`):

  ```bash
  python3 -m venv .arduenv
  .arduenv/bin/pip install empy==3.3.4 pexpect future pymavlink setuptools
  ```

- SITL builds need a C++ compiler (`g++`) on the host.
- Hardware (STM32) builds need either the ARM toolchain on the host or Docker (see [Hardware boards](#hardware-boards)).

## Quick start

```bash
bash build.sh                       # SITL plane -> build/sitl/bin/arduplane
bash build.sh -b MatekF405-Wing     # hardware board, builds in Docker if the host has no ARM toolchain
bash build.sh MatekF405-Wing copter # same as -b: a bare board name selects the board
```

The first run fetches the submodules it needs (see [Submodules](#submodules)) and compiles everything.
`build.sh -h` lists all options.

## Targets

A target is a vehicle or tool. The default is `plane`. VTOL is part of ArduPlane (QuadPlane, `Q_ENABLE`), so
there is no separate VTOL target.

| Target | Builds |
| --- | --- |
| `plane` | ArduPlane, including QuadPlane / tilt-rotor (default) |
| `copter`, `heli`, `rover`, `sub`, `blimp` | the other vehicles |
| `tracker` | antenna tracker |
| `bootloader` | the board's bootloader (hardware boards) |
| `periph` | AP_Periph (CAN peripheral firmware) |
| `tests`, `examples`, `replay`, `tool` | unit tests and the like |
| `all` | every vehicle |

Several targets can be given: `bash build.sh plane copter`. Other waf commands pass through; an unknown
name stops the script before waf runs. A bare word that is a board name (`--list-boards`, any case if
unambiguous) selects the board like `-b`; giving both `-b` and a board name is an error.

## Common options

| Option | Meaning |
| --- | --- |
| `-b, --board BOARD` | board to build for (default `sitl`); `--list-boards` shows all |
| `-d, --debug` | debug build (-O0, symbols), for gdb |
| `--asan`, `--ubsan`, `--coverage` | sanitizers and coverage (SITL only) |
| `--werror` | treat warnings as errors |
| `--enable FEATURE`, `--disable FEATURE` | turn a build feature on or off, e.g. `--disable scripting`; `--list-features` shows the names |
| `--define NAME=VALUE` | add a C++ define |
| `--extra-hwdef FILE` | extra hwdef applied on top of the board's |
| `--default-params FILE` | embed a default parameter file |
| `-r, --reconfigure` | force `waf configure` |
| `-c, --clean` | `waf clean` for the board, then build |
| `--distclean` | remove all build output, then build |
| `-j, --jobs N` | parallel jobs (default: all cores) |
| `-v, --verbose` | full compiler command lines |
| `-n, --dry-run` | print the commands without running them |
| `--upload`, `--port PORT` | flash a connected board after building |

Examples:

```bash
bash build.sh -d --asan plane                     # SITL, debug + AddressSanitizer
bash build.sh -b MatekF405-Wing --disable scripting plane
bash build.sh -b MatekF405-Wing bootloader        # bootloader for a board
bash build.sh -b MatekF405-Wing plane --upload    # build and flash
```

## Incremental builds

Waf rebuilds only what changed. The first build of a board compiles everything; later builds recompile the
changed files and relink. Each board has its own folder (`build/sitl`, `build/MatekF405-Wing`, ...), so
switching boards keeps the compiled files and only reruns `waf configure` (about a second). `build.sh`
reconfigures when the board changes or the configure options differ from the last run.

A full recompile happens after `-c` or `--distclean`, after changing options that alter compiler flags or
defines (`--enable`, `--disable`, `--define`, `--debug`, `--werror`), or after changing the compiler (for
example the same board built once on the host and once in the container). An interrupted build resumes.

## Submodules

Only the submodules listed in [build.submodules](build.submodules) are fetched, shallow (`--depth 1`). Missing
ones are fetched automatically before a build. Waf's own submodule update is switched off
(`--no-submodule-update`), because it would clone everything in full.

- To add one, put its path on a new line in `build.submodules`.
- `--sync-submodules` resets every listed submodule to the commit this repo pins (use it after pulling changes
  that move a pin). Without it, a submodule on another commit only gives a warning.
- `SUBMODULE_DEPTH=0` fetches full history; `SUBMODULES_FILE` points to another list.

Not fetched by default: Micro-CDR, Micro-XRCE-DDS-Client (DDS / ROS 2) and gsoap.

## Hardware boards

STM32 boards need the ARM toolchain pinned by ArduPilot (GCC 10-2020-q4). If the host has no
`arm-none-eabi-gcc`, `build.sh` runs itself in a Docker container that has it. The image is defined in
[docker/Dockerfile](docker/Dockerfile) and built on first use. It holds the toolchain, `git`, `make`, a
native `gcc` (for host-side generators), `dfu-util` and a Python venv, and nothing else: the checkout is mounted at its host path and the container
runs as your user. From a git worktree, the main repository's `.git` is mounted too. After a
Dockerfile change, rebuild the image with `bash build.sh --rebuild-image`.

```bash
bash build.sh -b MatekF405-Wing           # container is used automatically
bash build.sh --docker -b MatekF405-Wing  # force the container, even if the host has a toolchain
bash build.sh --no-docker -b ...          # force the host toolchain
bash build.sh --rebuild-image             # rebuild the image and exit
ARDUPILOT_DOCKER_IMAGE=name:tag bash build.sh ...   # use another image
```

Outputs are in `build/<board>/bin/`: `arduplane` (ELF), `arduplane.apj` (for ground stations and the
uploader), `arduplane.bin` and `arduplane_with_bl.hex` (bootloader included, for first-time flashing).

Reference: the stock Matek F405-Wing plane build (QuadPlane included) uses 928,652 bytes of flash and leaves
54,384 bytes free. Features that need more than 1 MB of flash are disabled automatically on 1 MB boards, among
them Lua scripting. Check the free flash in the build summary after every change.

### Flashing

`--upload` builds and flashes through ArduPilot's bootloader over serial. In the container it mounts the
host's `/dev` and the serial and USB device classes. This path is not tested yet; if it misbehaves, build with
`--docker` and flash from the host with `--no-docker` or an external uploader. A board with no ArduPilot
bootloader yet needs the bootloader flashed first over the STM32 ROM DFU mode; `dfu-util` is in the image, but
`build.sh` has no option for it, so run it by hand (`arduplane_with_bl.hex` includes the bootloader).

## SITL and LabFlight

`bash build.sh` produces `build/sitl/bin/arduplane` (and `arducopter` if you build it). LabFlight finds the
binaries at `../ardupilot/build/sitl/bin/` and flies them with its JSBSim physics:

```bash
cd ../labflight && source .venv/bin/activate
labflight run evis_ap_fw            # scripted ArduPlane flight
labflight run evis_ap_fly --view    # on the runway, flown by hand from the transmitter panel
```

See the LabFlight README for the scenarios and the transmitter.

## Environment variables

| Variable | Default | Meaning |
| --- | --- | --- |
| `ARDUPILOT_DIR` | the script's directory | ArduPilot checkout |
| `ARDUPILOT_VENV` | `.arduenv` in the current directory | Python venv for host builds |
| `ARDUPILOT_DOCKER_IMAGE` | `ardupilot-build-arm` | container image |
| `JOBS` | number of cores | default for `--jobs` |
| `SUBMODULES_FILE` | `build.submodules` | submodule list |
| `SUBMODULE_DEPTH` | `1` | submodule clone depth (`0` = full) |
