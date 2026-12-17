[![Build Status](https://github.com/jgraph/docker-drawio/workflows/Docker%20Image%20CI/badge.svg)](https://github.com/jgraph/docker-drawio/actions)


## Introduction

[draw.io](https://github.com/jgraph/drawio) is a whiteboarding / diagramming software application. This project packages draw.io for Docker:

* `jgraph/drawio`, a draw.io docker image built from each draw.io release
* a [docker-compose](docker-compose.yml) to run draw.io with the Google Drive, Microsoft OneDrive, GitLab and GitHub integrations
* a [docker-compose](nextcloud/) to run draw.io integrated within Nextcloud

This image is a test version of draw.io, for evaluating draw.io and trying it out. A paid production version is available for production deployments.

The separate export server image (`jgraph/export-server`) has reached end of life and is no longer built or configured by this project, see [Removed variables](#removed-variables).

## Description

The image runs draw.io's own server, [`src/main/server/selfhost`](https://github.com/jgraph/drawio/tree/dev/src/main/server/selfhost) of draw.io, on [workerd](https://github.com/cloudflare/workerd), the open-source runtime of Cloudflare Workers. It serves the webapp and the endpoints that a self-hosted draw.io uses (the sign-ins, `/proxy`, `/embed2.js` and the editor's configuration) from the same sources as draw.io's own servers. It is built from `debian:trixie-slim` and has no Java and no Tomcat: earlier images ran draw.io's Java servlets on Tomcat, which are no longer maintained. See [Upgrading from the Tomcat image](#upgrading-from-the-tomcat-image). Until the switch is announced, `latest` is still the Tomcat image: see *Which tag* there.

Forked from [fjudith/draw.io](https://github.com/fjudith/docker-draw.io)

## Features

* Can be used directly or behind a reverse proxy
* https on 8443 with PEM files (such as those of Let's Encrypt), a PKCS12 keystore mounted at `/usr/local/tomcat/.keystore`, or a self-signed certificate of its own
* Secrets from files (`<NAME>_FILE`), such as Docker or Kubernetes secrets
* Runs as a non-root user, under any UID, and with a read-only root filesystem
* Docker `HEALTHCHECK` that requests the editor page, at its sub-path when `DRAWIO_SERVER_URL` has one
* `docker stop` and Ctrl-C answer the requests in progress before the container ends
* Diagrams embedded on other sites (*File > Embed > HTML*) and lightbox links load the viewer and its files from this server when `DRAWIO_SERVER_URL` is an https address, with CORS headers on the static folders the viewer reads (see *Embeds on other sites* below)

## Quick Start

> **Until the switch is announced,** `jgraph/drawio` without a tag is still the Tomcat image (`latest`, see [Which tag](#upgrading-from-the-tomcat-image)). That image ignores the settings that are new in this one, such as the PEM files of https, `DRAWIO_CONFIG_FILE` and `<NAME>_FILE`, and may not start with a read-only root filesystem. To run this image, write the tag of a version after 32.8.8 in the examples of this README: `jgraph/drawio:<version>`.

Run the container.

```bash
docker run -it --rm --name="draw" -p 8080:8080 -p 8443:8443 jgraph/drawio
```

Start a web browser session to <http://localhost:8080/?offline=1> or <https://localhost:8443/?offline=1>

If you're running `Docker Toolbox` then start a web browser session to <http://192.168.99.100:8080/?offline=1> or <https://192.168.99.100:8443/?offline=1>

> `?offline=1` is a security feature that disables support of cloud storage.

## Docker Compose

[`docker-compose.yml`](docker-compose.yml) runs the same image and passes every `DRAWIO_*` variable listed under [Environment variables](#environment-variables) through from the environment, so the configuration lives in a `.env` file next to it:

```
DRAWIO_SERVER_URL=https://drawio.example.com/
DRAWIO_GITLAB_ID=...
DRAWIO_GITLAB_SECRET=...
DRAWIO_GITLAB_URL=https://gitlab.example.com
```

```bash
docker compose up -d
```

Variables you leave unset are passed through empty, which the image treats as unset.

### AWS ECS

The compose file can be deployed to AWS ECS by following this [tutorial](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ecs-cli-tutorial-ec2.html) (we recommend EC2 deployment). Change the port mapping to 80 and 443 in `docker-compose.yml` to support the standard HTTP and HTTPS ports, allow access to these ports in the security group inbound rules, and set `DRAWIO_SERVER_URL` to your public deployment URL.

## Running as a non-root user

The image runs as a dedicated non-root user by default — `tomcat` (UID `1001`, GID `999`, as in earlier images, so that files mounted for them stay readable) — so nothing needs to be configured just to avoid root.

[Users have reported](https://github.com/jgraph/docker-drawio/issues/210) earlier images working with [rootless] Podman, but we haven't tested ourselves.

The server writes nothing into the webapp: the editor's configuration is made for each request. It writes only into `/tmp` (the certificate of https and the authorities of `DRAWIO_EXTRA_CA_CERTS`, in a folder that only it can read). So it runs under any UID and GID (a compose `user:` override, Kubernetes `runAsUser`, OpenShift's arbitrary UIDs), and with a read-only root filesystem when `/tmp` is writable:

```bash
docker run -it --rm -p 8080:8080 --user 1234:1234 --read-only --tmpfs /tmp jgraph/drawio
```

Until the switch is announced, this needs the tag of a version after 32.8.8 in place of `jgraph/drawio` ([Which tag](#upgrading-from-the-tomcat-image)).

Kubernetes:

```yaml
securityContext:
  runAsNonRoot: true
  runAsUser: 1234
  readOnlyRootFilesystem: true   # with an emptyDir volume mounted at /tmp
  allowPrivilegeEscalation: false
  capabilities:
    drop: ["ALL"]
```

Files that you mount (a keystore, PEM files, secrets) must be readable by the UID that the container runs as.

## Stopping

`docker stop`, Kubernetes and Ctrl-C (`docker run -it`) send the server SIGTERM: it takes no new request, answers those in progress and ends with 0. A request that takes longer than the grace period of the platform (`docker stop -t`, 10 seconds by default; Kubernetes' `terminationGracePeriodSeconds`) is cut off.

## Environment variables

All container behaviour is controlled by environment variables. draw.io's [`entrypoint.sh`](https://github.com/jgraph/drawio/blob/dev/src/main/server/selfhost/entrypoint.sh) prepares them when the container starts; its header and that of [`config.capnp`](https://github.com/jgraph/drawio/blob/dev/src/main/server/selfhost/config.capnp) list them all. The server makes the editor's `PreConfig.js` and `PostConfig.js` from them on each request; it logs what it ignores and why (naming the variable, never its value) when the editor first loads them. A variable takes effect when the container starts again.

**Secrets from files:** each variable can instead come from a file: `<NAME>_FILE`, such as `DRAWIO_GITLAB_SECRET_FILE=/run/secrets/gitlab_secret` for a Docker or Kubernetes secret. The file wins over the variable, and the line breaks at its end are left out. Not the variables that only the start of the container reads: the https files and the subject of the certificate of its own (`DRAWIO_TLS_CERT_FILE`, `DRAWIO_TLS_KEY_FILE`, `DRAWIO_TLS_KEYSTORE`, `PUBLIC_DNS`, `ORGANISATION`, `ORGANISATION_UNIT`, `CITY`, `STATE`, `COUNTRY_CODE`), `DRAWIO_EXTRA_CA_CERTS`, `LETS_ENCRYPT_ENABLED` and `DRAWIO_PROXY_DENIED_ADDRESSES`; a `_FILE` form of these is ignored. `KEYSTORE_PASS` and `KEY_PASS` have one. For example, with docker compose:

```yaml
services:
  drawio:
    image: jgraph/drawio
    environment:
      DRAWIO_GITLAB_SECRET_FILE: /run/secrets/gitlab_secret
    secrets:
      - gitlab_secret
secrets:
  gitlab_secret:
    file: ./gitlab_secret.txt
```

Until the switch is announced, this needs the tag of a version after 32.8.8 in place of `jgraph/drawio` ([Which tag](#upgrading-from-the-tomcat-image)).

### Certificate and https

The image serves https on 8443 with the first of these that it finds:

1. **PEM files**, such as `fullchain.pem` and `privkey.pem` of Let's Encrypt, mounted into the container:
   * **DRAWIO_TLS_CERT_FILE**: the certificate, followed by its intermediate certificates (at most 10 certificates in all).
   * **DRAWIO_TLS_KEY_FILE**: its private key, without a passphrase: RSA, or EC on P-256, P-384 or P-521.
2. **A PKCS12 keystore**, as earlier images used: mounted at `/usr/local/tomcat/.keystore`, or at the path that **DRAWIO_TLS_KEYSTORE** names. **KEYSTORE_PASS** is its password (default `V3ry1nS3cur3P4ssw0rd`, as before). Where that does not open it, the server tries **KEY_PASS** (or `KEY_PASS_FILE`), as the Tomcat image opened a keystore with `KEY_PASS` where it was set (in images of draw.io versions after 33.0.0; 33.0.0 reads `KEYSTORE_PASS` only). Keystores of the JKS type are not read: convert one with `keytool -importkeystore -srckeystore .keystore -destkeystore keystore.p12 -deststoretype pkcs12`.
3. **A self-signed certificate of its own**, made new at each start, for these variables:

| Variable            | Default                    | Description                                    |
| ------------------- | -------------------------- | ---------------------------------------------- |
| `PUBLIC_DNS`        | `draw.example.com`         | DNS domain to be used as certificate "CN" record |
| `ORGANISATION_UNIT` | `Cloud Native Application` | Organisation unit to be used as certificate "OU" record |
| `ORGANISATION`      | `example inc`              | Organisation name to be used as certificate "O" record |
| `CITY`              | `Paris`                    | City name to be used as certificate "L" record |
| `STATE`             | `Paris`                    | State name to be used as certificate "ST" record |
| `COUNTRY_CODE`      | `FR`                       | Country code to be used as certificate "C" record |

Files that cannot be used (unreadable, a key that does not belong to the certificate, a wrong password, a key of another type) leave https off with a SEVERE line in the log; http on 8080 runs as before. The server reads the certificate when it starts: restart the container after the certificate is renewed. See [HTTPS with a certificate of Let's Encrypt](#https-with-a-certificate-of-lets-encrypt).

**Authorities of the server's own https requests:** the sign-ins (to Google, Microsoft, a GitLab or a GitHub Enterprise), `/proxy` and the `fetch=` files of `/embed2.js` trust the authorities of the image's `ca-certificates`. A self-managed GitLab or GitHub Enterprise whose certificate comes from an internal authority (or is self-signed) needs that authority too:

* **DRAWIO_EXTRA_CA_CERTS**: a PEM file, mounted into the container, of the certificates (such as the root certificate of the internal authority) that the server trusts besides the system's. They are trusted for every https request of the server, the sign-ins of Google and Microsoft included, so an authority that signs only internal names (name constraints) is best. A file that cannot be read, or that has a block that is not a certificate, is ignored with a SEVERE line in the log.

### Deployment URL

* **DRAWIO_SERVER_URL**: Public deployment URL **with a trailing slash**, e.g. `https://drawio.example.com/`, or `https://www.example.com/drawio/` if deployed into a sub-path. With a sub-path, the server serves draw.io at its last segment (the context path). Default unset: the webapp is served at `/`, and the links draw.io builds from this URL (*Export as > URL*, edit links and the viewer script in HTML exports) use the address the browser opened the editor at. Set it when that address is not the public one, e.g. behind a reverse proxy that changes the path.
* **DRAWIO_BASE_URL**: (Optional, backwards-compat) Same URL **without** a trailing slash, used by the viewer/lightbox/embed code paths. Only needed if `DRAWIO_SERVER_URL` is not set; the entrypoint derives whichever one is missing. If both are set, both pass through unchanged.
* **DRAWIO_VIEWER_URL**: Optional URL of the viewer script that diagrams embedded with *File > Embed > HTML* and HTML exports load, e.g. `https://viewer.diagrams.net/js/viewer-static.min.js`. Default unset: when `DRAWIO_SERVER_URL` or `DRAWIO_BASE_URL` is an https address, `js/viewer-static.min.js#base` at that address, and the log says so. Otherwise nothing changes from earlier images: *File > Embed > HTML* uses draw.io's hosted viewer, and *Export as > HTML* the viewer script at the address the editor was opened at. The default needs an https address that you set because an http script would be blocked on https pages and could be replaced on its way to the others, and the image's own https port (`https://localhost:8443`) has a self-signed certificate, for which browsers load no script. The `#base` marker makes the viewer load everything else it needs from this deployment too (math typesetting, fonts, translations, shapes and the diagram's relative images) and open full screen and *Edit* there, instead of on viewer.diagrams.net and app.diagrams.net, so that embeds need no access to draw.io's servers. The people who open the embeds need access to this server instead: earlier images used draw.io's hosted viewer, which you get back by setting `https://viewer.diagrams.net/js/viewer-static.min.js`. The marker needs an image built from a draw.io version that supports it; older viewer scripts ignore it and load those files from viewer.diagrams.net.
* **DRAWIO_LIGHTBOX_URL**: Optional address where lightbox links open (*Export as > URL* and *Publish > Link* with *Lightbox*, and *Embed > Image* and *Embed > SVG* with *Lightbox*), e.g. `https://drawio.example.com`. Default unset: when `DRAWIO_SERVER_URL` or `DRAWIO_BASE_URL` is an https address, that address, which serves the lightbox itself (`?lightbox=1`), and the log says so. Otherwise draw.io's hosted viewer, for the same reasons as `DRAWIO_VIEWER_URL`. Earlier images used draw.io's hosted viewer, which you get back by setting `https://viewer.diagrams.net`. Images built from a draw.io version whose *Embed > Image* and *Embed > SVG* links open this address without `lightbox=1` show those diagrams in this deployment's editor rather than in the lightbox; draw.io adds the parameter in a coming version, and embeds made before keep their link. It is also the host of `/embed2.js` in the embed code of public Google Drive and OneDrive files. `/embed2.js` loads the viewer that `DRAWIO_VIEWER_URL` names, else the one of `DRAWIO_SERVER_URL`, else the one next to `/embed2.js` itself, where the page names it with an absolute `http` or `https` address (with any other `src`, it loads no viewer and says so in the page's console). The Tomcat image loaded the viewer of `www.draw.io`.
* **DRAWIO_APP_ICON_URL**: Optional page that the app icon (the logo at the top left of the editor) opens, e.g. `https://www.example.com/` for your company's page, or `./` for this draw.io instance. It replaces the draw.io pages the icon opens when no file is open, for a new file that is not saved yet, and for files on the device or in the browser. Files in Google Drive, OneDrive, GitHub, GitLab and Trello still open their own page. Unset = the draw.io pages as before. Needs an image built from a draw.io version that supports this setting; older versions ignore it.
* **DRAWIO_USE_HTTP**: (Optional and INSECURE) If your setup uses http only and you understand the risks (for example, sending OAuth tokens over http), set `DRAWIO_USE_HTTP=1`. **Caution: Use at your own risk**.

**Sign-in under a sub-path:** register the OAuth redirect URIs under `DRAWIO_SERVER_URL`, e.g. `https://www.example.com/drawio/gitlab`. The context path is only the last segment of the sub-path (`https://www.example.com/tools/drawio/` is served at `/drawio`), and the sign-in cookies are scoped to it. If your reverse proxy maps a different public path onto it, also rewrite the cookie paths. Without that, the first sign-in works, but renewing it fails with a 400 ("Third-party cookies may be blocked!"), and so does signing out of GitLab and OneDrive:

* nginx: `proxy_cookie_path /drawio/ /tools/drawio/;`
* Apache (mod_headers): `Header edit Set-Cookie "(?i)(;\s*path=)/drawio/" "$1/tools/drawio/"`

For example, with `DRAWIO_SERVER_URL=https://www.example.com/tools/drawio/` and the container reachable as `drawio`. Publish the container's ports to the proxy only: no `ports:` at all where the proxy runs on the same Docker network, or `127.0.0.1:8080:8080` (and no 8443) where it runs on the host, which then names `http://127.0.0.1:8080/drawio/` in place of `http://drawio:8080/drawio/` below (`proxy_pass`, `ProxyPass` and `ProxyPassReverse`). Published on every interface, 8080 and 8443 are reached past the proxy's https, and Docker opens them past the host's firewall (such as ufw). nginx:

```nginx
server {
    listen 80;
    server_name www.example.com;
    return 301 https://www.example.com$request_uri;
}

server {
    listen 443 ssl;
    server_name www.example.com;
    ssl_certificate /etc/nginx/tls/fullchain.pem;
    ssl_certificate_key /etc/nginx/tls/privkey.pem;
    add_header Strict-Transport-Security "max-age=31536000" always;

    location /tools/drawio/ {
        proxy_pass http://drawio:8080/drawio/;
        proxy_cookie_path /drawio/ /tools/drawio/;
    }
}
```

Apache, with `mod_ssl`, `mod_proxy`, `mod_proxy_http`, `mod_headers` and `mod_alias`. The `RedirectMatch` line sends `/tools/drawio` without its slash to the editor; without it, Apache answers 404 there, while nginx redirects by itself:

```apache
<VirtualHost *:80>
    ServerName www.example.com
    Redirect permanent / https://www.example.com/
</VirtualHost>

<VirtualHost *:443>
    ServerName www.example.com
    SSLEngine on
    SSLCertificateFile /etc/ssl/drawio/fullchain.pem
    SSLCertificateKeyFile /etc/ssl/drawio/privkey.pem
    Header always set Strict-Transport-Security "max-age=31536000"

    RedirectMatch 301 ^/tools/drawio$ /tools/drawio/
    ProxyPass /tools/drawio/ http://drawio:8080/drawio/
    ProxyPassReverse /tools/drawio/ http://drawio:8080/drawio/
    Header edit Set-Cookie "(?i)(;\s*path=)/drawio/" "$1/tools/drawio/"
</VirtualHost>
```

**Embeds on other sites:** a diagram embedded on another site reads the translations, fonts, themes and shapes of this deployment with CORS, so the folders `resources/`, `styles/`, `shapes/` and `stencils/` of the webapp send `Access-Control-Allow-Origin: *` with every response, as draw.io's own servers do. They hold only the public files of draw.io. Nothing else sends the header: not the editor, its configuration or `/proxy`, and no site can read anything with this server's cookies. Files that you mount into those folders can be read by any site. A reverse proxy or CDN in front of the image must pass the header through. If it adds `Access-Control-Allow-Origin` to these folders itself (nginx `add_header`, Apache `Header add`), remove that, or hide the image's header (nginx `proxy_hide_header`): browsers reject a response with the header twice. Without it, embeds on other sites show their menus in English and labels in the stylesheet's handwritten font in a default font.

**The `/draw/` path is no longer served:** earlier images also served the editor at `/draw/`, as a second copy of the deployment at `/`. If a reverse proxy or saved links use `/draw/`, point them at `/`, or set `DRAWIO_SERVER_URL` to a URL that ends in `/draw/`, e.g. `https://drawio.example.com/draw/`, which serves the editor at `/draw` instead of `/`.

### Editor configuration

* **DRAWIO_CONFIG**: JSON configuration object for the diagram editor — written verbatim into `window.DRAWIO_CONFIG`. See <https://www.drawio.com/doc/faq/configure-diagram-editor>. Must be valid JSON, not arbitrary JavaScript, and must be the JSON itself, not the path of a file (see `DRAWIO_CONFIG_FILE`). A value that is not an object at all (a file name, a quoted string) is ignored, and the log says so; one that does not parse as JSON is written as it is, with a warning. In a compose file use the map syntax, `DRAWIO_CONFIG: '{"defaultFonts":["Helvetica"]}'` — with the list syntax (`- DRAWIO_CONFIG='{...}'`) the quotes become part of the value (the server strips a matching pair of single quotes and logs a notice).
* **DRAWIO_CONFIG_FILE**: Path inside the container of a file holding that same JSON object, for a bind mount or a Kubernetes ConfigMap (the `<NAME>_FILE` form of `DRAWIO_CONFIG`). Takes precedence over `DRAWIO_CONFIG` when both are set. For example:

  ```bash
  docker run -p 8080:8080 -v ./drawio-config.json:/config/drawio-config.json:ro -e DRAWIO_CONFIG_FILE=/config/drawio-config.json jgraph/drawio
  ```

  Until the switch is announced, this needs the tag of a version after 32.8.8 in place of `jgraph/drawio` ([Which tag](#upgrading-from-the-tomcat-image)).

* **DRAWIO_LANG**: Default language of the editor UI as a draw.io language code, e.g. `es`, `de` or `pt-br` (the codes behind the editor's *Language* menu). Used when the URL has no `lang` parameter and the user has not picked a language in the editor; both of those still win. Unset = English. draw.io only follows the browser language on its own domains (app.diagrams.net and similar), never on a self-hosted one. There is no language key in `DRAWIO_CONFIG`.
* **DRAWIO_CSP_HEADER**: Override the default Content-Security-Policy `<meta>` injected into the page. Defaults to the policy in draw.io's [`preconfig.mjs`](https://github.com/jgraph/drawio/blob/dev/src/main/server/selfhost/preconfig.mjs) (`CSP_START` and `CSP_END`), with the origin of a configured GitLab or GitHub Enterprise — start from that policy when customising. Write the policy as the browser should get it, with plain quotes such as `default-src 'self'`. Older images needed the quotes escaped as `\'self\'`, and that form still works.
* **ENABLE_DRAWIO_PROXY**: Set to `1` to enable the `/proxy` endpoint, which allows embedding images from external URLs; default disabled.
* **DRAWIO_PROXY_ALLOWED_PORTS**: Other ports that `/proxy` and the `fetch=` files of `/embed2.js` may reach, comma-separated. `fetch=` follows it in images of draw.io versions after 33.0.0; 33.0.0 refuses any port of a `fetch=` URL other than its scheme's default.
* **DRAWIO_PROXY_DENIED_ADDRESSES**: Addresses and networks (CIDR, such as `203.0.113.7` or `2001:db8::/48`), comma-separated, that `/proxy` and the `fetch=` files of `/embed2.js` refuse besides the server's own (see below). Set it to the public addresses of the machine where the container cannot see them. An entry that is no address or network makes them reach nothing until it is fixed, and the log says so. It has no `_FILE` form.
* **ALLOW_INTERNAL_10_NET**: Set to `1` to let `/proxy` and the `fetch=` files of `/embed2.js` reach addresses in `10.0.0.0/8` too. A server that itself has such an address (Kubernetes, a cloud network) can then reach its neighbours, though not its own addresses (see below).

**What `/proxy` and `/embed2.js` can reach:** `/proxy` (when `ENABLE_DRAWIO_PROXY=1`) and the `fetch=` files of `/embed2.js` (whenever `DRAWIO_SERVER_URL` or `DRAWIO_BASE_URL` is set) fetch URLs that anyone can give them, as in the Tomcat image. They refuse private, loopback and link-local addresses, the metadata services of the clouds, and ports other than the default ones and those of `DRAWIO_PROXY_ALLOWED_PORTS`. They also refuse the server's own addresses: those of the container's network interfaces (an IPv6 one with its whole /64), and those of `DRAWIO_PROXY_DENIED_ADDRESSES`. On Docker's bridge network or behind NAT, the container does not see the machine's public addresses, so a service on such an address that only a firewall outside the machine hides (a cloud security group) is reachable through them. The log then has a NOTICE: set `DRAWIO_PROXY_DENIED_ADDRESSES` to those addresses, or block them, or everything the container does not need, with an egress firewall (an egress `NetworkPolicy` in Kubernetes, the firewall of the host or the cloud). A `fetch=` file at a refused address, or whose connection fails or whose certificate the server does not trust, is left out, and the page shows the other diagrams. A file that takes too long or is too large ends the reading, so the files after it are left out too. In images of draw.io 33.0.0, a refused address, a failed connection or an untrusted certificate fails all of `/embed2.js`.

**Enabling AI diagram generation:** the AI options (`enableAi`, `gptApiKey`, `geminiApiKey`, `claudeApiKey`, `aiModels`, `aiConfigs`, ...) are editor configuration settings, not standalone environment variables — there is no `DRAWIO_ENABLE_AI`. Set them inside `DRAWIO_CONFIG`, for example:

```bash
DRAWIO_CONFIG={"enableAi":true,"claudeApiKey":"sk-ant-...","aiModels":[{"name":"Claude 4.5 Sonnet","model":"claude-sonnet-4-5","config":"claude"}]}
```

`enableAi` defaults to `true` only on app.diagrams.net, and the custom AI actions only appear once an API key and model are configured, so a self-hosted deployment needs both `enableAi: true` **and** a key. See [Customise LLM backends for diagram generation](https://www.drawio.com/doc/faq/configure-ai-options) for the full list of options.

### Custom fonts

The editor renders text in the user's browser, which can only use fonts installed on the viewer's device or loaded over HTTP(S) — mounting font files into this container does **not** make them appear in the editor. Make a web font selectable in the font picker with `defaultFonts` (or `customFonts`, which prepends to the list) inside `DRAWIO_CONFIG`:

```bash
DRAWIO_CONFIG={"defaultFonts":["Helvetica",{"fontFamily":"My Font","fontUrl":"https://drawio.example.com/fonts/MyFont.woff2"}]}
```

Plain string entries must be installed on every viewer's device; entries with `fontFamily` + `fontUrl` (a direct font file or a Google-Fonts-style CSS URL) are downloaded by the browser, and the URL is stored in the diagram so other viewers and exports can resolve it — use an absolute URL reachable from every browser that will open the diagram. To serve font files from this container, mount them into the webapp: `-v ./fonts:/usr/local/tomcat/webapps/draw/fonts` serves them at `https://your-host/fonts/…`.

`fontCss` (also inside `DRAWIO_CONFIG`) injects raw `@font-face` rules; it makes text using that family render, but does **not** add anything to the font picker — combine it with a plain font name in `defaultFonts`/`customFonts`, or just use a `fontUrl` entry instead. The default CSP allows fonts from any origin (`font-src *`); if you override **DRAWIO_CSP_HEADER**, keep your font host allowed there.

See the draw.io documentation on [external fonts](https://www.drawio.com/docs/manual/text/external-fonts/) for how fonts behave in the editor itself.

### Google Drive integration

Create a project at the [Google API Console](https://console.developers.google.com/apis) and create [Credentials](https://console.developers.google.com/apis/credentials) of type "Create OAuth client ID" -> Web Application. This option is disabled until you create the "OAuth consent screen" from the link in the warning message bar; there, enter the "Application name" and "Authorized domains". In the "Create OAuth client ID" configuration, set "Authorized redirect URIs" to `[your-draw.io-hostname]/google` and "Authorized JavaScript origins" to your hostname. For example, if you host draw.io at `https://drawio.example.com`, the redirect URI is `https://drawio.example.com/google` and the JavaScript origin is `https://drawio.example.com`.

* **DRAWIO_GOOGLE_CLIENT_ID**: OAuth client ID. Unset = Google Drive integration disabled.
* **DRAWIO_GOOGLE_CLIENT_SECRET**: OAuth client secret.
* **DRAWIO_GOOGLE_APP_ID**: Google project number (the numeric prefix of the client ID, before the first `-`). For example, if the client ID is `123456789-abc...`, the app ID is `123456789`.
* **DRAWIO_GOOGLE_VIEWER_CLIENT_ID** / **DRAWIO_GOOGLE_VIEWER_CLIENT_SECRET** / **DRAWIO_GOOGLE_VIEWER_APP_ID**: Optional separate read-only credentials for a viewer deployment. If you also host a draw.io viewer, create another client ID for it; the viewer has read-only access to Drive files.

### Microsoft OneDrive integration

Register an application to use the MS Graph APIs, see [how to register your app](https://docs.microsoft.com/en-us/graph/auth-register-app-v2) and [how to use the APIs](https://docs.microsoft.com/en-us/graph/use-the-api). In the Azure portal select the new app, then "Authentication", and add the redirect URI `[your-draw.io-hostname]/microsoft` under the "Web" platform. For example, if you host draw.io at `https://drawio.example.com`, the redirect URI is `https://drawio.example.com/microsoft`. Sign-in uses the authorization code flow, with the token exchange done by the server using the client secret, so the implicit grant ("Access tokens" and "ID tokens" under "Advanced settings") can stay off. Create the client secret under "Certificates & secrets" ("+ New client secret"); the "Application (client) ID" is on the "Overview" page.

* **DRAWIO_MSGRAPH_CLIENT_ID**: Azure app client ID. Unset = OneDrive integration disabled.
* **DRAWIO_MSGRAPH_CLIENT_SECRET**: Azure app client secret.
* **DRAWIO_MSGRAPH_TENANT_ID**: Tenant ID for single-tenant Azure apps, used for both the sign-in page and the server's token requests. Unset = `common` (multi-tenant).

Older setups also registered `[your-draw.io-hostname]/onedrive3.html` as a redirect URI and enabled the implicit grant. Only the legacy OneDrive file picker uses those, and only when it is switched on with the `inlinePicker=0` URL parameter or `"oneDriveInlinePicker": false` in `DRAWIO_CONFIG`. The default picker does not need them.

### GitLab integration

> [!NOTE]
> Gitlab will be deprecated as a storage option, it will no longer work after 31st December 2026 ([Announcement](https://github.com/jgraph/drawio/discussions/5773)).

Create a new OAuth app in GitLab (Settings -> Applications). Set the "Redirect URI" to `[your-draw.io-hostname]/gitlab`, e.g. `https://drawio.example.com/gitlab`, and the "Scopes" to `api`, `read_repository` and `write_repository`.

* **DRAWIO_GITLAB_ID**: OAuth application ID. Unset = GitLab integration disabled.
* **DRAWIO_GITLAB_SECRET**: OAuth application secret.
* **DRAWIO_GITLAB_URL**: GitLab base URL, e.g. `https://gitlab.com` or `https://gitlab.example.com` (or the path of a GitLab under one, e.g. `https://www.example.com/gitlab`). The server appends `/oauth/token` itself for server-side auth, and the editor uses this value as the base of the `/oauth/authorize` URL. Its host must be letters, digits, dots and hyphens (no `_`) or an IP address; another value turns the GitLab sign-in off, and the log says so. A GitLab whose certificate comes from an internal authority needs `DRAWIO_EXTRA_CA_CERTS`.

### GitHub integration

Create an OAuth app in GitHub (Settings -> Developer settings -> OAuth Apps) and set its "Authorization callback URL" to `[your-draw.io-hostname]/github2`, e.g. `https://drawio.example.com/github2`.

* **DRAWIO_GITHUB_ID**: OAuth app client ID. Unset = GitHub integration disabled.
* **DRAWIO_GITHUB_SECRET**: OAuth app client secret.
* **DRAWIO_GITHUB_URL**: Optional address of a GitHub Enterprise Server, e.g. `https://github.example.com`. Unset = github.com.
* **DRAWIO_GITHUB_API_URL**: Optional address of the API of that GitHub Enterprise Server, if not `DRAWIO_GITHUB_URL/api/v3`. Only together with `DRAWIO_GITHUB_URL`: without it, GitHub is turned off, as the token of github.com would go to that API.

### Several replicas

The server keeps the state of each sign-in in its memory for 5 minutes, as the Tomcat image did. Several replicas behind a load balancer need sticky sessions, or:

* **DRAWIO_AUTH_STATE_STORE**: `cookie` keeps the state in the browser's cookie only, so that any replica can finish a sign-in. Default `memory`.

### Removed variables

* **LETS_ENCRYPT_ENABLED** asks Let's Encrypt for nothing: the Tomcat image ran certbot once at the first start and never renewed the certificate. With `true`, the log says to mount the files with `DRAWIO_TLS_CERT_FILE` and `DRAWIO_TLS_KEY_FILE` instead (see [HTTPS with a certificate of Let's Encrypt](#https-with-a-certificate-of-lets-encrypt)), and the certificate of its own runs meanwhile.
* **EXPORT_URL** and **DRAWIO_SELF_CONTAINED** no longer have any effect. They pointed the editor at the separate `jgraph/export-server` image, which has reached end of life and is no longer built from this repository. The server writes `window.EXPORT_URL = null` into `PreConfig.js` instead, which tells the editor that no export service exists: *Export as > PDF* uses the browser's print dialog (so the *Include a copy of my diagram* option is not offered for PDF) and the server-rendered PNG/JPEG export is hidden. PNG, JPEG and SVG export rendered in the browser are unaffected.

## HTTPS with a certificate of Let's Encrypt

Most deployments keep https in a reverse proxy in front of the image (nginx, Caddy, Traefik, a load balancer), which also renews the certificate. To serve it from the image itself, get the certificate with certbot on the host and give the container a copy of only its two files. Do not mount `/etc/letsencrypt` itself: it holds the key of your ACME account and of every other domain, and its keys are readable by root only.

A deploy hook of certbot copies the files after each issue and renewal into a folder of their own, readable by a group of their own on the host, and restarts the container, which reads them when it starts. Create that group once with `groupadd --system drawio-tls`: a fixed GID such as `999` may already belong to another group of the host (such as `systemd-journal` or `docker`), whose members could then read the key. Save the hook as `/usr/local/sbin/drawio-deploy-hook` and make it executable. Not in `/etc/letsencrypt/renewal-hooks/deploy/`: certbot runs that folder after the renewal of every certificate of the host, and would copy another domain's key.

```bash
#!/bin/sh
set -eu
# Only the certificate of draw.io, never the key of another domain
if [ "$RENEWED_LINEAGE" != /etc/letsencrypt/live/drawio.example.com ]; then
  echo "drawio-deploy-hook: $RENEWED_LINEAGE is not the certificate of draw.io, nothing copied" >&2
  exit 0
fi
install -d -m 0750 -g drawio-tls /opt/drawio/tls
install -m 0640 -g drawio-tls "$RENEWED_LINEAGE/fullchain.pem" /opt/drawio/tls/fullchain.pem
install -m 0640 -g drawio-tls "$RENEWED_LINEAGE/privkey.pem" /opt/drawio/tls/privkey.pem
docker restart draw >/dev/null || echo "drawio-deploy-hook: the container draw was not restarted" >&2
```

`--deploy-hook` runs the hook after the first issue as well, so the files are there before the container starts. certbot keeps it in this certificate's renewal configuration, so `certbot renew` runs it for this certificate only. `--group-add` gives the container the group, under whatever user it runs (see [Running as a non-root user](#running-as-a-non-root-user)). This needs Docker running as root without user namespace remapping: rootless Docker, Podman and `userns-remap` map the group to another one, and https stays off:

```bash
certbot certonly --standalone --cert-name drawio.example.com -d drawio.example.com \
  --deploy-hook /usr/local/sbin/drawio-deploy-hook
docker run -d --name draw -p 443:8443 \
  --group-add "$(getent group drawio-tls | cut -d: -f3)" \
  -v /opt/drawio/tls:/tls:ro \
  -e DRAWIO_TLS_CERT_FILE=/tls/fullchain.pem \
  -e DRAWIO_TLS_KEY_FILE=/tls/privkey.pem \
  -e DRAWIO_SERVER_URL=https://drawio.example.com/ \
  jgraph/drawio
```

Until the switch is announced, this needs the tag of a version after 32.8.8 in place of `jgraph/drawio` ([Which tag](#upgrading-from-the-tomcat-image)).

A certificate that certbot already has stays as it is with `certonly` until it is due, without the hook. Add the hook to it (certbot 2.3 or later) and copy the files once:

```bash
certbot reconfigure --cert-name drawio.example.com --deploy-hook /usr/local/sbin/drawio-deploy-hook
RENEWED_LINEAGE=/etc/letsencrypt/live/drawio.example.com /usr/local/sbin/drawio-deploy-hook
```

## Upgrading from the Tomcat image

**Which tag:** the version tags after 32.8.8 (`jgraph/drawio:<version>`) are this image. `latest` stays on the last Tomcat image, `jgraph/drawio:32.8.8`, until the switch is announced here, and then follows each release again. To try this image now, use the tag of a version. To stay on Tomcat after the switch, use `jgraph/drawio:32.8.8`, which gets no more updates, security fixes included.

Earlier images ran draw.io's Java servlets on Tomcat; this image runs the same endpoints on workerd. The variables are the same, with these differences:

* **No Java and no Tomcat:** changes to Tomcat's configuration (`server.xml`, connectors, `CATALINA_OPTS`) or a command such as `catalina.sh run` no longer apply. Without a command the image starts the server, which listens on 8080 and 8443 as before.
* **https:** PEM files are new (`DRAWIO_TLS_CERT_FILE`, `DRAWIO_TLS_KEY_FILE`). A PKCS12 keystore at `/usr/local/tomcat/.keystore` is still used, with `KEYSTORE_PASS`, else `KEY_PASS` as Tomcat used it (after 33.0.0); a JKS keystore is not. The self-signed certificate is made new at each start. TLS 1.3 is allowed besides TLS 1.2. `LETS_ENCRYPT_ENABLED` no longer runs certbot (see [Removed variables](#removed-variables)).
* **The webapp is read-only:** the editor's configuration is made for each request, so the container runs under any UID and with a read-only root filesystem, and no file of the webapp changes at start.
* **New:** the GitHub sign-in, `<NAME>_FILE` (see *Secrets from files*), `DRAWIO_EXTRA_CA_CERTS`, `DRAWIO_AUTH_STATE_STORE`, `DRAWIO_PROXY_DENIED_ADDRESSES`, and Ctrl-C stops the container.
* **`/embed2.js`** also answers without `DRAWIO_SERVER_URL`: it takes the stencils from this server and loads the viewer next to itself (see `DRAWIO_LIGHTBOX_URL` under [Deployment URL](#deployment-url)). Its `fetch=` files then stay off, so that nobody can use the server to fetch other sites' files. The Tomcat image read them and loaded the viewer of `www.draw.io`. With `DRAWIO_SERVER_URL` (and no `DRAWIO_VIEWER_URL`), `/embed2.js` loads that address's viewer. A `fetch=` file that cannot be read is left out (see *What `/proxy` and `/embed2.js` can reach* under [Editor configuration](#editor-configuration)).
* **Sign-in from an iframe on another site:** draw.io of this server, embedded in a page of another site, cannot sign in to Google, OneDrive, GitLab or GitHub where the browser partitions or blocks that iframe's cookies, and never with `DRAWIO_USE_HTTP=1`. The Tomcat image handed the sign-in's code from its popup to the app. draw.io in a tab of its own is not affected.
* **The editor's configuration:** a `DRAWIO_CONFIG` that is not an object at all is ignored. The default Content-Security-Policy no longer allows scripts from `https://storage.googleapis.com`, which nothing in draw.io loads, and allows the origin of a configured GitLab or GitHub Enterprise. The log lines about the configuration come when the editor first loads it, not at the start.
* **The editor's files** are those of the draw.io release, as draw.io's own servers serve them. The viewer scripts load the stencils from this server when a diagram needs them, rather than containing them.

## License

This project — the Docker packaging for draw.io in this repository — is licensed under the
GNU General Public License v3. See [LICENSE](LICENSE).

Software included in the built image is covered by its own licence terms, not by this one.

## Reference

* <https://github.com/jgraph/drawio>
