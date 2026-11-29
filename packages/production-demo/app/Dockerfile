FROM composer:2.8.12 AS composer

FROM php:8.3.37-fpm-bookworm

RUN apt-get update \
    && apt-get install -y --no-install-recommends libonig-dev unzip \
    && docker-php-ext-install mbstring pdo_mysql \
    && apt-get purge -y --auto-remove libonig-dev \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/lib/mkap-exports /run/secrets \
    && chown -R www-data:www-data /var/lib/mkap-exports /var/www/html

COPY --from=composer /usr/bin/composer /usr/local/bin/composer
COPY packages/core /var/core
COPY packages/server /var/server
COPY packages/laravel-server /var/laravel-server
COPY packages/production-demo/app /var/www/html
COPY packages/production-demo/app/php-production.ini /usr/local/etc/php/conf.d/zz-mkap-production.ini

WORKDIR /var/www/html

RUN composer install --no-dev --no-interaction --no-scripts --classmap-authoritative \
    && printf '%s' 'base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' > /run/secrets/laravel_app_key \
    && printf '%s' 'build-only-placeholder' > /run/secrets/mysql_app_password \
    && printf '%s' 'build-only-placeholder' > /run/secrets/redis_password \
    && APP_ENV=production APP_DEBUG=false APP_KEY_FILE=/run/secrets/laravel_app_key DB_PASSWORD_FILE=/run/secrets/mysql_app_password REDIS_PASSWORD_FILE=/run/secrets/redis_password php artisan package:discover --ansi \
    && rm -f /run/secrets/laravel_app_key /run/secrets/mysql_app_password /run/secrets/redis_password \
    && chown -R www-data:www-data storage bootstrap/cache /var/lib/mkap-exports

USER www-data

CMD ["php-fpm", "-F"]
