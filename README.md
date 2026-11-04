# Lightbar

A native macOS menu bar utility for WiZ smart bulbs. Power, brightness, white temperature, RGB color and twelve presets — over your local network, without an account.

## Repository

- `Sources/`, `Tests/`, `Package.swift` — the macOS app and its tests.
- `assets/`, `scripts/` — original icon artwork and local packaging tools.
- `website/` — the Astro + Tailwind landing page, ready for your Cloudflare deployment.

## Build the app

Requires macOS 26+ and Xcode 26 / Swift 6 or newer.

```sh
./scripts/build-app.sh
open dist/Lightbar.app
```

Create a universal Apple silicon + Intel download and copy it into the website:

```sh
./scripts/package-release.sh
```

The ZIP, checksum and download metadata are written to `website/public/downloads/`. Generated downloads are ignored by Git; publish them with your Cloudflare site, not GitHub Releases. Nothing builds or publishes automatically on GitHub.

This is an **unsigned beta**: the app has an ad-hoc integrity signature, but no Developer ID signing or Apple notarization. macOS may block first launch.

## Use

Open Lightbar and allow local network access. Keep your Mac and WiZ bulbs on the same network. Refresh to discover lights, or use More → Add Light to enter an IPv4 address. Enable WiZ LAN control if needed. Controls and scene support depend on the bulb model.

Click the menu icon again, press Escape or click outside to close the panel. More Colors opens the macOS Colors window. Settings remain on your Mac under `local.wizbar.app`.

```sh
swift test
```

## Website

```sh
cd website
npm ci
npm run dev
```

For Cloudflare Pages, use `website` as the project root, `npm run build` as the build command and `dist` as the output directory. Run the app packaging command before deploying, so the download files are included. Set the custom domain to `lightbar.sktomsi.lol` in Cloudflare. No temporary Sites hosting configuration is needed.

## License

[MIT](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for dependency licenses and the WizzController protocol reference. Lightbar is independent and not affiliated with WiZ, Signify or Apple.
