#!/bin/sh
# check-packages.sh: verify the DebPlus list files and desktops/ directories.
# Every package must exist, every package set the ISO build or installer installs
# together must resolve (extras rows, boot sets, NVIDIA sets, each desktop), and the
# other columns, DKMS entries, desktop metadata and scripts must be consistent.
#
# Usage: ./check-packages.sh [--host] [--quick] [PROJECT_DIR]
#   --host   use the host's apt cache instead of building a temporary one
#            for $SUITE from profile.env (default, needs network, no root).
#            Installs are then simulated against the host's own packages
#   --quick  skip the install simulation, which is the slow part
#
# Exit status: 0 = all good, 1 = problems found, 2 = setup failure.
# Warnings are printed but do not change the exit status.

set -eu

USE_HOST=0
QUICK=0
ROOT=$(cd "$(dirname "$0")" && pwd)
for arg in "$@"; do
	case $arg in
		--host) USE_HOST=1 ;;
		--quick) QUICK=1 ;;
		-h|--help) sed -n '2,/^$/p' "$0"; exit 0 ;;
		*) ROOT=$(cd "$arg" && pwd) ;;
	esac
done

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM
PROBLEMS="$TMP/problems"
WARNINGS="$TMP/warnings"
: > "$PROBLEMS"
: > "$WARNINGS"

problem() { echo "$*" >> "$PROBLEMS"; }
warn() { echo "$*" >> "$WARNINGS"; }
msg() { echo ":: $*"; }
fatal() { echo "ERROR: $*" >&2; exit 2; }

[ -f "$ROOT/profile.env" ] || fatal "profile.env not found in $ROOT"
# shellcheck disable=SC1091
. "$ROOT/profile.env"
: "${SUITE:?profile.env does not set SUITE}"
: "${MIRROR:?profile.env does not set MIRROR}"

# ── Helpers ────────────────────────────────────────────────────────────

# Non-blank, non-comment lines of a file. A missing file gives nothing.
strip() {
	if [ -f "$1" ]; then grep -Ev '^[[:space:]]*(#|$)' "$1" || true; fi
}

# Trimmed value of column N from a '|' separated list file (path relative to ROOT).
col() { strip "$ROOT/$1" | awk -F'|' -v n="$2" '{ x = $n; gsub(/^[ \t]+|[ \t]+$/, "", x); print x }'; }

# "file<TAB>word" for every word in column N of a '|' list.
words_of_col() {
	strip "$ROOT/$1" | awk -F'|' -v n="$2" -v f="$1" '
		{ k = split($n, w, /[ \t]+/)
		  for (i = 1; i <= k; i++) if (w[i] != "" && w[i] != "-") print f "\t" w[i] }'
}

# "file<TAB>word" for every word in a plain list (one or more packages per line).
words_of_plain() {
	strip "$ROOT/$1" | awk -v f="$1" '{ for (i = 1; i <= NF; i++) print f "\t" $i }'
}

# One word per line, for the same lists.
plain_words() { strip "$ROOT/$1" | tr -s ' \t' '\n'; }

