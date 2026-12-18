#!/bin/bash
#Checks of a built image that the server's own tests (draw.io's test/selfhost-server) cannot make,
#as they do not run the image:
#- it runs as the tomcat user of earlier images (1001:999), serves the editor on 8080 and https on
#  8443 with a certificate of its own, tells the editor that no export service exists, and no
#  longer serves the editor a second time at /draw/;
#- a PKCS12 keystore where the Java image had it (/usr/local/tomcat/.keystore) is used for https;
#- it runs under another UID with GID 0 (OpenShift), and with a read-only root filesystem;
#- Ctrl-C (SIGINT, which workerd ignores as process 1) and docker stop end it with 0;
#- the HEALTHCHECK is healthy at the root and under a context path;
#- the image has no Java, and the server cannot write into the webapp.
#Usage: test/image.sh <image>. Needs docker.
set -u

IMAGE="${1:?usage: test/image.sh <image>}"
PREFIX="drawio-image-$$"
FAILED=0
DIR="$(mktemp -d)"

fail() { echo "FAIL: $*"; FAILED=1; }
pass() { echo "ok: $*"; }
check() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: expected $3, got $2"; fi; }

cleanup() {
  docker ps -aq --filter "name=^${PREFIX}-" | xargs -r docker rm -f >/dev/null 2>&1
  rm -rf "$DIR"
}
trap cleanup EXIT

