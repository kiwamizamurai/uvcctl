import json
import sys

from ultralytics import YOLO

model = YOLO(sys.argv[1] if len(sys.argv) > 1 else "yolo11n-seg.pt")
device = "mps"

for line in sys.stdin:
    request = json.loads(line)
    result = model(request["path"], verbose=False, device=device)[0]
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
    print(json.dumps(items), flush=True)
