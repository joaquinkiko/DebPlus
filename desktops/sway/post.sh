#!/bin/bash
set -e
config_dir="$DEBPLUS_HOME/.config/sway/config.d"
layout=$(sed -n 's/^XKBLAYOUT="\(.*\)"/\1/p' /etc/default/keyboard)
if [ -n "$layout" ]; then
	mkdir -p "$config_dir"
	printf 'input type:keyboard {\n    xkb_layout "%s"\n}\n' "$layout" > "$config_dir/10-keyboard"
	chown -R "$(id -u "$DEBPLUS_USER"):$(id -g "$DEBPLUS_USER")" "$DEBPLUS_HOME/.config/sway"
fi

mkdir -p "$DEBPLUS_HOME/Pictures/screenshots"
chown -R "$(id -u "$DEBPLUS_USER"):$(id -g "$DEBPLUS_USER")" "$DEBPLUS_HOME/Pictures/screenshots"

waybar_dir="$DEBPLUS_HOME/.config/waybar"
waybar_base="$waybar_dir/config.jsonc"
waybar_fragment="$waybar_dir/sway-modules.jsonc.tmp"
if [ -f "$waybar_fragment" ] && [ -f "$waybar_base" ]; then
	jq -s '
		.[0] as $base | .[1] as $fragment
		| ($base * ($fragment | with_entries(select(.key | startswith("modules-") | not))))
		| reduce ("modules-left", "modules-center", "modules-right") as $key (.;
			.[$key] = ($base[$key] // []) + ($fragment[$key] // []))
	' "$waybar_base" "$waybar_fragment" > "$waybar_base.new"
	mv "$waybar_base.new" "$waybar_base"
	chown "$(id -u "$DEBPLUS_USER"):$(id -g "$DEBPLUS_USER")" "$waybar_base"
	rm -f "$waybar_fragment"
fi
