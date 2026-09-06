#!/bin/zsh

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Toggle LidGuard
# @raycast.mode silent

# Optional parameters:
# @raycast.packageName LidGuard
# @raycast.description Start or end an indefinite LidGuard session.
# @raycast.icon 🔒

/usr/bin/open "lidguard://toggle"
