#!/bin/sh
# Install the latest stable Godot editor from GitHub releases (Debian Trixie, amd64).
set -eu
export DEBIAN_FRONTEND=noninteractive

link_path=/usr/local/bin/godot
desktop_entry_path=/usr/share/applications/godot.desktop
icon_path=/usr/share/icons/hicolor/scalable/apps/godot.svg

if [ "$(dpkg --print-architecture)" != amd64 ]; then
	echo "This script supports amd64 only" >&2
	exit 1
fi

apt-get update
apt-get install -y --no-install-recommends ca-certificates curl unzip desktop-file-utils \
	libasound2t64 libdbus-1-3 libfontconfig1 libgl1 libpulse0 libudev1 \
	libx11-6 libxcursor1 libxi6 libxinerama1 libxkbcommon0 libxrandr2

release_json=$(curl -fsSL https://api.github.com/repos/godotengine/godot/releases/latest)
download_url=$(printf '%s\n' "$release_json" | grep -o 'https://[^"]*linux\.x86_64\.zip' | head -n1)
if [ -z "$download_url" ]; then
	echo "No Godot linux x86_64 asset found in latest release" >&2
	exit 1
fi

tag_name=$(printf '%s\n' "$release_json" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n1)
version=${tag_name%-stable}
install_directory=/opt/godot-$version

temporary_directory=$(mktemp -d)
trap 'rm -rf "$temporary_directory"' EXIT

curl -fsSL -o "$temporary_directory/godot.zip" "$download_url"
unzip -q "$temporary_directory/godot.zip" -d "$temporary_directory"

mkdir -p "$install_directory"
install -m 755 "$temporary_directory"/Godot_v*_linux.x86_64 "$install_directory/godot"
ln -sf "$install_directory/godot" "$link_path"

mkdir -p "$(dirname "$icon_path")"
curl -fsSL -o "$icon_path" https://raw.githubusercontent.com/godotengine/godot/master/misc/logo/icon.svg

cat > "$desktop_entry_path" << ENTRY
[Desktop Entry]
Type=Application
Name=Godot Engine $version
GenericName=Game Engine
Comment=Multi-platform 2D and 3D game engine
Exec=$link_path %f
Icon=godot
Terminal=false
Categories=Development;IDE;Game;
MimeType=application/x-godot-project;
ENTRY
chmod 644 "$desktop_entry_path"
update-desktop-database -q /usr/share/applications

config_path="${XDG_CONFIG_HOME:-$HOME/.config}/sway/config"
marker="# godot debug floating"
if [ -f "$config_path" ] && ! grep -qF "$marker" "$config_path"; then
	cat >> "$config_path" << EOF

$marker
for_window [app_id="(?i)godot" title=".*\(DEBUG\)$"] floating enable
for_window [class="(?i)godot" title=".*\(DEBUG\)$"] floating enable
EOF
	swaymsg reload >/dev/null 2>&1
fi

echo "Installed $("$link_path" --version) to $link_path"
