#!/bin/bash
#
# Checks the tags of jgraph/drawio that a run of .github/workflows/docker-image-main.yml pushes
# (.github/image-tags.sh): the tag of a release and a run on master push latest only where the
# repository variable PUSH_LATEST is true, and the workflow names no tag itself. Needs bash only;
# CI runs it before each build.
#
# Usage: test/image-tags.sh [<script>] [<workflow>] (defaults: those of this checkout)

set -u

cd "$(dirname "$0")/.."

SCRIPT="${1:-.github/image-tags.sh}"
WORKFLOW="${2:-.github/workflows/docker-image-main.yml}"
FAILED=0

fail() {
    echo "FAIL $*"
    FAILED=1
}

# check <name> <GITHUB_REF> <VERSION> <PUSH_LATEST or -unset-> <tags or -error-> <notice: yes or no;
# for -error-, a text that the error must have>
check() {
    local name="$1" ref="$2" version="$3" push="$4" want="$5" notice="$6"
    local out err status

    err="$(mktemp)"

    if [ "${push}" = "-unset-" ]; then
        out="$(env -u PUSH_LATEST GITHUB_REF="${ref}" VERSION="${version}" bash "${SCRIPT}" 2>"${err}")"
    else
        out="$(env GITHUB_REF="${ref}" VERSION="${version}" PUSH_LATEST="${push}" bash "${SCRIPT}" 2>"${err}")"
    fi

    status=$?

    if [ "${want}" = "-error-" ]; then
        if [ "${status}" -eq 0 ]; then
            fail "${name}: exit 0 and tags '${out}', expected an error"
        elif ! grep -qF -- "${notice}" "${err}"; then
            fail "${name}: an error, but not '${notice}': $(head -c 300 "${err}")"
        else
            echo "ok   ${name}"
        fi
    elif [ "${status}" -ne 0 ]; then
        fail "${name}: exit ${status} ($(head -c 300 "${err}")), expected tags '${want}'"
    elif [ "${out}" != "${want}" ]; then
        fail "${name}: tags '${out}', expected '${want}'"
    elif [ "${notice}" = "yes" ] && ! grep -q '^::notice::latest was not moved' "${err}"; then
        fail "${name}: no notice that latest was not moved"
    elif [ "${notice}" = "no" ] && [ -s "${err}" ]; then
        fail "${name}: unexpected output on stderr: $(head -c 300 "${err}")"
    else
        echo "ok   ${name}"
    fi

    rm -f "${err}"
}

# The build of a release: latest only with PUSH_LATEST=true, exactly
check 'release, PUSH_LATEST unset' refs/tags/v32.8.9 32.8.9 -unset- '32.8.9' yes
check 'release, PUSH_LATEST empty (an unset variable in vars)' refs/tags/v32.8.9 32.8.9 '' '32.8.9' yes
check 'release, PUSH_LATEST=1' refs/tags/v32.8.9 32.8.9 1 '32.8.9' yes
check 'release, PUSH_LATEST=false' refs/tags/v32.8.9 32.8.9 false '32.8.9' yes
check 'release, PUSH_LATEST=true' refs/tags/v32.8.9 32.8.9 true '32.8.9 latest' no

# A run by hand on master pushed latest too
check 'master, PUSH_LATEST unset' refs/heads/master 32.8.9 -unset- '32.8.9' yes
check 'master, PUSH_LATEST=true' refs/heads/master 32.8.9 true '32.8.9 latest' no

# The weekly run on dev, and other refs, as before: the version and the ref's name
check 'weekly on dev' refs/heads/dev 32.8.9 -unset- '32.8.9 dev' no
check 'weekly on dev, PUSH_LATEST=true' refs/heads/dev 32.8.9 true '32.8.9 dev' no
check 'another branch' refs/heads/some-fix 32.8.9 -unset- '32.8.9 some-fix' no
check 'a version with a part of two digits' refs/tags/v32.8.10 32.8.10 true '32.8.10 latest' no
check 'a version of one part' refs/tags/v33 33 true '33 latest' no

