FROM mysql:8.4.13

COPY create-runtime-user.sh /docker-entrypoint-initdb.d/10-create-runtime-user.sh
RUN chmod 0555 /docker-entrypoint-initdb.d/10-create-runtime-user.sh