#Starts a container named $PREFIX-$1 with the further arguments of docker run, and waits until it
#answers on 8080 (any answer; under a context path the root is 404)
start() {
  local name="$PREFIX-$1"
  shift
  docker run -d --name "$name" "$@" >/dev/null || return 1
  for i in $(seq 1 60); do
    if [[ "$(docker exec "$name" curl --noproxy '*' -s -o /dev/null -w '%{http_code}' http://localhost:8080/ 2>/dev/null)" != "000" ]]; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

#The status of a request from inside the container $PREFIX-$1 to the URL $2 (-k: self-signed)
status() {
  docker exec "$PREFIX-$1" curl --noproxy '*' -sk -o /dev/null -w '%{http_code}' "$2"
}

#The subject of the certificate that the container $PREFIX-$1 presents on 8443
subject() {
  docker exec "$PREFIX-$1" sh -c 'openssl s_client -connect localhost:8443 -servername localhost </dev/null 2>/dev/null |
    openssl x509 -noout -subject -nameopt RFC2253' 2>/dev/null
}

#The defaults
start default "$IMAGE"
check "the editor on 8080" "$(status default http://localhost:8080/)" 200
check "https on 8443" "$(status default https://localhost:8443/)" 200
#The Java image's subject, in its keytool's order from the country to the name (C, ST, L, O, OU,
#CN), which RFC 2253 prints the other way round, from the name to the country
check "the certificate of its own" "$(subject default)" "subject=CN=draw.example.com,OU=Cloud Native Application,O=example inc,L=Paris,ST=Paris,C=FR"
check "the user" "$(docker exec "$PREFIX-default" id -u):$(docker exec "$PREFIX-default" id -g)" "1001:999"
check "no editor at /draw/" "$(status default http://localhost:8080/draw/)" 404
if docker exec "$PREFIX-default" curl --noproxy '*' -fsS http://localhost:8080/js/PreConfig.js | grep -qF 'window.EXPORT_URL = null;'; then
  pass "PreConfig.js tells the editor that no export service exists"
else
  fail "PreConfig.js does not set window.EXPORT_URL = null"
fi
check "no Java" "$(docker exec "$PREFIX-default" sh -c 'command -v java || echo none')" none
if docker exec "$PREFIX-default" sh -c 'touch /usr/local/tomcat/webapps/draw/js/x' 2>/dev/null; then
  fail "the server can write into the webapp"
else
  pass "the webapp is read-only for the server"
fi

#Ctrl-C and docker stop: 0 (workerd answers the requests in progress first)
docker kill -s SIGINT "$PREFIX-default" >/dev/null
for i in $(seq 1 20); do
  [[ "$(docker inspect -f '{{.State.Running}}' "$PREFIX-default")" == "false" ]] && break
  sleep 0.5
done
if [[ "$(docker inspect -f '{{.State.Running}}' "$PREFIX-default")" != "false" ]]; then
  fail "SIGINT (Ctrl-C) does not end it within 10 s"
else
  check "SIGINT (Ctrl-C) ends it with 0" "$(docker inspect -f '{{.State.ExitCode}}' "$PREFIX-default")" 0
fi
start stop "$IMAGE"
docker stop -t 30 "$PREFIX-stop" >/dev/null
check "docker stop ends it with 0" "$(docker inspect -f '{{.State.ExitCode}}' "$PREFIX-stop")" 0

#A keystore of the Java image at its path: its certificate on 8443. Made with the image's openssl
#(as the user of this script, who owns the folder), PKCS12 with the Java image's default password,
#as its keytool made them.
docker run --rm --user "$(id -u):$(id -g)" --entrypoint /bin/sh -v "$DIR:/out" "$IMAGE" -c '
  cd /tmp && openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=keystore.example.com -keyout k.pem -out c.pem 2>/dev/null &&
  openssl pkcs12 -export -in c.pem -inkey k.pem -name tomcat -passout pass:V3ry1nS3cur3P4ssw0rd -out /out/keystore.p12 &&
  chmod 644 /out/keystore.p12'
start keystore -v "$DIR/keystore.p12:/usr/local/tomcat/.keystore:ro" "$IMAGE"
check "the keystore at /usr/local/tomcat/.keystore" "$(subject keystore)" "subject=CN=keystore.example.com"

#Another UID with GID 0 (OpenShift), and a read-only root filesystem
start uid --user 12345:0 "$IMAGE"
check "--user 12345:0 serves the editor" "$(status uid http://localhost:8080/)" 200
check "--user 12345:0 has https" "$(status uid https://localhost:8443/)" 200
start readonly --read-only --tmpfs /tmp "$IMAGE"
check "a read-only root filesystem serves the editor" "$(status readonly http://localhost:8080/)" 200
check "a read-only root filesystem has https" "$(status readonly https://localhost:8443/)" 200
for name in uid readonly; do
  if docker logs "$PREFIX-$name" 2>&1 | grep -qiE 'severe|permission denied'; then
    fail "the log of $name has a SEVERE line or a permission error: $(docker logs "$PREFIX-$name" 2>&1 | grep -iE 'severe|permission denied' | head -1)"
  fi
done

#The HEALTHCHECK, every 2 s here, at the root and under the context path of DRAWIO_SERVER_URL,
#also from its file
printf 'https://drawio.example.com/files/drawio/\n' > "$DIR/server_url"
chmod 644 "$DIR/server_url"
start health --health-interval=2s --health-start-period=1s "$IMAGE"
start healthpath --health-interval=2s --health-start-period=1s -e DRAWIO_SERVER_URL=https://drawio.example.com/tools/drawio/ "$IMAGE"
start healthfile --health-interval=2s --health-start-period=1s -v "$DIR/server_url:/run/secrets/server_url:ro" \
  -e DRAWIO_SERVER_URL_FILE=/run/secrets/server_url "$IMAGE"
for name in health healthpath healthfile; do
  for i in $(seq 1 30); do
    [[ "$(docker inspect -f '{{.State.Health.Status}}' "$PREFIX-$name")" == "healthy" ]] && break
    sleep 1
  done
done
check "healthy at the root" "$(docker inspect -f '{{.State.Health.Status}}' "$PREFIX-health")" healthy
check "healthy under /drawio/" "$(docker inspect -f '{{.State.Health.Status}}' "$PREFIX-healthpath")" healthy
check "healthy under /drawio/ of DRAWIO_SERVER_URL_FILE" "$(docker inspect -f '{{.State.Health.Status}}' "$PREFIX-healthfile")" healthy
check "the editor under /drawio/" "$(status healthpath http://localhost:8080/drawio/)" 200

if [[ $FAILED -ne 0 ]]; then
  echo "image: FAILED"
  exit 1
fi
echo "image: passed"
