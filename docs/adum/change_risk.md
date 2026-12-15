# Risk-based change process

Rigor scales with criticality. This is not a certification process. Sources: NASA NPR 7150.2
(classification as pre-tailoring), ASTM F3201 (rigor by operational risk), FAA AC 00-69 (change impact
analysis, error handling), MISRA C++:2008 / C:2012 and NASA/JPL Power of 10 (coding).

Applies to every fork change that builds into firmware (layer 3 in [ADUM_FORK.md](../../ADUM_FORK.md)),
including fixes of upstream defects. Each change gets an entry in [FORK_CHANGES.md](../../FORK_CHANGES.md).
Possible upstream defects go to [upstream_observations.md](upstream_observations.md). Section 6 says how to
do each activity in this repository.

## 1. Classify before editing

Before writing code, state the class and the reason. Classify by the most critical behaviour the change can
reach, including indirectly through shared data, parameters, timing or memory. If unsure, take the higher
class.

| Class | Reach | Typical ArduPilot areas |
|---|---|---|
| A: flight-critical | Can directly change control, arming, failsafe or navigation behaviour | `AP_InertialSensor`, `AP_AHRS`, `AP_NavEKF3`, attitude/rate control (`APM_Control`, `AC_AttitudeControl`), `AP_TECS`, `AP_L1_Control`, QuadPlane (`ArduPlane/quadplane.*`, `tiltrotor.*`, `transition`), `AP_Motors`, `SRV_Channel`, `AP_Arming`, failsafes, mode logic, `AP_Mission`, scheduler and task timing, sensor drivers feeding control, hwdef pin/timer/DMA assignments of a flown board |
| B: indirect | Can affect class A through data or configuration | parameter tables and defaults (`defaults.parm`), `GCS_MAVLink`, RC input parsing, `AP_GPS`, `AP_Compass`, `AP_Baro` configuration, rangefinder/airspeed, Lua scripting bindings, logging, telemetry, bootloader |
| C: no flight effect | Cannot reach flight behaviour | docs, build scripts, tests, tools, SITL-only code (`AP_HAL_SITL`, `libraries/SITL`) |

SITL-only code cannot reach an aircraft: class C. It still decides what SITL evidence is worth, so treat its
correctness with care.

For class A: stop and present the classification, impact analysis and test plan to the owner before editing.
Do not guess at control-loop, estimator, failsafe or navigation logic (also AGENTS.md section 10). If intent
or behaviour is unclear, ask.

## 2. Required activities

| Activity | A | B | C |
|---|---|---|---|
| Intent statement (what and why) | yes | yes | yes |
| Change impact analysis (section 3) | full | short | no |
| Error-source analysis (section 4) | yes | yes | no |
| Feature guard, default off | yes | where practical | no |
| Build every affected board / MCU family | yes | yes | build only |
| Unit test (gtest) | yes | where practical | no |
| Autotest and/or LabFlight SITL run | yes | if behaviour is observable | no |
| Sanitizer build (ASan/UBSan SITL) | yes | recommended | no |
| Bench test, props off (human) | yes | if outputs are affected | no |
| Flight test card (human) | yes | if flight behaviour is observable | no |
| Human review | yes, independent if available | yes | self |
| FORK_CHANGES.md entry | yes | yes | optional |

With the guard disabled, the fork must behave exactly like upstream. Core code must not depend on the
optional feature, and the build must succeed with the feature compiled out. Changes made before this process
that do not meet this are listed as known exceptions in their FORK_CHANGES.md entry.

## 3. Change impact analysis (after AC 00-69 §3.1.3)

For each applicable item, give the impact and the verification that covers it.

- Baseline: the upstream commit the change builds on.
- Code affected beyond the edited lines: callers, readers and writers of changed data (data coupling); call
  order, scheduler task, thread and ISR context (control coupling).
- Timing: scheduler task rate and time budget (`SCHED_TASK` entries), loop rate, data shared between threads
  (semaphores, `WITH_SEMAPHORE`).
- Configuration data: parameter tables (no index changes, fork indices per ADUM_FORK.md), defaults and
  ranges, `defaults.parm`, functions switched by parameters. Do not change existing defaults.
