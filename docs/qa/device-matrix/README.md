# Device and browser matrix (QA-01)

One CSV sheet per device or browser run. Each sheet opens in any spreadsheet app; the first line is the column header. The device or build is in the `build` column of every row, and the device description is in the table below.

## Columns

| Column | Meaning |
|---|---|
| `id` | Row id. Suffix `-N` = native Google Play build, `-C` = Chrome web build, on `android-3gb.csv` only. |
| `source` | The doc section or acceptance the row comes from. |
| `build` | The build and device the row is run on. |
| `topic` | Row topic, as written in the doc table (06 s9 rows use the doc's own first-column text). |
| `spec` | The doc's spec text for the row (06 s9 and 01 s8.2 cells, copied). |
| `start_state` | What the tester sets up before the step. |
| `steps` | Numbered steps. |
| `observe` | What the tester sees or reads. A line starting "not specified in <section>" means the doc gives no way to observe that item; it is listed in the PR body. |
| `pass_condition` | The pass condition, with its number where the doc gives one. |
| `result` | `PASS`, `FAIL` or `N-A` (N-A needs the reason in `notes`). |
| `measured`, `tester`, `date`, `notes` | Filled in by the tester only from a run on the device. |

All result columns (`result` to `notes`) are empty on purpose. QA-05 needs a dated result on every row.

## Sheets and rows

| Sheet | Device / build | Rows |
|---|---|---|
| `pc-mid.csv` | PC-mid (GTX 1060 / Ryzen 5 2600 / 16 GB, 01 s8.2) running the Steam Windows build | P0-1, P0-4, D-02, D-03, D-04, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07 |
| `steam-deck.csv` | Steam Deck at 1280x800, Steam build (01 s8.2) | P0-1, P0-4, D-01, D-02, D-03, D-04, D-05, D-06, V-01, V-02, V-03, V-04, V-05, V-06, V-07, V-08, V-09, V-10, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07 |
| `android-mid.csv` | Android-mid (Snapdragon 695 class, 6 GB, 01 s8.2) running the native Google Play build | P0-2, P0-4, M-01, M-02, M-03, M-04, M-05, M-06, M-07, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07, X-03, X-04 |
| `android-3gb.csv` | 3 GB-RAM Android: native Google Play build (rows ending -N) and Chrome web build (rows ending -C) | P0-2-N, P0-4-N, M-01-N, M-02-N, M-03-N, M-04-N, M-05-N, M-06-N, M-07-N, C-01-N, C-02-N, C-03-N, C-04-N, C-05-N, B-01-N, B-02-N, B-03-N, B-04-N, B-05-N, B-06-N, B-07-N, P0-3-C, P0-4-C, W-01-C, W-02-C, W-05-C, W-06-C, W-07-C, W-08-C, W-09-C, C-01-C, C-02-C, C-03-C, C-04-C, C-05-C, B-01-C, B-02-C, B-03-C, B-04-C, B-05-C, B-06-C, B-07-C, X-01-C |
| `chrome-desktop.csv` | PC-mid in Chrome (Web-desktop budget column) | P0-3, P0-4, W-01, W-02, W-03, W-04, W-05, W-06, W-08, W-09, PT-01, PT-02, PT-03, PT-04, PT-05, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07, X-02 |
| `chrome-android.csv` | Android-mid in Chrome (Web-mobile budget column) | P0-3, P0-4, W-01, W-02, W-03, W-04, W-05, W-06, W-07, W-08, W-09, PT-01, PT-02, PT-03, PT-04, PT-05, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07, X-02 |
| `firefox.csv` | PC-mid in Firefox (assumed device; Web-desktop column) | P0-3, P0-4, W-01, W-02, W-03, W-04, W-05, W-06, W-08, W-09, PT-01, PT-02, PT-03, PT-04, PT-05, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07, X-02 |
| `edge.csv` | PC-mid in Edge (assumed device; Web-desktop column) | P0-3, P0-4, W-01, W-02, W-03, W-04, W-05, W-06, W-08, W-09, PT-01, PT-02, PT-03, PT-04, PT-05, C-01, C-02, C-03, C-04, C-05, B-01, B-02, B-03, B-04, B-05, B-06, B-07, X-02 |

Row id prefixes: `P0` = 06 s9.0 platform set; `W` = 06 s9.1 Web; `PT` = 06 s9.2 Portal (v1.1 adapter, v1.0 no-op checks); `M` = 06 s9.3 Mobile; `D` = 06 s9.4 Steam and Deck (`D-05` is the Verified checklist parent row; `D-06` is the 60 -> 30 fps observation for QA-05); `V` = Deck Verified: `V-01` to `V-06` are the six 06 s9.4 items, `V-07` to `V-10` are the R3 s3 Deck items the 06 row lacks; `C` = 06 s9.5 Store compliance UX; `B` = 01 s8.2 budgets; `X-01` 3 GB boot (03 s14.4), `X-02` positional audio (07 s8.3), `X-03` first-use hitch and `X-04` 25-minute Low-tier match (QA-07 rows, from R0 C1-25, 07 s6 ART-18, UX-33 and QA-07 acceptance).

## Tools

- The F3 overlay (TA-32, being built now) shows frame, sim, draw, tri and mem. The rows name it as the frame-time and counter tool. Its lines map to 03 s12.1: `frame` = frame time, `draw` = RENDER_TOTAL_DRAW_CALLS_IN_FRAME, `tri` = RENDER_TOTAL_PRIMITIVES_IN_FRAME, `mem` = RENDER_VIDEO_MEM_USED (video memory, not resident memory). Until TA-32 lands, the overlay is not available and the frame-time rows cannot be run.
- Browser Network tab for transfer sizes and for the portal/ad request checks (PT rows).
- Android Perfetto trace (03 s12.1) for X-03.

## Assumptions to confirm

- Firefox and Edge run on the PC-mid hardware; the sheets use the Web-desktop budget column. 01 s8.2 has no Firefox or Edge column; the row says so.
- The 3 GB device runs both builds. Its native rows use the Android-mid budget column; its Chrome rows (`-C`) use the Web-mobile column. 01 s8.2 does not name the 3 GB device as a reference device.
- The web build is run in the browser for the 3 GB device's Chrome rows (`-C`); the native rows (`-N`) are the Play build.

## Doc notes (not resolved here; reported to the coordinator)

- 03 s13 and 06 s9.3 both define a downshift: 03's rule is a 10 s average over target by 25 % for 20 s, and 06's mobile proxy is p90 over 1.3 x budget for 20 s. UX-33's acceptance says whichever fires first steps once. M-05 checks both.
- R3 s3 says the default Deck configuration runs at 30 fps at 800p; 01 s8.2 and 06 s9.4 say 60 fps at 800p with 30 fps as the Deck Verified minimum. V-04 uses the 30 fps minimum from 06 s9.4; B-01 uses the 60 fps target from 01 s8.2.
- 06 s9.3 gives the mobile fps cap as 30 with 60 optional on HIGH; 03 s13 gives 60 / 0 (uncapped) for HIGH. Not checked here beyond M-02's tier rule.

## Completeness check

Every 06 s9 table row (35 rows in s9.0 to s9.5) appears on at least one sheet under its own topic, and the six Deck Verified items appear on `steam-deck.csv`. The check is repeated whenever 06 s9 changes; a row added to 06 s9 needs a sheet row here.
