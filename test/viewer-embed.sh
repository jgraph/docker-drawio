#!/bin/bash
#Checks that a diagram embedded on another site (File > Embed > HTML, the HTML export) loads
#its files from this image and not from viewer.diagrams.net:
#- the static folders that the viewer script reads with CORS from another site (the UI
#  language, the fonts and themes, the shapes and stencils) send Access-Control-Allow-Origin,
#  and nothing else does (the editor page, PreConfig.js, /proxy and the other paths);
#- the editor's embed code loads the viewer script of this deployment with #base, so that it
#  loads those files from here, and its lightbox links open here, when DRAWIO_SERVER_URL or
#  DRAWIO_BASE_URL is an https address, and the log says which variables keep another viewer
#  (the server writes it with the first request of PreConfig.js); a DRAWIO_VIEWER_URL or
#  DRAWIO_LIGHTBOX_URL that is set is kept as written.
#Usage: test/viewer-embed.sh <image>. Needs docker and node.
set -u

IMAGE="${1:?usage: test/viewer-embed.sh <image>}"
NAME="drawio-viewer-embed-$$"
FAILED=0

fail() { echo "FAIL: $*"; FAILED=1; }
pass() { echo "ok: $*"; }

docker run --name "$NAME" -d "$IMAGE" >/dev/null || exit 1
trap 'docker rm -f "$NAME" ${RUNNING:+"$RUNNING"} >/dev/null 2>&1' EXIT

for i in $(seq 1 90); do
  if docker exec "$NAME" curl --noproxy '*' -fsS -o /dev/null http://localhost:8080/ 2>/dev/null; then
    break
  fi
  sleep 1
done

#Prints the status line and headers of a GET, in lower case, with the given Origin header and
#other header if any
headers() {
  local origin=()
  if [[ -n "${2:-}" ]]; then
    origin=(-H "Origin: $2")
  fi
  if [[ -n "${3:-}" ]]; then
    origin+=(-H "$3")
  fi
  #--path-as-is sends dot segments as written, for Tomcat to resolve
  docker exec "$NAME" curl --noproxy '*' --path-as-is -sS -o /dev/null -D - ${origin[@]+"${origin[@]}"} \
    "http://localhost:8080$1" |
    tr -d '\r' | tr '[:upper:]' '[:lower:]'
}

#The files that the viewer loads with CORS on another site, in the folders of its RESOURCE_BASE,
#STYLE_PATH, SHAPES_PATH and STENCIL_PATH (the image has only clip art in stencils, as the editor
#and viewer-static.min.js contain the stencils). An HTML export opened from disk sends Origin: null.
for path in /resources/dia.txt /resources/dia_fr.txt /styles/fonts/ArchitectsDaughter-Regular.ttf \
  /styles/default.xml /shapes/mxBasic.js /shapes/bpmn/mxBpmnShape2.js /stencils/clipart/Gear_128x128.png; do
  for origin in https://embed.example.com null; do
    h="$(headers "$path" "$origin")"
    if ! grep -q '^http/1.1 200' <<<"$h"; then
      fail "$path (Origin: $origin) is not 200: $(head -1 <<<"$h")"
    elif ! grep -q '^access-control-allow-origin: \*$' <<<"$h"; then
      fail "$path (Origin: $origin) has no Access-Control-Allow-Origin: *"
    elif grep -q '^access-control-allow-credentials:' <<<"$h"; then
      fail "$path (Origin: $origin) allows credentials"
    else
      pass "$path (Origin: $origin) allows any origin"
    fi
  done
  #The editor's own requests (no Origin) get the header too: a browser or proxy cache could
  #otherwise keep their copy and give it to an embed on another site of the same site (the
  #editor on drawio.example.com, the embed on wiki.example.com), which the browser then blocks
  h="$(headers "$path")"
  if ! grep -q '^http/1.1 200' <<<"$h"; then
    fail "$path (no Origin) is not 200: $(head -1 <<<"$h")"
  elif ! grep -q '^access-control-allow-origin: \*$' <<<"$h"; then
    fail "$path (no Origin) has no Access-Control-Allow-Origin: *, which a cache would keep"
  else
    pass "$path (no Origin) allows any origin"
  fi
done

#A cache that asks again whether its copy is current gets the header with the 304. It asks with
#the validator that the server gave: the ETag (If-None-Match), else Last-Modified
#(If-Modified-Since), which is all the server sends
first="$(docker exec "$NAME" curl --noproxy '*' -sS -o /dev/null -D - http://localhost:8080/resources/dia_fr.txt |
  tr -d '\r')"
