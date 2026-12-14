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
RUN npm test && npm run build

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
