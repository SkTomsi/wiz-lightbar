A little light. Right at hand.

Lightbar is a small native macOS menu bar utility for WiZ smart lights.

- Discover lights on your local network or add one by IPv4 address.
- Control power, brightness, white temperature, RGB color and twelve WiZ presets.
- Save local names and control power for all saved lights.
- Native Liquid Glass panel, AppKit sliders and a custom app icon.
- No account, cloud service, analytics or third-party app runtime dependencies.

## Download

`Lightbar-0.1.0-beta.1-universal.zip` supports Apple silicon and Intel Macs running macOS 26 or newer. Unzip it and move Lightbar.app to Applications. The app lives in the menu bar and needs local network access.

**Unsigned beta:** this package is ad-hoc signed for local integrity, not Developer ID signed or notarized by Apple. macOS may block first launch. Review the source or build locally if you prefer; a standard notarized release will require an Apple Developer identity. Never disable Gatekeeper globally.

To verify the ZIP, download SHA256SUMS.txt beside it and run `shasum -a 256 -c SHA256SUMS.txt` in that folder.

Colors, white-temperature range and scenes depend on the WiZ bulb model. LAN discovery may be blocked by VPNs or client-isolated Wi-Fi. Physical bulb behavior still needs broader hardware testing.
