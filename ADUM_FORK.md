# ADUM ArduPilot fork: structure and upgrade rules

This repository is the ADUM fork of [ArduPilot/ardupilot](https://github.com/ArduPilot/ardupilot). These
rules keep our own work separate from upstream:

- **Within a release line** (Plane 4.7) we follow upstream's **stable** releases by **merging** each new
  `Plane-4.7.x` tag into our branch. A merge only adds commits, so a normal `git push` works and nobody's
  clone breaks. Betas (`ArduPilot-4.7` branch tip, `-beta` versions) are not merged.
- **For a new release line** (e.g. Plane 4.8) we start a new branch and **rebase** our commits onto the new
  stable tag. The old branch stays as the archive.

Published branches are never rewritten, so we never need a force push.

## Current state

| | |
|---|---|
| Active branch | `adum-master` |
| Started from | tag `Plane-4.7.3` (`d9c5097c3d`, 2026-11-14, = `ArduPlane-stable`) |
| Follows | stable `Plane-4.7.x` tags (on upstream branch `ArduPilot-4.7`) |
| Last merged upstream commit | `Plane-4.7.3` (`d9c5097c3d`) |
| Scope so far | Layer 2 (`build.sh`, Docker image, README, rules), layer 3 `EVIS_FC` board (board ID, hwdef, bootloader) |
| Earlier attempt | `adum-master` on upstream `master` `a74db4b1e6` (2026-12-13); replaced by a force push on 2026-12-15 (owner decision) |

**Update this table after every upstream merge.** It says how far behind upstream we are, and the next
upgrade needs the last merged upstream commit.

## Scope

`adum-master` contains the build setup (`build.sh`, `build.submodules`, `docker/`), docs and the `EVIS_FC`
board:

- `Tools/AP_Bootloader/board_types.txt`: `AP_HW_EVIS_FC` board ID;
- `libraries/AP_HAL_ChibiOS/hwdef/EVIS_FC/` (hwdef, hwdef-bl, defaults.parm);
- `Tools/bootloaders/EVIS_FC_bl.{bin,hex}`.

No vehicle or library code is changed yet. Check with
`git diff --stat Plane-4.7.3 HEAD -- libraries ArduPlane`.

## Branch model

- `adum-master` is our working branch. It contains **a stable upstream tag plus our commits, plus merge
  commits that pull in newer stable tags of the same release line**. Nothing else: no cherry-picked upstream commits, no commits from other upstream
  branches.
- `adum-master` is never rebased or force-pushed once it's on `origin` (the one exception: the move from
  upstream `master` to `Plane-4.7.3` on 2026-12-15, owner decision).
- An archived branch is never deleted after we move on.
- Feature work: `adum-master+<name>`, merged into `adum-master` when reviewed and tested.
- Remotes: `origin` is our GitHub fork (`Aeronavticno-Drustvo-UM-ADUM/ardupilot`), `upstream` is
  `https://github.com/ArduPilot/ardupilot.git` (add it in a fresh clone with
  `git remote add upstream https://github.com/ArduPilot/ardupilot.git`).
- `master` mirrors `upstream/master` (base for upstream PRs); we never commit on it.

## The three layers

Every commit we make belongs to exactly one layer. The commit subject says which.

| Layer | Subject prefix | What | Touches upstream files? |
|---|---|---|---|
| 1. Own folders | `adum:` | `docs/adum/`, own test scenarios and tools, aircraft parameter files | No. Never conflicts |
| 2. Build/infra | `adum:` | `build.sh`, `build.submodules`, `docker/`, `.github/workflows-disabled/`, `README.md` (replaced by ours), `docs/ardupilot_readme.md`, `.gitignore`, `.github/workflows*`, `ADUM_FORK.md`, `FORK_CHANGES.md`, `CLAUDE.md`, `STATUS.md` | A few, minimally |
| 3. Firmware | ArduPilot subsystem (`hwdef:`, `AP_Bootloader:`, `bootloaders:`, `Plane:`, `AP_TECS:`, ...) | Anything that builds into firmware: `libraries/`, vehicle folders, hwdef, bootloader IDs and binaries, and the upstream docs that describe them | Yes. Ported deliberately |

Commit order on the branch is always **layer 2, then layer 1, then layer 3**, so the infrastructure applies
first and firmware last (relevant when tidying before a rebase).

### Rules for writing commits

1. **One concern per commit**, and for layer 3 **one ArduPilot subsystem per commit** (upstream rule, list in
   `Tools/scripts/allowed_subsystems.py`). A change across subsystems is split
   (`Tools/gittools/git-subsystems-split`), so every layer 3 commit can go into an upstream PR as it is.