etag="$(sed -n 's/^[Ee][Tt][Aa][Gg]: //p' <<<"$first")"
if [[ -n "$etag" ]]; then
  validator="If-None-Match: $etag"
else
  validator="If-Modified-Since: $(sed -n 's/^[Ll][Aa][Ss][Tt]-[Mm][Oo][Dd][Ii][Ff][Ii][Ee][Dd]: //p' <<<"$first")"
fi
h="$(headers /resources/dia_fr.txt https://embed.example.com "$validator")"
if ! grep -q '^http/1.1 304' <<<"$h"; then
  fail "revalidation of /resources/dia_fr.txt is not 304: $(head -1 <<<"$h")"
elif ! grep -q '^access-control-allow-origin: \*$' <<<"$h"; then
  fail "the 304 of /resources/dia_fr.txt has no Access-Control-Allow-Origin: *"
else
  pass "the 304 of /resources/dia_fr.txt allows any origin"
fi

#A missing file in those folders is an error page that any site can read: it names no version of
#Tomcat that a site could look up known vulnerabilities for
body="$(docker exec "$NAME" curl --noproxy '*' -sS -H 'Origin: https://embed.example.com' \
  http://localhost:8080/resources/missing.txt)"
if grep -qi 'tomcat/[0-9]' <<<"$body"; then
  fail "the error page of /resources/missing.txt names the Tomcat version"
else
  pass "the error page of /resources/missing.txt names no Tomcat version"
fi

#Everything else stays same-origin: the editor, its configuration, /proxy and the old servlet paths
for path in / /index.html /js/PreConfig.js /js/viewer-static.min.js /proxy /log /embed.js \
  /resources/../index.html /resources/%2e%2e/index.html /styles/../js/PreConfig.js; do
  h="$(headers "$path" https://embed.example.com)"
  if grep -q '^access-control-allow-origin:' <<<"$h"; then
    fail "$path sends Access-Control-Allow-Origin"
  else
    pass "$path sends no Access-Control-Allow-Origin ($(head -1 <<<"$h"))"
  fi
done

#Runs the image with the given environment until it answers at its context path (the last segment
#of DRAWIO_SERVER_URL or DRAWIO_BASE_URL): the container is RUNNING, the path CONTEXT ('' for the
#root)
RUNNING=""
CONTEXT=""
start() {
  RUNNING="drawio-viewer-embed-$$-$RANDOM"
  docker run -d --name "$RUNNING" "$@" "$IMAGE" >/dev/null || return 1
  CONTEXT="$(docker exec "$RUNNING" /bin/sh -c 'u="${DRAWIO_SERVER_URL:-${DRAWIO_BASE_URL:-}}"; s="$(printf "%s" "$u" |
    sed -e "s#^[Hh][Tt][Tt][Pp][Ss]*://[^/]*##" -e "s#[?\#].*\$##" -e "s#/*\$##" -e "s#^.*/##")"; [ -n "$s" ] && printf "/%s" "$s"')"
  for i in $(seq 1 60); do
    if docker exec "$RUNNING" curl --noproxy '*' -fsS -o /dev/null "http://localhost:8080$CONTEXT/" 2>/dev/null; then
      break
    fi
    sleep 0.5
  done
}

stop() {
  docker rm -f "$RUNNING" >/dev/null 2>&1
}

#Prints the value of the given global that the editor gets when it is opened at the given address
#(empty: the editor's default), with the PreConfig.js that the image serves for the given environment
preconfig_value() {
  local name="$1" page="$2"
  shift 2
  start "$@"
  docker exec "$RUNNING" curl --noproxy '*' -fsS "http://localhost:8080$CONTEXT/js/PreConfig.js" |
    NAME="$name" PAGE="$page" node -e '
      const vm = require("vm");
      const page = new URL(process.env.PAGE);
      let code = "";
      process.stdin.on("data", (d) => code += d).on("end", () => {
        const ctx = {urlParams: {}, document: {}};
        ctx.window = ctx;
        ctx.location = {origin: page.origin, pathname: page.pathname, href: page.href,
          protocol: page.protocol};
        vm.runInNewContext(code, ctx);
        process.stdout.write(String(ctx[process.env.NAME] || ""));
      });'
  stop
}

expect_preconfig() {
  local name="$1" expected="$2" label="$3" page="$4"
  shift 4
  local actual
  actual="$(preconfig_value "$name" "$page" "$@")"
  if [[ "$actual" == "$expected" ]]; then
    pass "$name $label: $actual"
  else
    fail "$name $label: expected $expected, got $actual"
  fi
}

