#!/usr/bin/env bash
# Build the Wine that fusion360.sh uses: upstream Wine (>= 12.0-rc1) plus the patches in
# patches/. Installs to ~/.local/opt/wine-fusion (no sudo, doesn't touch system Wine).
#
#   ./build-wine.sh              build and install
#   WINE_REF=wine-12.0 ./build-wine.sh   build a different upstream tag/branch
#
# Needs Wine's build dependencies — see README.md ("Build dependencies").
set -euo pipefail

WINE_REF="${WINE_REF:-wine-12.0-rc1}"
WINE_REPO="${WINE_REPO:-https://gitlab.winehq.org/wine/wine.git}"
FUSION_WINE_DIR="${FUSION_WINE_DIR:-$HOME/.local/opt/wine-fusion}"
WORK="${FUSION_WINE_WORK:-$HOME/.cache/fusion360-wine}"
SRC="$WORK/src"
BUILD="$WORK/build"
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
JOBS="${JOBS:-$(nproc)}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

for tool in git gcc make flex bison x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc; do
  command -v "$tool" >/dev/null || die "'$tool' not found — install Wine's build dependencies (README.md)"
done

say "Fetching Wine ($WINE_REF)"
if [[ -d "$SRC/.git" ]]; then
  # Reuse the earlier clone. Always build what was just fetched (FETCH_HEAD): a stale
  # local branch of the same name would otherwise win for branch refs like "master".
  git -C "$SRC" remote set-url origin "$WINE_REPO"
  git -C "$SRC" fetch --depth 1 origin "$WINE_REF"
  git -C "$SRC" checkout -qf --detach FETCH_HEAD
  git -C "$SRC" clean -fdq
else
  mkdir -p "$WORK"
  git clone --depth 1 --branch "$WINE_REF" "$WINE_REPO" "$SRC"
fi

say "Applying patches"
for p in "$HERE"/patches/*.patch; do
  echo "  $(basename "$p")"
  git -C "$SRC" apply --check "$p" || die "$(basename "$p") doesn't apply to $WINE_REF"
  git -C "$SRC" apply "$p"
done

say "Configuring (64-bit + WoW64 for 32-bit installers)"
mkdir -p "$BUILD"
cd "$BUILD"
"$SRC/configure" --enable-archs=i386,x86_64 --prefix="$FUSION_WINE_DIR" --disable-tests \
  >configure.log 2>&1 || { tail -20 configure.log; die "configure failed (log: $BUILD/configure.log)"; }
# Fusion is unusable without these; configure only warns when they're missing.
if grep -E "X11 driver won't be supported|Vulkan won't be supported|FreeType .*development files not found|gnutls .*development files not found" configure.log; then
  die "missing development files listed above (see README.md, \"Build dependencies\")"
fi

say "Building with $JOBS jobs (20-40 minutes the first time)"
make -j"$JOBS" >build.log 2>&1 || { tail -30 build.log; die "build failed (log: $BUILD/build.log)"; }

say "Installing to $FUSION_WINE_DIR"
make install >install.log 2>&1 || { tail -20 install.log; die "install failed (log: $BUILD/install.log)"; }

say "Done: $("$FUSION_WINE_DIR/bin/wine" --version)"
echo "fusion360.sh picks this Wine up automatically. Next: ./fusion360.sh install"
