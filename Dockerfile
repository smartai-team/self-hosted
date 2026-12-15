FROM node:24.22.1-bookworm-slim AS build
WORKDIR /app
COPY package*.json tsconfig.json ./
RUN npm ci --ignore-scripts --no-fund --no-audit
COPY packages ./packages
COPY ["clients/apple/Smart AI Teams/Fonts/", "./clients/apple/Smart AI Teams/Fonts/"]
RUN npm run build && npm prune --omit=dev --ignore-scripts
FROM node:24.22.1-bookworm-slim
WORKDIR /app
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
COPY package.json LICENSE.md THIRD_PARTY_NOTICES.md ./
COPY clients/apple/Licenses ./font-licenses
COPY packages/workspace/openclaw/LICENSE.openclaw ./packages/workspace/openclaw/
COPY app ./app
# Restrictive host umasks must not make the bundled code unreadable for USER node.
RUN chmod -R a+rX /app/app /app/dist /app/packages /app/font-licenses \
    && chmod a+r /app/package.json /app/LICENSE.md /app/THIRD_PARTY_NOTICES.md \
    && mkdir /data && chown node:node /data
USER node
ENV SAT_BIND=0.0.0.0 SAT_DATA_DIR=/data PORT=3780
CMD ["node","app/server.mjs"]
