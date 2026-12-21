import json
import sys

from ultralytics import YOLO

model = YOLO(sys.argv[2] if len(sys.argv) > 2 else "yolo11n-seg.pt")
result = model(sys.argv[1], verbose=False)[0]
items = []
for i, box in enumerate(result.boxes):
    item = {
        "name": result.names[int(box.cls)],
        "confidence": float(box.conf),
        "box": dict(zip(("x1", "y1", "x2", "y2"), map(float, box.xyxy[0]))),
    }
    if result.masks is not None:
        item["polygon"] = result.masks.xy[i].tolist()
    items.append(item)
print(json.dumps(items))
