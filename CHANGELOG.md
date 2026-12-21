# Changelog

## 0.2.0

- Added `preview` with an info overlay, grid, detection boxes, menu bar and keyboard and mouse control.
- Added `capture`, `stream` (MJPEG), `timelapse` and `watch`.
- Added detectors: faces, humans, animals, text, classify, barcodes, hands, poses, documents, rectangles, saliency and motion; custom detectors through `--exec`.
- Added instance masks (`masks`, `foreground`), foreign-object detection (`anomalies`), polygon and colour support in the overlay format, and `analyze` to run a detector on an image file and render the result.
- Added `detector add|list|remove` to register your own detector commands by name.
- Added `record` (H.264 video), `--notify` for events and a camera controls panel in the preview.
- Changed the LLM translator to translate one string per request, which small and large models both handle.
- Added live detectors (`--live`, `detector add --live`): a long-running process keeps its model loaded, which makes real-time segmentation with YOLO practical.
- Added `--track`, event triggers (`--when`, `--run`, `--webhook`) and live translation.
- Added `ask` and `endpoint` for OpenAI-compatible vision language model servers.
- Added `preset` and `agent` to restore camera settings on hotplug.
- Added `doctor` and an MCP server for protocol version 2026-07-28.
- Fixed the UVC 1.5 control bit positions for privacy and simple focus.

## 0.1.0

- Initial release: list, controls, get, set, reset.