2. **Prefer new files over edits to upstream files.** Feature code in its own `.cpp/.h`; edits to upstream
   files are small hooks (a call, an `#include`, a `case`, a parameter group entry).
3. **Parameters.** Never change an existing `AP_GROUPINFO` index or vehicle `k_param` key. A fork parameter
   takes an index upstream is unlikely to use next (top of the group's range) and is listed in its
   FORK_CHANGES.md entry; every upstream merge checks those indices for collisions. Aircraft parameter files
   are versioned by name (`<aircraft>_<firmware version>.parm`); never overwrite one for another version.
4. **CI rule:** no workflow runs in the fork for now (owner, 2026-12-15). Upstream's workflows live in
   `.github/workflows-disabled/`, which GitHub ignores. To enable one, `git mv` it back to
   `.github/workflows/`. After every upstream merge, `git ls-files .github/workflows` must print nothing.
5. **Day-to-day commits** (wip, tuning) are fine. When starting a new release branch, squash them into the
   right layer commit (see "Tidy" below).
6. **The only upstream refs we merge are the stable tags in "Follows"**, and the merge commit changes nothing
   but conflict resolutions. Our own changes go in separate commits.
7. **Commit messages are one clear, brief line** of at most 20 words. No body. Format:
   `<change> <prefix>: <description>`, where `<change>` is `(+)` for something new, `(~)` for a rework or
   behaviour change, or `(-)` for a removal or bug fix. Examples: `(+) hwdef: add EVIS_FC board`,
   `(-) AP_TECS: fix climb rate clamp`, `(~) adum: build.sh accepts a bare board name`.
8. **No agent watermarks**: no `Co-Authored-By` lines for AI agents, no "Generated with" lines, in commits or
   PR descriptions. (Upstream PRs still state AI assistance in the description in plain words, as upstream's
   AGENTS.md requires.)

### Upstream PRs

Branch from `upstream/master`, cherry-pick the layer 3 commits (code written on 4.7 may need porting to
`master`), and drop the `(+)/(~)/(-)` marker so the
subject is `Subsystem: description` (upstream CI rejects anything else). Check with
`Tools/scripts/check_branch_conventions.py`, follow `.github/PULL_REQUEST_TEMPLATE.md` (testing list) and
AGENTS.md section 8. Check for an existing upstream PR first. One feature per PR.

### Rules for layer 3 code (from upstream)

Code follows upstream's rules as if it were an upstream PR: [AGENTS.md](AGENTS.md) (style, naming,
`AP_<FEATURE>_ENABLED` guards in `*_config.h`, parameter documentation, `GCS_SEND_TEXT`, HAL abstraction, no
edits in `modules/`). On top of that, every layer 3 change follows
[docs/adum/change_risk.md](docs/adum/change_risk.md): classify (A/B/C) before editing, scale impact analysis
and verification to the class, and record the change in [FORK_CHANGES.md](FORK_CHANGES.md). Upstream defects
found on the way are recorded in [docs/adum/upstream_observations.md](docs/adum/upstream_observations.md), not
fixed, unless a fork change depends on them or the owner approves.

Before a layer 3 commit goes onto `adum-master`, check:

0. **Class and register.** The class is stated, the activities for that class in `change_risk.md` section 2
   are done or listed as missing, and the FORK_CHANGES.md entry is added or updated in the same commit or
   right after it.
1. **Parameters.** Full `@Param` documentation, name <= 16 characters, index rule above. Defaults keep
   upstream behaviour.
2. **Feature guard.** `AP_<FEATURE>_ENABLED` in the library's `*_config.h`, off by default, enabled in the
   hwdef of the boards that use it; the build passes with it off. Non-trivial features get an entry in
   `Tools/scripts/build_options.py`.
3. **Tests.** Unit tests in `libraries/<lib>/tests/` where possible (`./waf tests`); the relevant autotest
   (`Tools/autotest/autotest.py test.Plane.<Test>`); LabFlight scenario for flight behaviour.
4. **Style.** `Tools/scripts/run_astyle.py` for files that opt in; Python files `flake8` if marked
   `AP_FLAKE8_CLEAN`.
5. **Platforms.** Build SITL, `EVIS_FC` (F405) and `MatekH743` (H7); record free flash on `EVIS_FC`.

## Simulation (SITL)

