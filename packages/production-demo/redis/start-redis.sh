#!/bin/sh
set -eu

password="$(tr -d '\r\n' < /run/secrets/redis_password)"
case "$password" in
    ''|*[!0-9a-f]*)
        echo "Redis secret must be a non-empty hexadecimal string." >&2
        exit 1
        ;;
esac

umask 077
printf 'requirepass %s\nappendonly yes\nappendfsync everysec\n' "$password" > /tmp/redis.conf
exec redis-server /tmp/redis.conf --dir /data
