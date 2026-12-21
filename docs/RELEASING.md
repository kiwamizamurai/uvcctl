# Releasing

## One-time setup

1. Create a public repository named `homebrew-tap` under the same account or organization as this repository. Homebrew resolves `brew install <owner>/tap/uvcctl` to `<owner>/homebrew-tap`.
2. Generate a key pair with `ssh-keygen -t ed25519 -N "" -f tap_key`, add `tap_key.pub` to the tap repository as a deploy key with write access (`gh repo deploy-key add tap_key.pub --allow-write -R <owner>/homebrew-tap`), and save `tap_key` as the Actions secret `HOMEBREW_TAP_DEPLOY_KEY` in this repository (`gh secret set HOMEBREW_TAP_DEPLOY_KEY < tap_key`). Delete the local key files afterwards.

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
