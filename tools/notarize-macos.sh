#!/bin/bash
# Submit the signed CLI, then verify Apple's ticket for that exact executable.
set -euo pipefail
set +x
umask 077
binary=${1:?expected a signed Lispect executable}
"$(dirname "$0")/macos-signature.sh" "$binary"
before=$(shasum -a 256 "$binary")
work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/lispect-notary.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

if [[ -n ${LISPECT_NOTARY_PROFILE:-} ]]; then
    auth=(--keychain-profile "$LISPECT_NOTARY_PROFILE")
elif [[ -n ${NOTARY_KEY_BASE64:-} ]]; then
    printf '%s' "$NOTARY_KEY_BASE64" | base64 -D > "$work/AuthKey.p8"
    unset NOTARY_KEY_BASE64
    auth=(--key "$work/AuthKey.p8" --key-id "${NOTARY_KEY_ID:?missing API key ID}")
    if [[ -n ${NOTARY_ISSUER_ID:-} ]]; then
        auth+=(--issuer "$NOTARY_ISSUER_ID")
    fi
elif [[ -n ${LISPECT_NOTARY_KEY:-} ]]; then
    auth=(--key "$LISPECT_NOTARY_KEY" --key-id "${LISPECT_NOTARY_KEY_ID:?missing API key ID}")
    if [[ -n ${LISPECT_NOTARY_ISSUER:-} ]]; then
        auth+=(--issuer "$LISPECT_NOTARY_ISSUER")
    fi
else
    echo 'Missing Apple notarization credentials' >&2
    exit 1
fi

# Apple accepts ZIP submissions. Standalone Mach-O files use online tickets.
ditto -c -k --keepParent "$binary" "$work/submit.zip"
rc=0
xcrun notarytool submit "$work/submit.zip" "${auth[@]}" \
    --wait --timeout 30m --output-format json > "$work/result.json" || rc=$?
id=$(plutil -extract id raw -o - "$work/result.json" 2>/dev/null || true)
status=$(plutil -extract status raw -o - "$work/result.json" 2>/dev/null || true)
if [[ ! $id =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
    echo 'Apple did not return a valid submission ID.' >&2
    exit 1
fi
echo "Apple notarization $id ($status)"
if [[ $rc != 0 || $status != Accepted ]]; then
    echo "Submission failed. Inspect the submission with xcrun notarytool log $id" >&2
    exit 1
fi

# Allow for propagation from Apple's notary service to the ticket service.
for attempt in 1 2 3 4 5 6; do
    if codesign --verify --strict --check-notarization "$binary"; then
        if [[ $(shasum -a 256 "$binary") != "$before" ]]; then
            echo "Executable changed during notarization" >&2
            exit 1
        fi
        echo "Notarized executable SHA-256 ${before%% *}"
        if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
            printf 'Apple accepted submission `%s` for executable SHA-256 `%s`.\n' \
                "$id" "${before%% *}" >> "$GITHUB_STEP_SUMMARY"
        fi
        exit 0
    fi
    if [[ $attempt -lt 6 ]]; then sleep 15; fi
done
echo 'Apple ticket verification failed.' >&2
exit 1
