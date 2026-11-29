#!/bin/bash
set -eu

runtime_password="$(tr -d '\r\n' < /run/secrets/mysql_runtime_password)"
case "$runtime_password" in
    ''|*[!0-9a-f]*)
        echo "MySQL runtime secret must be a non-empty hexadecimal string." >&2
        exit 1
        ;;
esac
case "$MYSQL_DATABASE" in
    ''|*[!a-zA-Z0-9_]*)
        echo "MySQL database name contains unsupported characters." >&2
        exit 1
        ;;
esac
case "$MYSQL_RUNTIME_USERNAME" in
    ''|*[!a-zA-Z0-9_]*)
        echo "MySQL runtime username contains unsupported characters." >&2
        exit 1
        ;;
esac

MYSQL_PWD="$(tr -d '\r\n' < /run/secrets/mysql_root_password)" mysql --protocol=socket -uroot <<SQL
CREATE USER '${MYSQL_RUNTIME_USERNAME}'@'%' IDENTIFIED BY '${runtime_password}';
GRANT SELECT, INSERT, UPDATE, DELETE ON \`${MYSQL_DATABASE}\`.* TO '${MYSQL_RUNTIME_USERNAME}'@'%';
SQL