check_cols() { # file min_fields
	if [ ! -f "$ROOT/$1" ]; then problem "$1: file missing"; return; fi
	awk -F'|' -v min="$2" -v f="$1" '
		/^[[:space:]]*(#|$)/ { next }
		NF < min { printf "%s:%d: expected at least %d fields, found %d\n", f, NR, min, NF }
	' "$ROOT/$1" >> "$PROBLEMS"
}

# ── 1. Structure ───────────────────────────────────────────────────────

msg "Checking list structure..."
check_cols options/extras.list     5
check_cols options/custom.list     6
check_cols options/autodetect.list 4
check_cols options/mirrors.list    2
check_cols options/firewall.list   3
check_cols options/components.list 3
check_cols packages/boot.list      2
check_cols packages/optional.list  2
for f in live target headers dkms mesa; do
	[ -f "$ROOT/packages/$f.list" ] || problem "packages/$f.list: file missing"
done

# Reference sets used by the cross-checks below.
col options/extras.list 3 | sort -u > "$TMP/extras_pkgs"
col options/custom.list 1 | sort -u > "$TMP/custom_ids"
col options/components.list 1 | sort -u > "$TMP/component_ids"
words_of_col options/extras.list 3 | cut -f2 | sort -u > "$TMP/extras_words"
{ col options/extras.list 2; col options/custom.list 3; } | tr 'A-Z' 'a-z' | sort -u > "$TMP/sections"
{ cat "$TMP/component_ids" "$TMP/custom_ids" "$TMP/extras_words"; echo i386; echo -; } |
	sort -u > "$TMP/valid_req"

# requires columns must name a component, i386, or a package/custom id.
check_requires() { # file column
	col "$1" "$2" | awk -v f="$1" -v valid="$TMP/valid_req" '
		BEGIN { while ((getline l < valid) > 0) v[l] = 1 }
		{ n = split($0, a, ",")
		  for (i = 1; i <= n; i++) { x = a[i]; gsub(/[ \t]/, "", x)
			if (!(x in v)) printf "%s: unknown requirement: %s\n", f, x } }
	' >> "$PROBLEMS"
}
check_requires options/extras.list 5
check_requires options/custom.list 6

# extras.list menu column
col options/extras.list 1 | sort -u | while IFS= read -r menu; do
	case $menu in hardware|software) ;; *) problem "options/extras.list: unknown menu '$menu'" ;; esac
done

# extras.list bake column: "bake" ships the package on the ISO
col options/extras.list 6 | sort -u | while IFS= read -r flag; do
	case $flag in bake|-|"") ;; *) problem "options/extras.list: unknown flag '$flag' in column 6 (use bake or -)" ;; esac
done

# autodetect.list: package must have an extras.list row, mode must be known
col options/autodetect.list 3 | sort -u | while IFS= read -r pkg; do
	grep -qxF -- "$pkg" "$TMP/extras_pkgs" ||
		problem "options/autodetect.list: no extras.list row for '$pkg'"
done
col options/autodetect.list 4 | sort -u | while IFS= read -r mode; do
	case $mode in add|suggest) ;; *) problem "options/autodetect.list: unknown mode '$mode'" ;; esac
done

# custom.list: script must exist
col options/custom.list 5 | while IFS= read -r script; do
	[ -f "$ROOT/options/custom/$script" ] ||
		problem "options/custom.list: missing script options/custom/$script"
done

# mirrors.list: URLs
col options/mirrors.list 2 | while IFS= read -r url; do
	case $url in http://?*|https://?*) ;; *) problem "options/mirrors.list: bad URL '$url'" ;; esac
done

# boot.list needs both modes
for mode in uefi bios; do
	col packages/boot.list 1 | grep -qxF "$mode" || problem "packages/boot.list: no '$mode' row"
done

# optional.list flags must exist on Config
CONFIG_PY="$ROOT/installer/config.py"
if [ -f "$CONFIG_PY" ]; then
	col packages/optional.list 2 | while IFS= read -r flag; do
		grep -Eq "^[[:space:]]+$flag[[:space:]]*:" "$CONFIG_PY" ||
			problem "packages/optional.list: Config has no field '$flag'"
	done
fi

# DKMS. These modules need kernel headers, and Secure Boot signing is only set up for
# packages the user picks from extras.list, so each one has to be offered there.
: > "$TMP/dkms_pkgs"
if [ -n "$(strip "$ROOT/packages/dkms.list")" ]; then
	words_of_plain packages/dkms.list | cut -f2 | sort -u > "$TMP/dkms_pkgs"
	if [ -z "$(strip "$ROOT/packages/headers.list")" ]; then
		problem "packages/headers.list is empty, but packages/dkms.list needs kernel headers"
	fi
	while IFS= read -r pkg; do
		if ! grep -qxF -- "$pkg" "$TMP/extras_words"; then
			warn "packages/dkms.list: '$pkg' is not offered by any extras.list row"
		fi
	done < "$TMP/dkms_pkgs"
fi

# ── 2. Desktops ────────────────────────────────────────────────────────

msg "Checking desktops..."
DESKTOPS="$ROOT/desktops"
: > "$TMP/used_tags"
if [ ! -d "$DESKTOPS" ]; then problem "desktops/: directory missing"; fi

