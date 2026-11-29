FROM nginx:1.28.0-alpine

COPY packages/production-demo/app/public /var/www/html/public
COPY packages/production-demo/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY packages/production-demo/nginx/nginx.conf /etc/nginx/nginx.conf

USER nginx
