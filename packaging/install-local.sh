#!/usr/bin/env bash
# Build the omarchy-surface package (surfaced, the CLI, the touch helper)
# from this checkout and install it. It does not download the source from
# GitHub, so it works with a private repository. (cargo still downloads the
# crates from crates.io once, if they are not in ~/.cargo yet.)
#
# Usage: packaging/install-local.sh [--no-confirm]
# Run it as your own user. pacman asks for your password to install.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIRM=1
[ "${1:-}" = "--no-confirm" ] && CONFIRM=0

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this script as your own user, not as root." >&2
  exit 1
fi
for tool in makepkg cargo tar; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "$tool is missing. Install it first (cargo: sudo pacman -S rust)." >&2
    exit 1
  fi
done

pkgver="$(sed -n 's/^pkgver=//p' "$REPO_DIR/packaging/PKGBUILD")"
srcdir_name="omarchy-surface-control-panel-$pkgver"
build_dir="$(mktemp -d -t omarchy-surface-build.XXXXXX)"
trap 'rm -rf "$build_dir"' EXIT

echo "==> Building omarchy-surface $pkgver from $REPO_DIR"
cp "$REPO_DIR"/packaging/PKGBUILD "$REPO_DIR"/packaging/*.install "$build_dir/"

# The source archive: the working tree as it is now (with changes that are
# not committed), without build output.
tar -C "$REPO_DIR" \
  --exclude=.git --exclude=daemon/target --exclude=__pycache__ \
  --exclude='packaging/src' --exclude='packaging/pkg' --exclude='*.pkg.tar.zst' \
  --transform "s,^\.,$srcdir_name," \
  -czf "$build_dir/omarchy-surface-$pkgver.tar.gz" .

# Use the local archive instead of the GitHub download.
sed -i 's|^source=.*|source=("$pkgname-$pkgver.tar.gz")|' "$build_dir/PKGBUILD"

cd "$build_dir"
if [ "$CONFIRM" -eq 1 ]; then
  makepkg -si
else
  makepkg -si --noconfirm
fi

echo "==> Starting the daemon"
systemctl --user daemon-reload
systemctl --user enable surfaced.service >/dev/null 2>&1 || true
systemctl --user restart surfaced.service
if command -v omarchy-surface >/dev/null 2>&1; then
  omarchy-surface apply || echo "omarchy-surface apply failed. Run it again later." >&2
fi
echo "==> Done: $(surfaced --version 2>/dev/null || echo "omarchy-surface $pkgver") is installed and running."