# Trimmed field N of the first row of a desktop's meta.list.
meta_field() {
	strip "$1/meta.list" | awk -F'|' -v n="$2" 'NR == 1 { x = $n; gsub(/^[ \t]+|[ \t]+$/, "", x); print x }'
}

# Packages of a desktop and of the shared directories its tags name, one per line.
desktop_words() { # id [list]
	_file=${2:-packages.list}
	_dir="$DESKTOPS/$1"
	set -- "$_dir/$_file"
	for _tag in $(meta_field "$_dir" 5 | tr ',' ' '); do
		set -- "$@" "$DESKTOPS/shared/$_tag/$_file"
	done
	for _list in "$@"; do
		if [ -f "$_list" ]; then strip "$_list" | tr -s ' \t' '\n'; fi
	done | awk 'NF && !seen[$0]++'
}

# Paths of the recommend.list files a desktop reads: its own, then those of its shared tags.
recommend_files() { # id
	_dir="$DESKTOPS/$1"
	echo "$_dir/recommend.list"
	for _tag in $(meta_field "$_dir" 5 | tr ',' ' '); do
		echo "$DESKTOPS/shared/$_tag/recommend.list"
	done
}

# Packages in column 2 of those files, one per line.
recommend_words() { # id
	recommend_files "$1" | while IFS= read -r _list; do
		if [ -f "$_list" ]; then
			strip "$_list" | awk -F'|' 'NF >= 2 { print $2 }' | tr -s ' \t' '\n'
		fi
	done | awk 'NF && !seen[$0]++'
}

