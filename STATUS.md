# Status

Branch `adum-master` on stable `Plane-4.7.3` (moved from upstream `master` by force push, 2026-12-15).

## Current
- `build.sh`: SITL and STM32 builds (Docker without host ARM toolchain), bootloader auto-build, bare board
  name selects the board, works from git worktrees.
- `EVIS_FC` board (AP-0001): builds on 4.7.3 (free flash 114,848 B); no bench or flight evidence.
- Fork rules: CLAUDE.md, ADUM_FORK.md, FORK_CHANGES.md, docs/adum/change_risk.md,
  docs/adum/upstream_observations.md. GitHub workflows disabled.

## Next
- Bench check `EVIS_FC` outputs and sensors against the INAV target (AP-0001).
- Rebuild `EVIS_FC_bl.bin` from 4.7.3 bootloader code.
