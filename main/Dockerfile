# syntax=docker/dockerfile:1

# draw.io on workerd, the open-source runtime of Cloudflare Workers: the
# webapp's files and the server of draw.io's src/main/server/selfhost (the
# sign-ins, /proxy, /embed2.js and the editor's settings), from the same
# worker sources as draw.io's own servers. No Java.

# The draw.io sources as published on GitHub: the webapp (built by draw.io's
# release, so nothing is built here) and the server, whose package files
# (src/main/server/selfhost/package.json and package-lock.json) pin the
# version of workerd. Only those folders are checked out, once for all
# platforms; a path that the public repository lacks fails the build (its
# test/ is not published). DRAWIO_REF is the release (such as v32.8.9, as CI
# sets it), else the default branch. test/build-from-tree.sh builds from a
# tree of draw.io through this clone. docker build --build-context
# drawio=<a checkout of draw.io> takes that checkout instead (it needs the
# same paths, and a private checkout has paths that the public repository
# lacks): for testing only, never for an image that is pushed.
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS clone

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends \
        ca-certificates \
        git && \
    rm -rf /var/lib/apt/lists/*

ARG DRAWIO_REPOSITORY=https://github.com/jgraph/drawio.git
ARG DRAWIO_REF=

RUN git clone --depth 1 --filter=blob:none --sparse ${DRAWIO_REF:+--branch "$DRAWIO_REF"} "${DRAWIO_REPOSITORY}" /drawio && \
    cd /drawio && \
    git sparse-checkout set --no-cone /src/main/webapp/ /src/main/server/selfhost/ /src/main/server/workers/

FROM scratch AS drawio

COPY --from=clone /drawio/src/main/webapp/ /src/main/webapp/
COPY --from=clone /drawio/src/main/server/selfhost/ /src/main/server/selfhost/
COPY --from=clone /drawio/src/main/server/workers/ /src/main/server/workers/

# workerd for the platform of the image, the version that the server's
# package files pin (updated in draw.io, whose tests of the server run the
# same); npm ci checks it against the hashes of their lockfile. draw.io
# versions from before the pin moved there fail here ("not found").
FROM node:24-trixie-slim AS workerd

COPY --from=drawio /src/main/server/selfhost/package.json /src/main/server/selfhost/package-lock.json /workerd/

RUN cd /workerd && \
    npm ci --ignore-scripts --no-audit --no-fund && \
    cp "$(node -p "require('workerd').default")" /usr/local/bin/workerd && \
    /usr/local/bin/workerd --version

# The files of the image, owned by root and read-only for the server: the
# webapp where the Java image had it (/usr/local/tomcat/webapps/draw, the path
# of config.capnp), without WEB-INF and META-INF, which only Tomcat read; the
# server next to it. Prepared here, once for all platforms, so that no file
# that is removed or changed stays in a layer of the image.
FROM --platform=$BUILDPLATFORM debian:trixie-slim AS files

COPY --from=drawio /src/main/webapp/ /files/usr/local/tomcat/webapps/draw/
COPY --from=drawio /src/main/server/selfhost/ /files/opt/drawio/server/selfhost/
COPY --from=drawio /src/main/server/workers/ /files/opt/drawio/server/workers/
COPY healthcheck.sh /files/opt/drawio/healthcheck.sh

# The build fails where the sources lack the server's https (tls.capnp) or
# its authorities (prepare_authorities of entrypoint.sh): draw.io versions
# before the server had them
RUN rm -rf /files/usr/local/tomcat/webapps/draw/WEB-INF /files/usr/local/tomcat/webapps/draw/META-INF && \
    test -f /files/opt/drawio/server/selfhost/tls.capnp && \
    grep -q '^prepare_authorities()' /files/opt/drawio/server/selfhost/entrypoint.sh && \
    chmod -R u=rwX,go=rX /files && \
    chmod 755 /files/opt/drawio/server/selfhost/entrypoint.sh /files/opt/drawio/healthcheck.sh

FROM debian:trixie-slim

# bash runs the entrypoint; openssl makes and checks the certificate of https
# and reads DRAWIO_EXTRA_CA_CERTS; ca-certificates are the authorities that
# the server's https requests trust; dumb-init is process 1 (below); curl runs
# the HEALTHCHECK
RUN apt-get update -y && \
    apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        dumb-init \
        openssl && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --from=workerd /usr/local/bin/workerd /usr/local/bin/workerd
COPY --from=files /files/ /

# The tomcat user of earlier images, with their UID and GID, so that files
# mounted for them (a keystore at /usr/local/tomcat/.keystore, PEM files,
# secrets) stay readable. The server writes only into TMPDIR (/tmp), so it
# also runs under any other UID (--user, OpenShift). [jgraph/docker-drawio#186]
RUN groupadd -r -g 999 tomcat && \
    useradd -u 1001 -g tomcat -d /usr/local/tomcat -M -s /usr/sbin/nologin tomcat

USER tomcat

WORKDIR /usr/local/tomcat

EXPOSE 8080 8443

# The editor page at the context path of DRAWIO_SERVER_URL or DRAWIO_BASE_URL
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
    CMD ["/opt/drawio/healthcheck.sh"]

# dumb-init is process 1: workerd, which entrypoint.sh starts with exec, would
# ignore SIGINT there (Ctrl-C of docker run). dumb-init passes it on as
# SIGTERM, on which workerd answers the requests in progress and ends, as on
# docker stop.
ENTRYPOINT ["/usr/bin/dumb-init", "--rewrite", "2:15", "--", "/opt/drawio/server/selfhost/entrypoint.sh"]

# Set last, so that a new CREATED on every build does not invalidate the cache
# of the steps above. Without these, the image would show the labels of the
# Debian base image.
ARG VERSION=
ARG CREATED=
ARG REVISION=

LABEL maintainer="draw.io Ltd" \
      org.opencontainers.image.title="draw.io" \
      org.opencontainers.image.description="draw.io, the whiteboarding and diagramming web app, on workerd. A test version for evaluating draw.io; a paid production version is available for production deployments." \
      org.opencontainers.image.authors="draw.io Ltd" \
      org.opencontainers.image.vendor="draw.io Ltd" \
      org.opencontainers.image.url="https://www.drawio.com" \
      org.opencontainers.image.source="https://github.com/jgraph/docker-drawio" \
      org.opencontainers.image.documentation="https://github.com/jgraph/docker-drawio#readme" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.created="${CREATED}" \
      org.opencontainers.image.revision="${REVISION}"
