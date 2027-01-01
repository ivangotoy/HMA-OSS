#!/usr/bin/env bash
# Upstream watch (.forgejo/workflows/upstream-watch.yml, weekly): while the upstream branch that
# module-ci.conf names has commits main does not contain, keep one open issue that lists them;
# once main contains them, close that issue. The issue also says what the merge needs: a trial merge
# (clean or the conflicted files), Gradle build, version or submodule files upstream changed, whether upstream
# still has the two lines module-ci.conf build() rewrites, and whether upstream's translators.json
# release asset differs from .forgejo/translators.json. Upstream comes in only through a reviewed
# merge in main, and module-release.yml stops before it builds while main lacks upstream commits.
# A body edit sends no notification, so when upstream has moved past the commit the open issue names,
# the run also adds one comment naming the new tip.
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
# the values module-ci.sh uses: the conf sourced as it sources it (quotes and comments read as bash reads
# them), in a child bash that sees no variable of this script
conf="$(bash -c 'UPSTREAM_URL="" UPSTREAM_BRANCH=""; . ./.forgejo/module-ci.conf >&2; printf "%s\n%s\n" "$UPSTREAM_URL" "$UPSTREAM_BRANCH"')"
UP_URL="$(sed -n 1p <<< "$conf")" UP_BRANCH="$(sed -n 2p <<< "$conf")"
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
# the same title is never touched); SEEN is the upstream commit its body names
ISSUE="" SEEN=""
for page in $(seq 1 20); do
    api GET "/issues?state=open&type=issues&limit=50&page=$page" > "$W/issues.json"
    out="$(python3 -I -c '
import json, re, sys
items = json.load(open(sys.argv[1]))
own = [i for i in items if (i.get("body") or "").startswith(sys.argv[2])]
m = re.search(r"is at `([0-9a-f]{40,64})`", own[0]["body"]) if own else None
print(len(items), own[0]["number"] if own else "-", m.group(1) if m else "-")' "$W/issues.json" "$MARK")"
    read -r count found seen <<< "$out"
    [ "$found" = - ] || { ISSUE="$found" SEEN="$seen"; break; }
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