# Files the installer never reads, bad root/user entries, and script syntax.
check_layer() { # dir rel kind
	for entry in "$1"/* "$1"/.[!.]*; do
		if [ ! -e "$entry" ] && [ ! -L "$entry" ]; then continue; fi
		name=$(basename "$entry")
		case $name in
			packages.list|remove.list|recommend.list|pre.sh|post.sh|root|user|.gitkeep) ;;
			meta.list)
				if [ "$3" != desktop ]; then
					warn "$2/meta.list: only desktops read meta.list, not shared directories"
				fi ;;
			*) warn "$2/$name: the installer does not read this" ;;
		esac
	done
	for sub in root user; do
		if [ -e "$1/$sub" ] && [ ! -d "$1/$sub" ]; then problem "$2/$sub: must be a directory"; fi
	done
	for script in pre.sh post.sh; do
		if [ -f "$1/$script" ] && command -v bash >/dev/null 2>&1; then
			if ! _err=$(bash -n "$1/$script" 2>&1); then
				problem "$2/$script: syntax error: $(echo "$_err" | head -n 1)"
			fi
		fi
	done
}

# A baked desktop installs offline, where scripts that fetch things would fail.
warn_if_networked() { # file rel
	if [ -f "$1" ] && ! grep -q DEBPLUS_ONLINE "$1" &&
		grep -Eq 'curl|wget|git clone|add-apt-repository|apt-key|apt(-get)? +update' "$1"; then
		warn "$2: uses the network without checking DEBPLUS_ONLINE, and the desktop is baked for offline installs"
	fi
}

for dir in "$DESKTOPS"/*/; do
	[ -d "$dir" ] || continue
	dir=${dir%/}
	id=$(basename "$dir")
	if [ "$id" = shared ]; then continue; fi
	rel="desktops/$id"
	case $id in
		console|custom) problem "$rel: '$id' is a reserved name" ;;
	esac
	case $id in
		*[!a-z0-9_-]*|[!a-z0-9]*) warn "$rel: directory names should be lowercase letters, digits, - and _" ;;
	esac
	check_layer "$dir" "$rel" desktop

	if [ ! -f "$dir/meta.list" ]; then problem "$rel: no meta.list"; continue; fi
	rows=$(strip "$dir/meta.list" | wc -l)
	if [ "$rows" -ne 1 ]; then problem "$rel/meta.list: expected one row, found $rows"; continue; fi
	fields=$(strip "$dir/meta.list" | awk -F'|' '{ print NF }')
	if [ "$fields" -lt 3 ]; then
		problem "$rel/meta.list: expected label | description | group | bake | tags, found $fields fields"
		continue
	fi
	[ -n "$(meta_field "$dir" 1)" ] || problem "$rel/meta.list: empty label"
	case $(meta_field "$dir" 3) in
		desktop|wayland|x11) ;;
		*) problem "$rel/meta.list: unknown group '$(meta_field "$dir" 3)'" ;;
	esac
	bake=$(meta_field "$dir" 4)
	case $bake in
		bake|-|"") ;;
		*) problem "$rel/meta.list: unknown bake value '$bake' (use bake or -)" ;;
	esac
	tags=$(meta_field "$dir" 5 | tr ',' ' ')
	for tag in $tags; do
		if [ "$tag" = - ]; then continue; fi
		case $tag in
			*[!a-z0-9_-]*|[!a-z0-9]*) problem "$rel/meta.list: invalid tag '$tag'"; continue ;;
		esac
		echo "$tag" >> "$TMP/used_tags"
		if [ ! -d "$DESKTOPS/shared/$tag" ]; then
			warn "$rel/meta.list: tag '$tag' has no desktops/shared/$tag directory, so it does nothing"
		fi
	done

	if [ -z "$(desktop_words "$id")" ]; then
		warn "$rel: no packages in its packages.list or its shared tags"
	fi
	# needs_mok() only looks at hardware and software picks, so a DKMS package hidden in a
	# desktop would be built unsigned, and on Secure Boot it would not load.
	for pkg in $(desktop_words "$id") $(recommend_words "$id"); do
		if grep -qxF -- "$pkg" "$TMP/dkms_pkgs"; then
			problem "$rel: '$pkg' builds DKMS modules. Offer it from extras.list so Secure Boot signing is set up"
		fi
	done
	for pkg in $(desktop_words "$id" remove.list); do
		if desktop_words "$id" | grep -qxF -- "$pkg"; then
			warn "$rel: '$pkg' is in both packages.list and remove.list"
		fi
	done
	recommend_files "$id" | while IFS= read -r list; do
		if [ ! -f "$list" ]; then continue; fi
		strip "$list" | awk -F'|' -v f="${list#"$ROOT"/}" -v sections="$TMP/sections" \
			-v problems="$PROBLEMS" -v warnings="$WARNINGS" '
			BEGIN { while ((getline l < sections) > 0) s[l] = 1 }
			{ x = tolower($1); gsub(/^[ \t]+|[ \t]+$/, "", x)
			  p = $2; gsub(/^[ \t]+|[ \t]+$/, "", p)
			  if (NF < 2 || x == "" || p == "") {
			  	printf "%s: expected section | packages, found: %s\n", f, $0 >> problems
			  } else if (!(x in s)) {
			  	printf "%s: section \x27%s\x27 matches no extras.list or custom.list section, so it always installs\n", f, x >> warnings
			  } }'
	done
	for pkg in $(recommend_words "$id"); do
		if desktop_words "$id" remove.list | grep -qxF -- "$pkg"; then
			warn "$rel: '$pkg' is in both recommend.list and remove.list"
		fi
	done
	if [ "$bake" = bake ]; then
		for script in pre.sh post.sh; do
			warn_if_networked "$dir/$script" "$rel/$script"
			for tag in $tags; do
				warn_if_networked "$DESKTOPS/shared/$tag/$script" "desktops/shared/$tag/$script"
			done
		done
	fi
done

