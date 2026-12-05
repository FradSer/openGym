# 2026-11-04 Screenshot Index

Only PNG files that exist on disk are listed. Fresh captures are real simulator or Vite demo output; no image was edited.

## Original React web (VITE_DEMO=1, 390x844, agent-browser)

- `web-2026-11-04/web-home.png` (56109 bytes, fresh capture)
- `web-2026-11-04/web-plan-routines.png` (40983 bytes, fresh capture)
- `web-2026-11-04/web-plan.png` (61931 bytes, fresh capture)
- `web-2026-11-04/web-stats.png` (50725 bytes, fresh capture)

## Native SwiftUI (iPhone 18 Pro, XCTest XCUIScreen)

- `iphone-2026-11-04/exercises.png` (239217 bytes, fresh capture)
- `iphone-2026-11-04/history.png` (192647 bytes, fresh capture)
- `iphone-2026-11-04/home.png` (246473 bytes, fresh capture)
- `iphone-2026-11-04/plan.png` (252351 bytes, fresh capture)
- `iphone-2026-11-04/settings.png` (247155 bytes, fresh capture)
- `iphone-2026-11-04/stats.png` (289315 bytes, fresh capture)

## Apple-default reference app (`DuoReference`, zero Duo-specific code)

Built from a bare SwiftUI `TabView` + `List` + `NavigationStack` + SF Symbols.
The system alone docks a vertical tab-bar capsule on the right edge. This is the
visual target for openGym. Source: `iOS/DuoReference/`.

- `duo-reference-2026-11-04/ref-display-1.png` (274221 bytes, outer display 1398x2034)
- `duo-reference-2026-11-04/ref-display-3.png` (106123 bytes, inner display 2007x2853, black)

## iPhone Duo: openGym final build (four poses, outer display)

The final build renders one bare system `TabView` in every pose, with the same
view hierarchy as `DuoReference`: no pose branch, no custom sidebar, no split
`ArrangementView`, no posture capsule. All four shots show the system vertical
tab bar docked on the right edge; the small md5 differences are only the status
bar clock minute. Source: `iOS/OpenGymNative/DuoAdaptation.swift`,
`OpenGymNativeApp.swift`.

- `duo-current-2026-11-04/opengym-closed-outer.png` (372216 bytes, fresh capture)
- `duo-current-2026-11-04/opengym-fullyOpen-outer.png` (371916 bytes, fresh capture)
- `duo-current-2026-11-04/opengym-partiallyOpen-outer.png` (372239 bytes, fresh capture)
- `duo-current-2026-11-04/opengym-tabletop-outer.png` (372216 bytes, fresh capture)

## iPhone Duo: earlier custom-sidebar build (archive, four poses x outer/inner display)

Kept for comparison. These show the now-removed 2x3 custom grid and floating
posture capsule that hid the system vertical tab bar on expanded poses.

- `duo-2026-11-04/duo-closed-inner.png` (106123 bytes, fresh capture)
- `duo-2026-11-04/duo-closed-outer.png` (371139 bytes, fresh capture)
- `duo-2026-11-04/duo-fullyOpen-inner.png` (106123 bytes, fresh capture)
- `duo-2026-11-04/duo-fullyOpen-outer.png` (298309 bytes, fresh capture)
- `duo-2026-11-04/duo-partiallyOpen-inner.png` (106123 bytes, fresh capture)
- `duo-2026-11-04/duo-partiallyOpen-outer.png` (297860 bytes, fresh capture)
- `duo-2026-11-04/duo-tabletop-inner.png` (106123 bytes, fresh capture)
- `duo-2026-11-04/duo-tabletop-outer.png` (292598 bytes, fresh capture)

## Earlier archive (2026-11-01/02)

- `01-onboarding.png` (191911 bytes, earlier archive)
- `02-home-demo-data.png` (368464 bytes, earlier archive)
- `02-home.png` (256701 bytes, earlier archive)
- `03-plans.png` (255370 bytes, earlier archive)
- `03-scheduled-workout-demo.png` (236466 bytes, earlier archive)
- `04-history.png` (183694 bytes, earlier archive)
- `04-workout-completed-demo.png` (226153 bytes, earlier archive)
- `05-stats.png` (288803 bytes, earlier archive)
- `06-more.png` (168256 bytes, earlier archive)
- `13-start-workout-sheet.png` (167831 bytes, earlier archive)
- `14-active-workout-manual.png` (254574 bytes, earlier archive)

## Capture method and limits

- Original web: `VITE_DEMO=1 npx vite --host 127.0.0.1 --port 5173`, mobile viewport and in-app HashRouter navigation.
- Native iPhone 18 Pro: `ScreenshotCaptureUITests` taps each tab and writes `XCUIScreen.main.screenshot().pngRepresentation`; see `iphone-2026-11-04/report.txt`.
- Apple-default reference: `xcrun simctl install/launch ch.opengym.duoreference`, then `simctl io --display=1/3 screenshot`. No Duo APIs in that app.
- iPhone Duo: `simctl launch ... -OPENGYM_DUO_POSE <pose>` then `simctl io --display=1 screenshot`. `OPENGYM_DUO_POSE` is now only a launch-condition label and screenshot name; the app no longer reads it, because the system owns posture. Outer display is 1398x2034; inner display is 2007x2853 and stays black when the simulator is closed.
- The four shots are launch-condition labels, not simulated physical hinge `onHingeChange` events; `simctl` has no public hinge-state verb.
- Physical device hinge geometry, real `reservedRegions` values, Split View with another app, VoiceOver focus order and the cover accessory callback still require Apple device validation.
- Current build, core test and Duo UI test results are in `docs/PARITY-2026-11-04.md` and `docs/IPHONE-DUO.md`.
