# CSP Linux Installer (Unofficial)

An unofficial, community-made installer for **Clip Studio Paint** on Linux.
It sets up a pinned Wine runtime, the Windows components Clip Studio needs,
optional CJK fonts, and launchers for both the painting app and the CLIP
STUDIO dashboard.

This is a workaround, not the official installer: it runs the official
Clip Studio Paint *Windows* installer under Wine on your own machine.

> Not affiliated with CELSYS. Clip Studio Paint and CLIP STUDIO are trademarks
> of CELSYS, Inc. You need your own license and the official installer.

## Status

The GUI, local server, and the install pipeline (bundled Wine, prefix,
Winetricks components, WebView2, compatibility patches, CJK fonts, launchers,
desktop entries, manifest) are implemented; a few optional optimizations are
not ported yet — see "Not yet ported" below.

## What it does

- Prepares a Wine prefix dedicated to Clip Studio Paint.
- Downloads a pinned, checksum-verified Wine 11.4 runtime (WoW64 build, so no
  system Wine and no 32-bit/multilib libraries are needed).
- Installs the Winetricks components CSP needs: Microsoft corefonts, VC++ 2022,
  .NET 4.8, DXVK and VKD3D (installing `cabextract` first if it is missing).
- Installs Wine Gecko, the native `dcomp` component that makes the WebView2
  login/store panels render, and the mfplat/mfreadwrite/winegstreamer patches
  that restore video export.
- Installs the WebView2 runtime that the CLIP STUDIO dashboard and login use.
- Optionally installs CJK fonts (WenQuanYi Micro Hei, Source Han Sans) inside
  the prefix — no system font packages are touched.
- Runs the official Clip Studio Paint installer in a window and waits for you.
- Creates two launchers: `csp` for painting and `clip-studio` for the dashboard,
  plus matching application-menu entries and icons.
- Writes an install manifest and a persistent log so you can see exactly what
  happened.

## Requirements

- Linux (Arch/CachyOS is the primary target).
- `bash`, `curl` or `wget`, `tar`, `sha256sum`.
- `socat` or `busybox` for the local UI server (only needed for the GUI).
- A Chromium-family browser for the installer window (Firefox is the
  fallback); the `--cli` mode works without a browser.
- Roughly 2 GB of free disk space (Wine + WebView2 + CSP + optional fonts).
- Your own Clip Studio Paint license, and a version choice or installer file.

## Layout

```text
install.sh   entry point (GUI by default, --cli for terminal)
core/        reusable installer/UI/server/runtime logic (app-agnostic)
app/         CSP-specific definition: app.conf, csp.sh, fonts.sh, launch.sh
```

## Features

- GUI installer window (chromeless browser app mode) with a hero/setup screen,
  live progress screen, completion screen and error screen
- Official clipstudio.net palette (`#ffffff`/`#f8f8f8` surfaces, `#333` text,
  `#ff8417` actions) — light-only, because the official site ships no dark theme
- "Unofficial" badge plus an explicit disclaimer in the window
- Official Clip Studio Paint icon in the header and as the favicon
  (see `core/ui/assets/NOTICE`)
- CSP version selection: the perpetual lines (v1–v5) plus the latest v5
  update-pass build, and a custom path/URL
- Detects an existing install and offers **Update**, **Update Wine**,
  **Reinstall** instead of a blind reinstall
- Optional CJK font support: **None / Fast (WenQuanYi) / Full (Source Han Sans) /
  Both**, preselected from your locale and changeable later
- Live progress bar, live log, Cancel, and a Continue hint for the official
  installer step
- Persistent install log and manifest
- Two launchers: `clip-studio` (dashboard: sign in, materials, license
  activation) and `csp` (Paint)
- Reusable `core/` for future non-native Linux app installers

## Where things live

| What | Where |
|------|-------|
| App, downloads, Wine runtime, prefix | `~/.local/share/clip-studio/` |
| Settings | `~/.config/csp-rc` |
| Launchers | `~/.local/bin/csp`, `~/.local/bin/clip-studio` |
| Downloads, logs, state, private helpers | `~/.cache/csp-install/` |
| Install manifest | `~/.cache/csp-install/install-manifest.txt` |
| Install log | `~/.cache/csp-install/csp-install.log` |

## Usage

One-line install (no clone needed):

