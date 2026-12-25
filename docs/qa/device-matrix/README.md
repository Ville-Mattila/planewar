# Device and browser matrix (QA-01)

One sheet per device or browser run. Each sheet is a CSV (opens in any spreadsheet app) with one row per check. Sources: 06 s9 (every table row), the 06 s9.4 Deck Verified list (items V-01 to V-06), and 01 s8.2 (client budgets, rows B-01 to B-07). Two extra rows (X-01, X-02) cite 03 and 07 for the 3 GB boot and browser positional audio.

Result columns (`result`, `measured`, `tester`, `date`, `notes`) are empty on purpose. Fill them only from a run on the device. Use `PASS`, `FAIL` or `N-A` for `result`; a PASS needs a measured value where the check asks for one. QA-05 needs a dated result on every row.

## Sheets

| Sheet | Device / browser | Rows |
|---|---|---|
| `pc-mid.csv` | PC-mid (GTX 1060 / Ryzen 5 2600 / 16 GB), Windows Steam build | P0-1, P0-4, D-02 to D-04, C-01 to C-05, B-01 to B-07 |
| `steam-deck.csv` | Steam Deck, 1280x800 | P0-1, P0-4, D-01 to D-05, V-01 to V-06, C-01 to C-05, B-01 to B-07 |
| `android-mid.csv` | Android-mid (Snapdragon 695, 6 GB), native Google Play build | P0-2, P0-4, M-01 to M-07, C-01 to C-05, B-01 to B-07 |
| `android-3gb.csv` | 3 GB-RAM Android: native build plus Chrome Android web run | P0-2, P0-3, P0-4, M-01 to M-07, W-01, W-02, W-05 to W-09, X-01, C-01 to C-05, B-01 to B-07 |
| `chrome-desktop.csv` | PC-mid in Chrome (Web-desktop) | P0-3, P0-4, W-01 to W-06, W-08, W-09, PT-01 to PT-05, C-01 to C-05, B-01 to B-07, X-02 |
| `chrome-android.csv` | Android-mid in Chrome (Web-mobile) | P0-3, P0-4, W-01 to W-09, PT-01 to PT-05, C-01 to C-05, B-01 to B-07, X-02 |
| `firefox.csv` | PC-mid in Firefox | as `chrome-desktop.csv` |
| `edge.csv` | PC-mid in Edge | as `chrome-desktop.csv` |

Row IDs: `P0-n` = 06 s9.0 platform set; `W-nn` = 06 s9.1 Web; `PT-nn` = 06 s9.2 Portal (v1.1 adapter, v1.0 no-op checks); `M-nn` = 06 s9.3 Mobile; `D-nn` = 06 s9.4 Steam and Deck (`D-05` is the Verified checklist row); `V-nn` = Deck Verified items; `C-nn` = 06 s9.5 Store compliance UX; `B-nn` = 01 s8.2 budgets; `X-nn` = extra cited checks.

## Assumptions to confirm

- Firefox and Edge run on the PC-mid hardware; the sheets use the Web-desktop budget column. 01 s8.2 has no Firefox or Edge column.
- The 3 GB device runs the native Play build (`android-3gb.csv` top half) and the web build in Chrome Android (its W rows and X-01). 01 s8.2 does not name it as a reference device; its budget measurements are recorded against the Android-mid column and labelled as such.
- 06 s9.2 and the v1.1 platform row (P0-4) are checked in v1.0 only as no-ops or N-A.

## Completeness check

Every 06 s9 table row (35 rows in s9.0-s9.5) appears in at least one sheet under its own topic name, and the six Deck Verified items appear in `steam-deck.csv`. The check is repeated whenever 06 s9 changes; a row added to 06 s9 needs a sheet row here.
