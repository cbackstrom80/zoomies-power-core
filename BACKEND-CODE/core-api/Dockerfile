# Multi-stage build: full devDependencies to compile TypeScript, then a
# slim runtime image with only production dependencies. Same image serves
# core-api (CMD below), core-worker (Helm overrides the CronJob's command
# to `node dist/worker.js`), and the one-shot migration job (`node
# dist/migrate.js`) -- one image, three entrypoints, per
# PLANNING/BACKEND_INFRASTRUCTURE_PLAN.md §2.2.

FROM node:20-slim AS build
WORKDIR /app
COPY package.json package-lock.json* ./
RUN npm install
COPY tsconfig.json ./
COPY src ./src
RUN npm run build

FROM node:20-slim AS runtime
WORKDIR /app
ENV NODE_ENV=production
COPY package.json package-lock.json* ./
RUN npm install --omit=dev
COPY --from=build /app/dist ./dist
COPY certs ./certs

EXPOSE 8080
USER node
CMD ["node", "dist/index.js"]
