FROM redis:7.4.12-alpine

COPY start-redis.sh /usr/local/bin/start-redis
RUN chmod 0555 /usr/local/bin/start-redis

USER redis
ENTRYPOINT ["/usr/local/bin/start-redis"]