for dir in "$DESKTOPS"/shared/*/; do
	[ -d "$dir" ] || continue
	dir=${dir%/}
	tag=$(basename "$dir")
	check_layer "$dir" "desktops/shared/$tag" shared
	if ! grep -qxF -- "$tag" "$TMP/used_tags"; then
		warn "desktops/shared/$tag: no desktop lists this tag in meta.list"
	fi
done

# ── 3. Collect every package name ──────────────────────────────────────

msg "Collecting package names..."
ALL="$TMP/all_names"   # file<TAB>name
{
	words_of_plain packages/live.list
	words_of_plain packages/target.list
	words_of_plain packages/headers.list
	words_of_plain packages/dkms.list
	words_of_plain packages/mesa.list
	# installer adds :i386 variants of Mesa when multiarch is on
	words_of_plain packages/mesa.list | awk -F'\t' '{ print $1 "\t" $2 ":i386" }'
	words_of_col packages/boot.list 2
	words_of_col packages/optional.list 1
	words_of_col options/extras.list 3
	for list in "$ROOT"/desktops/*/packages.list "$ROOT"/desktops/shared/*/packages.list \
	            "$ROOT"/desktops/*/remove.list "$ROOT"/desktops/shared/*/remove.list; do
		if [ -f "$list" ]; then words_of_plain "${list#"$ROOT"/}"; fi
	done
	for list in "$ROOT"/desktops/*/recommend.list "$ROOT"/desktops/shared/*/recommend.list; do
		if [ -f "$list" ]; then words_of_col "${list#"$ROOT"/}" 2; fi
	done
} 2>/dev/null | grep -v '^$' > "$ALL" || true

cut -f2 "$ALL" | sort -u > "$TMP/names"
msg "$(wc -l < "$TMP/names") unique package names from $(cut -f1 "$ALL" | sort -u | wc -l) files"

# ── 4. Apt cache ───────────────────────────────────────────────────────

mkdir -p "$TMP/bin"
command -v apt-cache >/dev/null 2>&1 || fatal "apt-cache not found (run on a Debian/Ubuntu host)"

if [ "$USE_HOST" -eq 1 ]; then
	msg "Using the host's apt cache"
	for tool in apt-cache apt-get; do
		printf '#!/bin/sh\nexec %s "$@"\n' "$tool" > "$TMP/bin/$tool"
	done
else
	msg "Building a temporary apt cache for $SUITE (+updates, security, backports)..."
	command -v apt-get >/dev/null 2>&1 || fatal "apt-get not found"
	APT="$TMP/apt"
	mkdir -p "$APT/state/lists/partial" "$APT/cache/archives/partial"
	KEYRING=/usr/share/keyrings/debian-archive-keyring.gpg
	if [ -f "$KEYRING" ]; then
		OPT="arch=amd64,i386 signed-by=$KEYRING"
	else
		echo "WARNING: $KEYRING missing, trusting repos without verification" >&2
		OPT="arch=amd64,i386 trusted=yes"
	fi
	COMPONENTS="main contrib non-free-firmware non-free"
	cat > "$APT/sources.list" << EOF
deb [$OPT] $MIRROR $SUITE $COMPONENTS
deb [$OPT] $MIRROR $SUITE-updates $COMPONENTS
deb [$OPT] $MIRROR $SUITE-backports $COMPONENTS
deb [$OPT] http://security.debian.org/debian-security $SUITE-security $COMPONENTS
EOF
	for tool in apt-cache apt-get; do
		cat > "$TMP/bin/$tool" << EOF
#!/bin/sh
exec $tool \\
	-o Dir::Etc::sourcelist=$APT/sources.list \\
	-o Dir::Etc::sourceparts=- \\
	-o Dir::State=$APT/state \\
	-o Dir::State::status=/dev/null \\
	-o Dir::Cache=$APT/cache \\
	-o APT::Architecture=amd64 \\
	-o APT::Architectures::=amd64 \\
	-o APT::Architectures::=i386 \\
	-o APT::Sandbox::User=root \\
	-o Debug::NoLocking=true \\
	"\$@"
EOF
		chmod +x "$TMP/bin/$tool"
	done
	"$TMP/bin/apt-get" update -q > "$TMP/update.log" 2>&1 || {
		cat "$TMP/update.log" >&2
		fatal "apt-get update failed for $SUITE"
	}
fi
chmod +x "$TMP/bin/apt-cache" "$TMP/bin/apt-get"

# ── 5. Verify packages ─────────────────────────────────────────────────

msg "Verifying packages exist and have an install candidate..."
# `apt-cache policy` prints "name:" then "  Candidate: x". Unknown names print nothing,
# and virtual packages have no candidate, so only real installable packages are listed.
xargs "$TMP/bin/apt-cache" policy < "$TMP/names" 2>/dev/null | awk '
	/^[^ ].*:$/ { sub(/:$/, ""); cur = $0; next }
	/^  Candidate:/ && cur != "" { if ($2 != "(none)") print cur; cur = "" }
' | sort -u > "$TMP/found"

comm -23 "$TMP/names" "$TMP/found" > "$TMP/missing"

if [ -s "$TMP/missing" ]; then
	awk -F'\t' 'NR == FNR { m[$1]; next } $2 in m { printf "package not found: %-40s (%s)\n", $2, $1 }' \
		"$TMP/missing" "$ALL" | sort -u >> "$PROBLEMS"
fi

# ── 6. Simulate installs ───────────────────────────────────────────────
# Mirrors how the ISO build and installer group packages. Missing names are reported
# above, so they are left out here and a set only fails for a real conflict or dependency.

known() { grep -xFf "$TMP/found" || true; }

simulate() { # label, with the package names on stdin
	_label=$1
	_pkgs=$(known | tr '\n' ' ')
	if [ -z "$_pkgs" ]; then return 0; fi
	# shellcheck disable=SC2086
	if ! "$TMP/bin/apt-get" -s -q install -y --no-install-recommends $_pkgs > "$TMP/sim.out" 2>&1 < /dev/null; then
		_why=$(grep -E '^( [^ ]|E:)' "$TMP/sim.out" | head -n 4 | tr '\n' ' ' || true)
		problem "cannot install together: $_label: ${_why:-see apt-get -s install}"
	fi
}

# Packages of rows flagged bake, one row per line, as build-iso.sh reads them.
baked_extras_rows() {
	strip "$ROOT/options/extras.list" | awk -F'|' '
		NF >= 6 { f = $6; gsub(/^[ \t]+|[ \t]+$/, "", f); if (f == "bake") print $3 }'
}

boot_words() { # mode
	strip "$ROOT/packages/boot.list" | awk -F'|' -v m="$1" '
		{ x = $1; gsub(/^[ \t]+|[ \t]+$/, "", x); if (x == m) print $2 }' | tr -s ' \t' '\n'
}

if [ "$QUICK" -eq 1 ]; then
	msg "Skipping install simulation (--quick)"
else
	msg "Simulating installs..."
	plain_words packages/live.list | simulate "packages/live.list"
	plain_words packages/target.list | simulate "packages/target.list"
	# The sets build-iso.sh downloads. BIOS and UEFI are apart because grub-pc conflicts
	# with the UEFI stack, and the NVIDIA open and proprietary DKMS packages may conflict.
	{ col packages/optional.list 1; plain_words packages/headers.list
	  baked_extras_rows | { grep -v nvidia || true; }; } | tr -s ' \t' '\n' |
		simulate "common set (optional.list, headers.list, baked extras)"
	boot_words uefi | simulate "boot.list uefi"
	boot_words bios | simulate "boot.list bios"
	baked_extras_rows | { grep -E 'nvidia-open-kernel-dkms|nvidia-settings' || true; } |
		tr -s ' \t' '\n' | simulate "baked NVIDIA open set"
	baked_extras_rows | { grep -E 'nvidia-kernel-dkms|nvidia-settings' || true; } |
		tr -s ' \t' '\n' | simulate "baked NVIDIA proprietary set"
	# The installer installs each extras row on its own.
	col options/extras.list 3 | sort -u | while IFS= read -r row; do
		# shellcheck disable=SC2086
		printf '%s\n' $row | simulate "extras.list row '$row'"
	done
	# Every desktop installs as one set: its packages plus those of its shared tags.
	for dir in "$DESKTOPS"/*/; do
		[ -f "${dir}meta.list" ] || continue
		id=$(basename "$dir")
		if [ "$id" = shared ]; then continue; fi
		{ desktop_words "$id"; recommend_words "$id"; } |
			simulate "desktops/$id (with its shared tags and recommended apps)"
	done
fi

# ── 7. Report ──────────────────────────────────────────────────────────

echo
if [ -s "$WARNINGS" ]; then
	echo "Warnings:"
	sort -u "$WARNINGS" | sed 's/^/  /'
	echo
fi
if [ -s "$PROBLEMS" ]; then
	sort -u "$PROBLEMS"
	echo
	echo "FAILED: $(sort -u "$PROBLEMS" | wc -l) problem(s) found"
	exit 1
fi
echo "OK: all $(wc -l < "$TMP/names") packages exist and all list files are consistent"
