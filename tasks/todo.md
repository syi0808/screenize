# Studio rewrite

- [x] Review the original scenario experiment, current capture flow and Recordly camera behavior.
- [x] Separate the scenario, recorded interactions, per-take edits and reproducible camera plan.
- [x] Connect the native recorder, editor, CLI and MCP tools to the same project operations.
- [x] Build the app, lint, run the unit suite and render synthetic walkthroughs.
- [x] Exercise the old package importer without modifying source footage.

## Review

Debug and Apple Silicon Release builds succeeded. The standalone XCTest suite passed. A synthetic edit exercised the app binary through JSON Lines and MCP. A separate walkthrough showed that a confirmation inside the same form could trigger unnecessary panning. The planner now holds that shot and a regression test covers it.

Live screen capture, audio hardware, event delivery, native playback and target-window replay still need the interactive checks in [the verification notes](../docs/studio.md).

## Native editor

- [x] Adopt the system toolbar, application commands, sidebar, inspector, menu bar controls and recording sheet.
- [x] Add a recent-project window, filmstrip scrubbing and direct manipulation of zoom and script coordinates.
- [x] Map edited times through cuts and rate changes, with tests covering seams and out-of-range times.
- [x] Exercise the offscreen editor with both appearances and generated footage.

The offscreen editor check covers selection, history, script isolation and native pane transitions. It does not exercise live capture permissions or deliver input to another application. See [the verification notes](../docs/studio.md) for the remaining desktop checks.
