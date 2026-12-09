
FROM node:26-alpine AS deps

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

FROM alpine:3.25 AS runtime

WORKDIR /app
ENV NODE_ENV=production

RUN apk add --no-cache nodejs \
    && addgroup -S node \
    && adduser -S -G node node

COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src

USER node

EXPOSE 3000

CMD ["node", "src/index.js"]
