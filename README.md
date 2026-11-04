# Lightbar

A little light. Right at hand.

A small native macOS menu bar app for WiZ smart bulbs, with a minimal Astro + Tailwind download page at **lightbar.sktomsi.lol**.

<img src="assets/Lightbar.png" width="128" alt="Lightbar app icon" />

## Download

Get the universal ZIP from the [landing page](https://lightbar.sktomsi.lol) or [GitHub Releases](https://github.com/SkTomsi/wiz-lightbar/releases). It supports Apple silicon and Intel Macs running **macOS 26+**.

This is an **unsigned beta**: the app has an ad-hoc integrity signature, not an Apple Developer ID signature or notarization. macOS may block first launch. Review the source or build locally if you prefer. The website and release notes disclose this limitation.

Unzip, drag Lightbar.app into Applications, and open it. Look for the lightbulb in the menu bar. Allow local network access when asked. Connect your Mac and bulbs to the same network; enable WiZ LAN control if needed. Refresh to discover bulbs or use More → Add Light to enter an IPv4 address.

## Controls

Power, brightness, 2200–6500 K white temperature, RGB color, saved names, and group power. Twelve WiZ presets: Cozy, Focus, Night, Sunset, Fireplace, Ocean, Romance, Forest, Party, Relax, TV, and Candle. Supported features and temperature ranges vary by bulb.

The panel uses Apple's NSGlassEffectView, AppKit NSSlider controls and system glass buttons. Click the menu icon again, press Escape, or click outside to close it. More Colors opens the macOS Colors window and applies changes automatically.

Lightbar talks to bulbs over local UDP port 38899, using getPilot and setPilot. Settings stay in UserDefaults under `local.wizbar.app` (kept stable for early users). No accounts, cloud control, analytics, schedules or background login item. Forget removes a saved entry; later discovery can find that light again.

## Build the app

Requires Xcode 26 / Swift 6 or newer with the macOS 26 SDK. No third-party runtime dependencies.

```sh
./scripts/build-app.sh
open dist/Lightbar.app
```

Build the universal beta, ZIP and checksums:

```sh
./scripts/package-release.sh
```

The package command also populates `website/public/downloads/`, which is ignored in Git. `VERSION` controls the release tag and ZIP filename. `SIGNING_IDENTITY` is optional for a Developer ID build; public notarization is a separate future step. Release scripts currently label downloads as unsigned beta.

```sh
swift test
```

Tests cover protocol encoding, saved data, the actual AppKit control hierarchy, transparent space around glass, and menu-icon dismissal ordering. Hardware behavior needs WiZ bulbs on your LAN.

## Build the website

```sh
cd website
npm ci
npm run dev
npm run build
```

Astro static output with Tailwind v4's Vite plugin, self-hosted DM Sans and Instrument Serif, an interactive illustration, accessible controls, metadata, privacy page, and download verification. No analytics or external font requests. Build the app package first to include the download in the static output.

The Astro Docs MCP was queried for integration setup. Tailwind Shades MCP generated the ember theme and contrast pairs in `website/src/styles/theme.css`. The website is hosted with Sites; custom domain records are documented in `docs/DOMAIN.md` once returned by hosting.

## Releases and deployment

GitHub Actions tests and builds a universal macOS ZIP on main changes, then publishes a prerelease if VERSION has not been released yet. A separate workflow checks the website. Update VERSION, website download metadata, and release notes together for the next beta. Existing release assets are never overwritten by CI.

## License and attribution

Original source and artwork: [MIT](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for fonts, build tools, and acknowledgements.

Inspired by [WizzController](https://github.com/yvvvl/WizzController). Inspected its protocol and scene catalog; no upstream Python source or assets are bundled. Lightbar is independent and not affiliated with WiZ, Signify, or Apple.
