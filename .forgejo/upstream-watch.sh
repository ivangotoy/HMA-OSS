#!/usr/bin/env bash
# Upstream watch (.forgejo/workflows/upstream-watch.yml, weekly): while the upstream branch that
# module-ci.conf names has commits main does not contain, keep one open issue that lists them;
# once main contains them, close that issue. Upstream comes in only through a reviewed merge in main,
# and module-release.yml stops before it builds while main lacks upstream commits.
# This script only reads git and writes that one issue: it never merges, commits or pushes.
#
#   upstream-watch.sh <clone of main>
# Environment: SERVER_URL, REPOSITORY, FORGEJO_TOKEN (the job's automatic token, never in argv).
set -euo pipefail
log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
SRC="${1:?usage: upstream-watch.sh <clone of main>}"
: "${SERVER_URL:?}" "${REPOSITORY:?}"
[ -n "${FORGEJO_TOKEN:-}" ] || die "FORGEJO_TOKEN (the job's automatic token) is not set"
# the token stays a shell variable: no child (git, python3, curl) gets it in its environment, curl reads
# it from the header file below (GITHUB_TOKEN, the same token, loses its export too)
for v in $(compgen -e); do case "$v" in *TOKEN*) export -n "$v" ;; esac; done
cd "$SRC"
UP_URL="$(sed -n 's/^UPSTREAM_URL=//p' .forgejo/module-ci.conf)"
UP_BRANCH="$(sed -n 's/^UPSTREAM_BRANCH=//p' .forgejo/module-ci.conf)"
[ -n "$UP_URL" ] && [ -n "$UP_BRANCH" ] || { log "no upstream in module-ci.conf: nothing to watch"; exit 0; }
git fetch -q "$UP_URL" "refs/heads/$UP_BRANCH"
UP_SHA="$(git rev-parse FETCH_HEAD)" MAIN_SHA="$(git rev-parse HEAD)"
N="$(git rev-list --count HEAD..FETCH_HEAD)"
log "upstream $UP_BRANCH $UP_SHA: $N commits main $MAIN_SHA does not contain"

W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
(umask 077; printf 'Authorization: token %s\n' "$FORGEJO_TOKEN" > "$W/auth")
API="$SERVER_URL/api/v1/repos/$REPOSITORY"
api() {
    local m="$1" p="$2"; shift 2
    curl -sS --connect-timeout 30 --max-time 120 --fail-with-body -X "$m" -H "@$W/auth" "$@" "$API$p"
}
MARK='<!-- upstream-watch -->'
TITLE="Upstream $UP_BRANCH has commits main does not contain"

# the open issue this script keeps: its body starts with the marker (an issue a person opened under
# the same title is never touched)
ISSUE=""
for page in $(seq 1 20); do
    api GET "/issues?state=open&type=issues&limit=50&page=$page" > "$W/issues.json"
    out="$(python3 -I -c '
import json, sys
items = json.load(open(sys.argv[1]))
own = [str(i["number"]) for i in items if (i.get("body") or "").startswith(sys.argv[2])]
print(len(items), own[0] if own else "-")' "$W/issues.json" "$MARK")"
    read -r count found <<< "$out"
    [ "$found" = - ] || { ISSUE="$found"; break; }
    [ "$count" -gt 0 ] || break
done

if [ "$N" = 0 ]; then
    if [ -n "$ISSUE" ]; then
        printf '{"state":"closed"}' > "$W/req.json"
        api PATCH "/issues/$ISSUE" -H 'Content-Type: application/json' --data-binary "@$W/req.json" > /dev/null
        log "main contains upstream $UP_BRANCH: closed issue #$ISSUE"
    else
        log "main contains upstream $UP_BRANCH: no issue to open"
    fi
    exit 0
fi

git log -n 30 --format='- %s (%h)' HEAD..FETCH_HEAD > "$W/list"
[ "$N" -le 30 ] || echo "- ... and $((N - 30)) more" >> "$W/list"
python3 -I -c '
import json, sys
mark, title, url, branch, up, main, n, lst, out = sys.argv[1:]
plural = "" if n == "1" else "s"
body = (f"{mark}\nUpstream `{url}` branch `{branch}` is at `{up}`: {n} commit{plural} "
        f"that main (`{main}`) does not contain.\n\n{open(lst).read()}\n"
        "They come in only through a reviewed merge in main; until then module-release.yml stops before it builds.\n")
json.dump({"title": title, "body": body}, open(out, "w"))' \
    "$MARK" "$TITLE" "$UP_URL" "$UP_BRANCH" "$UP_SHA" "$MAIN_SHA" "$N" "$W/list" "$W/req.json"
if [ -n "$ISSUE" ]; then
    api PATCH "/issues/$ISSUE" -H 'Content-Type: application/json' --data-binary "@$W/req.json" > /dev/null
    log "updated issue #$ISSUE"
else
    ISSUE="$(api POST /issues -H 'Content-Type: application/json' --data-binary "@$W/req.json" |
        python3 -I -c 'import json,sys; print(json.load(sys.stdin)["number"])')"
    log "opened issue #$ISSUE"
fi
