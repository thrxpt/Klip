<h1 align="center">
  <br>
  <img src="Klip/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="Klip" width="128">
  <br>
  Klip
  <br>
</h1>

<h3 align="center">Fix Thai &amp; English text typed on the wrong keyboard layout</h3>

<p align="center">
  <a href="https://github.com/thrxpt/Klip/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/release/thrxpt/Klip.svg?size=sm&amp;mode=dark"><img alt="Latest release" src="https://shieldcn.dev/github/release/thrxpt/Klip.svg?size=sm&amp;mode=light"></picture></a>
  <a href="https://github.com/thrxpt/Klip/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/thrxpt/Klip.svg?variant=secondary&amp;size=sm&amp;mode=dark"><img alt="CI" src="https://shieldcn.dev/github/ci/thrxpt/Klip.svg?variant=secondary&amp;size=sm&amp;mode=light"></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/badge/macOS-14%2B.svg?variant=secondary&amp;logo=apple&amp;size=sm&amp;mode=dark"><img alt="macOS 14+" src="https://shieldcn.dev/badge/macOS-14%2B.svg?variant=secondary&amp;logo=apple&amp;size=sm&amp;mode=light"></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/thrxpt/Klip.svg?variant=ghost&amp;size=sm&amp;mode=dark"><img alt="MIT License" src="https://shieldcn.dev/github/license/thrxpt/Klip.svg?variant=ghost&amp;size=sm&amp;mode=light"></picture></a>
</p>

**Klip** is a native macOS menu bar utility that fixes Thai and English text typed on the wrong keyboard layout. For example, `l;ylfu` becomes `สวัสดี` and `แนพพำแะ` becomes `correct`.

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
