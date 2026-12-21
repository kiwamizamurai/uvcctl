# Releasing

## One-time setup

1. Create a public repository named `homebrew-tap` under the same account or organization as this repository. Homebrew resolves `brew install <owner>/tap/uvcctl` to `<owner>/homebrew-tap`.
2. Create a fine-grained personal access token that can write contents of that one repository only, and save it as the Actions secret `HOMEBREW_TAP_TOKEN` in this repository.

Without the secret, the release still publishes the GitHub release and the `homebrew` job reports a notice and does nothing.

## Release

1. Update `uvcctl` version in `Sources/uvcctl/MCP.swift` and add a section to `CHANGELOG.md`.
2. Tag and push: `git tag v0.2.1 && git push origin v0.2.1`.
3. The `Release` workflow checks that the tag matches the declared version, runs the tests, builds a universal binary, signs it ad hoc, writes the archive and its SHA-256, attests its provenance, publishes the GitHub release, and updates `Formula/uvcctl.rb` in the tap.

## Check the formula locally

```sh
scripts/test-render-formula.sh
scripts/render-formula.sh <owner> uvcctl <version> <sha256> > uvcctl.rb
```

`brew style` and `brew audit --strict` pass on the generated formula when it is placed in a tap.
