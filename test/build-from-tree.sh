#!/bin/bash
#Builds main/Dockerfile from a tree of draw.io as the public repository jgraph/drawio has it, through
#the Dockerfile's own clone, as CI builds a release: the tree becomes the one commit of a scratch
#repository, on dev and tagged v<its VERSION>, that git daemon serves to the build (DRAWIO_REPOSITORY
#and DRAWIO_REF). No --build-context, so the sparse checkout and the COPY lines read what the tree
#has: a path that the public repository lacks fails here as it fails in CI. draw.io's
#test/public-mirror/run.js --stage <folder> writes such a tree from draw.io's sources, as its
#deploy would publish them.
#Usage: test/build-from-tree.sh <draw.io tree> [<image tag>, default drawio-from-tree]. Needs docker
#(BuildKit), git and node. Leaves the image and nothing else; git daemon listens on 127.0.0.1 with
#Docker Desktop, else on the gateway of Docker's bridge network, for the time of the build only.
set -euo pipefail

TREE="$(cd "${1:?usage: test/build-from-tree.sh <draw.io tree> [<image tag>]}" && pwd)"
TAG="${2:-drawio-from-tree}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$TREE/VERSION")"
DIR="$(mktemp -d)"
DAEMON=

cleanup() {
  if [[ -n "$DAEMON" ]]; then kill "$DAEMON" 2>/dev/null && wait "$DAEMON" 2>/dev/null || true; fi
  rm -rf "$DIR"
}
trap cleanup EXIT

#The tree as the one commit of a repository (the tree's .gitignore files apply, as in the public
#repository). The clone of the Dockerfile is partial (--filter=blob:none) and fetches the blobs of
#its sparse checkout afterwards, which GitHub allows and git daemon only with these settings.
git init -q -b dev --bare "$DIR/drawio.git"
git -C "$DIR/drawio.git" config uploadpack.allowFilter true
git -C "$DIR/drawio.git" config uploadpack.allowAnySHA1InWant true
git -c core.bare=false --git-dir="$DIR/drawio.git" --work-tree="$TREE" add -A
git -c core.bare=false -c user.name=build-from-tree -c user.email=build-from-tree@localhost \
  --git-dir="$DIR/drawio.git" --work-tree="$TREE" commit -q -m "v$VERSION"
git --git-dir="$DIR/drawio.git" tag "v$VERSION"

#Docker Desktop reaches the Mac's or Windows' loopback through host-gateway; elsewhere a build
#container reaches the host on the gateway of the bridge network
if [[ "$(docker info -f '{{.OperatingSystem}}')" == "Docker Desktop" ]]; then
  LISTEN=127.0.0.1
else
  LISTEN="$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')"
fi

PORT="$(node -e "const s = require('net').createServer().listen(0, '$LISTEN', () => { console.log(s.address().port); s.close(); })")"
git daemon --reuseaddr --export-all --listen="$LISTEN" --port="$PORT" --base-path="$DIR" "$DIR" &
DAEMON=$!

for _ in $(seq 1 50); do
  git ls-remote "git://$LISTEN:$PORT/drawio.git" >/dev/null 2>&1 && break
  sleep 0.2
done
git ls-remote "git://$LISTEN:$PORT/drawio.git" >/dev/null || { echo "git daemon does not answer on $LISTEN:$PORT"; exit 1; }
#The answer must be ours, not that of a process that took the port since node freed it: the tag
#names our commit, whose hash no other server has
[[ "$(git ls-remote "git://$LISTEN:$PORT/drawio.git" "refs/tags/v$VERSION" | cut -f1)" == \
  "$(git --git-dir="$DIR/drawio.git" rev-parse "v$VERSION")" ]] ||
  { echo "another server than our git daemon answers on $LISTEN:$PORT"; exit 1; }

#--no-cache-filter clone: the clone runs again on every build, as the repository is new
docker build -f "$HERE/main/Dockerfile" \
  --add-host "drawio-tree:host-gateway" \
  --no-cache-filter clone \
  --build-arg DRAWIO_REPOSITORY="git://drawio-tree:$PORT/drawio.git" \
  --build-arg DRAWIO_REF="v$VERSION" \
  --build-arg VERSION="$VERSION" \
  -t "$TAG" "$HERE/main"

echo "Built $TAG from $TREE (v$VERSION)"
