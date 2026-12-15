#!/bin/bash
#
# The tags of jgraph/drawio that a run of workflows/docker-image-main.yml pushes, on one line,
# separated by spaces: the version of the draw.io release that it builds, and
# - for the tag of that release (v<VERSION>) or the branch master: latest, but only where the
#   variable PUSH_LATEST is true. Otherwise latest stays where it is, and a notice on stderr says
#   so. This holds latest on the last Tomcat image, 32.8.8, until the switch to workerd is
#   announced; set PUSH_LATEST to true then (CLAUDE.md, "Moving latest");
# - for another ref: its name (the weekly run on dev pushes dev). A ref named latest, or one that
#   looks like a version (an older release's tag, a branch 32.8.8), stops the run instead, so that
#   it can neither move latest nor overwrite the tag of a version.
#
# 32.8.8 and older versions stop the run too: 32.8.8 is the last Tomcat image, which the README
# tells users to pin, and no later build may overwrite it (as a weekly run on dev would while
# draw.io's VERSION is still 32.8.8).
#
# Reads GITHUB_REF, VERSION (draw.io's VERSION file) and PUSH_LATEST from the environment. A
# version or a ref name that is not a tag of Docker stops the run. test/image-tags.sh checks it.

set -eu

LAST_TOMCAT=32.8.8

# The third part of the ref, as the workflow took it before (refs/tags/v32.8.9: v32.8.9)
ref_name="$(printf '%s\n' "${GITHUB_REF}" | awk 'BEGIN { FS = "/" } ; { print $3 }')"

if [ "${#VERSION}" -gt 64 ] || ! printf '%s' "${VERSION}" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || \
    [ "$(printf '%s' "${VERSION}" | wc -l)" -ne 0 ]; then
    printf 'image-tags: %q is not a version of draw.io\n' "${VERSION}" >&2
    exit 1
fi

# Whether VERSION is newer than LAST_TOMCAT, part by part as numbers (32.8.10 is newer than 32.8.8)
if ! awk -v a="${VERSION}" -v b="${LAST_TOMCAT}" 'BEGIN {
        n = split(a, x, "."); m = split(b, y, ".");
        for (i = 1; i <= n || i <= m; i++) {
            if (x[i] + 0 > y[i] + 0) exit 0;
            if (x[i] + 0 < y[i] + 0) exit 1;
        }
        exit 1;
    }'; then
    echo "image-tags: draw.io ${VERSION} is not newer than ${LAST_TOMCAT}, the last Tomcat image, whose tag no build overwrites" >&2
    exit 1
fi

if ! printf '%s' "${ref_name}" | grep -Eq '^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$' || \
    [ "$(printf '%s' "${ref_name}" | wc -l)" -ne 0 ]; then
    printf 'image-tags: the ref %q gives no tag of Docker\n' "${GITHUB_REF}" >&2
    exit 1
fi

# The release is its tag only: a branch named v<VERSION> is refused below, as like a version
if [ "${GITHUB_REF}" = "refs/tags/v${VERSION}" ] || [ "${GITHUB_REF}" = "refs/heads/master" ]; then
    if [ "${PUSH_LATEST:-}" = "true" ]; then
        echo "${VERSION} latest"
    else
        echo "::notice::latest was not moved: the variable PUSH_LATEST is not true, so this run pushes ${VERSION} only" >&2
        echo "${VERSION}"
    fi
elif [ "${ref_name}" = "latest" ] || printf '%s' "${ref_name}" | grep -Eq '^v?[0-9]+(\.[0-9]+)*$'; then
    printf 'image-tags: the ref %q is not the tag of draw.io %s: as a tag it would move latest or overwrite a version\n' \
        "${GITHUB_REF}" "${VERSION}" >&2
    exit 1
else
    echo "${VERSION} ${ref_name}"
fi
