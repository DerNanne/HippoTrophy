#!/bin/sh
# Writes the login from the environment, makes the user's folder and hands
# over to Apache. Run at every start, so a changed password in .env takes
# effect with a restart.
set -eu

user="${HIPPOTROPHY_USER:-}"
password="${HIPPOTROPHY_PASSWORD:-}"

if [ -z "$user" ] || [ -z "$password" ]; then
  echo "Set HIPPOTROPHY_USER and HIPPOTROPHY_PASSWORD (see .env.example)." >&2
  exit 1
fi
case "$user" in
  *[!A-Za-z0-9._-]* | .* )
    echo "HIPPOTROPHY_USER may hold letters, digits, dot, dash and underscore, and may not start with a dot." >&2
    exit 1
    ;;
esac

htpasswd -bcB /usr/local/apache2/conf/htpasswd "$user" "$password" 2>/dev/null
mkdir -p "/data/dav/$user" /data/.dav
chown -R daemon:daemon /data

exec httpd-foreground
