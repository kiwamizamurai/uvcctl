# Examples

| File | Use |
| --- | --- |
| `yolo.py` | Object detection with [ultralytics](https://github.com/ultralytics/ultralytics): `uvcctl preview --exec "python3 examples/yolo.py {frame}" --every 300ms` |
| `yolo-seg.py` | Instance segmentation with masks: `uvcctl detector add yolo --exec "python3 examples/yolo-seg.py {frame}"` |
| `yolo-live.py` | Real-time instance segmentation, model loaded once: `uvcctl detector add yolo --exec "python3 examples/yolo-live.py yolo11m-seg.pt" --live` |
| `notify.sh` | macOS notification on an event: `uvcctl watch --detect humans --when person --run examples/notify.sh` |
| `webhook-receiver.py` | Print webhook events: `uvcctl watch --detect motion --when motion --webhook http://127.0.0.1:9000` |
