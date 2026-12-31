#!/usr/bin/env bash
# Tare: install the tools that make check runs, ShellCheck, shfmt and actionlint, for Linux on x86-64. Each is one
# release of its maker's, pinned here and checked against its SHA-256; none is installed unless all three are right.
#
# Usage: tests/install-lint-tools.sh DIR
#   DIR  the folder to put them in; make check runs this by itself, with dist/cache/lint-tools
# For another version, change it here with the SHA-256 that GitHub gives as the file's digest:
#   gh release view VERSION --repo OWNER/REPO --json assets
set -euo pipefail

readonly shellcheck=v0.12.0 shellcheck_sum=11b3672390576d2dc9d7172d52d51a90f917100b07e0f840a1a96bcc6bc9294e
readonly shfmt=v3.15.0 shfmt_sum=f2492d84c0608cccadabf7b1f94f0b669352f17c5d19ecac5f1418b6835f5e41
readonly actionlint=v1.7.12 actionlint_sum=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8

fail() {
	printf 'install-lint-tools: %s\n' "$1" >&2
	exit 1
}

(($# == 1)) || fail "usage: $0 DIR"
[[ $(uname -sm) == 'Linux x86_64' ]] || fail 'These are the tools for Linux on x86-64.'
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# download REPO VERSION FILE SHA256: that file of the release, checked.
download() {
	local url=https://github.com/$1/releases/download/$2/$3
	curl -fsSL --proto '=https' --retry 3 --retry-all-errors -o "$work/$3" "$url" || fail "Unable to download $url."
	[[ $(sha256sum <"$work/$3") == "$4  -" ]] || fail "$3 does not match its SHA-256."
}

download koalaman/shellcheck "$shellcheck" "shellcheck-$shellcheck.linux.x86_64.tar.gz" "$shellcheck_sum"
download mvdan/sh "$shfmt" "shfmt_${shfmt}_linux_amd64" "$shfmt_sum"
download rhysd/actionlint "$actionlint" "actionlint_${actionlint#v}_linux_amd64.tar.gz" "$actionlint_sum"
tar -xzf "$work/shellcheck-$shellcheck.linux.x86_64.tar.gz" -C "$work" --strip-components=1 "shellcheck-$shellcheck/shellcheck"
tar -xzf "$work/actionlint_${actionlint#v}_linux_amd64.tar.gz" -C "$work" actionlint
mv "$work/shfmt_${shfmt}_linux_amd64" "$work/shfmt"
mkdir -p "$1"
install -m 755 "$work/shellcheck" "$work/shfmt" "$work/actionlint" "$1/"
printf 'install-lint-tools: shellcheck %s, shfmt %s and actionlint %s are in %s\n' \
	"$shellcheck" "$shfmt" "$actionlint" "$1"
