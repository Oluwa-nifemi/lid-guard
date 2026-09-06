#!/bin/zsh
# Build an inspectable local-only Installer package. It does not install or activate anything.
set -euo pipefail

app_path=${1:?pass signed LidGuard.app path}
team_id=${2:?pass expected 10-character Team ID}
output_path=${3:-dist/LidGuard-Local-Installer.pkg}
repo_root=${0:A:h:h}
scripts_path=${4:-$repo_root/Installer/Scripts}
package_version=${5:-1.0}
helper_path="$app_path/Contents/Library/LaunchDaemons/LidGuardPrivilegedHelper"
stage_root=$(mktemp -d /private/tmp/lidguard-local-installer.XXXXXX)
trap 'rm -rf "$stage_root"' EXIT

"$repo_root/Scripts/verify-signed-helper-artifact.sh" "$app_path" "$team_id"
mkdir -p "$stage_root/Library/PrivilegedHelperTools" "$stage_root/Library/LaunchDaemons" "${output_path:h}"
COPYFILE_DISABLE=1 /usr/bin/ditto "$helper_path" "$stage_root/Library/PrivilegedHelperTools/LidGuardPrivilegedHelper"
/bin/cp "$repo_root/Resources/LaunchDaemons/com.lidguard.privileged-helper.plist" "$stage_root/Library/LaunchDaemons/com.lidguard.privileged-helper.plist"
/usr/libexec/PlistBuddy -c 'Add :Program string /Library/PrivilegedHelperTools/LidGuardPrivilegedHelper' "$stage_root/Library/LaunchDaemons/com.lidguard.privileged-helper.plist"
/usr/libexec/PlistBuddy -c 'Delete :BundleProgram' "$stage_root/Library/LaunchDaemons/com.lidguard.privileged-helper.plist"
/bin/chmod 755 "$stage_root/Library/PrivilegedHelperTools/LidGuardPrivilegedHelper"
/bin/chmod 644 "$stage_root/Library/LaunchDaemons/com.lidguard.privileged-helper.plist"
/usr/bin/xattr -cr "$stage_root"
/usr/bin/find "$stage_root" -name '._*' -delete
/usr/bin/plutil -lint "$stage_root/Library/LaunchDaemons/com.lidguard.privileged-helper.plist"
test -d "$scripts_path"
COPYFILE_DISABLE=1 /usr/bin/pkgbuild --root "$stage_root" --scripts "$scripts_path" --identifier com.lidguard.local-helper --version "$package_version" --install-location / --ownership recommended "$output_path"