# upstream text (commit subjects, file names) goes into the issue as CommonMark code spans: the forge
# renders no mention, issue reference, link or image inside one. The fence is longer than any backtick
# run in the text, and a space pads text that starts or ends with a backtick or a space. A carriage
# return, which git keeps in a subject, is a line end for the forge and would end the span
code() {
    set -- "${1//$'\r'/ }"
    local f='`' p="" edge='^[` ]|[` ]$'
    [ -n "$1" ] || return 0
    while [[ "$1" == *"$f"* ]]; do f+='`'; done
    [[ "$1" =~ $edge ]] && p=" "
    printf '%s%s%s%s%s' "$f" "$p" "$1" "$p" "$f"
}
# the lines of stdin as code spans, comma separated
spans() {
    local l s=""
    while IFS= read -r l; do [ -z "$l" ] || s="${s:+$s, }$(code "$l")"; done
    printf '%s' "$s"
}
git log -n 30 --format='%h %s' HEAD..FETCH_HEAD | while IFS= read -r l; do
    printf -- '- %s (%s)\n' "$(code "${l#* }")" "${l%% *}"
done > "$W/list"
[ "$N" -le 30 ] || echo "- ... and $((N - 30)) more" >> "$W/list"

# what the merge needs, read-only (nothing is committed, the work tree is not touched); a check that
# cannot run says so and the issue is written all the same
# trial merge: git merge-tree exits 0 when clean, 1 with conflicts (then the conflicted names follow
# the tree id); an output that does not start with a tree id is a failed check
merge_check() {
    local out rc=0
    out="$(git merge-tree --write-tree --name-only --no-messages HEAD FETCH_HEAD 2>/dev/null)" || rc=$?
    if ! [[ "$(sed -n 1p <<< "$out")" =~ ^[0-9a-f]{40,64}$ ]] || [ "$rc" -gt 1 ]; then
        echo "- Merge: check failed (git merge-tree exit $rc)."
    elif [ "$rc" = 0 ]; then
        echo "- Merge: merges cleanly."
    else
        echo "- Merge: conflicts in $(sed -n '2,$p' <<< "$out" | spans)."
    fi
}
# dependency and build files upstream changed since the merge base: gradle/verification-metadata.xml
# must be regenerated in the merge when a dependency is added or bumped. The submodules under external/
# count: settings.gradle.kts takes a version catalog from external/AndroidVMTools
deps_check() {
    local files
    files="$(git diff --name-only HEAD...FETCH_HEAD 2>/dev/null)" || { echo "- Dependencies: check failed."; return; }
    files="$({ grep -E '(^|/)[^/]*\.gradle\.kts$|^gradle/libs\.versions\.toml$|^gradle/wrapper/|^external/|^\.gitmodules$' <<< "$files" || :; } | spans)"
    if [ -n "$files" ]; then
        echo "- Dependencies: upstream changes $files: regenerate gradle/verification-metadata.xml in the merge if a dependency changed."
    else
        echo "- Dependencies: no Gradle build, version or submodule file changed."
    fi
}
# the two upstream lines module-ci.conf build() rewrites in the release workspace (it stops without
# them), read from upstream's own files (a conflicted merge tree can hold conflict markers)
targets_check() {
    local consts=app/src/main/java/icu/nullptr/hidemyapplist/data/AppConstants.kt
    local common=app/src/main/java/icu/nullptr/hidemyapplist/ui/util/Common.kt moved=""
    [ "$(git show "FETCH_HEAD:$consts" 2>/dev/null | grep -cF '"https://api.github.com/repos/frknkrc44/HMA-OSS/releases/latest"')" = 1 ] || moved="\`$consts\` (UPDATE_CHECK_URL)"
    [ "$(git show "FETCH_HEAD:$common" 2>/dev/null | grep -cxF "    name.split('-').last().length == 8")" = 1 ] || moved="${moved:+$moved, }\`$common\` (isTestBuild length clause)"
    if [ -n "$moved" ]; then
        echo "- Release build: upstream changed a line build() rewrites in $moved: update build() in .forgejo/module-ci.conf with the merge."
    else
        echo "- Release build: upstream keeps both lines build() rewrites."
    fi
}
# upstream's translators.json release asset against the reviewed copy (refreshed with each merge);
# a plain download: the forge's token header is never sent to it
translators_check() {
    local url="${UP_URL%.git}/releases/latest/download/translators.json"
    case "$UP_URL" in https://github.com/*) ;; *) echo "- Translators: no GitHub upstream, not checked."; return ;; esac
    if ! curl -fsSL --connect-timeout 30 --max-time 120 "$url" > "$W/translators.json" 2>/dev/null; then
        echo "- Translators: check failed (download of upstream's translators.json asset)."
    elif cmp -s "$W/translators.json" .forgejo/translators.json; then
        echo "- Translators: upstream's translators.json asset equals .forgejo/translators.json."
    else
        echo "- Translators: upstream's translators.json asset differs from .forgejo/translators.json: refresh it with the merge."
    fi
}
{ merge_check; deps_check; targets_check; translators_check; } > "$W/checks"
log "merge checks: $(tr '\n' ' ' < "$W/checks")"
python3 -I -c '
import json, sys
mark, title, url, branch, up, main, n, lst, checks, out = sys.argv[1:]
plural = "" if n == "1" else "s"
body = (f"{mark}\nUpstream `{url}` branch `{branch}` is at `{up}`: {n} commit{plural} "
        f"that main (`{main}`) does not contain.\n\n{open(lst).read()}\n"
        f"What the merge needs:\n{open(checks).read()}\n"
        "They come in only through a reviewed merge in main; until then module-release.yml stops before it builds.\n")
json.dump({"title": title, "body": body}, open(out, "w"))' \
    "$MARK" "$TITLE" "$UP_URL" "$UP_BRANCH" "$UP_SHA" "$MAIN_SHA" "$N" "$W/list" "$W/checks" "$W/req.json"
if [ -n "$ISSUE" ]; then
    # the comment goes first: the body names the upstream commit the issue has announced, so a comment that
    # fails leaves the old commit there and the next run comments again (a body update that fails after the
    # comment can repeat the comment, never lose it)
    if [ "$SEEN" != "$UP_SHA" ]; then
        python3 -I -c '
import json, sys
branch, up, n, out = sys.argv[1:]
plural = "" if n == "1" else "s"
json.dump({"body": f"Upstream `{branch}` moved to `{up}`: {n} commit{plural} that main does not contain. "
                   "The issue text above lists them and what the merge needs."}, open(out, "w"))' \
            "$UP_BRANCH" "$UP_SHA" "$N" "$W/comment.json"
        api POST "/issues/$ISSUE/comments" -H 'Content-Type: application/json' --data-binary "@$W/comment.json" > /dev/null
        log "commented on issue #$ISSUE: upstream moved to $UP_SHA"
    fi
    api PATCH "/issues/$ISSUE" -H 'Content-Type: application/json' --data-binary "@$W/req.json" > /dev/null
    log "updated issue #$ISSUE"
else
    ISSUE="$(api POST /issues -H 'Content-Type: application/json' --data-binary "@$W/req.json" |
        python3 -I -c 'import json,sys; print(json.load(sys.stdin)["number"])')"
    log "opened issue #$ISSUE"
fi
