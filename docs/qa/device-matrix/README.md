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
| `observe` | What the tester sees or reads, and where a build gives no way to see it. |
| `pass_condition` | The pass condition, with its number where the doc gives one. |
| `result` | `PASS`, `FAIL` or `N-A` (N-A needs the reason in `notes`). A row that waits on something (a task, a review, a ruling) stays empty, never N-A, so that QA-05 cannot close with it unmeasured. |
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

## Before a run

**Clean state** ("first run" rows). Reinstalling does not by itself remove saved data.

| Platform | How |
|---|---|
| Windows | Uninstall in Steam, delete `%APPDATA%\Godot\app_userdata\PLANEWAR`, install again. |
| Steam Deck | Uninstall, delete the game's folder under `steamapps/compatdata/<appid>` (Desktop Mode), install again. |
| Android | Uninstall, or clear the app's storage in Android's app settings. |
| Web | Clear site data and cache for the game's origin. |

**First run and later runs** (06 s8, s9.1): a first run shows the age screen and then Mission 1, never the main menu; later runs go to the menu (web: after "Tap to start").

**Run M** (the load for the budget rows B-01 to B-04) is written out in each row. It stands in for the S-WORLD-1 scene, which TA-25 delivers and which release exports exclude today. A PASS under Run M is provisional; a FAIL stands.

## Measuring tools

Apart from the F3 overlay, none of these needs a change to the build. A PC with `adb` is needed for the Android rows.

- **PresentMon** (Windows frame times): `PresentMon --process_name planewar.exe --output_file run.csv`; take p95 of the between-presents column.
- **MangoHud log** (Steam Deck): Steam launch options `MANGOHUD_CONFIG=log_interval=0,autostart_log=1,output_folder=/home/deck mangohud %command%`; the CSV has one frame time per frame. If no file appears, leave the row empty and report it.
- **Android frame statistics:** `adb shell dumpsys SurfaceFlinger --timestats -clear -enable`, play, then `adb shell dumpsys SurfaceFlinger --timestats -dump`; use the `present2present` histogram of the `com.planewar.game` layer. p95, p90 and the median are read by summing its buckets. For 20 s files (M-05), run on the PC: `while :; do adb shell dumpsys SurfaceFlinger --timestats -clear -enable; sleep 20; adb shell dumpsys SurfaceFlinger --timestats -dump > t_$(date +%H%M%S).txt; done`
- **Console frame recorder** (browsers; phone through `chrome://inspect`): if the game runs in a frame (itch.io), switch the console to that frame, paste the line below, call `pwReset()` at the start of the window and `pwStats()` at its end.

```js
(()=>{const t=[];let p;const f=n=>{if(p!==undefined){const d=n-p;t.push(d);if(d>50)console.log('long frame',Math.round(d),'ms at',new Date().toLocaleTimeString())}p=n;requestAnimationFrame(f)};requestAnimationFrame(f);window.pwReset=()=>{t.length=0};window.pwStats=()=>{const s=[...t].sort((a,b)=>a-b);const q=x=>s[Math.floor(x*(s.length-1))];return {frames:s.length,p50:q(0.5),p90:q(0.9),p95:q(0.95),over50:s.filter(x=>x>50).length,max:q(1)}}})();
```

