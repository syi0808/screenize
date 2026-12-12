"""Exercise a built Screenize executable over both stdio protocols with synthetic A/V."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile


binary = Path(sys.argv[1]).resolve()


def launch(mode, requests):
    result = subprocess.run(
        [binary, mode],
        input="".join(json.dumps(item) + "\n" for item in requests),
        text=True, stdout=subprocess.PIPE, check=True, timeout=90,
    )
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    assert len(replies) == sum("id" in request for request in requests), replies
    return replies


def run(root):
    movie = root / "source.mp4"
    package = str(root / "Demo.screenize")
    output = root / "final.mp4"
    frame = root / "frame.png"
    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=960x540:rate=30",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "6", "-c:v", "libx264",
        "-pix_fmt", "yuv420p", "-c:a", "aac", movie
    ], check=True)
    events = [
        {"at": 1, "kind": "click", "point": {"x": 0.26, "y": 0.7}},
        {"at": 1.2, "kind": "click", "point": {"x": 0.27, "y": 0.72}},
        {"at": 3.6, "kind": "click", "point": {"x": 0.85, "y": 0.23}},
    ]
    edit = {"clips": [{"start": 0.5, "end": 2.5, "rate": 1}, {"start": 3, "end": 5, "rate": 2}],
            "camera": {"strength": 2}, "style": {"backdrop": "lagoon"}}
    steps = [
        ("project_create", {"scenario": events}),
        ("scenario_check", {}),
        ("movie_import", {"input": str(movie), "events": events, "revision": 0}),
        ("project_edit", {"change": {"edit": edit}, "revision": 1}),
        ("project_edit", {"change": {"name": "stale"}, "revision": 1}),
        ("camera_plan", {"times": [0, 0.7, 2.6]}),
        ("render_frame", {"time": 0.7, "output": str(frame)}),
        ("render_export", {"output": str(output)}),
    ]
    results = launch("--agent", [
        {"id": i, "tool": tool, "arguments": {"project": package, **arguments}}
        for i, (tool, arguments) in enumerate(steps)
    ])
    for i, reply in enumerate(results):
        assert reply["id"] == i
        if i == 4:
            assert reply["error"]["code"] == "revision_conflict", reply
        else:
            assert "result" in reply, reply
    assert results[5]["result"]["samples"][1]["crop"]["span"] == 0.5
    assert frame.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_type,width,height",
        "-of", "json", output
    ])
    media = json.loads(probe)
    assert abs(float(media["format"]["duration"]) - 3) < 0.06, media
    assert {track["codec_type"] for track in media["streams"]} == {"video", "audio"}, media
    tools = launch("--mcp", [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "project_read", "arguments": {"project": package}}},
    ])
    assert "tools" in tools[0]["result"]["capabilities"]
    names = {item["name"] for item in tools[1]["result"]["tools"]}
    assert {"scenario_replay", "capture_start", "project_edit", "render_export"} <= names
    assert json.loads(tools[2]["result"]["content"][0]["text"])["revision"] == 2
    check_legacy(root, package, movie, output)
    print(f"PASS · {len(names)} MCP tools · {media}")


def check_legacy(root, package, movie, output):
    legacy = root / "Original.screenize"
    inputs = legacy / "recording"
    inputs.mkdir(parents=True)
    (inputs / "recording.mp4").write_bytes(movie.read_bytes())
    (inputs / "metadata.json").write_text(json.dumps({
        "processTimeStartMs": 4200, "display": {"widthPx": 960, "heightPx": 540},
    }))
    (inputs / "clicks.json").write_text(json.dumps([
        {"type": "mouseDown", "processTimeMs": 5200, "x": 240, "y": 108},
        {"type": "mouseUp", "processTimeMs": 5260, "x": 240, "y": 108},
    ]))
    manifest = json.dumps({
        "version": 5, "media": {"videoPath": "recording/recording.mp4"},
        "timeline": {"trimStart": 0.25, "trimEnd": 4.0},
        "interop": {"recordingMetadataPath": "recording/metadata.json", "streams": {"mouseClicks": "recording/clicks.json"}},
    })
    (legacy / "project.json").write_text(manifest)
    original_export = output.read_bytes()
    results = launch("--agent", [
        {"id": 1, "tool": "legacy_import", "arguments": {"project": package, "input": str(legacy), "revision": 2}},
        {"id": 2, "tool": "render_export", "arguments": {"project": package, "output": str(output)}},
    ])
    project = results[0]["result"]
    assert len(project["takes"]) == 2 and project["revision"] == 3
    take = project["takes"][1]
    assert take["events"] == [{"at": 1, "kind": "click", "point": {"x": 0.25, "y": 0.8}}]
    assert take["edit"]["clips"] == [{"start": 0.25, "end": 4, "rate": 1}]
    assert (legacy / "project.json").read_text() == manifest
    assert "error" in results[1] and output.read_bytes() == original_export


if len(sys.argv) > 2:
    directory = Path(sys.argv[2]).resolve()
    directory.mkdir(exist_ok=False)
    run(directory)
else:
    with tempfile.TemporaryDirectory() as temporary:
        run(Path(temporary))
