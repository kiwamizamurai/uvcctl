# Releasing

1. Update `uvcctl` version in `Sources/uvcctl/MCP.swift` and add a section to `CHANGELOG.md`.
2. Tag and push: `git tag v0.2.1 && git push origin v0.2.1`.
3. The `Release` workflow checks that the tag matches the declared version, runs the tests, builds a universal binary, signs it ad hoc, writes the archive and its SHA-256, attests its provenance and publishes the GitHub release.

## Homebrew

The tap `<owner>/homebrew-tap` pulls the release itself. Its `Update uvcctl` workflow runs every 30 minutes (and on demand with `gh workflow run uvcctl.yml -R <owner>/homebrew-tap`), reads the latest public release of this repository and writes `Formula/uvcctl.rb` and the README row with its own short-lived `GITHUB_TOKEN`.

No secret from this repository is needed, so nothing long-lived can leak from it. A new release reaches `brew install` within 30 minutes.
