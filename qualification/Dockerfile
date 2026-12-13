FROM node:24-bookworm-slim AS builder
WORKDIR /core
COPY package.json package-lock.json tsconfig.json ./
RUN npm ci --ignore-scripts --no-audit --no-fund
COPY packages ./packages
RUN npm run build:core && npm prune --omit=dev --ignore-scripts
FROM ghcr.io/openclaw/openclaw:2026.11.10@sha256:230afbdd8344310cac1e2d8e5dfad67315e82f3757692014310e77653639acb0
COPY --from=builder /core/dist /opt/sat/dist
COPY --from=builder /core/node_modules /opt/sat/node_modules
COPY --from=builder /core/package.json /opt/sat/package.json
COPY LICENSE.md THIRD_PARTY_NOTICES.md /opt/sat/
COPY packages/workspace/openclaw/LICENSE.openclaw /opt/sat/packages/workspace/openclaw/
COPY qualification/run.mjs /opt/sat/qualification.mjs
ENTRYPOINT ["node", "/opt/sat/qualification.mjs"]
CMD []