- Interfaces: MAVLink messages and GCS behaviour, log message formats (`LogStructure`), Lua bindings.
- Hardware: affected boards and MCU families (section 6), hwdef pins, timers and DMA, RAM and flash use
  checked on `EVIS_FC`.
- Tools: any change in compiler or toolchain version, or in build flags.

## 4. Error sources (after AC 00-69 §3.3)

Name a mitigation for each applicable source:

- Arithmetic overflow or wrap, division by zero, float NaN/Inf, precision loss in casts.
- Invalid, stale or missing sensor or RC data; a sensor failing in flight; EKF lane switch or reset.
- Timing overrun, jitter, resource contention, blocking calls in the main thread.
- Memory corruption: out-of-bounds access, uninitialised stack data, stack depth, heap exhaustion at boot.
- Mode transitions and re-entry: arming, failsafe entry and exit, QuadPlane transitions (FW<->VTOL,
  tilt), mode changes mid-mission.

On bad input the code must fail towards a defined, safe state (hold last valid value, fall back, or hand
over to failsafe). It must never send undefined output to actuators.

## 5. Coding rules for new and changed code

Based on MISRA and Power of 10, adapted to ArduPilot's C++. Upstream code is not retrofitted. These rules
apply to fork-only code: our own files and our hooks in upstream files. They add to AGENTS.md and the
owner's code style in CLAUDE.md. For code meant for an upstream PR, upstream style wins where they clash.

- Follow ArduPilot conventions: `AP_`/`AC_` classes, `snake_case` methods, `_member` variables,
  `AP_<FEATURE>_ENABLED` guards, `is_zero()`/`is_positive()` for floats, `AP_HAL::millis()`.
- No allocation after initialisation (`NEW_NOTHROW` only in `init()`, checked for `nullptr`), no recursion,
  no exceptions, no goto. Every loop has a fixed upper bound.
- Fixed-width integer types and explicit casts. Clamp values explicitly (`constrain_float`) before they reach
  control or outputs.
- No float equality comparisons. Guard control-path values against NaN/Inf (`isfinite`).
- Declare data at the smallest possible scope; `const` and `static` where possible.
- Keep functions short enough to review (about 60 lines as a guide).
- Check the return value of every non-void call that can fail.
- Configurable values belong in parameters, not hardcoded.
- No new compiler warnings. Run static analysis (cppcheck, clang-tidy via `compile_commands.json`) on
  changed files where available.

## 6. How to do it in this repository

| Activity | How |
|---|---|
| Baseline | "Last merged upstream commit" in ADUM_FORK.md "Current state" |
| Feature guard | Compile time: `AP_<FEATURE>_ENABLED` in the library's `*_config.h`, default 0, `define AP_<FEATURE>_ENABLED 1` in the hwdef of boards that use it; build passes with it 0. Runtime: a parameter whose default is upstream behaviour |
| Boards | `EVIS_FC` (F405, our board, RAM/flash reference) and `MatekH743` (H7), plus SITL: `bash build.sh EVIS_FC plane`; free flash from the build summary |
| SITL build | `bash build.sh plane` (binary `build/sitl/bin/arduplane`) |
| Unit tests | `bash build.sh tests`, then run `build/sitl/tests/test_<name>` for the touched library |
| Autotest | `Tools/autotest/autotest.py build.Plane test.Plane.<Test>` (QuadPlane tests: `test.QuadPlane.<Test>`) |
| LabFlight run | `../labflight`, `plane_binary`; cite scenario, run folder and key numbers |
| Sanitizer build | `bash build.sh --asan --ubsan plane` (SITL only); run the LabFlight scenario or autotest and grep the console log for `runtime error` and `AddressSanitizer`. Reports in fork code fail; reports in upstream code go to upstream_observations.md |
| Static analysis | cppcheck / clang-tidy with `build/sitl/compile_commands.json`, changed files only. Not set up yet: record "not analysed" |
| Bench test | Owner, props off, on the aircraft or a bench `EVIS_FC` |
| Flight test card | Agent drafts, owner approves and flies. Card `docs/adum/flight_tests/FT-NNNN_<name>.md` |
| Review | Agent audit (fresh agent, no author context) counts as pre-review; human review is the owner |
| Record | FORK_CHANGES.md entry in the same commit as the code, or right after it |
