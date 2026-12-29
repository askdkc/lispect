#!/bin/bash
# Exercise the failure gates without credentials or network access.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export PATH="$work:$PATH" RUNNER_TEMP="$work" LISPECT_NOTARY_PROFILE=test
unset LISPECT_NOTARY_KEY NOTARY_KEY_BASE64
export GITHUB_STEP_SUMMARY="$work/summary"
cat > "$work/codesign" <<'MOCK'
#!/bin/bash
if [[ $* == *--check-notarization* ]]; then
    [[ ${TICKET:-yes} == yes ]]
elif [[ $1 == -dvvv ]]; then
    echo "Identifier=jp.co.clickeys.lispect"
    echo "Authority=Developer ID Application: Test"
    echo "TeamIdentifier=A5ADGHS2V7"
    echo 'Timestamp=test'
    echo 'CodeDirectory flags=0x10000(runtime)'
fi
MOCK
cat > "$work/xcrun" <<'MOCK'
#!/bin/bash
set -eu
[[ $1 == notarytool && $2 == submit && -f $3 ]]
[[ $* == *"--wait --timeout 30m --output-format json"* ]]
printf '{"id":"01234567-89ab-cdef-0123-456789abcdef","status":"%s"}\n' "$STATUS"
if [[ ${MUTATE:-no} == yes ]]; then echo changed >> "$RUNNER_TEMP/lispect"; fi
exit "${SUBMIT_RC:-0}"
MOCK
printf '#!/bin/sh\ncp "$4" "$5"\n' > "$work/ditto"
printf '#!/bin/sh\njq -er ".$2" "$6"\n' > "$work/plutil"
printf '#!/bin/sh\nexit 0\n' > "$work/sleep"
chmod +x "$work"/{codesign,xcrun,ditto,plutil,sleep}
echo cli > "$work/lispect"
reject() {
    if env "$@" tools/notarize-macos.sh "$work/lispect" >"$work/log" 2>&1; then
        echo "unexpected success: $*" >&2
        exit 1
    fi
    test ! -s "$GITHUB_STEP_SUMMARY"
}
reject STATUS=Accepted LISPECT_NOTARY_PROFILE=
reject STATUS=Accepted LISPECT_TEAM_ID=WRONG12345
reject STATUS=Invalid
reject STATUS='In Progress'
reject STATUS=Accepted SUBMIT_RC=1
reject STATUS=Accepted TICKET=no
reject STATUS=Accepted MUTATE=yes
STATUS=Accepted tools/notarize-macos.sh "$work/lispect"
grep -Fq '01234567-89ab-cdef-0123-456789abcdef' "$GITHUB_STEP_SUMMARY"
test -z "$(find "$work" -name 'lispect-notary.*' -print)"
echo 'Notarization response and integrity checks passed (simulated Apple tools).'
