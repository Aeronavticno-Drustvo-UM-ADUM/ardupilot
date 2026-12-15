# Fork change register

One entry per change or pull request. The fields follow the change impact analysis content in FAA AC 00-69
§3.1.2, scaled down. Leave out items that don't apply. Process and classes:
[docs/adum/change_risk.md](docs/adum/change_risk.md). Branch structure and layers: [ADUM_FORK.md](ADUM_FORK.md).

AP-0001 was written for a change made before this process. Its evidence is what was recorded at the time;
anything not recorded is listed as missing, not assumed.

| ID | Change | Class | Status |
|---|---|---|---|
| [AP-0001](#ap-0001-evis_fc-board) | `EVIS_FC` board | A | draft |

## Fork parameter indices

Every parameter the fork adds, so upstream merges can check for index collisions.

| Parameter | Group / table | Index | Entry |
|---|---|---|---|
| (none yet) | | | |

## Template

```
## AP-NNNN: <short title>

- **Status:** draft / in test / flown / released
- **Upstream baseline:** <commit>
- **Risk class:** A / B / C. Reason:
- **Intent:** what and why
- **Problem report / request:** <issue link or n/a>
- **New or changed functions / files:**
- **Parameters:** <name, group, index, default> or none
- **Feature guard:** <AP_..._ENABLED and/or parameter>, default: off
- **Impact summary:** applicable items from change_risk.md section 3
- **Error sources and mitigations:** from change_risk.md section 4
- **Verification evidence:**
  - Build: <boards>, free flash on EVIS_FC
  - Unit tests:
  - Autotest / LabFlight:
  - Sanitizer:
  - Bench:
  - Flight:
- **Review:**
- **Known exceptions / open issues:**
- **Commits:**
```

## AP-0001: `EVIS_FC` board

- **Status:** draft
- **Upstream baseline:** `Plane-4.7.3` (first written on upstream `master` `a74db4b1e6`)
- **Risk class:** A. Reason: pin, timer and DMA assignments and sensor setup of a flown board decide motor
  and servo outputs and the sensors feeding control.
- **Intent:** run ArduPlane (QuadPlane, tilt-rotor) on our F405 board, the same hardware INAV uses as
  `EVIS_FC`.
- **New or changed functions / files:** `Tools/AP_Bootloader/board_types.txt` (`AP_HW_EVIS_FC`),
  `libraries/AP_HAL_ChibiOS/hwdef/EVIS_FC/` (`hwdef.dat`, `hwdef-bl.dat`, `defaults.parm`),
  `Tools/bootloaders/EVIS_FC_bl.{bin,hex}`.
- **Parameters:** `defaults.parm`: `SERIAL2_PROTOCOL 23` (RC input on USART2).
- **Feature guard:** n/a (a new board does not change other boards).
- **Verification evidence:**
  - Build: `EVIS_FC` plane on `Plane-4.7.3`, 2026-12-15: OK, flash used 884,568 B, free 114,848 B.
  - Missing: bench check of every output and sensor against the INAV `EVIS_FC` target, flight.
- **Known exceptions / open issues:** board ID 9100 not registered upstream; check it against upstream's
  `board_types.txt` at every merge. `EVIS_FC_bl.bin` was built from `master` bootloader code, not 4.7.3.
- **Commits:** `91b6f5bd10`, `476aedb3fb`, `699e817285`
