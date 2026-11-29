#!/bin/sh
set -eu

demo_directory=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
secret_directory="$demo_directory/secrets"
umask 077

if ! command -v openssl >/dev/null 2>&1; then
    echo "openssl is required to generate local demo secrets." >&2
    exit 1
fi

mkdir -p "$secret_directory"
chmod 0700 "$secret_directory"
for name in \
    laravel_app_key \
    mkap_master_key \
    mkap_export_wrapping_key \
    mysql_root_password \
    mysql_bootstrap_password \
    mysql_runtime_password \
    redis_password
do
    if [ -e "$secret_directory/$name" ]; then
        echo "Secret files already exist; refusing to overwrite them." >&2
        exit 1
    fi
done

printf 'base64:%s\n' "$(openssl rand -base64 32 | tr -d '\n')" > "$secret_directory/laravel_app_key"
for name in \
    mkap_master_key \
    mkap_export_wrapping_key \
    mysql_root_password \
    mysql_bootstrap_password \
    mysql_runtime_password \
    redis_password
do
    openssl rand -hex 32 > "$secret_directory/$name"
done

if [ ! -e "$demo_directory/.env" ]; then
    cp "$demo_directory/.env.example" "$demo_directory/.env"
    chmod 0600 "$demo_directory/.env"
fi

chmod 0444 "$secret_directory"/*
echo "Generated local-only secrets. Back them up securely; do not commit them."
