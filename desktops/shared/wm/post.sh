#!/bin/bash
set -e

systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service || true

systemctl disable getty@tty1.service || true
systemctl enable greetd.service
systemctl set-default graphical.target

set_default_alternative() {
	local alternative=$1 link=$2
	shift 2
	for candidate in "$@"; do
		if [ -x "$candidate" ]; then
			update-alternatives --install "$link" "$alternative" "$candidate" 50
			update-alternatives --set "$alternative" "$candidate"
			return 0
		fi
	done
	return 1
}

set_default_alternative x-terminal-emulator /usr/bin/x-terminal-emulator \
	/usr/bin/alacritty /usr/bin/foot /usr/bin/kitty || true
set_default_alternative x-www-browser /usr/bin/x-www-browser \
	/usr/bin/firefox-esr /usr/bin/chromium || true
 
 face_source="$DEBPLUS_HOME/.face"
if [ -f "$face_source" ]; then
	install -Dm644 "$face_source" "/var/lib/AccountsService/icons/$DEBPLUS_USER"
fi
