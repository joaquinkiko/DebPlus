#!/bin/sh
# check-lists.sh: verify every package named in the DebPlus .list files exists,
# and sanity-check the other columns (requires, modes, scripts, repos, flags).
#
# Usage: ./check-lists.sh [--host] [PROJECT_DIR]
#   --host   use the host's apt cache instead of building a temporary one
#            for $SUITE from profile.env (default, needs network, no root)
#
# Exit status: 0 = all good, 1 = problems found, 2 = setup failure.

set -eu

USE_HOST=0
ROOT=$(cd "$(dirname "$0")" && pwd)
for arg in "$@"; do
	case $arg in
		--host) USE_HOST=1 ;;
		-h|--help) sed -n '2,9p' "$0"; exit 0 ;;
		*) ROOT=$(cd "$arg" && pwd) ;;
	esac
done

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM
PROBLEMS="$TMP/problems"
: > "$PROBLEMS"

problem() { echo "$*" >> "$PROBLEMS"; }
msg() { echo ":: $*"; }
fatal() { echo "ERROR: $*" >&2; exit 2; }

[ -f "$ROOT/profile.env" ] || fatal "profile.env not found in $ROOT"
# shellcheck disable=SC1091
. "$ROOT/profile.env"
: "${SUITE:?profile.env does not set SUITE}"
: "${MIRROR:?profile.env does not set MIRROR}"

# ── Helpers ────────────────────────────────────────────────────────────

# Non-blank, non-comment lines of a file.
strip() { grep -Ev '^[[:space:]]*(#|$)' "$1" || true; }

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
check_cols options/wms.list        6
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

# wms.list: local repos must exist, group must be known
col options/wms.list 3 | while IFS= read -r repo; do
	case $repo in
		/*) [ -e "$ROOT/options/wm/${repo#/}" ] ||
			problem "options/wms.list: local repo options/wm/${repo#/} not found" ;;
	esac
done
col options/wms.list 6 | sort -u | while IFS= read -r group; do
	case $group in desktop|wayland|x11) ;; *) problem "options/wms.list: unknown group '$group'" ;; esac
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

# ── 2. Collect every package name ──────────────────────────────────────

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
} 2>/dev/null | grep -v '^$' > "$ALL" || true

cut -f2 "$ALL" | sort -u > "$TMP/names"
msg "$(wc -l < "$TMP/names") unique package names from $(cut -f1 "$ALL" | sort -u | wc -l) files"

# ── 3. Apt cache ───────────────────────────────────────────────────────

mkdir -p "$TMP/bin"
command -v apt-cache >/dev/null 2>&1 || fatal "apt-cache not found (run on a Debian/Ubuntu host)"

if [ "$USE_HOST" -eq 1 ]; then
	msg "Using the host's apt cache"
	printf '#!/bin/sh\nexec apt-cache "$@"\n' > "$TMP/bin/apt-cache"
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
chmod +x "$TMP/bin/apt-cache"

# ── 4. Verify packages ─────────────────────────────────────────────────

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

# ── 5. Report ──────────────────────────────────────────────────────────

echo
if [ -s "$PROBLEMS" ]; then
	sort -u "$PROBLEMS"
	echo
	echo "FAILED: $(sort -u "$PROBLEMS" | wc -l) problem(s) found"
	exit 1
fi
echo "OK: all $(wc -l < "$TMP/names") packages exist and all list files are consistent"