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
