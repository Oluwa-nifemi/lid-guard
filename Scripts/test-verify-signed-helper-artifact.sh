#!/bin/zsh
set -eu
script_dir=${0:A:h}
fixture_bin="$script_dir/verifier-fixtures/bin"
verifier="$script_dir/verify-signed-helper-artifact.sh"
temp_root=$(mktemp -d /private/tmp/lidguard-verifier.XXXXXX)
trap 'rm -rf "$temp_root"' EXIT
app_path="$temp_root/LidGuard.app"
helper_path="$app_path/Contents/Library/LaunchDaemons/LidGuardPrivilegedHelper"
mkdir -p "${helper_path:h}"
touch "$helper_path"
chmod +x "$helper_path"

run_fixture() {
  PATH="$fixture_bin:$PATH" LIDGUARD_FIXTURE_FAILURE="${1:-}" "$verifier" "$app_path" ABCDE12345
}

run_fixture
for failure in embedded-empty embedded-mismatch mismatch-app-team mismatch-helper-team empty-app-team empty-helper-team requirements; do
  if run_fixture "$failure"; then
    print -u2 "fixture unexpectedly accepted: $failure"
    exit 1
  fi
done
for target in app helper; do
  for kind in strict signature runtime wrong-identifier entitlements; do
    failure="$kind-$target"
  if run_fixture "$failure"; then
    print -u2 "fixture unexpectedly accepted: $failure"
    exit 1
  fi
  done
done
print 'end-to-end artifact verifier fixtures passed'
