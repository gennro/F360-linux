#!/usr/bin/env bash
# Autodesk Fusion under Wine: dedicated prefix, WebView2 sign-in, adskidmgr:// login
# handler, and the rendering settings that make it usable. No sudo; everything lives
# under $FUSION_HOME (default ~/.local/share/fusion360). See README.md.
#
#   ./build-wine.sh            build the patched Wine first (once)
#   ./fusion360.sh install     create the prefix, install Fusion, add the menu entry
#   ./fusion360.sh run         start Fusion (the menu entry does this)
#   ./fusion360.sh login URL   hand an adskidmgr:// sign-in link to Fusion
#   ./fusion360.sh kill        stop everything in the prefix (Fusion sometimes lingers)
#   ./fusion360.sh winecfg     open winecfg for the prefix
#   ./fusion360.sh desktop     (re)create the menu entry and sign-in handler
#   ./fusion360.sh uninstall   remove the menu entries and the prefix
#
# Environment overrides: FUSION_HOME, WINE_BIN (a specific wine binary), FUSION_WINE_DIR,
# FUSION_DXVK (1/0), FUSION_GFX (Fusion graphics driver), WINEDEBUG.
set -euo pipefail

FUSION_HOME="${FUSION_HOME:-$HOME/.local/share/fusion360}"
export WINEPREFIX="$FUSION_HOME/prefix"
export WINEARCH=win64
export WINEDEBUG="${WINEDEBUG:-fixme-all}"          # keep err: lines for crash diagnosis
export DXVK_LOG_PATH="${DXVK_LOG_PATH:-$FUSION_HOME/logs}"
# Prefer the patched Wine build (Wine >= 12.0-rc1 + patches/), then the system Wine.
FUSION_WINE_DIR="${FUSION_WINE_DIR:-$HOME/.local/opt/wine-fusion}"
if [[ -z "${WINE_BIN:-}" ]]; then
  if [[ -x "$FUSION_WINE_DIR/bin/wine" ]]; then WINE_BIN="$FUSION_WINE_DIR/bin/wine"
  else WINE_BIN="$(command -v wine || true)"; fi
fi
[[ -x "$WINE_BIN" ]] || { echo "No Wine found. Run ./build-wine.sh first (see README.md)." >&2; exit 1; }
export WINE="$WINE_BIN"                                   # winetricks uses this
export WINESERVER="$(dirname "$WINE_BIN")/wineserver"
# DXVK needs Wine >= 12.0-rc1 (earlier Wine fails shared D3D11 sync objects and Fusion
# crashes right after sign-in). Default: DXVK on for Wine 12+, Wine's d3d11 otherwise.
wine_major="$("$WINE_BIN" --version 2>/dev/null | sed -E 's/^wine-([0-9]+).*/\1/')"
[[ "$wine_major" =~ ^[0-9]+$ ]] || wine_major=0
FUSION_DXVK="${FUSION_DXVK:-$(( wine_major >= 12 ? 1 : 0 ))}"
if [[ "$FUSION_DXVK" != 1 ]]; then
  export WINEDLLOVERRIDES="d3d11,dxgi,d3d10core,d3d9,d3d8=b${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
fi
# Fusion's embedded Chromium (Qt WebEngine: Data Panel, home): its sandbox doesn't work
# under Wine. Without DXVK it also needs GPU off (wined3d lacks D3D11 shared handles).
if [[ "$FUSION_DXVK" == 1 ]]; then
  export QTWEBENGINE_CHROMIUM_FLAGS="${QTWEBENGINE_CHROMIUM_FLAGS:---no-sandbox}"
else
  export QTWEBENGINE_CHROMIUM_FLAGS="${QTWEBENGINE_CHROMIUM_FLAGS:---disable-gpu --disable-gpu-compositing --no-sandbox}"
fi
export QTWEBENGINE_DISABLE_SANDBOX=1
# Qt Quick panels (Browser, Comments, ...) — software rendering is reliable and cheap.
export QT_QUICK_BACKEND="${QT_QUICK_BACKEND:-software}"
# Fusion's viewport renderer: VirtualDeviceGLCore (OpenGL 4, works) | VirtualDeviceDx11.
FUSION_GFX="${FUSION_GFX:-VirtualDeviceGLCore}"
DL="$FUSION_HOME/downloads"
LOG="$FUSION_HOME/logs"
SELF="$(readlink -f "$0")"

