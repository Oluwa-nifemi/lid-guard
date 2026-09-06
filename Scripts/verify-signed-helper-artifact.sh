#!/bin/zsh
# Non-executing release gate: inspect a signed app bundle before registration.
set -eu

validate_team_metadata() {
  expected_team=$1
  actual_team=$2
  [[ "$expected_team" =~ '^[A-Z0-9]{10}$' ]]
  test -n "$actual_team"
  test "$actual_team" = "$expected_team"
}

embedded_team_from_otool_output() {
  sed -n '/^<?xml/,$p' | plutil -extract LidGuardClientTeamID raw -
}

codesign_team() { print -r -- "$1" | sed -n 's/^TeamIdentifier=//p'; }
has_identifier() { print -r -- "$1" | grep -qx "Identifier=$2"; }
has_runtime_signature() { print -r -- "$1" | grep -Eq '^CodeDirectory .*flags=.*runtime'; }
has_signature_metadata() { print -r -- "$1" | grep -q '^CodeDirectory '; }
has_designated_requirement() { print -r -- "$1" | grep -q 'designated =>'; }

if [[ "${LIDGUARD_VERIFIER_TESTING:-}" == 1 ]]; then
  return 0
fi

app_path=${1:?pass signed LidGuard.app path}
team_id=${2:?pass expected 10-character Team ID}
helper_path="$app_path/Contents/Library/LaunchDaemons/LidGuardPrivilegedHelper"
test -x "$helper_path"

# `otool -P` renders the embedded __info_plist payload after two label lines;
# this avoids attempting to decode ordinary section hex output.
embedded_team=$(otool -P "$helper_path" | embedded_team_from_otool_output)
validate_team_metadata "$team_id" "$embedded_team"

codesign --verify --strict --verbose=2 "$app_path"
codesign --verify --strict --verbose=2 "$helper_path"
app_details=$(codesign -dvv "$app_path" 2>&1)
helper_details=$(codesign -dvv "$helper_path" 2>&1)
app_team=$(codesign_team "$app_details")
helper_team=$(codesign_team "$helper_details")
test "$app_team" = "$team_id"
test "$helper_team" = "$team_id"
has_signature_metadata "$app_details"
has_signature_metadata "$helper_details"
has_identifier "$app_details" 'com.lidguard.app'
has_runtime_signature "$app_details"
has_identifier "$helper_details" 'com.lidguard.privileged-helper'
has_runtime_signature "$helper_details"
codesign -d --entitlements :- "$app_path" >/dev/null 2>&1
codesign -d --entitlements :- "$helper_path" >/dev/null 2>&1
has_designated_requirement "$(codesign -d --requirements - "$helper_path" 2>&1)"