- **Perfetto** (X-03, B-07 on Android): System tracing on the phone, opened in ui.perfetto.dev (03 s12.1).
- **F3 overlay** (TA-32, PR #344), used only for draw calls and triangles. It is hidden until F3 is pressed, or "Performance overlay (F3)" in the lower left corner of the pause menu is tapped (every build mounts it, APP-05); while shown it gives one line per second, `fps | frame avg / worst ms | process | sim worst | draw | tri | mem static, video`, and on web prints that line to the browser console as `PERF_OVERLAY ...`. `worst` is the longest frame of the second, a time: `draw` and `tri` are still one sample per second. It gives no p95 and no tier, its static-memory figure reads `n/a` in release builds.
- **NetLimiter** (Windows), for Firefox only: DevTools there has fixed presets and none is 20 Mbit/s (they include Regular 4G / LTE at 4 Mbit/s, DSL at 2 and Wi-Fi at 30). Set DL Limit on `firefox.exe` to 2.5 MB/s. NetLimiter is paid after a trial; a router bandwidth limit is the free way.

Menu paths that a row marks "not confirmed here" were not checked against the tool's documentation: the tester notes the path used.

## What rows wait on

A row whose task or other item below is not done stays empty (not N-A, not FAIL). Once it has merged, a missing feature is a FAIL.

| Rows | Wait on |
|---|---|
| Any row that needs a match from the menu (`B`, `W`, `M`, `D`, `V`, `X`) | APP-04 |
| First run into Mission 1 (`P0-1` to `P0-3`, `W-09`) | GD-30, APP-03 |
| Web shell, storage, stall, orientation (`W-01`, `W-04` to `W-09`); map packs on web | UX-31, TA-28 |
| Touch flight on a phone (all phone match rows) | UX-06 |
| Month question for boundary years (`C-01`, run C) | UX-35 |
| Online, friends, chat, report, deletion, unlocks (`C-02` to `C-05`; Run M on phone and web) | UX-26, UX-35, NET-36, UX-40 |
| Mobile tiers, battery saver, thermal, resume, haptics (`M-04` to `M-07`) | UX-33 |
| Vibration (`M-07`) | `permissions/vibrate` in the Android export preset (UX-33) |
| Deck keyboard, cap rule, cloud (`D-03`, `D-04`, `D-06`, `V-06`) | UX-34, REL-01 |
| Store pages and own-site URL (`P0`, `W-01`, `PT`, `B-05`) | REL-01, REL-02, REL-03 |
| Draw calls and triangles (`B-02`, `B-03`) | TA-32 and APP-05 (both merged: the overlay is in every build, with a pause-menu toggle for phones) |
| Resolved quality tier (`M-02`, `D-01`) | the resolved tier display (UX-33) |

## Assumptions to confirm

- Firefox and Edge run on the PC-mid hardware with the Web-desktop budget column; 01 s8.2 has no column for them.
- The 3 GB device runs both builds: native rows (`-N`) use the Android-mid column, Chrome rows (`-C`) the Web-mobile column. It is not a 01 s8.2 reference device.
- "Boundary year" for the month question (06 s9.5) is taken as current year minus 13, 16 or 18, from the ADR-08 bands.
- A p95 up to 17.0 ms (33.5 ms) counts as 60 fps (30 fps), because a capped build sits on the limit and the timer jitters.

## Doc notes (not resolved here; the rows record them)

- Time to menu on web: 06 s9.1 gives 12 s for later runs, 01 s8.2 gives 20 s (`W-09`, `B-06`).
- Downshift: 03 s13 (10 s average over target by 25 % for 20 s) and 06 s9.3 (p90 over 1.3 x budget for 20 s); UX-33 says the first to fire steps once (`M-05`, `D-06`).
- End of the 120 s reconnect window: 06 s9.1 offers "Rejoin"; APP-04's acceptance_append returns to the menu with a reason (`W-06`).
- Deck with an external pad: the 06 s9.4 Deck row says Deck glyphs, the Glyphs row maps by pad name (`D-02`).
- Text size: 06 s10 A11Y-04 reads as font size, Valve's Deck rule as character height (`V-03`).
- R3 s3 says the default Deck configuration runs at 30 fps; 01 s8.2 targets 60 (`V-04` uses 30, `B-01` uses 60).
- 06 s9.3 gives the mobile cap as 30 with 60 optional on HIGH; 03 s13 gives HIGH 60 target, uncapped.

## Completeness check

Every 06 s9 table row (35 rows in s9.0 to s9.5) appears on at least one sheet under its own topic, and the six Deck Verified items appear on `steam-deck.csv`. The check is repeated whenever 06 s9 changes; a row added to 06 s9 needs a sheet row here.
