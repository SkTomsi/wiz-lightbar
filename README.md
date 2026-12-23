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

Click the menu icon again, press Escape or click outside to close the panel. More Colors opens the macOS Colors window. Settings remain on your Mac under `local.wizbar.app`. Status polling and the outside-click listener run only while the panel is open; closing the panel or sleeping the display stops them. Opening the panel refreshes the lights immediately.

```sh
swift test
```

## MCP server

Lightbar embeds a localhost-only MCP (Streamable HTTP, JSON-RPC 2.0) server so an AI client can control your WiZ bulbs. It starts automatically on launch; use More → Stop MCP Server / Start MCP Server and More → MCP Port… to toggle it or change the port (default `8888`). The endpoint is `http://127.0.0.1:8888/mcp` (it listens only on loopback).

Configure an MCP client with:

```json
{
  "mcpServers": {
    "lightbar": {
      "url": "http://127.0.0.1:8888/mcp"
    }
  }
}
```

Tools: `list_lights`, `discover_lights`, `get_light`, `set_power`, `set_brightness`, `set_temperature`, `set_color`, `set_scene`, `add_light`, `remove_light`, `rename_light`. Controls accept an optional `ip` to target one bulb or apply to all. If your bulbs use WiZ local security, set the `udp_signing_key` from the WiZ app under More → Set Signing Key… so signed commands work over MCP too.

## Website

```sh
cd website
npm ci
npm run dev
```

The website is hosted on Cloudflare Pages at **https://lightbar.sktomsi.lol**. The app ZIP is uploaded with the website and remains outside Git.

To deploy using your existing Cloudflare login:

```sh
./scripts/deploy-website.sh
```

Run `./scripts/package-release.sh` first when updating the app. The deploy script verifies the download checksum, builds Astro locally and uploads static assets directly to Pages. `website/wrangler.jsonc` contains the Pages project configuration; the custom domain is attached to the Pages project. Extracted `.app` folders and Finder metadata are excluded from uploads. There are no GitHub build or deployment workflows.

## License

[MIT](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md) for dependency licenses and the WizzController protocol reference. Lightbar is independent and not affiliated with WiZ, Signify or Apple.