expect_viewer_url() {
  expect_preconfig DRAWIO_VIEWER_URL "$@"
}

expect_lightbox_url() {
  expect_preconfig DRAWIO_LIGHTBOX_URL "$@"
}

#Only at an https address that the operator set: an http script in the embed code would be
#blocked on https pages and could be replaced on the way to http pages and HTML exports, and the
#image's own https port (https://localhost:8443 of the quick start) has a self-signed certificate,
#for which browsers load no script, at an address that others cannot open
expect_viewer_url '' 'opened over https without a URL (the self-signed port)' \
  https://localhost:8443/index.html
expect_viewer_url '' 'opened over http (the default of the editor)' http://drawio.local:8080/index.html
expect_viewer_url 'https://drawio.example.com/drawio/js/viewer-static.min.js#base' \
  'with DRAWIO_SERVER_URL' http://localhost:8080/index.html -e DRAWIO_SERVER_URL=https://drawio.example.com/drawio/
expect_viewer_url 'https://drawio.example.com/js/viewer-static.min.js#base' \
  'with DRAWIO_BASE_URL and a trailing slash' http://localhost:8080/index.html \
  -e DRAWIO_BASE_URL=https://drawio.example.com/
expect_viewer_url '' 'with an http DRAWIO_SERVER_URL' https://drawio.local/index.html \
  -e DRAWIO_SERVER_URL=http://drawio.example.com/
expect_viewer_url 'https://viewer.diagrams.net/js/viewer-static.min.js' \
  'when set' https://drawio.local/index.html -e DRAWIO_VIEWER_URL=https://viewer.diagrams.net/js/viewer-static.min.js

#Lightbox links (Export as > URL, Publish > Link, Embed > Image and Embed > SVG with Lightbox) and,
#for public Google Drive and OneDrive files, Embed > HTML's /embed2.js open on this deployment,
#with the same rule: an http embed2.js would be blocked on https pages and an http lightbox could
#be replaced on its way to the reader. No slash at the end, as the editor adds one.
expect_lightbox_url '' 'opened over https without a URL (the self-signed port)' \
  https://localhost:8443/index.html
expect_lightbox_url '' 'opened over http (the default of the editor)' http://drawio.local:8080/index.html
expect_lightbox_url 'https://drawio.example.com/drawio' 'with DRAWIO_SERVER_URL' \
  http://localhost:8080/index.html -e DRAWIO_SERVER_URL=https://drawio.example.com/drawio/
expect_lightbox_url 'https://drawio.example.com' 'with DRAWIO_BASE_URL and a trailing slash' \
  http://localhost:8080/index.html -e DRAWIO_BASE_URL=https://drawio.example.com/
expect_lightbox_url '' 'with an http DRAWIO_SERVER_URL' https://drawio.local/index.html \
  -e DRAWIO_SERVER_URL=http://drawio.example.com/
expect_lightbox_url 'https://viewer.diagrams.net' 'when set' https://drawio.local/index.html \
  -e DRAWIO_LIGHTBOX_URL=https://viewer.diagrams.net

#An operator who upgrades learns from the log that embeds and lightbox links now use this server,
#and which variable to set for another viewer (draw.io's hosted one, the README says) when readers
#cannot reach it. The server writes it with the first request of PreConfig.js.
editor_log() {
  start "$@"
  docker exec "$RUNNING" curl --noproxy '*' -fsS -o /dev/null "http://localhost:8080$CONTEXT/js/PreConfig.js"
  docker logs "$RUNNING" 2>&1
  stop
}

log="$(editor_log -e DRAWIO_SERVER_URL=https://drawio.example.com/)"
for hint in 'set DRAWIO_VIEWER_URL' 'set DRAWIO_LIGHTBOX_URL'; do
  if grep -qF -- "$hint" <<< "$log"; then
    pass "the log with an https DRAWIO_SERVER_URL says to $hint"
  else
    fail "the log with an https DRAWIO_SERVER_URL does not say to $hint"
  fi
done
log="$(editor_log)"
if grep -qF -- 'set DRAWIO_VIEWER_URL' <<< "$log"; then
  fail "the log without a URL says to set DRAWIO_VIEWER_URL, which it does not use"
else
  pass "the log without a URL says nothing of DRAWIO_VIEWER_URL"
fi

if [[ $FAILED -ne 0 ]]; then
  echo "viewer-embed: FAILED"
  exit 1
fi
echo "viewer-embed: passed"
