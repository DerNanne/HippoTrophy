# The web app, built and checked against the iPhone app's numbers. Built from
# the root of the repository, which holds what it takes from the app —
# export/ and the pictograms:
#
#   docker build -f web/Dockerfile .
#
# compose.yaml does that.
FROM node:24-alpine AS web
WORKDIR /repository/web/client
COPY web/client/package.json web/client/package-lock.json ./
RUN npm ci
COPY export/ /repository/export/
COPY HippoTrophy/Resources/Assets.xcassets/Pictograms/ /repository/HippoTrophy/Resources/Assets.xcassets/Pictograms/
COPY web/client/ ./
# Its tests sign in at the sync server and read from it.
COPY web/server/package.json /repository/web/server/
COPY web/server/src/ /repository/web/server/src/
RUN npm test && npm run build

# The server the apps will sync with (server/src): checked, tested and
# compiled. Nothing below needs this stage unless the target is `sync`.
FROM node:24-alpine AS server
WORKDIR /repository/web/server
COPY web/server/package.json web/server/package-lock.json ./
RUN npm ci
COPY web/server/ ./
RUN npm run check && npm test && npm run build

# The image that takes over once the sync is in the apps: the web app and
# the server under /api, as one Node process that is not root. Built only
# when asked for by name:
#
#   docker build -f web/Dockerfile --target sync -t hippotrophy-sync .
#
# Until then the image is the last stage below, as it has been.
FROM node:24-alpine AS sync
ARG SOURCE_COMMIT=
ENV NODE_ENV=production \
    HIPPOTROPHY_DATA=/data \
    HIPPOTROPHY_PUBLIC=/app/public \
    HIPPOTROPHY_LISTEN_HOST=0.0.0.0 \
    HIPPOTROPHY_COMMIT=$SOURCE_COMMIT
WORKDIR /app
COPY --from=server /repository/web/server/package.json ./
COPY --from=server /repository/web/server/dist/ ./dist/
COPY --from=web /repository/web/client/dist/ ./public/
# `docker compose exec web hippotrophy user add <name>`. And /data belongs to
# the user the server runs as, so that a new volume does too.
RUN printf '#!/bin/sh\nexec node /app/dist/cli.js "$@"\n' > /usr/local/bin/hippotrophy \
    && chmod 755 /usr/local/bin/hippotrophy \
    && mkdir /data && chown node:node /data && chmod 700 /data
USER node
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s \
    CMD node -e "fetch('http://127.0.0.1:8080/api/version').then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1))"
CMD ["node", "dist/main.js"]

FROM httpd:2.4-alpine

# mod_dav keeps its locks in a DBM file; the image brings no driver for one.
RUN apk add --no-cache apr-util-dbm_gdbm

COPY web/server/httpd.conf /usr/local/apache2/conf/httpd.conf
COPY web/server/entrypoint.sh /usr/local/bin/hippotrophy-entrypoint
RUN rm -rf /usr/local/apache2/htdocs/* && chmod 755 /usr/local/bin/hippotrophy-entrypoint
COPY --from=web /repository/web/client/dist/ /usr/local/apache2/htdocs/
# Answered with the signed-in user's name in a header — see httpd.conf.
RUN : > /usr/local/apache2/htdocs/whoami

VOLUME /data
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/hippotrophy-entrypoint"]
