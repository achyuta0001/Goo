#!/bin/bash
# Installs Goo from the latest release:
#
#     curl -fsSL https://github.com/achyuta0001/goo-releases/releases/latest/download/install.sh | bash
#
# Why a script and not only the disk image: Goo is signed but not notarised.
# A browser tags what it downloads with com.apple.quarantine, and Gatekeeper
# refuses an un-notarised app carrying that tag, which since macOS 15 means a
# trip to System Settings › Privacy & Security › Open Anyway. curl adds no such
# tag, so an app fetched here opens like any other. The signature is still
# checked below before anything is installed.
#
# Everything sits in main(), called on the last line, so a download cut off
# halfway runs nothing at all.
set -euo pipefail

REPO="${GOO_RELEASE_REPO:-achyuta0001/goo-releases}"
BASE="${GOO_RELEASE_BASE:-https://github.com/$REPO/releases/latest/download}"
# The certificate every release is signed with. A zip signed by anyone else,
# or not signed, is refused rather than installed.
SIGNER="Apple Development: achyuta0001@gmail.com (V9866UM533)"

say()  { printf '==> %s\n' "$*"; }
fail() { printf 'Goo install: %s\n' "$*" >&2; exit 1; }

main() {
    [ "$(uname -s)" = "Darwin" ] || fail "Goo is a Mac app."

    local major
    major="$(sw_vers -productVersion | cut -d. -f1)"
    [ "$major" -ge 14 ] || fail "Goo needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."

    # Releases are built for Apple silicon only. `uname -m` reports the
    # calling process's architecture, not the hardware's, and under Rosetta 2
    # a translated bash reports x86_64 on a real M-series Mac; this sysctl
    # asks the kernel about the hardware instead.
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ] \
        || fail "Goo needs a Mac with Apple silicon (M1 or later)."

    # Global, not local: the EXIT trap runs after main has returned.
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT

    say "Downloading Goo"
    curl -fL --connect-timeout 15 --max-time 300 --progress-bar \
        -o "$WORK/Goo.zip" "$BASE/Goo.zip" \
        || fail "download failed from $BASE/Goo.zip"
    curl -fsSL --connect-timeout 15 --max-time 60 \
        -o "$WORK/Goo.zip.sha256" "$BASE/Goo.zip.sha256" \
        || fail "could not fetch the checksum"

    # Guards against a damaged or truncated download; it comes from the same
    # host as the zip, so it is not an authenticity check. The codesign
    # Authority check below is what confirms the app is actually Goo's.
    say "Checking it"
    local want got
    want="$(awk '{print $1}' "$WORK/Goo.zip.sha256")"
    got="$(shasum -a 256 "$WORK/Goo.zip" | awk '{print $1}')"
    [ "$want" = "$got" ] || fail "checksum mismatch; the download is damaged or was altered."

    ditto -x -k "$WORK/Goo.zip" "$WORK/unzipped"
    local app="$WORK/unzipped/Goo.app"
    [ -d "$app" ] || fail "the download has no Goo.app in it."

    codesign --verify --deep --strict "$app" 2>/dev/null \
        || fail "Goo's signature does not verify; not installing."
    grep -qxF "Authority=$SIGNER" <<<"$(codesign -dvv "$app" 2>&1)" \
        || fail "Goo is not signed by its developer; not installing."

    # /Applications when this account can write there, as an admin can;
    # otherwise the per-user Applications folder, which needs no password.
    local dest="/Applications"
    [ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }

    if pgrep -xq Goo; then
        say "Quitting the running Goo"
        pkill -x Goo || true
        sleep 1
    fi

    say "Installing to $dest/Goo.app"
    rm -rf "$dest/Goo.app"
    ditto "$app" "$dest/Goo.app"
    # In case the zip was carried here some other way and brought the tag along.
    xattr -dr com.apple.quarantine "$dest/Goo.app" 2>/dev/null || true

    open "$dest/Goo.app"
    say "Goo is open. Its setup window walks you through the permissions."

    # No check for Claude Code here: `curl | bash` runs without the login
    # PATH, so npm and nvm installs look missing. Goo's setup window checks it.
}

main "$@"
