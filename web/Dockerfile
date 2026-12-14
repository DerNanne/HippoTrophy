# The web app, built and checked against the iPhone app's numbers.
FROM node:24-alpine AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm test && npm run build

FROM httpd:2.4-alpine

# mod_dav keeps its locks in a DBM file; the image brings no driver for one.
RUN apk add --no-cache apr-util-dbm_gdbm

COPY server/httpd.conf /usr/local/apache2/conf/httpd.conf
COPY server/entrypoint.sh /usr/local/bin/hippotrophy-entrypoint
RUN rm -rf /usr/local/apache2/htdocs/* && chmod 755 /usr/local/bin/hippotrophy-entrypoint
COPY --from=web /web/dist/ /usr/local/apache2/htdocs/
# Answered with the signed-in user's name in a header — see httpd.conf.
RUN : > /usr/local/apache2/htdocs/whoami

VOLUME /data
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/hippotrophy-entrypoint"]
