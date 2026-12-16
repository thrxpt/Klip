# Klip

A native macOS menu bar utility that fixes Thai and English text typed on the wrong keyboard layout. For example, `l;ylfu` becomes `สวัสดี` and `แนพพำแะ` becomes `correct`.

## Requirements

- macOS 14.0 (Sonoma) or later
- Apple Silicon or Intel Mac

## Install

### Homebrew

Install Klip with Homebrew.

```bash
brew install --cask thrxpt/tap/klip
```

### Manual DMG

1. Download `Klip-<version>.dmg` from [GitHub Releases](https://github.com/thrxpt/Klip/releases).
2. Open the disk image and drag `Klip.app` into `/Applications`.

### First launch and upgrades

Current release builds use an ad-hoc signature without an Apple Developer ID certificate. Clear the quarantine attribute before opening Klip for the first time.

```bash
xattr -dr com.apple.quarantine /Applications/Klip.app
```

When upgrading between ad-hoc signed builds, remove and re-add **Klip** in **System Settings -> Privacy & Security -> Accessibility**.

## Release

Pushing a `v*` tag to GitHub triggers `.github/workflows/release.yml` on the `xcode-27` runner. The workflow runs unit tests, builds a universal `.dmg`, publishes the GitHub Release, and updates `Casks/klip.rb` in `thrxpt/homebrew-tap` when the `HOMEBREW_TAP_TOKEN` repository secret is set.

Build and verify a release archive locally with `./scripts/release.sh`.

```bash
./scripts/release.sh 1.0.0
```

Set `DEVELOPER_ID_APP` and either `NOTARYTOOL_PROFILE` or `APPLE_ID`, `APPLE_TEAM_ID`, and `APPLE_APP_SPECIFIC_PASSWORD` to sign and notarize with an Apple Developer ID certificate.
