FROM eclipse-temurin:11-jdk-jammy AS build

RUN apt-get update -y && \
# this solves some weird issue with openjdk-11-jdk-headless
# https://github.com/nextcloud/docker/issues/380
    mkdir -p /usr/share/man/man1 && \
    apt-get install -y \
        ant \
        git \
        unzip

RUN cd /tmp && \
    git clone --depth 1 https://github.com/jgraph/drawio.git && \
    cd /tmp/drawio/etc/build/ && \
    ant war

# Extract the WAR here rather than in the final image, so that neither the WAR
# nor a second copy of the extracted files (which a chown or chmod in a later
# layer would make) ends up in its layers. g=u gives the root group the owner's
# permissions (see the tomcat user below); COPY keeps these modes. The webapp
# is extracted into a webapps folder so that COPY also takes the mode of the
# draw folder itself, which it would otherwise create as 755.
RUN mkdir -p /tmp/webapps && \
    unzip -q /tmp/drawio/build/draw.war -d /tmp/webapps/draw && \
    chmod -R g=u /tmp/webapps

# The JRE is enough to run Tomcat, and keytool (used by docker-entrypoint.sh)
# ships with it; the JDK only added size.
FROM tomcat:9.0-jre11-temurin

ENV RUN_USER=tomcat
ENV RUN_GROUP=tomcat

RUN apt-get update -y && \
    apt-get install -y --no-install-recommends \
        certbot \
        curl \
        xmlstarlet && \
    apt-get autoremove -y --purge && \
    apt-get clean && \
    rm -r /var/lib/apt/lists/*

# Serve the draw.io webapp at the root context; docker-entrypoint.sh moves it
# to a sub-path when DRAWIO_SERVER_URL has one. The root context path is ""
# (Tomcat rewrites "/" with a warning at every start). The docBase "draw" is
# inside the Host's appBase, where the Host would also deploy it a second time
# at /draw, so deployIgnore stops that.
RUN cd $CATALINA_HOME && \
    xmlstarlet ed \
        -P -S -L \
        -i '/Server/Service/Engine/Host' -t 'attr' -n 'deployIgnore' -v 'draw' \
        -i '/Server/Service/Engine/Host/Valve' -t 'elem' -n 'Context' \
        -i '/Server/Service/Engine/Host/Context' -t 'attr' -n 'path' -v '' \
        -i '/Server/Service/Engine/Host/Context' -t 'attr' -n 'docBase' -v 'draw' \
        -s '/Server/Service/Engine/Host/Context' -t 'elem' -n 'WatchedResource' -v 'WEB-INF/web.xml' \
        conf/server.xml

# Copy docker-entrypoint
COPY docker-entrypoint.sh /
RUN chmod 755 /docker-entrypoint.sh
# Add a tomcat user, pinned to the UID/GID earlier releases were assigned
# implicitly so volumes chowned against published images keep working.
# The root group (GID 0) gets owner-equivalent permissions on CATALINA_HOME
# (OpenShift image convention) so the container can also run under an
# arbitrary UID as long as it carries GID 0: OpenShift does this by default,
# docker/k8s users opt in via --user <uid>:0, group_add or supplementalGroups.
# docker-entrypoint.sh rewrites config files at startup, so read access alone
# is not enough. [jgraph/docker-drawio#186]
RUN groupadd -r -g 999 ${RUN_GROUP} && useradd -u 1001 -g ${RUN_GROUP} -d ${CATALINA_HOME} -s /bin/bash ${RUN_USER} && \
    chown -R ${RUN_USER}:0 ${CATALINA_HOME} && \
    chmod -R g=u ${CATALINA_HOME}

# Same ownership as above; the modes were set in the build stage
COPY --from=build --chown=${RUN_USER}:0 /tmp/webapps/ $CATALINA_HOME/webapps/

USER ${RUN_USER}

WORKDIR $CATALINA_HOME

EXPOSE 8080 8443

# Requests the editor page at the context path docker-entrypoint.sh set, which
# is a sub-path when DRAWIO_SERVER_URL has one. --noproxy keeps the request
# local when the host injects http_proxy into the container (e.g. the proxies
# setting in ~/.docker/config.json): a proxy cannot reach this localhost.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD curl --noproxy '*' -fsS -o /dev/null "http://localhost:8080$(xmlstarlet sel -t -v '/Server/Service/Engine/Host/Context/@path' $CATALINA_HOME/conf/server.xml)/" || exit 1

ENTRYPOINT ["/docker-entrypoint.sh"]
CMD ["catalina.sh", "run"]

# Set last, so that a new CREATED on every build does not invalidate the cache
# of the steps above. Without these, the image would show the labels of the
# Ubuntu base image (title "ubuntu", its description, version and date).
ARG VERSION=
ARG CREATED=
ARG REVISION=

LABEL maintainer="draw.io Ltd" \
      org.opencontainers.image.title="draw.io" \
      org.opencontainers.image.description="draw.io, the whiteboarding and diagramming web app, on Tomcat. A test version for evaluating draw.io; a paid production version is available for production deployments." \
      org.opencontainers.image.authors="draw.io Ltd" \
      org.opencontainers.image.vendor="draw.io Ltd" \
      org.opencontainers.image.url="https://www.drawio.com" \
      org.opencontainers.image.source="https://github.com/jgraph/docker-drawio" \
      org.opencontainers.image.documentation="https://github.com/jgraph/docker-drawio#readme" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.created="${CREATED}" \
      org.opencontainers.image.revision="${REVISION}"
