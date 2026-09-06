#!/bin/zsh
# Create an untracked transfer archive containing a matching app and helper pkg.
set -euo pipefail

app_path=${1:?pass signed LidGuard.app}
package_path=${2:?pass matching local helper .pkg}
output_path=${3:-dist/LidGuard-Transfer.zip}
repo_root=${0:A:h:h}
output_path=${output_path:A}
stage_root=$(mktemp -d /private/tmp/lidguard-transfer.XXXXXX)
trap 'rm -rf "$stage_root"' EXIT

test -d "$app_path"
test -f "$package_path"
mkdir -p "$stage_root/LidGuard-Transfer"
/usr/bin/ditto "$app_path" "$stage_root/LidGuard-Transfer/LidGuard.app"
/bin/cp "$package_path" "$stage_root/LidGuard-Transfer/LidGuard-Helper.pkg"
/bin/cp "$repo_root/Docs/transfer-install.md" "$stage_root/LidGuard-Transfer/INSTALL.md"
mkdir -p "${output_path:h}"
(test ! -e "$output_path" || /bin/rm -f "$output_path")
(cd "$stage_root" && /usr/bin/zip -qry -X "$output_path" LidGuard-Transfer)