FUSION_URL="https://dl.appstreaming.autodesk.com/production/installers/Fusion%20Admin%20Install.exe"
WEBVIEW2_URL="https://go.microsoft.com/fwlink/?linkid=2124701"   # Microsoft Evergreen Standalone x64

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
w()   { "$WINE_BIN" "$@"; }

find_exe() { find "$WINEPREFIX/drive_c" -name "$1" -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2-; }

cmd_install() {
  mkdir -p "$DL" "$LOG"
  say "Wine: $("$WINE_BIN" --version)  prefix: $WINEPREFIX"
  if (( wine_major < 12 )); then
    echo "Warning: Wine older than 12.0-rc1 — DXVK is disabled, so the Data Panel stays blank"
    echo "and panels float above other windows. Build the patched Wine: ./build-wine.sh"
  fi
  [[ -e "$WINEPREFIX" ]] && { echo "$WINEPREFIX already exists; run '$0 uninstall' first to start over."; exit 1; }

  say "Creating prefix"
  w wineboot -i >"$LOG/wineboot.log" 2>&1
  "$WINESERVER" -w

  say "Installing runtimes with winetricks (takes a while: .NET, VC++, fonts, MSXML, DXVK)"
  winetricks -q --unattended atmlib gdiplus corefonts msxml4 msxml6 vcrun2022 dotnet452 \
    fontsmooth=rgb winhttp dxvk 2>&1 | tee "$LOG/winetricks.log"
  winetricks -q win10 >>"$LOG/winetricks.log" 2>&1

  say "DLL overrides"
  local K='HKCU\Software\Wine\DllOverrides'
  w reg add "$K" /v adpclientservice.exe /t REG_SZ /d "" /f   # disable Autodesk telemetry service
  w reg add "$K" /v AdCefWebBrowser.exe /t REG_SZ /d builtin /f
  w reg add "$K" /v msvcp140 /t REG_SZ /d native /f
  w reg add "$K" /v mfc140u  /t REG_SZ /d native /f
  w reg add "$K" /v bcp47langs /t REG_SZ /d "" /f
  # Needs patches/0001-winex11-managed-tool-popups.patch: hand Fusion's Qt tool panels
  # to the window manager so they stay with Fusion instead of floating over every app.
  w reg add 'HKCU\Software\Wine\AppDefaults\Fusion360.exe\X11 Driver' \
    /v ManagedPopupClass /t REG_SZ /d QWindowToolSaveBits /f
  "$WINESERVER" -w

  say "WebView2 runtime (needed for sign-in)"
  curl -fL --retry 3 -o "$DL/WebView2Setup.exe" "$WEBVIEW2_URL"
  w "$DL/WebView2Setup.exe" /silent /install >"$LOG/webview2.log" 2>&1 || true
  "$WINESERVER" -k || true   # Edge updater lingers; -w would hang

  say "Fusion installer (downloads ~2-3 GB; quiet, can take 10+ minutes)"
  curl -fL --retry 3 -o "$DL/FusionAdminInstall.exe" "$FUSION_URL"
  timeout -k 1m 25m "$WINE_BIN" "$DL/FusionAdminInstall.exe" --quiet >"$LOG/fusion-install-1.log" 2>&1 || true
  "$WINESERVER" -k || true
  timeout -k 1m 5m  "$WINE_BIN" "$DL/FusionAdminInstall.exe" --quiet >"$LOG/fusion-install-2.log" 2>&1 || true
  "$WINESERVER" -k || true

  [[ -n "$(find_exe Fusion360.exe)" ]] || { echo "Fusion360.exe not found — see $LOG"; exit 1; }

  cmd_desktop
  say "Done. Start it from the app menu (Autodesk Fusion) or: $FUSION_HOME/fusion360.sh run"
}

