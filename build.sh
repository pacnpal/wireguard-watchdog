#!/usr/bin/env bash
# Local build/test only. Public releases are built and attached by
# .github/workflows/release.yml.
#
# Required tools: bash, GNU tar, xz, md5sum, sha256sum, sed.
# Optional: install Slackware's `makepkg` if you want the canonical packager,
# but plain tar+xz produces a byte-identical .txz for our needs.
#
# Usage:
#   ./build.sh              # version = today's YYYY.MM.DD
#   VERSION=2026.05.01 ./build.sh

set -euo pipefail

PLUGIN="wg-watchdog"
VERSION="${VERSION:-$(date '+%Y.%m.%d')}"
ARCH="noarch"
BUILD="1"

PKG_BASENAME="${PLUGIN}-${VERSION}-${ARCH}-${BUILD}"
PKG_FILE="${PKG_BASENAME}.txz"

REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$REPO_ROOT/source"
DIST="$REPO_ROOT/dist"
PLG_TEMPLATE="$REPO_ROOT/wg-watchdog.plg.in"
PLG_OUT="$DIST/${PLUGIN}.plg"
PKG_PATH="$DIST/${PKG_FILE}"

[[ -d "$SRC"          ]] || { echo "missing $SRC" >&2; exit 1; }
[[ -f "$PLG_TEMPLATE" ]] || { echo "missing $PLG_TEMPLATE" >&2; exit 1; }

mkdir -p "$DIST"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# mktemp creates the staging dir with mode 0700. tar records that mode on
# the package's top-level ./ entry, and the Slackware package installer
# applies it to / itself at install time, locking every other user out of
# the filesystem root (SMB shares fail with NT_STATUS_ACCESS_DENIED).
# The staging root must ship as 0755.
chmod 0755 "$STAGE"

# Mirror the on-disk layout the package will install to.
INSTALL_DIR="$STAGE/usr/local/emhttp/plugins/$PLUGIN"
mkdir -p "$INSTALL_DIR"
cp -a "$SRC/." "$INSTALL_DIR/"

# Permissions: scripts and event hooks must be executable.
find "$INSTALL_DIR/scripts" "$INSTALL_DIR/event" -type f -exec chmod 0755 {} +
find "$INSTALL_DIR" -type f \( -name '*.page' -o -name '*.php' -o -name '*.cfg' \) \
    -exec chmod 0644 {} +

# Slackware metadata.
mkdir -p "$STAGE/install"
cat > "$STAGE/install/slack-desc" <<'EOF'
       |-----handy-ruler------------------------------------------------------|
wg-watchdog: wg-watchdog (WireGuard tunnel watchdog for Unraid)
wg-watchdog:
wg-watchdog: Pings a peer through a WireGuard tunnel interface on a schedule
wg-watchdog: and bounces the tunnel via wg-quick if the peer becomes
wg-watchdog: unreachable. Configurable from Tools -> User Utilities -> WireGuard Watchdog.
wg-watchdog:
wg-watchdog: Requires Unraid's built-in WireGuard support and a configured tunnel.
wg-watchdog:
wg-watchdog:
wg-watchdog:
wg-watchdog:
EOF

# Build a deterministic tar.xz with root-owned files.
( cd "$STAGE" && \
    tar --owner=root --group=root --sort=name -cJf "$PKG_PATH" . )

# Guard against regressing the staging-dir fix above: the package's
# top-level ./ entry must be drwxr-xr-x (0755). Anything stricter gets
# applied to / on the target system during install.
ROOT_MODE="$(tar -tJvf "$PKG_PATH" | awk '$NF == "./" {mode = $1} END {print mode}')"
if [[ "$ROOT_MODE" != "drwxr-xr-x" ]]; then
    echo "error: package root entry mode is '${ROOT_MODE:-missing}', expected 'drwxr-xr-x'" >&2
    exit 1
fi

MD5=$(md5sum  "$PKG_PATH" | awk '{print $1}')
SHA=$(sha256sum "$PKG_PATH" | awk '{print $1}')
SIZE=$(stat -c %s "$PKG_PATH")

# Render the .plg from template.
sed \
    -e "s|@@VERSION@@|${VERSION}|g" \
    -e "s|@@MD5@@|${MD5}|g" \
    -e "s|@@PKG@@|${PKG_FILE}|g" \
    "$PLG_TEMPLATE" > "$PLG_OUT"

cat <<EOF
Built $PKG_PATH (${SIZE} bytes, md5 $MD5)
Built $PLG_OUT
EOF
