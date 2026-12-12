# Screenize automation

Run the executable inside the app bundle. All paths in requests must be absolute. The executable writes one JSON object per stdout line. It opens no network listener. Grant access only to a client that you trust with local project paths, recorded content and the ability to initiate live actions.

## Entry points

| Invocation | Purpose |
| --- | --- |
| `Screenize --tools` | Print command names, descriptions, required fields and nested JSON schemas. |
| `Screenize --call TOOL JSON` | Execute one request and exit. Exit code 0 indicates success. |
| `Screenize --agent` | Read JSON Lines, one request at a time. Capture state lasts until stop, cancel or EOF. |
| `Screenize --mcp` | Serve MCP tools over stdin and stdout. |

An MCP client can launch the app binary directly. Use the actual absolute path for your build.

```json
{
  "mcpServers": {
    "screenize": {
      "command": "/Applications/Screenize.app/Contents/MacOS/Screenize",
      "args": ["--mcp"]
    }
  }
}
```

The server supports initialize, ping, tools/list, tools/call and initialized notifications. Calls are serial. A tool failure returns JSON in text content with `isError` set to true. JSON Lines responses echo the supplied `id` and contain either `result` or `error` with a stable `code` and readable `message`.

## Record, edit and export

Run the following commands against an unused package path. Select a source ID from the first response. The host must have Screen Recording access. A rehearsal requires a window. A direct capture may use a display.

```bash
BIN=/Applications/Screenize.app/Contents/MacOS/Screenize
"$BIN" --call sources_list '{}'
"$BIN" --call project_create '{"project":"/tmp/Walkthrough.screenize","name":"Product tour"}'
"$BIN" --call capture_record '{"project":"/tmp/Walkthrough.screenize","revision":0,"sourceID":"window:123","mode":"rehearsal","seconds":6,"fps":60}'
"$BIN" --call project_read '{"project":"/tmp/Walkthrough.screenize"}'
```

For open-ended capture use one persistent process. Send each request when the corresponding action should occur. Starting and stopping in separate invocations does not share state.

```jsonl
{"id":1,"tool":"capture_start","arguments":{"project":"/tmp/Walkthrough.screenize","revision":1,"mode":"direct","sourceID":"display:1","systemAudio":true}}
{"id":2,"tool":"capture_status","arguments":{}}
{"id":3,"tool":"capture_pause","arguments":{"paused":true}}
{"id":4,"tool":"capture_pause","arguments":{"paused":false}}
{"id":5,"tool":"capture_stop","arguments":{}}
```

After reading the latest revision, patch the selected take. This example assumes a take of at least six seconds. Omitted settings survive. An array replaces the previous array in full. Check the camera and a rendered frame before committing to a longer export.

```jsonl
{"id":6,"tool":"project_edit","arguments":{"project":"/tmp/Walkthrough.screenize","revision":2,"change":{"edit":{"clips":[{"start":0.25,"end":2.5,"rate":1},{"start":3,"end":5.5,"rate":1.5}],"camera":{"strength":1.9,"hold":1.5,"manual":[{"start":0.1,"end":1.4,"zoom":1.6,"center":{"x":0.32,"y":0.68}}]},"style":{"backdrop":"lagoon","clicks":true}}}}}
{"id":7,"tool":"camera_plan","arguments":{"project":"/tmp/Walkthrough.screenize","times":[0,0.6,2]}}
{"id":8,"tool":"render_frame","arguments":{"project":"/tmp/Walkthrough.screenize","time":0.6,"output":"/tmp/Walkthrough-frame.png"}}
{"id":9,"tool":"render_export","arguments":{"project":"/tmp/Walkthrough.screenize","output":"/tmp/Walkthrough.mp4"}}
```

## Scripts and retakes

A script is a time-ordered array of steps. Times and durations are in seconds. A step starts at absolute script time `at`. Coordinates range from 0 to 1 with the lower-left corner at (0, 0). A click position survives window resizing, provided that the target still has the same relative layout. Optional area bounds describe a control with `low` and `high` points. Bounds guide the camera only.

```json
{
  "project": "/tmp/Walkthrough.screenize",
  "revision": 3,
  "change": {
    "scenario": [
      {"at": 0.8, "kind": "click", "point": {"x": 0.4, "y": 0.65}, "label": "Focus search"},
      {"at": 1.3, "kind": "text", "text": "Example", "duration": 0.9},
      {"at": 2.5, "kind": "key", "key": "return"},
      {"at": 3.1, "kind": "focus", "point": {"x": 0.5, "y": 0.4}, "duration": 1.6}
    ]
  }
}
```

Send the object above as `project_edit` arguments. Call `scenario_check` with the project path for a dry run. It rejects missing replacement text, overlaps between executable actions, invalid geometry and unknown keys. It does not verify the application's UI. Focus markers can overlap other steps. Review the target and script before calling `scenario_replay` with the current revision, window ID and its `expectedBundle` from `sources_list`. This action posts real input, including author-supplied text. Restore the initial app state first. Escape interrupts the running replay. Replay is synchronous and returns a new take on success.

| Step | Additional fields |
| --- | --- |
| click, rightClick, doubleClick | point |
| move | point for destination, duration |
| drag | point for start, to for destination, duration |
| scroll | point, signed delta in vertical pixels, optional duration |
| text | text, optional duration and point |
| key | key from return, tab, delete, space, left, right, down, up |
| wait | duration |
| focus | point, optional duration and area |

## Command reference

| Tool | Inputs and behavior |
| --- | --- |
| project_create | project, optional name and scenario. Fails if the destination exists. |
| project_read | project. Returns revision, scenario, activeID and all takes. |
| project_edit | project, revision, change. Can select a take by takeID, change name, replace scenario or patch edit in one write. |
| movie_import | project, revision, input, optional events in original media time. |
| legacy_import | project, revision, input pointing to a v4/v5 package. |
| sources_list | No arguments. Lists displays and windows with transient IDs. |
| capture_start | project, revision, sourceID, mode. Optional fps, systemAudio and microphone. Use a persistent connection. |
| capture_status | No arguments. Returns idle, recording or paused, with elapsed seconds while active. |
| capture_pause | paused boolean. Pauses both media and event timing. |
| capture_stop | No arguments. Finalizes the active take and publishes the project revision. |
| capture_cancel | No arguments. Cancels and discards unfinished media. EOF has the same effect on an open-ended recording. |
| capture_record | Same parameters as capture_start plus seconds from 0.1 through 3600. |
| scenario_check | project. Validate the script without posting input. |
| scenario_replay | project, revision, sourceID, expectedBundle and optional recording settings. |
| camera_plan | project, optional times. Each sample has a center and span. Magnification equals 1 / span. |
| render_frame | project, time, new PNG output path. |
| render_export | project, new MP4 or MOV output path. |

Clip ranges are half-open in source seconds. Playback rate is 0.25–4. Manual regions use edited seconds, must be ordered without overlap and accept 1–5×. Automatic strength is 1–4× and hold is 0.4–6 seconds. Inset is a fraction of each dimension from 0 to 0.25. Corners range from 0 to 0.2. Look up the complete schema with `--tools`.

Each mutating request after creation checks the revision. On `revision_conflict`, read the project, reconcile the changes and resubmit. An unpublished finished recording is preserved at the location reported by `unpublished_take`. Import it with the latest revision. The UI reloads external edits on reactivation or ⇧⌘R.