# A ref that would move latest, or overwrite the tag of a version, stops the run
check 'a branch latest' refs/heads/latest 32.8.9 -unset- -error- 'would move latest'
check 'a branch latest/x' refs/heads/latest/x 32.8.9 -unset- -error- 'would move latest'
check 'an older release tag' refs/tags/v32.8.8 32.8.9 true -error- 'would move latest'
check 'a newer release tag than VERSION (a VERSION read too early)' refs/tags/v32.8.10 32.8.9 true -error- 'would move latest'
check 'a tag without v' refs/tags/32.8.9 32.8.9 true -error- 'would move latest'
check 'a branch 32.8.8' refs/heads/32.8.8 32.8.9 -unset- -error- 'would move latest'
check 'a branch v32.8.9, the release name' refs/heads/v32.8.9 32.8.9 true -error- 'would move latest'

# 32.8.8, the last Tomcat image, and older versions are never pushed
check 'weekly on dev, VERSION 32.8.8' refs/heads/dev 32.8.8 -unset- -error- 'not newer than 32.8.8'
check 'release 32.8.8' refs/tags/v32.8.8 32.8.8 true -error- 'not newer than 32.8.8'
check 'release 32.8.7' refs/tags/v32.8.7 32.8.7 true -error- 'not newer than 32.8.8'
check 'release 32.7.12' refs/tags/v32.7.12 32.7.12 true -error- 'not newer than 32.8.8'
check 'version 0' refs/heads/dev 0 true -error- 'not newer than 32.8.8'
check 'version 32.8.08' refs/heads/dev 32.8.08 true -error- 'not newer than 32.8.8'
check 'version 32.8.8.0' refs/heads/dev 32.8.8.0 true -error- 'not newer than 32.8.8'
check 'version 32.8.8.1, just newer' refs/heads/dev 32.8.8.1 true '32.8.8.1 dev' no

# What is not a tag of Docker, or not a version, stops the run
check 'a version with a space' refs/heads/dev '32.8.9 latest' true -error- 'is not a version'
check 'a version with a line break' refs/heads/dev $'32.8.9\nlatest' true -error- 'is not a version'
check 'an empty version' refs/heads/dev '' true -error- 'is not a version'
check 'a version of 64 characters' refs/heads/dev "33$(printf '.1%.0s' $(seq 1 31))" true "33$(printf '.1%.0s' $(seq 1 31)) dev" no
check 'a version over 64 characters' refs/heads/dev "33$(printf '.1%.0s' $(seq 1 31)).1" true -error- 'is not a version'
check 'a ref name with $(' 'refs/tags/v$(id)' 32.8.9 true -error- 'gives no tag of Docker'
check 'a ref name of 129 characters' "refs/heads/$(printf 'a%.0s' $(seq 1 129))" 32.8.9 true -error- 'gives no tag of Docker'
check 'an empty ref' '' 32.8.9 true -error- 'gives no tag of Docker'

# The workflow takes its tags from the script, with the variable, and names none itself
if ! grep -q 'PUSH_LATEST: \${{ vars.PUSH_LATEST }}' "${WORKFLOW}"; then
    fail "workflow: does not pass vars.PUSH_LATEST to the script"
elif ! grep -q 'bash \.github/image-tags\.sh' "${WORKFLOW}"; then
    fail "workflow: does not run .github/image-tags.sh"
elif grep -v '^[[:space:]]*#' "${WORKFLOW}" | sed 's/ubuntu-latest//g' | grep -qw latest; then
    fail "workflow: names the tag latest itself: $(grep -n -w latest "${WORKFLOW}" | grep -v -e ubuntu-latest -e '^[0-9]*:[[:space:]]*#' | head -3)"
elif grep -v '^[[:space:]]*#' "${WORKFLOW}" | grep -q -F -e '${REPO}:$TAG' -e '${REPO}:${TAG}'; then
    fail "workflow: pushes a tag other than those of the script"
else
    echo "ok   workflow: tags from the script, with vars.PUSH_LATEST"
fi

if [ "${FAILED}" -ne 0 ]; then
    echo "image-tags: FAILED"
    exit 1
fi

echo "image-tags: all passed"
