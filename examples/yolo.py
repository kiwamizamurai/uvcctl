import json
import sys

from ultralytics import YOLO

model = YOLO(sys.argv[2] if len(sys.argv) > 2 else "yolo11n.pt")
result = model(sys.argv[1], verbose=False)[0]
print(json.dumps([
    {
        "name": result.names[int(box.cls)],
        "confidence": float(box.conf),
        "box": dict(zip(("x1", "y1", "x2", "y2"), map(float, box.xyxy[0]))),
    }
    for box in result.boxes
]))
