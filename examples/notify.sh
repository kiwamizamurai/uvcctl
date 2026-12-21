#!/bin/sh
label=$(printf '%s' "$UVCCTL_EVENT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["boxes"][0]["label"])')
osascript -e "display notification \"Detected: $label\" with title \"uvcctl\""
