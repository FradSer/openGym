# Native product contract

The independent SwiftUI app helps users plan training, record sets and review saved workouts. Its Health-style presentation organizes existing capabilities; it does not add medical measurements, diagnoses, readiness scores or recovery advice. The native app and the existing Capacitor app keep separate containers. Importing a backup is an explicit replacement, not automatic migration or synchronization.

## Stable destinations

- **Today:** current training context, explicit Start or Resume, real quick highlights, week selection, check-in, bodyweight and training frequency.
- **Plans:** saved routines, schedules, templates and plan editing. Targets remain distinguishable from the generated sets recorded in a workout.
- **Progress:** History and Statistics, including saved workout review and supported trends.
- **Exercises:** catalogue search, filters, exercise details and supported custom exercise management.
- **Settings:** existing preferences, permissions, account/service entry points, data tools, About and licenses. Visual grouping must preserve every existing entry and stored value.

The redesign preserves training completion and undo, timers, saving, history editing, units, goals, permissions, data validation and destructive-action confirmation. It must not silently change stored training data or make an unconnected service appear connected. The [coverage matrix](../docs/UI-COVERAGE.md) remains the detailed capability and limitation reference; this document is not a feature-completeness claim.

## Presentation constraints

Direction A uses category SF Symbols, occasional hero halos, opaque 24pt cards and system glass chrome. It was selected over a dense dashboard and illustration-led direction for clear training actions and readable recorded values. Implementation details, accessibility behavior and category colors belong in [DESIGN.md](DESIGN.md).

The frequency view represents 12 weeks / 84 days. A dash means zero workouts; short bars distinguish one, two and three or more. Selection shows the exact count. Muscle-filtered counts include primary and secondary catalogue targets with a completed corresponding exercise; frequency is not intensity or recovery.

Body diagrams preserve all 333 upstream SVG paths and all four original viewBoxes: male/female, front/back. Render the original geometry with native SwiftUI paths; do not substitute invented silhouettes or infer medical information from highlighted regions. Preserve the MuscleMap MIT attribution in the repository-root [NOTICE.md](../../NOTICE.md).

Accessibility sizes, 44pt controls, wrapping, non-color status cues and Reduce Transparency behavior are requirements. Device and simulator evidence must identify its revision and scope. A build, parser check or screenshot alone does not establish training persistence, physical fold behavior, permissions, VoiceOver focus or background support. See [README.md](README.md) for build and verification procedures.
