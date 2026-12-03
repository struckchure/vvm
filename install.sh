#!/bin/sh
# Installs a prebuilt vvm from the GitHub releases.
#
#   curl -fsSL https://raw.githubusercontent.com/struckchure/vvm/main/install.sh | sh
#
# VVM_VERSION picks a release tag (default: the latest); VVM_BIN_DIR the
# install directory (default: ~/.local/bin). The binary is checked against the
# release's SHA256SUMS before it is installed.
set -eu

repo="struckchure/vvm"
version="${VVM_VERSION:-latest}"
bin_dir="${VVM_BIN_DIR:-$HOME/.local/bin}"

case "$(uname -s)" in
	Darwin) os=macos ;;
	Linux) os=linux ;;
	MINGW* | MSYS* | CYGWIN*) os=windows ;;
	*) echo "vvm: unsupported OS $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
	x86_64 | amd64) arch=x86_64 ;;
	arm64 | aarch64) arch=arm64 ;;
	*) echo "vvm: unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac
ext=""
[ "$os" = windows ] && ext=".exe"
asset="vvm-$os-$arch$ext"

if [ "$version" = latest ]; then
	base="https://github.com/$repo/releases/latest/download"
else
	base="https://github.com/$repo/releases/download/$version"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
echo "vvm: downloading $asset ($version)" >&2
curl -fsSL -o "$tmp/$asset" "$base/$asset"
curl -fsSL -o "$tmp/SHA256SUMS" "$base/SHA256SUMS"

expected="$(grep " $asset\$" "$tmp/SHA256SUMS" | cut -d' ' -f1)"
if command -v sha256sum >/dev/null 2>&1; then
	actual="$(sha256sum "$tmp/$asset" | cut -d' ' -f1)"
else
	actual="$(shasum -a 256 "$tmp/$asset" | cut -d' ' -f1)"
fi
if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
	echo "vvm: checksum mismatch for $asset (expected '$expected', got '$actual')" >&2
	exit 1
fi

mkdir -p "$bin_dir"
install -m 755 "$tmp/$asset" "$bin_dir/vvm$ext"
echo "vvm: installed $("$bin_dir/vvm$ext" --version) to $bin_dir/vvm$ext" >&2
case ":$PATH:" in
	*":$bin_dir:"*) ;;
	*) echo "vvm: add $bin_dir to your PATH" >&2 ;;
esac
