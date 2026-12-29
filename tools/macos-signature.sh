#!/bin/bash
# Shared signature checks for the release archive and the notarization step.
set -euo pipefail
binary=${1:?missing Lispect executable}
team=${LISPECT_TEAM_ID:-A5ADGHS2V7}
[[ $team =~ ^[A-Z0-9]{10}$ ]] || { echo 'Invalid developer team ID' >&2; exit 1; }
# Verify the Apple chain and the Developer ID Application certificate extension.
requirement="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\""
codesign --verify --strict -R="$requirement" "$binary"
details=$(codesign -dvvv "$binary" 2>&1)
for expected in 'Identifier=jp.co.clickeys.lispect' "TeamIdentifier=$team"; do
    grep -Fx "$expected" <<< "$details"
done
grep '^Authority=Developer ID Application:' <<< "$details"
grep '^Timestamp=' <<< "$details"
grep 'flags=.*runtime' <<< "$details"
