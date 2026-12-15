# ADUM ArduPilot fork

This is the ADUM fork of upstream ArduPilot. Before any git work involving branches, upstream syncs,
version upgrades or commit structure, read and follow **[ADUM_FORK.md](ADUM_FORK.md)**. In short: the
branch is `adum-master` = stable tag `Plane-4.7.3` plus our layered commits. Sync by **merging** the next
stable `Plane-4.7.x` tag (never rebase or force-push `adum-master`; no betas). A new release line gets a new
branch, rebased with `git rebase --onto`.

The target is ArduPlane with QuadPlane (three-rotor tilt-rotor) on the `EVIS_FC` board (STM32F405, 1 MB
flash), tested in SITL against LabFlight (`../labflight`). Build with `build.sh` (see [README.md](README.md)).

## ArduPilot reference

[adum/ardupilot-helper.md](adum/ardupilot-helper.md) is a third-party ArduPilot reference skill (MIT, source in
its header), set up for this fork. Read it before answering ArduPilot firmware, parameter, MAVLink, Lua or
dataflash-log questions. Check facts against this checkout (`adum-master`, Plane-4.7.3), not GitHub `master`.
Where it disagrees with this file or ADUM_FORK.md, those win.

## Which rules apply where

- **Code** (anything under `libraries/`, `ArduPlane/`, other vehicle folders, `Tools/AP_Bootloader/`,
  `Tools/AP_Periph/`): upstream's [AGENTS.md](AGENTS.md) and [.github/CONTRIBUTING.md](.github/CONTRIBUTING.md),
  plus "Rules for layer 3 code" in ADUM_FORK.md. Both upstream files are upstream-owned: do not edit them.
- **Change risk** (every layer 3 change, owner rule): [docs/adum/change_risk.md](docs/adum/change_risk.md).
  Classify (A/B/C) before editing and state the class and reason. **Class A: stop and present the
  classification, impact analysis and test plan to the owner before editing.** Each change gets an entry in
  [FORK_CHANGES.md](FORK_CHANGES.md). Its coding rules apply to fork-only code; for code meant for an
  upstream PR, upstream style wins where they clash.
- **Upstream defects** found on the way: record in
  [docs/adum/upstream_observations.md](docs/adum/upstream_observations.md), do not fix them in the fork
  unless a fork change depends on them or the owner approves (then an own FORK_CHANGES.md entry).
- **Our branches** (`adum-master`, syncing, upgrading, commit layers): ADUM_FORK.md. AGENTS.md's commit and
  PR rules (`Subsystem: description`, one subsystem per commit, AI disclosure in the PR description) apply
  only when preparing an upstream PR.
- **Git safety** applies everywhere, from all sources: never force-push a shared branch, never rewrite
  published history, never resolve a conflict blindly with `--ours`/`--theirs`. Commit only when the owner
  asks or confirms; push only when asked.

## Code style (owner rule, all our code)

- Write code for humans: clear, readable, maintainable. No consolidated, machine-optimised one-liners; one
  step per line, descriptive names.
- Each function gets a brief description of what it does; comment important lines briefly. Minimum wording,
  no large comment blocks, no comments on self-explanatory code.
- In upstream files, touch only what the change needs and match the file's style (AGENTS.md: no reformatting,
  no code moves, no comments on unchanged code).

## Tool facts

- Build: `bash build.sh [BOARD] [target ...]` (default SITL `plane`). STM32 boards build in the
  `ardupilot-build-arm` container when the host has no `arm-none-eabi-gcc`. Venv `.arduenv` (empy 3.3.4).
  SITL binary `build/sitl/bin/arduplane`; board firmware `build/<board>/bin/*.apj|.hex`.
- Submodules: only those in `build.submodules`, shallow; `build.sh` fetches missing ones and warns about
  ones on another commit (`--sync-submodules` resets them).
- The Docker image needs native `gcc` (4.7 builds the AP_Scripting binding generator on the host side);
  after a Dockerfile change: `bash build.sh --rebuild-image`.
- `EVIS_FC`: our board (F405, 1 MB). The firmware embeds `Tools/bootloaders/EVIS_FC_bl.bin`; `build.sh`
  builds and installs a missing bootloader first. Flash is tight: check free flash on every board build.
- ArduPilot gotchas (silent or non-intuitive behaviour, workarounds, fix status): `docs/adum/ardupilot_gotchas.md`
  (created with its first entry). Add an entry whenever ArduPilot behaviour surprises us.

## Where tests run (owner rule)

Test order: compile, test only the intended effect and show the owner, then the full commit gate. The windev
CI (LabFlight `scripts/ci/README.md`) does not support ArduPilot yet, so the commit gate runs locally, started
by a background `haiku` agent (no GitHub workflows run in the fork): SITL `plane` build, `./waf tests` for the touched libraries, the relevant
`Tools/autotest/autotest.py test.Plane.<Test>` tests, `EVIS_FC` and `MatekH743` builds with flash usage,
LabFlight `make test`. Move steps to windev as it gains support.

## Agent sessions (owner rule: keep them minimal)

- One agent = one sub-task with one visible output: one test file, one helper change, one run batch. Never a
  batch of features or tests in one agent.
- Target per agent: <= ~50k tokens context, <= ~20 min, <= ~30 tool calls. If a task cannot fit, split it
  further before spawning.
- Never continue a finished agent with a new task (SendMessage): context only grows. New sub-task = fresh
  agent with a fresh brief.
- The brief names exactly what to read (files, functions, line ranges, README sections) and what not to read.
- Shared infrastructure (helpers, fixtures, build script) changes are their own sub-task, done before the
  tests that need them.
- Agents never load logs, build output, CSV or `.BIN` logs whole: `summary.json`, grep, tail, `mavlogdump.py`
  with a message filter.
- Model per sub-task: `haiku` runs builds/tests/collects results; `sonnet` writes one test or one helper;
  `opus` only for root-cause or infra design.
- Agents do not run the full suite; a separate `haiku` run does regression.
- Report <= ~300 words: files, checks table, FAILED/RISK lines, deviations.
