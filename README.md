<p align="center">
  <img src="assets/logo.svg" alt="uvcctl" width="440">
</p>

`uvcctl` controls UVC (USB Video Class) cameras on macOS: zoom, pan/tilt, focus, exposure, white balance and more. It also turns the camera into a programmable sensor: capture frames, stream MJPEG, run object detection or OCR, ask a vision language model what it sees, translate text live, and expose everything to AI agents over MCP.

macOS gives apps no public API for most UVC controls. `uvcctl` talks to the camera over USB control transfers, so it works while another app is streaming video. No root, no kernel extension, no third-party runtime.

## Contents

- [Install](#install)
- [Camera controls](#camera-controls)
- [Live preview](#live-preview)
- [Capture, stream and time-lapse](#capture-stream-and-time-lapse)
- [Detection, OCR and tracking: `watch`](#detection-ocr-and-tracking-watch)
- [Vision language models: `ask`](#vision-language-models-ask)
- [Live translation](#live-translation)
- [Presets and hotplug](#presets-and-hotplug)
- [MCP server for AI agents](#mcp-server-for-ai-agents)
- [Configuration and privacy](#configuration-and-privacy)
- [Troubleshooting](#troubleshooting)
- [Development](#development)

## Install

Requires macOS 14 or later and a UVC-compliant camera.

With Homebrew:

```sh
brew install kiwamizamurai/tap/uvcctl
```

This installs the universal binary and the zsh, bash and fish completions.

From a release: download `uvcctl-<version>-macos-universal.tar.gz` from the [Releases](../../releases) page, check it against the `.sha256` file and put the binary on your `PATH`.

```sh
shasum -a 256 -c uvcctl-<version>-macos-universal.tar.gz.sha256
tar -xzf uvcctl-<version>-macos-universal.tar.gz
install -m 755 uvcctl /usr/local/bin/uvcctl
```

The binary is ad-hoc signed, not notarized. If Gatekeeper blocks it, run `xattr -d com.apple.quarantine /usr/local/bin/uvcctl`.

From source (Swift 5.9 or later):

```sh
swift build -c release
install -m 755 .build/release/uvcctl /usr/local/bin/uvcctl
```

Shell completion:

```sh
uvcctl --generate-completion-script zsh > ~/.zfunc/_uvcctl
uvcctl --generate-completion-script bash
uvcctl --generate-completion-script fish
```

Camera frames need Camera permission. macOS asks the first time you run `preview`, `capture`, `stream`, `watch` or `ask` from a terminal.

## Camera controls

```sh
uvcctl list
uvcctl controls
uvcctl get zoom
uvcctl set zoom 2
uvcctl set pan-tilt 7200 -3600
uvcctl set brightness -20
uvcctl reset --all
uvcctl names
```

Options such as `-d <name|vid:pid|index>` and `--json` go after the subcommand. Values are checked against the camera's own minimum, maximum and step before anything is sent.

- Automatic modes that block a manual value (auto white balance, autofocus, auto exposure) are switched off for you. Pass `--force` to skip the checks.
- When a camera refuses a request, the UVC request error code is read back and explained.
- `controls` lists what the firmware really implements. Many cameras advertise controls they reject; `list` shows how many are usable.

## Live preview

```sh
uvcctl preview
uvcctl preview --detect faces
uvcctl preview --detect text --every 500ms
uvcctl preview --exec "python3 yolo.py {frame}" --track person
```

| Key | Action |
| --- | --- |
| `+` / `-` | Zoom |
| Arrow keys | Pan / tilt |
| `h` | Go home |
| `i`, `1`-`4` | Info overlay, and each corner |
| `g` | Cycle grid |
| `d` | Toggle detector |
| `a` | Ask the vision model |
| `p` | Camera controls panel: a slider per control, toggles for the automatic modes, reset to defaults |
| `s` | Save snapshot to `~/Pictures/uvcctl` |
| `f`, `t` | Full screen, keep on top |
| `?` | Help |
| `q`, `Esc` | Quit |

Scroll to zoom, drag to pan and tilt, double-click to go home. Every action is also in the menu bar.

The four corners show the camera, resolution and measured fps; time; zoom, pan, tilt, exposure and white balance; and detector status. Detections are drawn as boxes with labels, and model answers appear as a caption. `--no-hud` starts without the overlay.

## Capture, stream and time-lapse

```sh
uvcctl capture -o shot.jpg
uvcctl capture --format png --size 2160 -o shot.png
uvcctl capture -o - | other-tool
uvcctl stream --port 8080
uvcctl timelapse -o frames --interval 10s --duration 2h
uvcctl record -o clip.mp4 --duration 30s
```

`record` writes H.264 to `.mov` or `.mp4`; Ctrl-C stops it and still finishes the file. `timelapse` writes `frame-00001.jpg` and so on; turn the folder into a video with `ffmpeg -framerate 30 -i frames/frame-%05d.jpg out.mp4`.

`--size` picks the capture height: `480`, `720`, `1080` or `2160`.

`stream` serves MJPEG at `/stream`, a single frame at `/snapshot.jpg`, and a small viewer at `/`. It binds to `127.0.0.1` and rejects requests with a foreign `Host` header, which blocks DNS rebinding. Use `--host 0.0.0.0` only on a network you trust: anyone who can reach the port can watch.

## Detection, OCR and tracking: `watch`

`watch` analyzes frames in a loop and prints one JSON line per result.

```sh
uvcctl watch --detect faces
uvcctl watch --detect classify --every 2s
uvcctl watch --detect text --translate-to Japanese
uvcctl watch --detect motion --when motion --run 'say "movement"'
uvcctl watch --exec "python3 detect.py {frame}" --track person
uvcctl analyze photo.jpg --detect anomalies --render out.png
```

Built-in detectors use Apple Vision and need no downloads:

| Detector | Finds |
| --- | --- |
| `faces`, `humans`, `animals` | Boxes around faces, people and animals |
| `text` | OCR with a box per line |
| `classify` | Scene labels as a caption |
| `barcodes` | QR codes and barcodes, labelled with their content |
| `hands`, `poses` | Hands (left or right) and full-body poses |
| `documents`, `rectangles` | Sheets of paper, screens and other rectangles |
| `masks`, `foreground` | Per-instance cut-outs of people, or of any foreground object, filled with a colour |
| `anomalies` | The odd one out among similar objects (for example a stone among coffee beans), in red with a score |
| `saliency` | Where people would look first |
| `motion` | Changed regions between frames |
 OCR reads English and Japanese by default; set `UVCCTL_OCR_LANGS` (for example `en-US,fr-FR`) or `UVCCTL_OCR_LEVEL=fast` to change that. The first OCR call in a process loads the model and can take half a minute.

### Bring your own detector

`uvcctl` ships no models. Anything that prints JSON can be a detector, so YOLO, SAM, anomalib, Florence or your own script plug in without changes to `uvcctl`. Register it once under a name:

```sh
uvcctl detector add yolo --exec "python3 examples/yolo-seg.py {frame}"
uvcctl detector list
uvcctl watch --detect yolo
uvcctl preview --detect yolo --every 300ms
uvcctl analyze photo.jpg --detect yolo --render out.png
```

Or pass `--exec` directly.

### Real time: keep the model loaded

A plain `--exec` command starts for every frame, so a Python model reloads each time. For real time, keep the process running with `--live`. It receives one JSON line per frame on stdin and answers one JSON line on stdout, so the model loads once:

```sh
uvcctl detector add yolo --exec "python3 examples/yolo-live.py yolo11m-seg.pt" --live
uvcctl preview --detect yolo --every 30ms
```

```json
{"path": "/tmp/uvcctl-123-live.jpg", "width": 1280, "height": 720}
```

YOLO11m-seg on an Apple M4 answers in about 50 ms per frame (around 20 detections per second) including masks. A stalled or crashed detector is restarted automatically.

The command's stdout may contain other text, such as download progress: the last line that is valid JSON is used.

 The frame is passed as a JPEG path (substitute `{frame}`), or on stdin if the command has no placeholder. The environment also has `UVCCTL_FRAME`, `UVCCTL_FRAME_WIDTH` and `UVCCTL_FRAME_HEIGHT`. Print JSON on stdout.

The native format uses normalized coordinates with a top-left origin. `polygon` draws a filled mask, and `color` is a name or `#rrggbb`:

```json
{"boxes":[{"x":0.1,"y":0.2,"w":0.3,"h":0.4,"label":"cat","score":0.9,
           "polygon":[[0.1,0.2],[0.4,0.2],[0.25,0.6]],"color":"orange"}],
 "text":[{"at":"bottom","value":"a cat on a desk"}]}
```

Common formats are accepted as they are: ultralytics (`name`, `confidence`, `box.x1..y2`, `segments` or `polygon`), COCO (`bbox: [x, y, w, h]`), `xyxy` arrays, Roboflow centre boxes, and the wrappers `detections`, `predictions`, `results` and `objects`. Pixel coordinates are normalized using the frame size. Plain text becomes a caption. A box without a label draws only its mask.

Where the models live:

| Need | Project | Notes |
| --- | --- | --- |
| Detection, instance segmentation | [ultralytics](https://github.com/ultralytics/ultralytics) | Weights download on first use. AGPL-3.0: uvcctl only runs it as a separate command |
| Segment anything | [SAM 2](https://github.com/facebookresearch/sam2), [MobileSAM](https://github.com/ChaoningZhang/MobileSAM) | Apache-2.0; checkpoints on GitHub and [Hugging Face](https://huggingface.co) |
| Anomaly detection trained on good samples | [anomalib](https://github.com/open-edge-platform/anomalib) | Apache-2.0; export the anomaly map as polygons |
| Drawing styles | [supervision](https://github.com/roboflow/supervision) | MIT; the look uvcctl follows |

Examples are in [`examples/`](examples).

### Events and tracking

- `--when <label>` fires when a matching box appears. `--notify` shows a macOS notification. `--run <command>` runs a shell command with the event JSON in `$UVCCTL_EVENT`, `--webhook <url>` posts it, and `--cooldown` rate-limits both.
- `--track <label>` drives pan and tilt to keep the largest matching box centred. Use `--invert-pan` or `--invert-tilt` if your camera moves the other way.
- A failing or slow detector never stops the loop. `--timeout` kills a detector that runs too long.

## Vision language models: `ask`

One OpenAI-compatible client covers local and hosted servers: Ollama, llama.cpp `llama-server`, LM Studio, mlx-vlm, vLLM and OpenAI itself.

```sh
uvcctl endpoint add local --preset ollama --model qwen2.5vl --make-default
uvcctl endpoint list
uvcctl endpoint models local
uvcctl endpoint test local

uvcctl ask "What is on the desk?"
uvcctl ask "Read the label" --image label.jpg
cat frame.jpg | uvcctl ask "Describe this" --image -
```

Presets: `ollama`, `llamacpp`, `lmstudio`, `mlx`, `vllm`, `openai`. Without `--model`, the first model the server lists is used. An API key is read from the environment variable named by `--key-env`, and never stored.

A local model that works well on an Apple Silicon Mac with 24 GB of memory:

```sh
llama-server -hf ggml-org/gemma-3-12b-it-GGUF --port 8089 --ctx-size 8192
uvcctl endpoint add local --url http://127.0.0.1:8089/v1 --make-default
```

`ggml-org/Qwen2.5-VL-7B-Instruct-GGUF` is a lighter alternative (about 5 GB). Models of a few hundred million parameters answer too poorly to be useful.

## Live translation

`watch` and `preview` translate recognized text when you pass `--translate-to <language>`. The original text stays in each box as `original`.

```sh
uvcctl watch --detect text --translate-to Japanese
uvcctl watch --detect text --translate-to ja --translator libretranslate:http://localhost:5000
```

The default translator asks your configured vision endpoint. `libretranslate:<url>` talks to a [LibreTranslate](https://github.com/LibreTranslate/LibreTranslate) server. Results are cached, so unchanged text is translated once.

## Presets and hotplug

```sh
uvcctl preset save desk
uvcctl preset list
uvcctl preset show desk
uvcctl preset load desk
uvcctl preset load desk --wait
uvcctl preset delete desk

uvcctl agent install desk
uvcctl agent install desk --dry-run
uvcctl agent status
uvcctl agent uninstall
```

`agent install` writes a launchd agent that re-applies the preset every time the camera is plugged in. Cameras forget their settings when unplugged; this brings them back. `--dry-run` prints the plist without installing it.

## MCP server for AI agents

```sh
uvcctl mcp
```

A Model Context Protocol server on stdio, implementing protocol version `2026-07-28` (stateless: no `initialize` handshake; clients call `server/discover`). Add it to a client such as Claude Desktop or Claude Code:

```json
{"mcpServers": {"camera": {"command": "uvcctl", "args": ["mcp"]}}}
```

| Tool | What it does |
| --- | --- |
| `list_cameras` | Connected cameras |
| `list_controls` | Controls with values and limits |
| `get_control` | Read a control |
| `set_control` | Change a control |
| `reset_controls` | Restore defaults |
| `capture` | Return a frame as an image |
| `detect` | Run a built-in detector |
| `ask` | Ask a configured vision endpoint |

Every tool carries `readOnlyHint`, `destructiveHint`, `idempotentHint` and `openWorldHint`. Only `ask` sends data off the computer, and only to an endpoint you registered.

## Configuration and privacy

Settings live in `~/.config/uvcctl/config.json` (override with `UVCCTL_CONFIG`): endpoints, presets, translator and HUD options.

- Camera frames only go to endpoints you registered yourself. Nothing is sent anywhere by default and there is no telemetry.
- When an endpoint is not on this computer, `uvcctl` says so before sending.
- API keys come from environment variables and are not written to the config.
- `doctor` prints no serial numbers, so its output is safe to paste into an issue.

## Troubleshooting

```sh
uvcctl doctor
```

prints the version, macOS version, cameras, supported controls and video modes. Paste it into your issue.

- Some controls are advertised but rejected by the firmware (often `focus`, `roll`, relative pan/tilt). `uvcctl` reports the reason the camera gives.
- `white-balance` needs `white-balance-auto` set to `0`; `exposure-time` needs a manual `ae-mode`. These are handled automatically.
- Camera permission denied: allow your terminal under System Settings, Privacy & Security, Camera.

## Contributing

Camera reports are the most helpful contribution: run `uvcctl doctor` and open a [camera report](../../issues/new?template=camera-report.yml). See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).

## Development

```sh
swift build
swift test
UVCCTL_HW=1 swift test --filter HardwareTests
```

Most tests need no camera; the hardware tests run only with `UVCCTL_HW=1`. The sources contain no comments by project convention: names and tests carry the intent.

CI builds a universal binary and runs the tests on every push. Pushing a tag like `v0.2.0` builds and publishes a GitHub Release.

## License

MIT
