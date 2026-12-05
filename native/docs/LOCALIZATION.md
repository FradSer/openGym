# Native English and Simplified Chinese

The native iOS interface supports English (`en`) and Simplified Chinese (`zh`, Apple locale `zh-Hans`). The language picker offers these two reviewed languages. Other existing translation packs remain in the repository; they are not advertised as complete native interfaces. A previously stored unsupported language displays English without rewriting the saved preference. Chinese variants display Simplified Chinese in this phase.

## Presentation and data boundaries

- `NativeLocalization` resolves the selected language, bundle, dates, taxonomy, and app-owned messages. `TrainingStore` updates the presentation context after reading or successfully saving preferences.
- SwiftUI literals use the string catalog. Known dynamic keys use `lookup`; formatted non-view messages use `string(String.LocalizationValue)`, preserving the full sentence and format arguments. `GymLocalization` receives the same bundle and locale from the app for core error presentation.
- Raw storage keys, exercise IDs, API routes, numeric data, units, and existing records keep their contracts. User names, routine names, custom exercise names, notes, credentials, and server-authored content are not translated. New app-provided template names use the selected language; template matching recognizes the known English/Chinese names without renaming saved routines.
- System image accessibility names, stepper action suffixes, permission prompts, and external system panels follow the iOS app/system language. `en.lproj/InfoPlist.strings` and `zh-Hans.lproj/InfoPlist.strings` contain the existing permission purposes in both languages. No permission, entitlement, network action, or notification is enabled by localization.
- A language change updates presentation without resetting the root view identity, discarding drafts, cancelling tasks, or migrating workout data. Native navigation titles and search prompts explicitly observe the selected locale so cached system chrome updates with the page.

## Resources and upstream content

`iOS/Resources/Localizable.xcstrings` contains complete reviewed English/Simplified Chinese values, including previously extracted entries. Required keys and their source paths are recorded in `localization-coverage.json`; catalog size is not a runtime screen-coverage claim.

Existing UI translations and exercise text come from the pinned local upstream files under `frontend/src`. Provenance for exact upstream UI matches is retained. Intentional native wording corrections are recorded as `nativeOverrides`, including the original source key and the chosen English/Chinese text. Regeneration preserves authored translations and legacy language packs.

- `ExerciseNames.json` retains 18 real or derived upstream packs. The Chinese pack covers all 5,632 built-in exercise IDs. Custom names take precedence.
- All 103 built-in body-part, equipment, muscle, and category terms have English/Chinese display labels. Filters and storage continue to use the original identifiers.
- `ExerciseInstructions.json` mirrors the actual upstream Chinese instructions: **1,324 exercises / 7,710 steps**. English instructions remain available for all 5,632 catalog exercises.
- Upstream has no Chinese exercise-description pack and lacks Chinese instructions for some exercises. The Chinese detail view does not silently mix these English paragraphs into its main content. It offers a labelled, initially collapsed **English original** disclosure. Expanding it is an explicit choice; untranslated prose is not presented as a Chinese translation.
- Original body artwork, all 333 paths and four viewBoxes, is unchanged. No exercise media is copied by this workflow.

## Generation and regression checks

From the repository root:

```sh
node native/scripts/localization-check.mjs
node native/scripts/localization-build.mjs --check --extract-path "$EXTRACT_PATH"
```

`EXTRACT_PATH` is the current app target's `Objects-normal/arm64` directory containing the Swift compiler's per-source `.stringsdata` JSON. Build the current iOS simulator target first. `SWIFT_EMIT_LOC_STRINGS=YES` is set on the app target. Unused string-symbol generation is disabled because this project uses natural-language and formatted keys; strings continue to compile and load normally. See Apple's [build settings reference](https://developer.apple.com/documentation/xcode/build-settings-reference).

Run the generator without `--check` to refresh resources and coverage after reviewing new translations. The check mode never writes output files. It compares the bundled name/instruction resources with the actual local upstream packs.

The generator uses a balanced Swift literal scanner for App/Core source and compiler facts for typed interpolations. It excludes the generated exercise-data JSON from UI-key extraction. It records source hashes and distinguishes compiler-only interpolation expressions from fixed text. It does not invent format argument types or translate arbitrary runtime sentences with regular expressions.

The checker rejects:

- Missing, empty, or unfinished English/Chinese values, including extracted entries.
- Missing required source keys, leaked opaque keys, Chinese characters in English values, and mismatched format arguments.
- Unrecorded changes to upstream-derived wording.
- Invalid exercise IDs or empty/non-Chinese instruction steps.

Retained languages receive structural checks; their presence is not a completeness claim. English count labels use forms such as `Exercises: N` and `Completed sets: N` where practical. Compact workout prescriptions retain their established notation.

## Verification scope

Runtime receipts are collected on the independent i18n QA Duo `E8F02659-5D5C-4193-8864-71AF6612DA71`. The original Duo and Phone are not test targets. The selected-language case keeps Chinese system launch arguments while switching the app between English and Chinese, checks localized destinations/details/errors, and verifies both preferences after a cold restart. It writes only QA onboarding/language preferences; rejected weight input must not create training data.

The English plan/training/review regression uses a separately named QA routine and eight independent persisted-data checkpoints. Source, final results, screenshots, failed attempts, and device/data boundaries must be read together; static completeness does not prove every screen, VoiceOver behavior, permission dialog, physical posture, or external service.

Static checks cover **2,680 complete entries per reviewed language**, **2,557 required source keys**, and **1,831 compiler key facts**. The compiled English/Chinese bundles match every catalog value, with no missing or mismatched entries. Core verification passed **385 tests in 26 suites**.

Selected simulator acceptance passed both the bilingual switching/restart case and the final English plan/training/review case. The latter passed all eight persisted-data gates, two process restarts, and an additional check of 219 visible application text/button labels with no Chinese or opaque-key leaks. Native system stepper action suffixes are excluded from that language check. The final completion summary was also visually checked on the narrow Duo window; its full English metric names are readable. Existing QA records and their relative order were preserved throughout the final flow.

The English completion summary uses a grid with a scaled minimum column width; it reduces the number of columns as space becomes limited, retaining all metric names and values. Accessibility text sizes use a vertical layout. Actual narrow-Duo captures determine whether the text is readable; a functional test pass alone does not establish layout quality.

Source snapshots, selected screenshot/AX pairs, exact runtime results, retained failed attempts, and data boundaries are recorded in [the verification evidence](../iOS/screenshots/i18n-2026-11-07/results.json).
