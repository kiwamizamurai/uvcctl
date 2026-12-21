# Contributing

Thanks for helping. Bug reports with hardware details are the most useful contribution.

## Report a camera

Run `uvcctl doctor` and paste the output into a [camera report](../../issues/new?template=camera-report.yml). The report contains no serial numbers. Add what worked and what did not.

## Develop

```sh
swift build
swift test
UVCCTL_HW=1 swift test --filter HardwareTests
```

Requirements: macOS 14 or later, Swift 5.9 or later. Most tests need no camera.

## Rules

- No comments in Swift sources. Use clear names, small functions and tests. `scripts/check-no-comments.sh` enforces this in CI.
- Everything user-facing is English: CLI messages, README and docs.
- Camera frames must only go to endpoints the user registered. No telemetry, no default network calls.
- Add or update tests for behaviour changes. Pure logic belongs in testable functions, not in commands.
- Keep the MCP server on the latest published specification only.

## Pull requests

Keep them focused, describe how you verified the change, and say which camera you tested on if it touches USB or AVFoundation code.
