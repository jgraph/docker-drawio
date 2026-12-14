# CLAUDE.md

## Project overview

Docker packaging for [draw.io](https://github.com/jgraph/drawio). Produces the `jgraph/drawio` Docker image.

The separate export server image (`jgraph/export-server`, formerly `image-export/`) is end-of-life and has been removed. Do not reintroduce `EXPORT_URL` / `DRAWIO_SELF_CONTAINED` handling or references to it. The one exception is the fixed `window.EXPORT_URL = null;` line that draw.io's server writes into `PreConfig.js`: it tells the editor that no export service exists, so PDF export falls back to the print dialog instead of posting to convert.diagrams.net (which rejects other hosts). Keep that line; it is not export-server handling.

## Repository structure

- `main/` — The draw.io Docker image: draw.io's own server (`src/main/server/selfhost` of draw.io) on workerd, no Java or Tomcat
  - `Dockerfile` — Multi-stage build: a sparse clone of draw.io (the release's built webapp, the server, and the package files of its tests, which pin workerd), workerd from npm for the image's platform, then `debian:trixie-slim` with bash, openssl, ca-certificates, dumb-init (process 1: Ctrl-C becomes SIGTERM) and curl. The webapp stays at `/usr/local/tomcat/webapps/draw` (the path of draw.io's `config.capnp`), the server goes to `/opt/drawio/server`, user `tomcat` 1001:999 as before
  - `healthcheck.sh` — The HEALTHCHECK: the editor page at the context path of `DRAWIO_SERVER_URL` / `DRAWIO_BASE_URL` (the rule of draw.io's `router.mjs`)
- `docker-compose.yml` — Runs the image with every `DRAWIO_*` variable passed through from the environment / a `.env` file (Google Drive, OneDrive and GitLab integrations)
- `nextcloud/` — docker-compose for Nextcloud integration with nginx reverse proxy
- `deploy/kubernetes/` — Kubernetes manifests
- `.github/workflows/docker-image-main.yml` — Builds, tests and pushes the image on version tags and weekly
- `test/` — Checks of a built image (`image.sh`, `viewer-embed.sh`)

## Key conventions

- The main branch is `dev`.
- Commit messages reference upstream issues as `[jgraph/drawio#NNN]` and docker-drawio issues as `[jgraph/docker-drawio#NNN]`.
- Environment variables are the primary configuration mechanism. draw.io's server reads them (the `fromEnvironment` names of its `config.capnp`, prepared by its `entrypoint.sh`) and makes the editor's `PreConfig.js` / `PostConfig.js` on each request (`preconfig.mjs`); nothing is written into the webapp.
- The upstream draw.io source is cloned at build time (not vendored) from `https://github.com/jgraph/drawio`, and nothing is built: the webapp is the release's own. The server's behaviour (variables, https, sign-ins) is changed in draw.io (`src/main/server/selfhost`, with its tests in `test/selfhost-server`), not here.

## Building and testing

```bash
# Build the image
docker build -t jgraph/drawio main/

# Build it from a commit of draw.io instead of GitHub (a server change that is not released yet),
# for testing only: never push such an image. A clean worktree of the commit, not a working
# checkout, whose untracked files (local settings, builds) would go into the image
git -C /path/to/drawio worktree add --detach /tmp/drawio-build <commit>
docker buildx build --load --build-context drawio=/tmp/drawio-build -t drawio-local main/

# Run locally
docker run -it --rm -p 8080:8080 jgraph/drawio

# Run with docker compose (configuration from a .env file)
docker compose up
```

`test/image.sh <image>` runs an image and checks what draw.io's own tests of the server cannot: the user, https on 8443 (its own certificate, a keystore at `/usr/local/tomcat/.keystore`), Ctrl-C and `docker stop` (exit 0), the HEALTHCHECK at the root and under a context path, another UID, a read-only root filesystem, no Java. Needs docker.

`test/viewer-embed.sh <image>` runs an image and checks what embeds on other sites need (CORS headers, the defaults of `DRAWIO_VIEWER_URL` and `DRAWIO_LIGHTBOX_URL` and their log lines); CI runs both on a one-platform build before it pushes. Needs docker and node.

## Environment variable patterns

New environment variables should:
1. Be added to draw.io's server (`src/main/server/selfhost`: a `fromEnvironment` binding of `config.capnp`, read by its worker), with a test in its `test/selfhost-server`
2. Be documented in `README.md` under "Environment variables"
3. Be passed through in `docker-compose.yml`, where an empty value must mean unset
4. Follow the `DRAWIO_*` naming convention for draw.io-specific settings
