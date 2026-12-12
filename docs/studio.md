# Studio design and verification

## Project model

A v6 package contains a single `project.json` and one immutable local movie under `recording/` for each take. Media names use the take UUID. The manifest holds the active take, an independently editable scenario, per-take source events, ordered clip ranges, manual camera regions and canvas settings. A rehearsal supplies both a take and the next script. Replaying snapshots the script, records the times when actions are dispatched and appends a new take. A retake inherits framing preferences and styling. Clip cuts and manual shot times belong to the prior footage.

A write acquires an advisory lock on the package directory, verifies the revision, validates a candidate and atomically replaces the manifest. Movie copies are prepared before publication. A rejected update removes only its new copy. A finalized capture that loses the revision race remains recoverable at its reported temporary path. The GUI and both agent protocols use this same store.

## Modules

| Source | Responsibility |
| --- | --- |
| Domain | Project invariants, edit mapping, script validation, camera planning, pointer interpolation and package persistence |
| Capture | Content selection, screen and audio samples, pause accounting, input reduction, control geometry and replay |
| Media | Movie inspection, legacy import, AV composition, frame rendering and optional software export |
| Studio | Editor state, take selection, script and clip editing, preview, capture setup and timeline |
| Automation | Validated tool catalog, command dispatch, JSON Lines, MCP and machine-readable errors |

The media clock starts with the first complete screen frame. Pauses remove the same host-time interval from sample timestamps and event times. Stream callbacks share a serial queue. The editor and replay coordinator run on the main actor.

## Editor structure

SwiftUI owns the window toolbar, menu commands and recording sheets. AppKit's `NSSplitViewController` hosts the takes sidebar, editor and inspector. All three share one main-actor `StudioModel`. Only the transport and playhead marker subscribe to the playback clock. The sidebar and inspector remain independent of playback ticks.

The filmstrip and the target picker use original movie frames. `ClipPosition.resolve` maps the edited playhead through clips and speed changes for camera targeting. Script actions retain the original recording coordinates and clock. The manual zoom sheet shows the bounded viewport and validates the entire set of regions before saving. An in-memory cache limits thumbnail cost. Poster and thumbnail requests share a decoder queue and can reuse a working software fallback. On Macs without a Metal device, still images use an installed FFmpeg directly. AVPlayer attaches the edited movie on demand for scrubbing or playback.

## Time and framing

- Script time belongs to the next performance. Script edits can extend beyond the current movie.
- Source seconds belong to one take. A clip includes its start and excludes its end. An action is mapped once for each clip containing its onset. Rate changes scale both its time offset and duration.
- Edited seconds index preview, manual shot regions, camera samples, frame inspection and export.
- Core Graphics uses a global top-left origin. Convert at the source boundary into normalized, lower-left coordinates. Keep accessibility control geometry separate from the actual click point.
- Cluster related actions before planning transitions. Hold a composition when a new action stays inside its safe area. Widen around rapid jumps and long drags. A distant, well-separated interaction gets a new shot. The crop interpolates between valid rectangles, so intermediate frames also stay in bounds.
- The crop sampler has no mutable spring state. It finds the surrounding keys with a binary search. Manual shot envelopes blend over the automatic path. Pointer feedback and replay motion use the same edited clock.

## Verification

Run the tests with the Screenize scheme. If the Xcode test runner service is unavailable, build the standalone macOS test bundle and invoke XCTest directly.

```bash
BUILD=$(mktemp -d)
xcodebuild -project Screenize.xcodeproj -scheme Screenize -destination 'platform=macOS' \
  -derivedDataPath "$BUILD" build-for-testing
xcrun xctest "$BUILD/Build/Products/Debug/ScreenizeTests.xctest"
python3 scripts/smoke.py "$BUILD/Build/Products/Debug/Screenize.app/Contents/MacOS/Screenize"
```

The smoke test uses a generated six-second movie with a tone. It validates a three-second edit with two clip ranges, a speed change, automatic framing, a PNG still, both audio and video streams, stale-write rejection, protected output paths, legacy import and MCP tool discovery.

### Offscreen editor check

The following check uses a temporary project and a generated silent movie. It opens the native split controller without showing a window, switches appearance, reveals the inspector, splits a clip, verifies undo and redo, changes the script independently of the take, and closes the project. Use a Mac with a desktop session and FFmpeg installed. Run from the repository root in zsh or bash.

```bash
CHECK=$(mktemp -d)
ffmpeg -loglevel error -f lavfi -i testsrc2=size=960x540:rate=30 -t 6 -c:v libx264 "$CHECK/source.mp4"
swiftc Screenize/{Domain,Media,Capture,Automation,Studio}/*.swift scripts/check-editor.swift -o "$CHECK/check-editor"
"$CHECK/check-editor" "$CHECK/source.mp4"
```

For visual checks, switch between light and dark appearances with the editor open. Resize both dividers, hide and reveal each pane, scrub to a clip boundary, and drag the camera target to each corner. Check that the crop stays on the frame. Use the keyboard commands documented in the README and confirm that the editor has the same selection after reopening the inspector.

### Native recording checklist

Use disposable content in an isolated test window. These checks require a logged-in macOS desktop and permission grants.

1. Record a moving window and a second display. Check click alignment near all four edges. Repeat on a Retina display.
2. Enable system audio and, on macOS 15+, a microphone. Pause during speech and resume. Confirm that sound, clicks and video remain aligned.
3. Rehearse a form interaction. Verify that the movie is usable immediately and text steps have no recorded characters. Fill in sample text and restore the starting state.
4. Replay into that window. Check that Escape, changing the foreground app and covering a click target each stop the run. Ensure a completed retake leaves the previous cut intact.
5. Seek repeatedly through fast clicks, a large drag and a long idle section. Compare a PNG from the same edited time and the exported MP4. Repeat with a manual 1× region.
6. Use a second client to change a project revision while the editor is open. Confirm that stale saves fail and the latest state reloads.
