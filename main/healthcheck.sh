#!/bin/sh
#
# The HEALTHCHECK of the image: the editor page at the context path that the
# server uses (router.mjs of draw.io's src/main/server/selfhost), the last
# segment of the path of DRAWIO_SERVER_URL, else of DRAWIO_BASE_URL, else the
# root. Each from its file where <NAME>_FILE names one, as entrypoint.sh
# reads them.
#
# The scheme is matched in lower case only, as the router's rule does (so
# HTTPS://host/ has the context path /host there and here). [?#] uses another
# delimiter than #, so that no sed reads its # as the end of the expression.
#
# Always localhost: the URL is one argument, --globoff sends it as it is.
# --noproxy keeps the request local where the host gives the container
# http_proxy (the proxies of ~/.docker/config.json): no proxy reaches this
# localhost.

server="${DRAWIO_SERVER_URL:-}"
base="${DRAWIO_BASE_URL:-}"

if [ -n "${DRAWIO_SERVER_URL_FILE:-}" ] && [ -f "${DRAWIO_SERVER_URL_FILE}" ] && [ -r "${DRAWIO_SERVER_URL_FILE}" ]; then
    server="$(cat -- "${DRAWIO_SERVER_URL_FILE}")"
fi

if [ -n "${DRAWIO_BASE_URL_FILE:-}" ] && [ -f "${DRAWIO_BASE_URL_FILE}" ] && [ -r "${DRAWIO_BASE_URL_FILE}" ]; then
    base="$(cat -- "${DRAWIO_BASE_URL_FILE}")"
fi

segment="$(printf '%s' "${server:-${base}}" | tr -d '\r\n' |
    sed -e 's#^https\{0,1\}://[^/]*##' -e 's|[?#].*$||' -e 's#/*$##' -e 's#^.*/##')"

if [ -n "${segment}" ]; then
    path="/${segment}/"
else
    path="/"
fi

exec curl --noproxy '*' --globoff -fsS -o /dev/null --max-time 4 "http://localhost:8080${path}"
