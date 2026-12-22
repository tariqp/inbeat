# Build from the root of the repository: docker build -f apps/server/Dockerfile .
FROM node:24-alpine
WORKDIR /app
COPY package.json package-lock.json ./
COPY apps/server/package.json apps/server/
COPY apps/site/package.json apps/site/
RUN npm ci --omit=dev --workspace=inbeat-server
COPY apps/server/src apps/server/src
WORKDIR /app/apps/server
RUN mkdir /data && chown node:node /data
ENV NODE_ENV=production DB_PATH=/data/inbeat.db
USER node
VOLUME /data
EXPOSE 3000
HEALTHCHECK CMD wget -qO- "http://127.0.0.1:${PORT:-3000}/health" || exit 1
CMD ["node", "src/index.ts"]
