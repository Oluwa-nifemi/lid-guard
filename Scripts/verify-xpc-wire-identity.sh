#!/bin/zsh
# Non-executing release gate: both separately compiled targets must expose the
# same Objective-C XPC reply class name.
set -eu

app_path=${1:?pass signed LidGuard.app path}
helper_path="$app_path/Contents/Library/LaunchDaemons/LidGuardPrivilegedHelper"
test -x "$helper_path"

/usr/bin/strings "$app_path/Contents/MacOS/LidGuard" | /usr/bin/grep -qx 'LGHelperReply'
/usr/bin/strings "$helper_path" | /usr/bin/grep -qx 'LGHelperReply'
