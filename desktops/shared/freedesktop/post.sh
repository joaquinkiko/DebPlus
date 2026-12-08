#!/bin/bash
set -e
. /etc/default/locale
runuser -u "$DEBPLUS_USER" -- env LANG="$LANG" HOME="$DEBPLUS_HOME" xdg-user-dirs-update

# Set the user's default app per MIME type from the mimelist in their home.
APPLICATIONS_DIR=/usr/share/applications
MIMELIST="$DEBPLUS_HOME/.config/mimelist.tmp"
# Print the first preferred desktop file that is installed, else search for any visible app declaring the type.
find_handler() {
	local mime_type="$1" preferred="$2" desktop_file
	for desktop_file in $preferred; do
		if [ -f "$APPLICATIONS_DIR/$desktop_file" ]; then
			echo "$desktop_file"
			return 0
		fi
	done
	for desktop_file in $(awk -v wanted="$mime_type" -F';' '
		/^MimeType=/ {
			sub(/^MimeType=/, "")
			for (field = 1; field <= NF; field++)
				if ($field == wanted) { print FILENAME; next }
		}' "$APPLICATIONS_DIR"/*.desktop 2>/dev/null); do
		grep -qx "NoDisplay=true" "$desktop_file" && continue
		basename "$desktop_file"
		return 0
	done
	return 1
}

[ -f "$MIMELIST" ] || { echo "no mimelist, skipping defaults"; exit 0; }
command -v xdg-mime >/dev/null || { echo "xdg-mime missing, skipping defaults"; exit 0; }
runuser -u "$DEBPLUS_USER" -- mkdir -p "$DEBPLUS_HOME/.config"

set +e # Per-type failures are not fatal

while IFS='|' read -r mime_type preferred; do
	mime_type=$(echo "$mime_type" | xargs)
	preferred=$(echo "$preferred" | xargs)
	case $mime_type in ''|'#'*) continue ;; esac

	desktop_file=$(find_handler "$mime_type" "$preferred") || continue
	runuser -u "$DEBPLUS_USER" -- env HOME="$DEBPLUS_HOME" \
		xdg-mime default "$desktop_file" "$mime_type" </dev/null ||
		echo "xdg-mime failed for $mime_type"
done < "$MIMELIST"
rm -f "$MIMELIST"

exit 0
