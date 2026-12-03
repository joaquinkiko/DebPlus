#!/bin/bash
set -e
. /etc/default/locale
runuser -u "$DEBPLUS_USER" -- env LANG="$LANG" HOME="$DEBPLUS_HOME" xdg-user-dirs-update
