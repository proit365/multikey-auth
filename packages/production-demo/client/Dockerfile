FROM node:22.23.5-alpine3.23

WORKDIR /workspace/packages/production-demo/client

COPY packages/javascript /workspace/packages/javascript
COPY packages/production-demo/client/package.json packages/production-demo/client/package-lock.json ./
COPY packages/production-demo/client/validate.js ./

RUN npm ci --omit=dev \
    && chown -R node:node /workspace

USER node

CMD ["sleep", "infinity"]
