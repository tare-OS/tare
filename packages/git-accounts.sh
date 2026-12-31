#!/usr/bin/env bash
# Tare: build tare-git-accounts, the package of Git Accounts, from the release of
# https://github.com/tare-OS/tare-git-accounts that sources.conf beside this script pins. The release is made as Tare
# Store's is, a source archive with its own Debian packaging, so store.sh beside this script builds it, and says there
# how: on Debian testing alone, for one architecture, and again with every release of Tare.
#
# Usage: packages/git-accounts.sh VERSION OUT_DIR
#        packages/git-accounts.sh unpack DIR
# The package's version is that of Git Accounts and then Tare's, 1.0.0+tare0.3.0.
TARE_PROJECT=git-accounts exec "$(dirname -- "${BASH_SOURCE[0]}")/store.sh" "$@"
