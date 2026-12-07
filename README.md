# F360-linux

Run **Autodesk Fusion** (Fusion 360) on Linux under Wine, without a VM and without a Wine
virtual desktop. Fusion runs as a normal window, signs in through your browser, and the
viewport, Data Panel, and side panels all work.

Getting there takes three things stock Wine doesn't do yet:

- **Wine 12.0-rc1 or newer**: older Wine crashes Fusion with DXVK about a minute after
  sign-in, because of a bug in shared Direct3D sync objects that's fixed upstream
  ([Wine bug 60893](https://bugs.winehq.org/show_bug.cgi?id=60893)).
- **Two small Wine patches** (in [`patches/`](patches/)): one keeps Fusion's panels with
  the Fusion window, the other fixes an intermittent "Unable to sign in" error at startup.
- **The right settings**: DXVK, Fusion's OpenGL renderer, and Chromium flags for the
  embedded web views.

[`build-wine.sh`](build-wine.sh) builds that Wine into your home directory, and
[`fusion360.sh`](fusion360.sh) does the rest. No sudo, and your system Wine isn't touched.

> Not affiliated with or endorsed by Autodesk. You need your own Fusion account or license;
> the installer downloads Fusion from Autodesk's own servers.

## Status

Tested on CachyOS (Arch-based), KDE Plasma 6 on Wayland (Fusion runs through XWayland),
and an AMD RX 9060 XT with Mesa RADV, using the DXVK 3.2 release that winetricks installs.

| Works | Notes |
|---|---|
| Install and browser sign-in | Uses an `adskidmgr://` link handler |
| 3D viewport | Fusion's OpenGL renderer (`VirtualDeviceGLCore`) |
| Data Panel, Home, embedded web pages | Needs DXVK, which needs Wine 12+ |
| Browser/Comments panels | Stay attached to Fusion with patch 0001 |
| Sign-in on every launch | Needs patch 0002 (otherwise intermittent "Unable to sign in") |

Not tested yet: NVIDIA and Intel GPUs, GNOME and other desktops, Debian/Ubuntu/Fedora.
Reports are welcome. Please include your distro, desktop, and GPU.

## Requirements

- x86-64 Linux with a Vulkan driver (Mesa RADV or ANV, or NVIDIA's driver)
- An X11 session or XWayland (KDE and GNOME on Wayland both include XWayland)
- About 15 GB free: Wine source and build (about 4 GB, can be deleted afterwards), and
  the Fusion prefix (about 12 GB)
- `winetricks`, `curl`, `cabextract`, `python3`, `xdg-utils`

### Build dependencies

Wine's usual build dependencies, plus the MinGW cross compilers.

**Arch / CachyOS / Manjaro**

```bash
sudo pacman -S --needed base-devel git flex bison mingw-w64-gcc winetricks cabextract curl python xdg-utils \
  libx11 libxext libxrandr libxi libxcursor libxcomposite libxinerama libxkbcommon wayland \
  freetype2 fontconfig gnutls vulkan-icd-loader vulkan-headers mesa libpulse alsa-lib \
  gst-plugins-base-libs sdl2 libcups
```

**Debian / Ubuntu** (untested)

```bash
sudo apt install build-essential git flex bison gcc-mingw-w64 winetricks cabextract curl python3 xdg-utils \
  libx11-dev libxext-dev libxrandr-dev libxi-dev libxcursor-dev libxcomposite-dev libxinerama-dev \
  libxkbcommon-dev libwayland-dev libfreetype-dev libfontconfig-dev libgnutls28-dev libvulkan-dev \
  libgl-dev libpulse-dev libasound2-dev libgstreamer-plugins-base1.0-dev libsdl2-dev libcups2-dev
```

**Fedora** (untested)

```bash
sudo dnf builddep wine && sudo dnf install git mingw64-gcc mingw32-gcc winetricks cabextract curl python3 xdg-utils
```

## Install

```bash
git clone https://github.com/gennro/F360-linux.git
cd F360-linux
./build-wine.sh          # 20-40 minutes; installs to ~/.local/opt/wine-fusion
./fusion360.sh install   # 20-40 minutes; downloads WebView2 and Fusion (~3 GB)
```

Then start **Autodesk Fusion** from your app menu.

### First sign-in

1. Fusion opens a sign-in page in your normal web browser.
2. Sign in there. When the browser asks to open an `adskidmgr` link, allow it.
3. The installer registered a handler for those links, so the browser hands the sign-in
   back to Fusion.

If the browser shows nothing to open, copy the `adskidmgr:/...` link from the page and run:

```bash
~/.local/share/fusion360/fusion360.sh login 'adskidmgr:/login?code=...'
```

## Usage

```bash
./fusion360.sh run         # start Fusion (same as the menu entry)
./fusion360.sh kill        # stop a Fusion that hangs or lingers after closing
./fusion360.sh winecfg     # Wine settings for the Fusion prefix
./fusion360.sh desktop     # recreate the menu entry and sign-in link handler
./fusion360.sh uninstall   # remove the prefix and menu entries (asks first)
```

The installer copies `fusion360.sh` to `~/.local/share/fusion360/`, and the menu entry runs
that copy, so you can move or delete this checkout afterwards.

Environment overrides:

| Variable | Default | Purpose |
|---|---|---|
| `FUSION_HOME` | `~/.local/share/fusion360` | Where the prefix, downloads, and logs live |
| `FUSION_WINE_DIR` | `~/.local/opt/wine-fusion` | Wine install location (both scripts) |
| `WINE_BIN` | patched Wine, else system `wine` | Use a specific Wine binary |
| `FUSION_DXVK` | `1` on Wine 12+, else `0` | DXVK on or off |
| `FUSION_GFX` | `VirtualDeviceGLCore` | Fusion's graphics driver option |
| `WINE_REF` | `wine-12.0-rc1` | Upstream Wine tag that `build-wine.sh` builds |

To update Wine later (for example to `WINE_REF=wine-12.0`), close Fusion first, then
run `./build-wine.sh` again. It reuses the earlier download and build.

## Troubleshooting

**A panel turned into its own window.** Under Wine, a click on a panel's title bar can
count as a drag and undock it. To put the panels back, close Fusion, delete the saved
layout, and start Fusion again:

```bash
rm ~/.local/share/fusion360/prefix/drive_c/users/$USER/AppData/Roaming/Autodesk/"Neutron Platform"/Options/*/NULastDisplayedLayout.xml
```

**"Unable to sign in", then Fusion quits.** You're running Wine without patch 0002. Run
`./build-wine.sh` again and check that it lists both patches.

**Fusion won't start again after closing.** Part of it is probably still running. Run
`./fusion360.sh kill`.

**Logs:**
- Wine and Fusion output: `~/.local/share/fusion360/logs/fusion-run.log`
- DXVK logs: `~/.local/share/fusion360/logs/`
- Sign-in log: `.../prefix/drive_c/users/$USER/AppData/Local/Autodesk/Identity Services/Log/IdServices.log`

## How it works

| Problem | Fix |
|---|---|
| DXVK crash after sign-in | Wine 12.0-rc1 has the upstream d3dkmt shared sync object fix |
| Data Panel and Home blank | DXVK: Wine's own d3d11 lacks the shared textures Chromium needs |
| White or black 3D viewport | Fusion's graphics driver set to `VirtualDeviceGLCore` |
| Embedded Chromium crashes | `QTWEBENGINE_CHROMIUM_FLAGS=--no-sandbox` (the Chromium sandbox doesn't work under Wine) |
| Panels float above every app | [patch 0001](patches/0001-winex11-managed-tool-popups.patch), below |
| "Unable to sign in" at startup | [patch 0002](patches/0002-wineboot-increment-bootid.patch), below |
| WebView2 sign-in window | Microsoft's WebView2 runtime installed in the prefix |

**Patch 0001, winex11 managed tool popups.** Fusion's Browser and Comments panels are
borderless Qt tool windows owned by the main window. Stock Wine makes them
override-redirect X windows, which the window manager doesn't control, so KDE draws them
above every other application. The patch adds an X11 driver setting, `ManagedPopupClass`.
Owned, non-topmost tool popups whose window class contains that string are given to the
window manager as utility windows, transient for their owner, so they stay with Fusion.
The installer turns it on for `Fusion360.exe` only, matching Qt's `QWindowToolSaveBits`
class. Menus and tooltips aren't affected.

**Patch 0002, wineboot: increment BootId on every boot.** Fusion's sign-in code keeps
per-process state (keyed by process ID) in Boost.Interprocess files under
`C:\ProgramData\Autodesk\IDSDK`. Boost puts those files in a folder named after the
Windows `BootId` registry value, which Windows increments at every boot, so state from
before a reboot is never read. Wine sets `BootId` to 1 once and never changes it, and Wine
also hands out the same process IDs from session to session. So a new sign-in helper often
gets the same ID as the previous session's, and Fusion reads that helper's leftover state.
If the leftover state says "stopped", Fusion decides its new helper is dead, starts a
second one that quits ("another instance is already running"), and gives up with "Unable
to sign in". The patch makes wineboot increment `BootId` at the start of each Wine
session, like a Windows boot. This isn't Fusion-specific, and is a good candidate for
upstream Wine.

## License

The scripts are MIT licensed (see [LICENSE](LICENSE)). The files in `patches/` modify
Wine and are under Wine's license, LGPL-2.1-or-later.
