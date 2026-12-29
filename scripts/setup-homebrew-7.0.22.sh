#!/bin/bash
# Setup used for this reproduction: Homebrew 7.0.22 on Ubuntu 24.04 (x86_64).
#
# Notes:
# - Homebrew refuses to run as root, so a dedicated `linuxbrew` user is used.
# - In the experiment VM, direct blob downloads from ghcr.io stalled
#   (curl: (52) Empty reply from server / 0 bytes received), while
#   github.com and the ghcr.io token endpoint worked. The Portable Ruby
#   tarball was therefore fetched through a public GHCR mirror
#   (ghcr.nju.edu.cn) and seeded into Homebrew's download cache.
#   Integrity is anchored by the SHA-256 pinned in Homebrew's source
#   (Library/Homebrew/vendor/portable-ruby-x86_64-linux), and
#   `brew vendor-install ruby` re-verified the checksum before pouring.
# - Any egress proxy in use must be provided through the standard
#   http_proxy/https_proxy environment variables (not written here).
set -euo pipefail

BREW_PREFIX=/home/linuxbrew/.linuxbrew
BREW_TAG=7.0.22
PORTABLE_RUBY_VERSION=4.0.10
PORTABLE_RUBY_SHA256=de39ccc6459a91489fbf5e34d4b556e6bfd20a53a0c8104d17ee84e7ab34334f
GHCR_MIRROR=https://ghcr.nju.edu.cn   # transport only; see note above

id linuxbrew >/dev/null 2>&1 || useradd -m -s /bin/bash linuxbrew

run_as_brew() {
  sudo -u linuxbrew --preserve-env=http_proxy,https_proxy,HTTP_PROXY,HTTPS_PROXY,all_proxy,ALL_PROXY,no_proxy,NO_PROXY \
    env HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 "$@"
}

if [ ! -d "$BREW_PREFIX/Homebrew" ]; then
  sudo -u linuxbrew git clone --branch "$BREW_TAG" --depth 1 \
    https://github.com/Homebrew/brew "$BREW_PREFIX/Homebrew"
  sudo -u linuxbrew mkdir -p "$BREW_PREFIX"/{bin,etc,include,lib,opt,sbin,share,var/homebrew/linked,Cellar,Caskroom}
  sudo -u linuxbrew ln -sf ../Homebrew/bin/brew "$BREW_PREFIX/bin/brew"
fi

run_as_brew "$BREW_PREFIX/bin/brew" --version

# Portable Ruby: fetch (mirror fallback), verify pinned SHA-256, seed cache.
TARBALL=/tmp/portable-ruby-${PORTABLE_RUBY_VERSION}.tar.gz
if ! echo "${PORTABLE_RUBY_SHA256}  ${TARBALL}" | sha256sum -c - >/dev/null 2>&1; then
  curl -sL -C - -o "$TARBALL" \
    "${GHCR_MIRROR}/v2/homebrew/core/portable-ruby/blobs/sha256:${PORTABLE_RUBY_SHA256}"
  echo "${PORTABLE_RUBY_SHA256}  ${TARBALL}" | sha256sum -c -
fi
sudo -u linuxbrew mkdir -p /home/linuxbrew/.cache/Homebrew
sudo -u linuxbrew cp "$TARBALL" \
  "/home/linuxbrew/.cache/Homebrew/portable-ruby-${PORTABLE_RUBY_VERSION}.x86_64_linux.bottle.tar.gz"
run_as_brew "$BREW_PREFIX/bin/brew" vendor-install ruby
run_as_brew "$BREW_PREFIX/bin/brew" config
