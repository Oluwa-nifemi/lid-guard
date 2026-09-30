#!/bin/zsh
# Create an untracked transfer archive. The caller must provide an app and helper
# package produced from the same signed build; this script packages, not matches.
set -euo pipefail

app_path=${1:?pass signed LidGuard.app}
package_path=${2:?pass helper .pkg from the same signed build}
output_path=${3:-dist/LidGuard-Transfer.zip}
update_package_path=${4:-}
repo_root=${0:A:h:h}
output_path=${output_path:A}
stage_root=$(mktemp -d /private/tmp/lidguard-transfer.XXXXXX)
trap 'rm -rf "$stage_root"' EXIT

test -d "$app_path"
test -f "$package_path"
if test -n "$update_package_path"; then test -f "$update_package_path"; fi
mkdir -p "$stage_root/LidGuard-Transfer"
/usr/bin/ditto "$app_path" "$stage_root/LidGuard-Transfer/LidGuard.app"
/bin/cp "$package_path" "$stage_root/LidGuard-Transfer/LidGuard-Helper.pkg"
if test -n "$update_package_path"; then
  /bin/cp "$update_package_path" "$stage_root/LidGuard-Transfer/LidGuard-Helper-Update.pkg"
fi
/bin/cp "$repo_root/Docs/transfer-install.md" "$stage_root/LidGuard-Transfer/INSTALL.md"
mkdir -p "$stage_root/LidGuard-Transfer/RaycastScriptCommands"
/bin/cp "$repo_root/RaycastScriptCommands/toggle-lidguard.sh" "$stage_root/LidGuard-Transfer/RaycastScriptCommands/toggle-lidguard.sh"
mkdir -p "${output_path:h}"
(test ! -e "$output_path" || /bin/rm -f "$output_path")
(cd "$stage_root" && /usr/bin/zip -qry -X "$output_path" LidGuard-Transfer)