cmd_desktop() {
  say "Desktop entries (launcher + adskidmgr:// sign-in handler)"
  # Keep a copy of this script next to the prefix so menu entries survive the checkout moving.
  if [[ "$SELF" != "$FUSION_HOME/fusion360.sh" ]]; then
    install -Dm755 "$SELF" "$FUSION_HOME/fusion360.sh"
  fi
  SELF="$FUSION_HOME/fusion360.sh"
  local apps="$HOME/.local/share/applications"
  mkdir -p "$apps"
  cat >"$apps/fusion360-wine.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Autodesk Fusion
Comment=Fusion under Wine
Exec="$SELF" run
Icon=applications-engineering
Categories=Graphics;Engineering;
StartupNotify=true
EOF
  cat >"$apps/adskidmgr-fusion360.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Autodesk Identity Manager (Fusion/Wine)
Exec="$SELF" login %u
MimeType=x-scheme-handler/adskidmgr;
NoDisplay=true
Terminal=false
EOF
  xdg-mime default adskidmgr-fusion360.desktop x-scheme-handler/adskidmgr
  update-desktop-database "$apps" 2>/dev/null || true
}

# Write Fusion's graphics-driver choice into its machine options (UTF-16 XML).
set_gfx_driver() {
  # Wine names the Windows profile after $USER, falling back to the login name.
  local opt="$WINEPREFIX/drive_c/users/${USER:-$(id -un)}/AppData/Roaming/Autodesk/Neutron Platform/Options/NMachineSpecificOptions.xml"
  mkdir -p "$(dirname "$opt")"
  python3 -I - "$opt" "$FUSION_GFX" <<'PY'
import pathlib, re, sys
f, val = pathlib.Path(sys.argv[1]), sys.argv[2]
tag = f'<driverOptionId ToolTip="The driver used to display the graphics" UserName="Graphics driver" Value="{val}"/>'
s = f.read_text(encoding="utf-16") if f.exists() else (
    '<?xml version="1.0" encoding="UTF-16" standalone="no" ?>\n<OptionGroups>\n'
    '  <BootstrapOptionsGroup SchemaVersion="2" ToolTip="Special preferences that require the '
    'application to be restarted after a change." UserName="Bootstrap">\n  </BootstrapOptionsGroup>\n</OptionGroups>\n')
if "<driverOptionId" in s:
    s = re.sub(r"<driverOptionId[^>]*/>", tag, s)
else:
    s = s.replace("</BootstrapOptionsGroup>", "  " + tag + "\n  </BootstrapOptionsGroup>", 1)
f.write_text(s, encoding="utf-16")
PY
}

cmd_run() {
  local exe; exe="$(find_exe Fusion360.exe)"
  [[ -n "$exe" ]] || { echo "Fusion not installed. Run: $SELF install"; exit 1; }
  mkdir -p "$LOG"
  set_gfx_driver
  exec "$WINE_BIN" "$exe" >"$LOG/fusion-run.log" 2>&1
}

cmd_uninstall() {
  local apps="$HOME/.local/share/applications"
  echo "This deletes $WINEPREFIX (Fusion, its settings and any files saved inside the prefix)"
  echo "and the menu entries. Your cloud designs are not affected."
  read -r -p "Type 'yes' to continue: " ok
  [[ "$ok" == yes ]] || { echo "Cancelled."; exit 1; }
  "$WINESERVER" -k 2>/dev/null || true
  rm -f "$apps/fusion360-wine.desktop" "$apps/adskidmgr-fusion360.desktop"
  update-desktop-database "$apps" 2>/dev/null || true
  rm -rf "$WINEPREFIX"
  say "Removed. Downloads and logs are still in $FUSION_HOME."
}

cmd_login() {
  local url="${1:?usage: login 'adskidmgr:/login?code=...'}" exe
  exe="$(find_exe AdskIdentityManager.exe)"
  [[ -n "$exe" ]] || { echo "AdskIdentityManager.exe not found"; exit 1; }
  mkdir -p "$LOG"; echo "$(date) login handler called" >>"$LOG/login.log"
  "$WINE_BIN" "$exe" "$url" >>"$LOG/login.log" 2>&1
}

case "${1:-}" in
  install) cmd_install ;;
  desktop) cmd_desktop ;;
  run)     cmd_run ;;
  login)   shift; cmd_login "$@" ;;
  kill)    "$WINESERVER" -k ;;
  uninstall) cmd_uninstall ;;
  winecfg) w winecfg ;;
  *) sed -n '2,17p' "$SELF"; exit 1 ;;
esac