The simulator is **LabFlight** (JSBSim-based, `../labflight`). It runs `build/sitl/bin/arduplane`
(`plane_binary` in `labflight.toml`) with ArduPilot's JSON backend; MAVLink on `tcp:127.0.0.1:5760`. Evidence
cites scenario, run folder and key numbers. ArduPilot's own autotests (`Tools/autotest/`) use the built-in
SITL models and complement LabFlight.

## Syncing with upstream (routine)

Do this on a clean working tree with everything committed.

### 1. Fetch and look at what's new

```bash
git fetch upstream --tags
git tag -l 'Plane-4.7.*' | sort -V | tail -3    # newest stable tag; also check it equals ArduPlane-stable
NEW=Plane-4.7.4                                 # the new stable tag
git switch adum-master
git pull                                        # get teammates' work first
git log --oneline HEAD..$NEW                    # new upstream commits
git diff --stat HEAD...$NEW                     # files they touch
```

A sync can change parameters, defaults and parameter storage. Check before merging:

```bash
git diff HEAD...$NEW -- ArduPlane/Parameters.* libraries/AP_HAL_ChibiOS/hwdef/common
git diff HEAD...$NEW | grep -E '^[-+].*AP_GROUPINFO'            # parameter table changes
git diff HEAD...$NEW -- Tools/AP_Bootloader/board_types.txt     # board ID collisions
git diff HEAD...$NEW -- .gitmodules                             # submodules: update build.submodules
```

Read the tag's release notes (`ArduPlane/ReleaseNotes.txt`). Compare new upstream parameter indices with the fork parameter indices listed in FORK_CHANGES.md. Note
anything that affects our aircraft in the merge commit message.

### 2. Merge

```bash
git merge $NEW
```

Resolve conflicts by layer (below), then `git add <files>` and `git commit`. To abandon: `git merge --abort`.
`git config rerere.enabled true` (once per clone) replays earlier resolutions. If workflows are disabled,
move any new upstream workflow: `git ls-files .github/workflows` must print nothing.

### 3. Verify

```bash
bash build.sh plane                    # SITL
bash build.sh EVIS_FC plane            # our board, note free flash
bash build.sh MatekH743 plane
git diff --stat $NEW HEAD                       # only our files
git log --oneline --no-merges $NEW..HEAD        # only our commits
```

If upstream changed code our layer 3 changes hook into, test those features in SITL. Before flashing an
aircraft, load its parameter file in SITL and check that every parameter is accepted.

### 4. Update docs and push

Update "Last merged upstream commit" above, commit as `(~) adum: docs - merged <tag>`, and push.

## Upgrading to a new release line

```bash
git fetch upstream --tags
OLD_BASE=Plane-4.7.3           # "Last merged upstream commit"
NEW_BASE=Plane-4.8.0           # first stable tag of the new release line
git switch -c adum-master-<version> adum-master
git rebase -i $OLD_BASE        # optional tidy: order layer 2, 1, 3; squash wip (branch not pushed yet)
git rebase --onto $NEW_BASE $OLD_BASE
```

### Resolve conflicts by layer

These rules apply to routine merges, too. **Never resolve a conflict blindly** with
`git checkout --ours/--theirs <file>`: both silently drop one side. Look at what each side changed relative
to the merge base (`git diff <merge-base> <branch> -- <file>`) and keep both intents. During a rebase
`--ours` and `--theirs` swap meaning.

- **Layer 1:** should never conflict. If it does, upstream added a file with the same name; rename ours.
- **Layer 2:** `build.sh`, `docker/`: ours (upstream has none); check `build.submodules` against the new
  `.gitmodules` and the Docker image against the new toolchain pin. `.gitignore`: keep both sides. `README.md`:
  keep ours; carry upstream's changes into `docs/ardupilot_readme.md`.
- **Layer 3:** port one feature at a time, build and test in SITL before continuing. A feature that needs a
  rewrite: `git rebase --skip` it and redo it later as a fresh commit. `board_types.txt`: keep upstream's new
  IDs and ours; if upstream took our ID number, pick a new one and record it. In a routine merge, if the
  resolution is not straightforward, `git merge --abort` and adapt the feature in a separate commit first.

Then verify as in the routine sync, update "Current state", push the new branch with `git push -u origin
<branch>` (new branch, no force push) and make it the default branch on GitHub.

## Ported features

Risk class, evidence and open issues per change: [FORK_CHANGES.md](FORK_CHANGES.md).

| Feature | Commits | Notes |
|---|---|---|
| `EVIS_FC` board | `91b6f5bd10`, `476aedb3fb`, `699e817285` | Our F405 board: board ID, hwdef, bootloader |
