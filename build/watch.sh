#!/bin/bash
# List the Dovecot builds the policy calls for that gh-pages does not have yet.
#
#   build/watch.sh > candidates.json
#
# Prints a JSON list, one entry per build and architecture, and explains its
# choices on stderr. Needs curl, jq, and gh with GITHUB_REPOSITORY set.
#
# The policy (policy.json): the newest series_count Dovecot release series, no
# older than oldest_series and not in exclude_series. Only the newest release
# of each series is built, from the Dovecot project's source RPMs for the RHEL
# release named by the distribution's srpms field.

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
POLICY=${POLICY:-$HERE/../policy.json}
: "${GITHUB_REPOSITORY:?}"
REPO=https://repo.dovecot.org

log() { echo "$*" >&2; }
get() { curl -fsSL --retry 3 --retry-delay 5 "$@"; }
# True when $1 >= $2, comparing as versions.
at_least() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]; }

OLDEST=$(jq -r .oldest_series "$POLICY")
COUNT=$(jq -r .series_count "$POLICY")
EXCLUDED=$(jq -r '.exclude_series[]' "$POLICY")
DISTROS=$(jq -r '.distros | to_entries[] | select(.value.build) | .key' "$POLICY")
srpms() { echo "$REPO/ce-$1-latest/$(jq -r --arg d "$2" '.distros[$d].srpms' "$POLICY")/SRPMS"; }

# The project publishes each series under ce-<series>-latest, and the top of
# the site is not listable. Starting from oldest_series, a series that exists
# leads to its next minor and next major series being tried.
exists() {
    for d in $DISTROS; do
        get -o /dev/null "$(srpms "$1" "$d")/" 2>/dev/null && return 0
    done
    return 1
}
found=()
queue=("$OLDEST")
tried=' '
while [ ${#queue[@]} -gt 0 ]; do
    s=${queue[0]}
    queue=("${queue[@]:1}")
    case $tried in *" $s "*) continue ;; esac
    tried="$tried$s "
    if exists "$s"; then
        log "series $s: published by the Dovecot project"
        found+=("$s")
        major=${s%%.*}
        minor=${s#*.}
        queue+=("$major.$((minor + 1))" "$((major + 1)).0")
    fi
done
[ ${#found[@]} -gt 0 ] || { log "found no series at or above $OLDEST"; exit 1; }

selected=()
for s in $(printf '%s\n' "${found[@]}" | sort -V -r); do
    if printf '%s\n' "$EXCLUDED" | grep -qx "$s"; then
        log "series $s: excluded by policy.json"
        continue
    fi
    if [ "${#selected[@]}" -ge "$COUNT" ]; then
        log "series $s: not built, policy builds the newest $COUNT series"
        continue
    fi
    selected+=("$s")
done
log "series to build: ${selected[*]}"

candidates='[]'
for s in "${selected[@]}"; do
    for d in $DISTROS; do
        base=$(srpms "$s" "$d")
        listing=$(get "$base/" 2>/dev/null) || { log "$d: no source RPMs for series $s"; continue; }
        # The digit after dovecot- keeps dovecot-sieve out.
        nvr=$(printf '%s\n' "$listing" \
            | sed -n 's/.*href="dovecot-\([0-9][^"]*\)\.src\.rpm".*/\1/p' | sort -V | tail -1)
        [ -n "$nvr" ] || { log "$d: no dovecot source RPM at $base"; continue; }
        v=${nvr%-*}
        r=${nvr##*-}
        # Core and Sieve are built from one version-release, and the two do
        # not always appear together. The next run picks it up.
        if ! printf '%s\n' "$listing" | grep -qF "href=\"dovecot-sieve-$v-$r.src.rpm\""; then
            log "$d: dovecot $v-$r is up but dovecot-sieve-$v-$r is not yet"
            continue
        fi
        # gh-pages itself, not the site: the site sits behind a CDN and lags.
        names=$(gh api "repos/$GITHUB_REPOSITORY/contents/$d/$s/x86_64?ref=gh-pages" \
                  --jq '.[].name' 2>/dev/null || true)
        if printf '%s\n' "$names" | grep -qE "^dovecot-$v-$r(\.[^-]+)?\.x86_64\.rpm\$"; then
            log "$d: $v-$r already published"
            continue
        fi
        log "$d: BUILD $v-$r from $base"
        image=$(jq -r --arg d "$d" '.distros[$d].image' "$POLICY")
        candidates=$(printf '%s' "$candidates" | jq -c \
            --arg distro "$d" --arg image "$image" --arg version "$v" --arg release "$r" \
            --arg srpms "$base" --arg series "$s" \
            '. + [{distro: $distro, image: $image, version: $version, release: $release, srpms: $srpms, series: $series}]')
    done
done

printf '%s' "$candidates" | jq -c --argjson runners "$(jq -c .runners "$POLICY")" '[ .[] as $c
    | ($runners | to_entries[])
    | $c + {arch: .key, runner: .value} ]'
