#!/bin/sh
# Easy Anti-Cheat (EAC) helper service for Fortnite. Needed when the game runs in a sandbox
# or container such as Flatpak, so EAC can configure and communicate with its system service.
# Runs inside the target as root, so the steps are the vendor's steps without sudo.
set -e

url="https://modules-cdn.eac-prod.on.epicgames.com/service/linux_x64/easyanticheat_eos_setup"
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

curl -fsSL --retry 3 -o "$work_dir/easyanticheat_eos_setup" "$url"
chmod +x "$work_dir/easyanticheat_eos_setup"
"$work_dir/easyanticheat_eos_setup" install standalone
