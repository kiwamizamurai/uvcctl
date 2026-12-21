# Security policy

## Reporting

Please report vulnerabilities privately through GitHub's "Report a vulnerability" button on the Security tab, not in public issues.

## Scope

`uvcctl` controls a USB camera and can expose video. These areas matter most:

- `uvcctl stream` binds to `127.0.0.1` and checks the `Host` header. Binding elsewhere exposes the camera to that network by design and prints a warning.
- `--exec`, `--run` and `--webhook` run commands or send data that the user supplied. Frames reach only endpoints registered with `uvcctl endpoint add`.
- `uvcctl mcp` runs on stdio only and offers no network listener.
- API keys are read from environment variables and are never written to the config file.

## Supported versions

Only the latest release receives fixes.
