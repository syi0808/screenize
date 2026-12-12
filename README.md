<p align="center">
  <img src="Screenize/Assets.xcassets/AppIcon.appiconset/icon_128x128.png" alt="Screenize" width="88">
</p>

# Screenize

A native macOS recording studio for repeatable product demos. Record a window once, edit the actions, then record another take from the script. The editor, command line and MCP server work on the same local project.

This branch contains a clean rewrite for macOS 13 or later. The original app and its releases remain available on [main](https://github.com/syi0808/screenize/tree/main). Do not install the old Homebrew release to try this branch.

## Build and launch

Open `Screenize.xcodeproj` and run the Screenize scheme, or build from a checkout with Xcode installed.

```bash
git clone --branch rewrite/studio https://github.com/syi0808/screenize.git
cd screenize
xcodebuild -project Screenize.xcodeproj -scheme Screenize -configuration Release \
  -derivedDataPath "$PWD/DerivedData" build
open DerivedData/Build/Products/Release/Screenize.app
```

No package downloads are required to build. The checked-in project is generated from `project.yml`. Run `xcodegen generate` after adding or moving source files. AVFoundation and Core Image handle playback and rendering. On hosts where the system decoder or encoder fails, export and PNG inspection can use a locally installed FFmpeg at `/opt/homebrew/bin/ffmpeg` or `/usr/local/bin/ffmpeg`.

## Native Mac workspace

Open a recent project from the welcome window, or drop a project or movie into the window. Drag the dividers to resize the takes sidebar and inspector. Screenize uses the system toolbar, appearance, accent color and standard menu commands.

| Shortcut | Action |
| --- | --- |
| ⌘N / ⌘O / ⌘I | Create a project, open one or import footage |
| ⌘R | Configure a recording, or stop the current capture |
| ⌃⌘S / ⌥⌘I | Toggle the sidebar or inspector |
| ⌘1 / ⌘2 / ⌘3 | Show Edit, Camera or Script |
| Space / ⌘B | Play or pause, or split the clip at the playhead |
| ⌘Z / ⇧⌘Z | Undo or redo an edit |
| ⌘E / ⇧⌘W | Export the movie or close the project |

Scrub the filmstrip to select a clip. The timeline scale slider changes how much time fits across the window. Click the Camera or Script lane to open its inspector. Select an automatic shot to customize its crop, or choose **Add at Playhead**. Drag the target over the original frame. The outline shows the final crop after edge clamping.

## Make a walkthrough

1. Choose **New Recording** to capture a display or window, or **Rehearse a Scenario** to capture one window and a script. Choose the location for a new `.screenize` package. Screen recording permission is required. Select 30 or 60 fps and optionally system audio or a microphone. Microphone capture requires macOS 15 or later.
2. Perform the walkthrough. Pause or stop from the window or menu bar. A rehearsal is a playable take immediately. Saving a rehearsal replaces the editable script. Earlier takes keep their original interactions.
3. Open **Script** to inspect the sequence, change timings, add, duplicate, reorder or remove actions. Typing markers require input monitoring or Accessibility access. Screenize does not capture typed characters. Supply demo text in the empty steps. Text you explicitly supply is stored in the project. Original video and audio can still contain sensitive content.
4. Reset the target app to its initial state. Review the script and choose **Replay & Record**. This sends real input to the selected window. Accessibility access is required. Escape interrupts replay. Changing the foreground target or covering an action point stops the run. A successful replay creates another take. Select an older take at any time.
5. In **Edit**, split at the playhead with ⌘B, reorder or remove clips, change source ranges and playback speed, adjust the canvas and mute audio. In **Camera**, change the maximum zoom or hold time and set manual regions. Use 1× for a wide shot. Use **Apply Clip** to commit trim and speed changes. Other edits save when applied. Undo and redo are available in the editor.
6. Export a new MP4 or MOV with ⌘E. Existing output files are protected. Use **Import** to add MOV, MP4 or M4V footage. Imported video needs interaction data or manual regions for camera movement.

## How framing works

The camera plans the full edit before playback. It groups nearby actions, frames the bounds of controls when Accessibility provides them, keeps large drags in view and holds still when the next action is already visible. Rapid jumps can widen a shot. Scrolling sustains an existing shot. Ordinary pointer movement alone does not start a zoom.

Crop boundaries interpolate with a quintic easing curve. The result at a timestamp is independent of frame rate and playback history. Replays draw a separate pointer from the action timings, hiding it during text entry. Direct recordings and rehearsals keep the native pointer.

The interaction-based approach was informed by [Recordly](https://github.com/webadderallorg/Recordly) and the [scenario recording experiment](https://github.com/syi0808/screenize/tree/senario-based-capture). The Swift implementation is independent.

## Automate

The app executable supports one-shot JSON commands, a persistent JSON Lines session and MCP over stdio. See the [agent guide](docs/automation.md) for the tool contract, examples, concurrency model and expected permissions.

```bash
BIN="$PWD/DerivedData/Build/Products/Release/Screenize.app/Contents/MacOS/Screenize"
"$BIN" --tools
"$BIN" --call project_create '{"project":"/tmp/Walkthrough.screenize"}'
"$BIN" --call project_read '{"project":"/tmp/Walkthrough.screenize"}'
```

## Compatibility and scope

- A v6 project stores a versioned manifest, editable script and independent takes with relative paths under `recording/`. Opening v4 or v5 offers to import a copy. This carries over the original video, trim range, embedded audio and available click stream. Legacy camera effects, separate audio sidecars and experimental scenario files stay in the old package.
- Replay uses window-relative coordinates. It does not relocate controls by title or navigate between apps. It supports clicks, double clicks, right clicks, movement, dragging, vertical scrolling, text, selected navigation keys, waits and focus markers. Resetting the application state is the author's responsibility.
- The editor targets the core capture, replay and export workflow. Some features of the original app, including GIF and ProRes presets, keystroke badges, translations and Sparkle updates, remain on the original branch. The website and old design notes describe that version.

## Verify

```bash
./scripts/lint.sh
xcodebuild -project Screenize.xcodeproj -scheme Screenize -destination 'platform=macOS' test
python3 scripts/smoke.py "$BIN"
```

The smoke test requires FFmpeg and ffprobe. It uses synthetic audio and video and never requests live capture or sends input. See [the design and verification notes](docs/studio.md) for the native recording checklist.

[Apache License 2.0](LICENSE) · [Yein Sung](https://github.com/syi0808)
