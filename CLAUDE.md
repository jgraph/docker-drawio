# CLAUDE.md

## Project overview

Docker packaging for [draw.io](https://github.com/jgraph/drawio). Produces the `jgraph/drawio` Docker image.

The separate export server image (`jgraph/export-server`, formerly `image-export/`) is end-of-life and has been removed. Do not reintroduce `EXPORT_URL` / `DRAWIO_SELF_CONTAINED` handling or references to it. The one exception is the fixed `window.EXPORT_URL = null;` line that draw.io's server writes into `PreConfig.js`: it tells the editor that no export service exists, so PDF export falls back to the print dialog instead of posting to convert.diagrams.net (which rejects other hosts). Keep that line; it is not export-server handling.

## Repository structure

- `main/` — The draw.io Docker image: draw.io's own server (`src/main/server/selfhost` of draw.io) on workerd, no Java or Tomcat
  - `Dockerfile` — Multi-stage build: a sparse clone of draw.io (the release's built webapp, and the server with its package files `src/main/server/selfhost/package.json` and `package-lock.json`, which pin workerd), workerd from npm for the image's platform, then `debian:trixie-slim` with bash, openssl, ca-certificates, dumb-init (process 1: Ctrl-C becomes SIGTERM) and curl. The webapp stays at `/usr/local/tomcat/webapps/draw` (the path of draw.io's `config.capnp`), the server goes to `/opt/drawio/server`, user `tomcat` 1001:999 as before
  - `healthcheck.sh` — The HEALTHCHECK: the editor page at the context path of `DRAWIO_SERVER_URL` / `DRAWIO_BASE_URL` (the rule of draw.io's `router.mjs`)
- `docker-compose.yml` — Runs the image with every `DRAWIO_*` variable passed through from the environment / a `.env` file (Google Drive, OneDrive and GitLab integrations)
- `nextcloud/` — docker-compose for Nextcloud integration with nginx reverse proxy
- `deploy/kubernetes/` — Kubernetes manifests
- `.github/workflows/docker-image-main.yml` — Builds, tests and pushes the image on version tags and weekly
- `.github/image-tags.sh` — The tags that the workflow pushes: the version, and `latest` only where the repository variable `PUSH_LATEST` is `true` (see [Moving latest](#moving-latest))
- `test/` — Checks of a built image (`image.sh`, `viewer-embed.sh`), the build from a tree of draw.io as its public repository has it (`build-from-tree.sh`), and the tags that the workflow pushes (`image-tags.sh`)

## Key conventions

- The main branch is `dev`.
- Commit messages reference upstream issues as `[jgraph/drawio#NNN]` and docker-drawio issues as `[jgraph/docker-drawio#NNN]`.
- Environment variables are the primary configuration mechanism. draw.io's server reads them (the `fromEnvironment` names of its `config.capnp`, prepared by its `entrypoint.sh`) and makes the editor's `PreConfig.js` / `PostConfig.js` on each request (`preconfig.mjs`); nothing is written into the webapp.
- The upstream draw.io source is cloned at build time (not vendored) from `https://github.com/jgraph/drawio`, and nothing is built: the webapp is the release's own. The server's behaviour (variables, https, sign-ins) is changed in draw.io (`src/main/server/selfhost`, with its tests in `test/selfhost-server`), not here, and so is the version of workerd (`src/main/server/selfhost/package.json` and its lockfile; draw.io's tests of the server follow it).
- The Dockerfile reads only what draw.io's public repository has: draw.io's deploy drops its `test/`, `etc/` and other private paths (`etc/build/github_excludes` there), and the build fails on a path that is missing (`not found`). A new path that the Dockerfile reads goes into `IMAGE_SOURCES` of draw.io's `test/public-mirror/run.js` too, which checks that the deploy publishes it.

## Building and testing

```bash
# Build the image
docker build -t jgraph/drawio main/

# Build it from draw.io's sources as its deploy would publish them (a server change that is not
# released yet), through the Dockerfile's own clone, as CI builds a release; for testing only:
# never push such an image. draw.io's test/public-mirror/run.js --stage writes the public tree
# of its checkout (--image <this checkout> there runs both steps and test/image.sh)
TREE="$(mktemp -d)"
node /path/to/drawio/test/public-mirror/run.js --stage "$TREE"
test/build-from-tree.sh "$TREE" drawio-local

# Or take a checkout of draw.io as it is, without its clone. A private checkout has paths that the
# public repository lacks (test/, etc/), so this can build where CI fails: prefer the above. A clean
# worktree of the commit, not a working checkout, whose untracked files would go into the image
git -C /path/to/drawio worktree add --detach /tmp/drawio-build <commit>
docker buildx build --load --build-context drawio=/tmp/drawio-build -t drawio-local main/

# Run locally
docker run -it --rm -p 8080:8080 jgraph/drawio

# Run with docker compose (configuration from a .env file)
docker compose up
```

`test/image.sh <image>` runs an image and checks what draw.io's own tests of the server cannot: the user, https on 8443 (its own certificate, a keystore at `/usr/local/tomcat/.keystore`), Ctrl-C and `docker stop` (exit 0), the HEALTHCHECK at the root and under a context path, another UID, a read-only root filesystem, no Java. Needs docker.

`test/build-from-tree.sh <draw.io tree> [<tag>]` builds `main/Dockerfile` from a tree of draw.io as its public repository has it: the tree becomes a commit of a scratch repository, tagged `v<its VERSION>`, that `git daemon` serves to the Dockerfile's clone, so the sparse checkout and every COPY read only what the tree has, as on a release (no `--build-context`). Needs docker, git and node.

`test/viewer-embed.sh <image>` runs an image and checks what embeds on other sites need (CORS headers, the defaults of `DRAWIO_VIEWER_URL` and `DRAWIO_LIGHTBOX_URL` and their log lines); CI runs both on a one-platform build before it pushes. Needs docker and node.

`test/image-tags.sh` checks `.github/image-tags.sh` (which tags each kind of run pushes, `latest` only with `PUSH_LATEST=true`, and which runs it stops) and that the workflow pushes no tag of its own; CI runs it before each build. Needs bash only.

## Moving latest

`latest` stays on the last Tomcat image, draw.io 32.8.8 (`sha256:2501a8a47aa0e4900dffb47803baccc2695d10d62d6ebc1180a6f8c18c0d3eb8`), until the switch to workerd is announced: until then a release's build pushes only its version tag, and its log has a notice that `latest` was not moved. No build pushes 32.8.8 or an older version (the README tells users to pin 32.8.8), and a ref named `latest` or like a version, other than the release's own tag, stops the run. `vars.PUSH_LATEST` would also read an organization variable of that name where the repository has none: jgraph has none, keep it so. The switch, in one go:

1. Set the repository variable `PUSH_LATEST` to `true` (Settings > Secrets and variables > Actions > Variables, or `gh variable set PUSH_LATEST --body true --repo jgraph/docker-drawio`). Any other value holds `latest`.
2. Move `latest` at once: run the workflow by hand on the tag of the newest release (`gh workflow run docker-image-main.yml --ref v<VERSION> --repo jgraph/docker-drawio`), or let the next release's build move it.
3. Remove the notes on the hold: each says "until the switch is announced" (`grep -n -i 'until the switch is announced' README.md docker-compose.yml`). The "Which tag" note under "Upgrading from the Tomcat image" then says that `latest` is this image, and that 32.8.8 is the tag to pin to stay on Tomcat.

## Environment variable patterns

New environment variables should:
1. Be added to draw.io's server (`src/main/server/selfhost`: a `fromEnvironment` binding of `config.capnp`, read by its worker), with a test in its `test/selfhost-server`
2. Be documented in `README.md` under "Environment variables"
3. Be passed through in `docker-compose.yml`, where an empty value must mean unset
4. Follow the `DRAWIO_*` naming convention for draw.io-specific settings
