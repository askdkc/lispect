#!/bin/bash
# Only for an explicitly provisioned, ephemeral GitHub-hosted macOS runner.
set -euo pipefail
set +x
umask 077
: "${MACOS_P12_BASE64:?missing MACOS_P12_BASE64}"
: "${MACOS_P12_PASSWORD:?missing MACOS_P12_PASSWORD}"
: "${RUNNER_TEMP:?missing runner temp directory}"
: "${GITHUB_OUTPUT:?missing step output file}"
binary=${1:?missing executable}
work=$(mktemp -d "$RUNNER_TEMP/lispect-sign.XXXXXXXX")
keychain="$work/build.keychain-db"
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

printf '%s' "$MACOS_P12_BASE64" | base64 -D > "$work/identity.p12"
unset MACOS_P12_BASE64
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -f pkcs12 -P "$MACOS_P12_PASSWORD" \
    -x -T /usr/bin/codesign >/dev/null
unset MACOS_P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
unset password
identity=$(security find-identity -v -p codesigning "$keychain" |
    awk '/"Developer ID Application:/ {print $2}')
[[ $identity =~ ^[[:xdigit:]]{40}$ ]] || { echo 'Expected one Developer ID Application identity' >&2; exit 1; }
codesign --force --options runtime --timestamp --identifier jp.co.clickeys.lispect \
    --keychain "$keychain" --sign "$identity" "$binary"
"$(dirname "$0")/macos-signature.sh" "$binary"
echo "digest=$(shasum -a 256 "$binary" | cut -d' ' -f1)" >> "$GITHUB_OUTPUT"
