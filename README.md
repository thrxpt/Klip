<h1 align="center">
  <br>
  <img src="Klip/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="Klip" width="128">
  <br>
  Klip
  <br>
</h1>

<p align="center">
  <strong>Fix Thai and English text typed on the wrong keyboard layout.</strong>
</p>

<p align="center">
  <a href="https://github.com/thrxpt/Klip/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/release/thrxpt/Klip.svg?size=sm&amp;mode=dark"><img alt="Latest release" src="https://shieldcn.dev/github/release/thrxpt/Klip.svg?size=sm&amp;mode=light"></picture></a>
  <a href="https://github.com/thrxpt/Klip/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/thrxpt/Klip.svg?variant=secondary&amp;size=sm&amp;mode=dark"><img alt="CI" src="https://shieldcn.dev/github/ci/thrxpt/Klip.svg?variant=secondary&amp;size=sm&amp;mode=light"></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/badge/macOS-14%2B.svg?variant=secondary&amp;logo=apple&amp;size=sm&amp;mode=dark"><img alt="macOS 14+" src="https://shieldcn.dev/badge/macOS-14%2B.svg?variant=secondary&amp;logo=apple&amp;size=sm&amp;mode=light"></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/thrxpt/Klip.svg?variant=ghost&amp;size=sm&amp;mode=dark"><img alt="MIT License" src="https://shieldcn.dev/github/license/thrxpt/Klip.svg?variant=ghost&amp;size=sm&amp;mode=light"></picture></a>
</p>

Type `l;ylfu` and get `สวัสดี`. Type `แนพพำแะ` and get `correct`.

Klip is a macOS menu bar app for Apple Silicon and Intel Macs. It checks words locally with macOS dictionaries, so your typing never leaves your Mac.

## Features

- Fixes wrong-layout words as you type and switches your keyboard layout to match.
- Converts the last word or selected text with `Shift+Delete` (`⇧⌫`), and switches back on a second press.
- Undoes an automatic fix with `Delete` (`⌫`) and adds that word to your ignore list.
- Pauses in password fields and skips URLs, emails, file paths, and code.
- Supports **Thai Kedmanee** and **Thai Pattachote**, custom words, and per-app rules in **Settings**.

## Install

Install with Homebrew:

```bash
brew install --cask thrxpt/tap/klip
```

Or download the DMG from [GitHub Releases](https://github.com/thrxpt/Klip/releases) and drag `Klip.app` into `/Applications`.

Release builds are not notarized with an Apple Developer ID, so clear quarantine once before you open Klip:

```bash
xattr -dr com.apple.quarantine /Applications/Klip.app
```

On first launch, click **Grant Access** in the menu bar popover. Open **System Settings**, go to **Privacy & Security**, and enable **Klip** under **Accessibility**.

If you are migrating once from an older ad-hoc build, remove and re-add **Klip** in **Accessibility**. Self-signed releases keep your Accessibility permission across future updates.

## License

[MIT](LICENSE)
