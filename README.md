# HexPinyin Lite mod2 — route2 M0 baseline

Route 2 (user-approved 2026-12-19): restart from the clean upstream tree
(kikozheng27-creator/HexPinyin @ v9.0.0-pinyin.20261204, local HEAD 6114324).
Original code stays untouched; new features land later as independent,
individually switchable modules (M1..M11). This branch is M0: the census
harness baseline only — zero product-behavior change; fixtures activate
only under --mod-* launch arguments.

## Layout

- `patches/ORDER.txt` — explicit patch application order (one filename per
  line). The workflow applies exactly these, in order. Snapshot pushes
  cannot delete files, so inherited patch files from the parent branch are
  never applied unless listed here.
- `patches/100-harness-baseline.patch` — M0 baseline: census fixtures,
  Stage baseline surfaces (keys / candidates / strip / panels / languages /
  behavior / timing), settings AX census, return-key 10-state fixtures,
  and the package.sh sim-verify baseline shot set.
- `new-files/ios/HEXMobile/CensusFixture.swift` — census engine (new file,
  copied after patch application).
- `gates/gates39.py` — gate evaluator; run with `--baseline-only` for the
  M0 baseline red list (mod-surface gates recorded as skip-not-baseline).

## CI

Pushes to `hexpinyin-lite-mod2` build the Lite IPA and publish Release
`hexpinyin-lite-mod2-1`. Simulator verification screenshots and geometry
are force-pushed to branch `sim-shots-out-mod2` (separate from the mod
line's `sim-shots-out`).