```bash
curl -fsSL https://raw.githubusercontent.com/XionBlueraven/csp-linux/main/install.sh | bash
```

Piping that URL runs `install.sh` alone; it notices the rest of the project is
missing, downloads `main.tar.gz` into `~/.cache/csp-install/src/`, unpacks it
and re-runs from there. If the download fails it tells you to clone instead.
This one-liner only works once the repository is published on GitHub.

Or from a clone:

```bash
git clone https://github.com/XionBlueraven/csp-linux.git
cd csp-linux
./install.sh
```

Options:

```bash
./install.sh --cli         # interactive terminal installer
./install.sh --dry-run      # show what would happen, change nothing
./install.sh --verbose      # stream command output
./install.sh --system-wine  # use your distro's Wine instead of the bundled one
./install.sh --help
```

The GUI is served on `127.0.0.1` with a one-time token and opened in a browser
app window. Closing the window does not stop an install already running in the
terminal.

### Updating

With an existing installation the GUI offers, instead of a blind reinstall:

- **Update** — refresh launchers, config and manifest only (no downloads).
- **Update Wine** — re-download the bundled Wine runtime and run `wineboot -u`
  on the existing prefix; CSP itself and the fonts are untouched.
- **Reinstall** — run the full pipeline again.

## Versions and licenses

Choose the version that matches your license. Perpetual licenses cover only
their own `x.0.x` branch; newer versions may require a subscription or an
update pass. Sign in and activate through the **CLIP STUDIO** dashboard (the
installer opens this by default at the end), not through Paint directly.

Listed versions (from `app/app.conf`):

| ID | Version | License |
|----|---------|---------|
| 521 | v5.2.1 | latest — subscription or update pass |
| 504 | v5.0.4 | perpetual v5 (5.0.x only) |
| 4010 | v4.0.10 | perpetual v4 (4.0.x only) |
| 308 | v3.0.8 | perpetual v3 (3.0.x only) |
| 206 | v2.0.6 | perpetual v2 (2.0.x only) |
| 1132 | v1.13.2 | last perpetual v1 |

Interim minor updates are intentionally not listed; use the custom installer
path/URL option if you need one.

## CJK fonts

| Option | What you get | Cost |
|--------|--------------|------|
| None | No CJK fonts installed | none |
| Fast | WenQuanYi Micro Hei | ~2 MB, no noticeable startup cost; Chinese-centric glyph variants |
| Full | Source Han Sans | ~90 MB, accurate JP/KR glyph shapes, adds noticeable startup time |
| Both | Source Han Sans for locale-correct glyphs + WenQuanYi for fallback | largest |

Fonts are installed **inside the Wine prefix only** — no system font packages
are installed or removed. Assets are downloaded from their upstream sources
with pinned SHA-256 checksums.

## Troubleshooting

- **Login or store panels are blank** — the WebView2 runtime or the `dcomp`
  patch did not apply. Re-run the install (or **Update Wine**) and check the
  log; patches are fetched from the community CSP-on-Linux project and verified
  against pinned checksums.
- **The app starts slowly** — the Full CJK option adds noticeable startup
  time; switch to Fast or None.
- **Something else** — open `~/.cache/csp-install/csp-install.log` and attach
  it to an issue. The completion/error screens have a **View log** button, and
  the log is shown live during the install.

## Not yet ported

- FreeType bundling (only relevant for rendering parity; not needed to run Wine
  with the default WoW64 build)
- Thumbnail and prewarm optimizations
- `--uninstall` flow (the GUI offers Update / Update Wine / Reinstall instead)

## Development

```bash
bash -n install.sh core/*.sh app/*.sh core/ui/cgi-bin/*.cgi core/ui/cgi-bin/job.sh
node --check core/ui/app.js
./install.sh --dry-run
```

## Credits

- Wine, winetricks and the font projects are external projects with their own
  licenses.
- The compatibility knowledge (Wine pin, WebView2 setup, registry settings)
  comes from the community Clip Studio-on-Linux work; the code here is an
  original rewrite, not a copy.

## Notes

- The GUI/server runs only on `127.0.0.1`.
- The header icon and favicon are official Clip Studio Paint assets used only
  to identify the app; they are © CELSYS and are not covered by this
  project's MIT license (`core/ui/assets/NOTICE`).

## License

MIT (see `LICENSE`).
