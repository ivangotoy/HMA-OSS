#!/usr/bin/env bash
# KernelSU module release pipeline. This repo keeps its own copy: it is not kept in sync with other module repos.
#
#   module-ci.sh build <workdir>    no forge token: check that upstream is already merged,
#                                   build the dispatched commit as it is
#                                   (the build runs as an unprivileged user)
#   module-ci.sh release <workdir>  forge token: version + updateJson into the zip,
#                                   draft -> upload -> download back and verify ->
#                                   publish -> commit update.json
# Upstream code comes in only through a reviewed merge in main: the build stops while the
# upstream branch has commits the dispatched commit does not contain, and never merges.
# The release step runs this script and the config as fetched from the dispatched
# commit, never the copies in the build workspace. A failure before publish
# deletes the draft once the forge confirms it is still one (a lost reply to the
# draft request is logged instead).
#
# Per-repo settings: .forgejo/module-ci.conf (sourced shell)
#   UPSTREAM_URL, UPSTREAM_BRANCH   upstream that main must already contain ("" = none)
#   ZIP_PREFIX                      release zip name prefix
#   VERSION_CODE_FLOOR              lowest versionCode allowed to release
#   VERSION_CODE_OFFSET             added to the built versionCode (default 0)
#   UPDATE_JSON_PATH                update.json path in main (default .forgejo/update.json)
#   CHANGELOG_FROM_GIT              1 = the changelog lists the first-parent commit subjects of main since
#                                   the previous release tag (without the update.json commits; commits
#                                   that change only .forgejo/ except translators.json, */src/test/, *.md
#                                   or .github/ are counted in one line; a merge lists the commits it
#                                   brings in under its line, at most 30): release asset changelog.md,
#                                   update.json changelog (each commit a link to its page), end of the
#                                   release body (bare short hashes)
#   build()                         runs in the tree, leaves the module zip at "$OUT/module.zip"
#   release_files()                 optional, release step: writes extra fork-only files for the
#                                   update.json commit (in-app update feeds) and lists them in
#                                   RELEASE_FILES; sees VERSION VC TAG ZIP_NAME ZIP_URL ZIP_SHA ZIP_SIZE
#                                   BUILT_VERSION SRC_SHA BODY CHANGELOG_URL UPDATE_URL CHANGES_HEAD CHANGES
#                                   CHANGES_BODY
# Removed, no longer read: SYNC_ROOT_PROP (module.prop in main synced to the release), CHANGELOG_PATH
# (changelog file in the tree; CHANGELOG_FROM_GIT replaces it) and prebuilt() (an upstream release zip
# instead of the upstream check and build()). A conf that still sets them gets build() and the upstream check.
set -euo pipefail
# git has no timeout of its own: a fetch/clone/push whose server stops sending fails after
# 60 s below 1 KiB/s instead of holding the runner until the job timeout (values set by the
# caller are kept)
export GIT_HTTP_LOW_SPEED_LIMIT="${GIT_HTTP_LOW_SPEED_LIMIT:-1024}" GIT_HTTP_LOW_SPEED_TIME="${GIT_HTTP_LOW_SPEED_TIME:-60}"

# bash hands environment entries whose names are no shell identifier (X-TOKEN=...) to every child
# and cannot unset them: release mode starts once more with those entries removed (names only, never
# values, in argv); MCI_ENV_CLEAN stops a second round
if [ "${1:-}" = release ] && [ -z "${MCI_ENV_CLEAN:-}" ]; then
    MCI_UNSET=()
    while IFS= read -r -d '' e; do
        [[ "${e%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || MCI_UNSET+=("--unset=${e%%=*}")
    done < "/proc/$$/environ"
    [ "${#MCI_UNSET[@]}" -eq 0 ] || exec env "${MCI_UNSET[@]}" MCI_ENV_CLEAN=1 "$BASH" "$0" "$@"
fi
MODE="${1:?mode}"; WORK="$(cd "${2:?workdir}" && pwd)"
: "${SERVER_URL:?}" "${REPOSITORY:?}" "${BASE_SHA:?}"
BUILD_UID=1000
OUT="$WORK/.ci-out"
export GIT_AUTHOR_NAME="Ivan Angelov" GIT_AUTHOR_EMAIL="ivangotoy@gmail.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# first value of a key; the reader takes all its input (head -n1 would leave sed to die of SIGPIPE
# under pipefail on a key with many lines: status 141, no error line)
prop_get() { sed -n "s/^$1=//p" "$2" | sed -n 1p | tr -d '\r'; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
jget() { python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."): d=d[int(k)] if k.isdigit() else d[k]
print(d)' "$1"; }
pack_paths() { (cd "$WORK" && zip -qr9 -X "$OUT/module.zip" "$@" -x '*/.gitkeep'); }
load_conf() {
    UPSTREAM_URL="" UPSTREAM_BRANCH="" ZIP_PREFIX="${REPOSITORY#*/}" VERSION_CODE_FLOOR=0 VERSION_CODE_OFFSET=0
    UPDATE_JSON_PATH=".forgejo/update.json" CHANGELOG_FROM_GIT=""
    # the hooks come from the conf only, never from functions the caller exported
    unset -f build release_files
    . "$1"
}

if [ "$MODE" = build-user ]; then
    # unprivileged part of the build step
    cd "$WORK"; load_conf .forgejo/module-ci.conf
    build
    exit 0
fi

if [ "$MODE" = build ]; then
    cd "$WORK"
    rm -rf "$OUT"; mkdir -p "$OUT"
    git checkout -q -B main "$BASE_SHA"
    # the config of the commit being built, not of whatever the caller had checked out
    load_conf .forgejo/module-ci.conf
    printf '.ci-out/\n.ci-home/\n' >> .git/info/exclude
    SRC_SHA="$BASE_SHA" UP_SHA="" DESC=""
    # unreviewed upstream code never reaches a release: no merge here, the build stops instead
    if [ -n "$UPSTREAM_URL" ]; then
        log "checking $UPSTREAM_URL $UPSTREAM_BRANCH"
        # the branch by its full name: git takes a tag of the same name first for a short one
        git fetch -q "$UPSTREAM_URL" "refs/heads/$UPSTREAM_BRANCH"
        UP_SHA="$(git rev-parse FETCH_HEAD)"
        UP_NAME="${UPSTREAM_URL#https://github.com/}"; UP_NAME="${UP_NAME%.git}"
        git merge-base --is-ancestor "$UP_SHA" HEAD \
            || die "upstream $UP_NAME $UPSTREAM_BRANCH has new commits (${UP_SHA:0:12}) that $BASE_SHA does not contain: merge and review them in main first"
        log "upstream $UP_SHA already merged"
        DESC="$UP_NAME@$UPSTREAM_BRANCH ${UP_SHA:0:12}"
    fi
    printf '%s\n%s\n' "$SRC_SHA" "$UP_SHA" > "$OUT/src"
    mkdir -p "$WORK/.ci-home"
    chown -R "$BUILD_UID:$BUILD_UID" "$WORK" "$OUT"
    # The runner makes its command files with mode 0666 and gives the next step, which has the release
    # token, the variables and PATH entries they hold: they are closed to the build user, and after his
    # end must be what they were. FORGEJO_* names the same files (forgejo-runner 13.3.0,
    # act/runner/step.go).
    CMD_FILES=() CMD_STATE=""
    cmd_state() { stat -c '%n %d:%i %f %u:%g' -- "${CMD_FILES[@]}" && sha256sum -- "${CMD_FILES[@]}"; }
    for v in GITHUB_ENV GITHUB_PATH GITHUB_OUTPUT GITHUB_STATE GITHUB_STEP_SUMMARY; do
        f="${!v:-}"
        if [ -z "$f" ]; then
            case "$v:${GITHUB_ACTIONS:-}:${FORGEJO_ACTIONS:-}:" in
                GITHUB_ENV:*true:*|GITHUB_PATH:*true:*) die "the runner names no $v: its command files cannot be closed to the build user" ;;
            esac
            continue
        fi
        [ -f "$f" ] && [ ! -L "$f" ] && [ -O "$f" ] || die "$v: $f is not a regular file of this user"
        d="$(dirname -- "$f")"
        [ -O "$d" ] && [ $((0$(stat -L -c %a -- "$d") & 022)) = 0 ] || die "$v: others can write in the folder of $f"
        chmod 0600 -- "$f"
        CMD_FILES+=("$f")
    done
    [ "${#CMD_FILES[@]}" = 0 ] || CMD_STATE="$(cmd_state)"
    log "building $SRC_SHA as uid $BUILD_UID"
    build_rc=0
    # The build user gets exactly the variables below. The signing secrets go by environment only,
    # never as argv (an `env -i NAME=value` argv is readable in /proc by other local users): take
    # the export off every other variable (not unset: the caller may export a name this script uses,
    # such as WORK, OUT or BUILD_UID), export these with the builtin, and let env(1) drop by name
    # whatever bash cannot un-export (names that are not identifiers, exported functions).
    (   keep=" PATH JAVA_HOME JAVA_HOME_21 JAVA_HOME_26 SIGN_KEYSTORE_B64 SIGN_KEY_ALIAS SIGN_STORE_PASSWORD SIGN_KEY_PASSWORD SERVER_URL REPOSITORY BASE_SHA GIT_HTTP_LOW_SPEED_LIMIT GIT_HTTP_LOW_SPEED_TIME "
        drop=()
        for v in $(compgen -e); do
            case "$keep" in *" $v "*) ;; *) export -n "$v" 2>/dev/null || drop+=(-u "$v") ;; esac
        done
        while IFS= read -r -d '' e; do
            [[ "${e%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || drop+=(-u "${e%%=*}")
        done < "/proc/$BASHPID/environ"
        export PATH GIT_HTTP_LOW_SPEED_LIMIT GIT_HTTP_LOW_SPEED_TIME HOME="$WORK/.ci-home" LANG=C.UTF-8 GRADLE_USER_HOME="$WORK/.ci-home/gradle" \
            JAVA_HOME="${JAVA_HOME:-}" JAVA_HOME_21="${JAVA_HOME_21:-}" JAVA_HOME_26="${JAVA_HOME_26:-}" \
            ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk \
            SIGN_KEYSTORE_B64="${SIGN_KEYSTORE_B64:-}" SIGN_KEY_ALIAS="${SIGN_KEY_ALIAS:-}" \
            SIGN_STORE_PASSWORD="${SIGN_STORE_PASSWORD:-}" SIGN_KEY_PASSWORD="${SIGN_KEY_PASSWORD:-}" \
            SERVER_URL="$SERVER_URL" REPOSITORY="$REPOSITORY" BASE_SHA="$BASE_SHA" OUT="$OUT"
        exec env ${drop[@]+"${drop[@]}"} setpriv --reuid="$BUILD_UID" --regid="$BUILD_UID" --clear-groups \
            bash "$WORK/.forgejo/module-ci.sh" build-user "$WORK"
    ) || build_rc=$?
    # nothing the build user started outlives the build, whether it failed or not
    # With the "--": the kill of procps-ng 4.0.4 (Ubuntu) refuses "-9 -1". A failure stops the step below.
    # The kill runs as the build user, whose code can read its environment: it gets none of this step's
    # (the forge's automatic token is in it)
    kill_rc=0
    env -i PATH="$PATH" setpriv --reuid="$BUILD_UID" --regid="$BUILD_UID" --clear-groups kill -9 -- -1 || kill_rc=$?
    [ "$build_rc" = 0 ] || die "build failed"
    [ "$kill_rc" = 0 ] || die "cannot end the processes of the build user (exit $kill_rc): the next step would run beside them"
    [ -z "$CMD_STATE" ] || [ "$(cmd_state 2>&1)" = "$CMD_STATE" ] || die "the runner's command files were changed during the build"
    # OUT belonged to the build user until the kill above: a link left in it (symbolic, or a hard
    # link: a second name of a file elsewhere) would turn the write below into root's write of any
    # file. Only a real directory and, for each name, nothing or a regular
    # file with a single link are used.
    [ -d "$OUT" ] && [ ! -L "$OUT" ] || die "$OUT is not a directory"
    for f in module.zip desc; do
        [ ! -L "$OUT/$f" ] && { [ ! -e "$OUT/$f" ] || { [ -f "$OUT/$f" ] && [ "$(stat -c %h -- "$OUT/$f")" = 1 ]; }; } \
            || die "$OUT/$f is not a regular file with a single link"
    done
    [ -f "$OUT/module.zip" ] || die "build left no $OUT/module.zip"
    printf '%s\n' "$DESC" > "$OUT/desc"
    log "build done"
    exit 0
fi

[ "$MODE" = release ] || die "unknown mode $MODE"
: "${RELEASE_TOKEN:?}" "${RUN_NUMBER:?}"
# the token stays a shell variable: no child process (curl, git, python3, unzip) gets it in its
# environment
# nor does the forge's automatic token (FORGEJO_TOKEN, GITHUB_TOKEN, in every step's environment),
# which is not used here at all: every *TOKEN* variable loses its export
for v in $(compgen -e); do case "$v" in *TOKEN*) export -n "$v" ;; esac; done
API="$SERVER_URL/api/v1/repos/$REPOSITORY"
# The token never goes into argv: curl reads the header from a 0600 file that is removed
# on exit, git gets it through GIT_CONFIG_* environment variables
AUTH_DIR="$(mktemp -d)"
trap 'rm -rf "$AUTH_DIR"' EXIT
AUTH_H="$AUTH_DIR/header"
(umask 077; printf 'Authorization: token %s\n' "$RELEASE_TOKEN" > "$AUTH_H")
auth() { printf 'Authorization: token %s' "$RELEASE_TOKEN"; }
# Only reads are retried: a retried POST/PATCH/DELETE can repeat a change the forge made
api() {
    local m="$1" p="$2" r=""; shift 2
    case "$m" in GET|HEAD) r="--retry 3" ;; esac
    curl -sS --connect-timeout 30 --max-time 600 --fail-with-body $r -X "$m" -H "@$AUTH_H" "$@" "$API$p"
}
http_code() { curl -sS --connect-timeout 30 --max-time 600 -o /dev/null -w '%{http_code}' -H "@$AUTH_H" "$API$1"; }
git_auth() {
    (n="${GIT_CONFIG_COUNT:-0}"
     export GIT_CONFIG_COUNT=$((n + 1)) "GIT_CONFIG_KEY_$n=http.extraHeader" "GIT_CONFIG_VALUE_$n=$(auth)"
     git "$@")
}

REL="$(pwd)/rel"
rm -rf "$REL"; mkdir -p "$REL"
git_auth clone -q --branch main "$SERVER_URL/$REPOSITORY.git" "$REL/repo"
cd "$REL/repo"
git cat-file -e "$BASE_SHA^{commit}" && git merge-base --is-ancestor "$BASE_SHA" HEAD || die "base $BASE_SHA not in main"
git show "$BASE_SHA:.forgejo/module-ci.conf" > "$REL/module-ci.conf"
load_conf "$REL/module-ci.conf"

# build results are data owned by the build user: regular files only, checked before use
regular() { [ -f "$1" ] && [ ! -L "$1" ] || die "$1 is not a regular file"; }
regular "$OUT/src"; regular "$OUT/desc"; regular "$OUT/module.zip"
# a file that ends early is judged by the checks below (read returns 1 at its end, a silent exit here)
{ read -r SRC_SHA || :; read -r UP_SHA || :; } < "$OUT/src"
# sed reads to the end: a reader that exits after the first line (head -n1) can kill the writer with
# SIGPIPE, and pipefail would stop the release on it
DESC="$(head -c 200 "$OUT/desc" | sed -n 1p | tr -cd '[:print:]')"
[[ "$SRC_SHA" =~ ^[0-9a-f]{40}$ ]] || die "bad source sha"
# the build never merges: only the dispatched commit itself is released
[ "$SRC_SHA" = "$BASE_SHA" ] || die "built $SRC_SHA is not the dispatched commit $BASE_SHA"
cp "$OUT/module.zip" "$REL/module.zip"

# version and updateJson inside the zip
unzip -p "$REL/module.zip" module.prop > "$REL/built.prop" || die "zip has no module.prop at its root"
BUILT_VERSION="$(prop_get version "$REL/built.prop")"
BUILT_VC="$(prop_get versionCode "$REL/built.prop")"
case "$BUILT_VC" in ''|*[!0-9]*) die "built versionCode '$BUILT_VC' is not a number" ;; esac
VERSION="$(printf '%s' "$BUILT_VERSION" | sed -E 's/-(fork|ci)[0-9]+$//')-ci$RUN_NUMBER"
VC=$((BUILT_VC + VERSION_CODE_OFFSET))
[ "$VC" -ge "$VERSION_CODE_FLOOR" ] || die "versionCode $VC is below the floor $VERSION_CODE_FLOOR"
TAG="$(printf '%s' "$VERSION" | sed -E 's/[^A-Za-z0-9._-]+/-/g; s/-+/-/g; s/^-//; s/-$//')"
case "$TAG" in v*) ;; *) TAG="v$TAG" ;; esac
ZIP_NAME="$ZIP_PREFIX-$TAG.zip"
UPDATE_URL="$SERVER_URL/$REPOSITORY/raw/branch/main/$UPDATE_JSON_PATH"
ZIP_URL="$SERVER_URL/$REPOSITORY/releases/download/$TAG/$ZIP_NAME"
CHANGELOG_URL=""
# changes since the previous release of this pipeline (its tags end in -ci<run number>; upstream's tags do
# not): never empty, an empty changelog makes root managers refuse the update. A commit that changes only
# paths that never reach the zip or the APK (CI, tests, docs) is counted in one line instead of listed.
unshipped_only() {
    local files f
    files="$(git diff-tree --no-commit-id --name-only -r "$1^1" "$1")" || die "cannot list the files of $1"
    [ -n "$files" ] || return 1
    while IFS= read -r f; do
        case "$f" in
            .forgejo/translators.json) return 1 ;;
            .forgejo/*|*/src/test/*|*.md|.github/*) ;;
            *) return 1 ;;
        esac
    done <<< "$files"
}
# Three lists of the same lines. CHANGES (release_files: plain text) ends each commit line in its bare
# short hash. The other two are markdown, where the subjects, upstream's too, stand as code spans: no
# link, image or mention in one is live. CHANGES_BODY (release body) ends in the bare short hash as well,
# CHANGES_MD (changelog.md) in a link to the commit page
CHANGES_HEAD="" CHANGES="" CHANGES_BODY="" CHANGES_MD=""
# text as a CommonMark code span, as in upstream-watch.sh: the fence is longer than any backtick run in
# the text, and a space pads text that starts or ends with a backtick or a space
code() {
    local f='`' p="" edge='^[` ]|[` ]$'
    [ -n "$1" ] || return 0
    while [[ "$1" == *"$f"* ]]; do f+='`'; done
    if [[ "$1" =~ $edge ]]; then p=" "; fi
    printf '%s%s%s%s%s' "$f" "$p" "$1" "$p" "$f"
}
add_line() { # <line> [line of the release body] [line of changelog.md]
    CHANGES="${CHANGES:+$CHANGES$'\n'}$1"
    CHANGES_BODY="${CHANGES_BODY:+$CHANGES_BODY$'\n'}${2:-$1}"
    CHANGES_MD="${CHANGES_MD:+$CHANGES_MD$'\n'}${3:-$1}"
}
# add_commits <line prefix> <git log arguments>: a subject line for each commit, to all lists. A carriage
# return, which git keeps in a subject, is a line end for the forge and would end the code span
add_commits() {
    local log h H s
    log="$(git log --format='%h %H %s' "${@:2}")"
    while read -r h H s; do
        s="${s//$'\r'/ }"
        add_line "$1$s ($h)" "$1$(code "$s") ($h)" "$1$(code "$s") ([$h]($SERVER_URL/$REPOSITORY/commit/$H))"
    done <<< "$log"
}
if [ -n "$CHANGELOG_FROM_GIT" ]; then
    PREV_TAG="$(git describe --tags --abbrev=0 --match 'v*-ci[0-9]*' "$SRC_SHA" 2>/dev/null || true)"
    if [ -n "$PREV_TAG" ]; then
        HIDDEN=0 COMMITS="$(git rev-list --first-parent "$PREV_TAG..$SRC_SHA")"
        for c in $COMMITS; do
            s="$(git log -1 --format='%s' "$c")"
            case "$s" in "update.json: "*) continue ;; esac
            if unshipped_only "$c"; then HIDDEN=$((HIDDEN + 1)); continue; fi
            add_commits '- ' -1 "$c"
            # a merge (an upstream sync) lists the commits it brings in under its line, at most 30
            if git rev-parse -q --verify "$c^2" >/dev/null; then
                N="$(git rev-list --count "$c^1..$c^2")"
                [ "$N" = 0 ] || add_commits '  - ' -n 30 "$c^1..$c^2"
                [ "$N" -le 30 ] || add_line "  - ... and $((N - 30)) more"
            fi
        done
        CHANGES_HEAD="Changes since $PREV_TAG:"
        [ -n "$CHANGES" ] || add_line "- no source changes (rebuild)"
        case "$HIDDEN" in
            0) ;;
            1) add_line "- 1 commit to CI, tests or docs not listed" ;;
            *) add_line "- $HIDDEN commits to CI, tests or docs not listed" ;;
        esac
    else
        CHANGES_HEAD="Changes:"; add_line "- first release from this repository"
    fi
    printf '# %s %s\n\n%s\n\n%s\n' "$ZIP_PREFIX" "$VERSION" "$CHANGES_HEAD" "$CHANGES_MD" > "$REL/changelog.md"
    CHANGELOG_URL="$SERVER_URL/$REPOSITORY/releases/download/$TAG/changelog.md"
fi
log "version $VERSION versionCode $VC tag $TAG"

python3 -I - "$REL/module.zip" "$REL/$ZIP_NAME" "$VERSION" "$VC" "$UPDATE_URL" <<'PY'
import hashlib, sys, zipfile
src, dst, version, vc, url = sys.argv[1:]
zin = zipfile.ZipFile(src)
lines, seen = [], set()
for line in zin.read("module.prop").decode().splitlines():
    k = line.split("=", 1)[0]
    if k in ("version", "versionCode", "updateJson"):
        if k in seen:
            continue
        seen.add(k)
        line = f"{k}=" + {"version": version, "versionCode": vc, "updateJson": url}[k]
    lines.append(line)
for k, v in (("version", version), ("versionCode", vc), ("updateJson", url)):
    if k not in seen:
        lines.append(f"{k}={v}")
prop = ("\n".join(lines) + "\n").encode()
# install-time checks that pin module.prop (module.prop.sha256, verify scripts listing
# its sha256) are updated by replacing the old hash wherever an entry holds it
old_h = hashlib.sha256(zin.read("module.prop")).hexdigest().encode()
new_h = hashlib.sha256(prop).hexdigest().encode()
with zipfile.ZipFile(dst, "w") as zout:
    for info in zin.infolist():
        data = zin.read(info)
        if info.filename == "module.prop":
            data = prop
        elif old_h in data:
            data = data.replace(old_h, new_h)
            print(f"==> module.prop hash updated in {info.filename}", file=sys.stderr)
        zi = zipfile.ZipInfo(info.filename, info.date_time)
        zi.compress_type, zi.external_attr, zi.create_system = info.compress_type, info.external_attr, info.create_system
        zout.writestr(zi, data, compresslevel=9 if info.compress_type == zipfile.ZIP_DEFLATED else None)
# every <file>.sha256 entry must hold the hash of <file>
z = zipfile.ZipFile(dst)
names = set(z.namelist())
for n in names:
    if n != "module.prop" and old_h != new_h and old_h in z.read(n):
        sys.exit(f"{n} still holds the old module.prop hash")
for n in names:
    if n.endswith(".sha256") and n[:-7] in names:
        want = z.read(n).decode().split()[0].strip()
        got = hashlib.sha256(z.read(n[:-7])).hexdigest()
        if want != got:
            sys.exit(f"sidecar {n} does not match {n[:-7]}")
PY
ZIP="$REL/$ZIP_NAME"
unzip -tq "$ZIP" >/dev/null || die "zip test failed"
[ "$(unzip -p "$ZIP" module.prop | prop_get updateJson /dev/stdin)" = "$UPDATE_URL" ] || die "updateJson not set"
ZIP_SHA="$(sha "$ZIP")"
log "zip $ZIP_NAME sha256 $ZIP_SHA"

RELEASE_ID="" PUBLISHED=0 DRAFT_REQUESTED=0
cleanup() {
    rc=$?
    if [ "$rc" -ne 0 ] && [ -z "$RELEASE_ID" ] && [ "$DRAFT_REQUESTED" = 1 ]; then
        # a rejected request, or one the forge applied with its reply lost: no id to delete by
        log "failure: the draft request for $TAG failed or its reply was lost; the forge may hold that draft: check it by hand"
    fi
    if [ "$rc" -ne 0 ] && [ -n "$RELEASE_ID" ] && [ "$PUBLISHED" != 1 ]; then
        # a publish PATCH whose reply was lost may still have been applied: delete only a confirmed draft
        draft="$(api GET "/releases/$RELEASE_ID" | jget draft || true)"
        if [ "$draft" = True ]; then
            log "failure before publish: deleting draft release $RELEASE_ID"
            api DELETE "/releases/$RELEASE_ID" >/dev/null || true
        else
            log "failure: release $RELEASE_ID not deleted (draft state '${draft:-unreadable}'): check it by hand"
        fi
    fi
    rm -rf "$AUTH_DIR"
    exit "$rc"
}
trap cleanup EXIT

# draft release, upload, download back, verify
[ "$(http_code "/releases/tags/$TAG")" = 404 ] || die "release $TAG exists (or the check failed)"
[ "$(http_code "/tags/$TAG")" = 404 ] || die "tag $TAG exists (or the check failed)"
BODY="$(printf 'Built by module-release #%s from %s (%s).\nversionCode %s\nsha256 %s  %s\nupdateJson %s' \
    "$RUN_NUMBER" "${SRC_SHA:0:12}" "${DESC:-fork main}" "$VC" "$ZIP_SHA" "$ZIP_NAME" "$UPDATE_URL")"
[ -z "$CHANGES" ] || BODY="$BODY"$'\n\n'"$CHANGES_HEAD"$'\n'"$CHANGES_BODY"
REQ="$(python3 -I -c 'import json,sys;print(json.dumps({"tag_name":sys.argv[1],"target_commitish":"main","name":sys.argv[2],"body":sys.argv[3],"draft":True}))' "$TAG" "$ZIP_PREFIX $VERSION" "$BODY")"
DRAFT_REQUESTED=1
RELEASE_ID="$(api POST /releases -H 'Content-Type: application/json' -d "$REQ" | jget id)"
log "draft release $RELEASE_ID, uploading $ZIP_NAME"
ASSET_ID="$(api POST "/releases/$RELEASE_ID/assets?name=$ZIP_NAME" -F "attachment=@$ZIP" | jget id)"
ASSET_URL="$(api GET "/releases/$RELEASE_ID/assets/$ASSET_ID" | jget browser_download_url)"
log "downloading back $ASSET_URL"
curl -sSL --connect-timeout 30 --max-time 600 --fail-with-body -H "@$AUTH_H" -o "$REL/back.zip" "$ASSET_URL"
[ "$(sha "$REL/back.zip")" = "$ZIP_SHA" ] || die "downloaded asset sha256 differs"
unzip -tq "$REL/back.zip" >/dev/null || die "downloaded asset fails zip test"
if [ -n "$CHANGELOG_FROM_GIT" ]; then
    CL_ID="$(api POST "/releases/$RELEASE_ID/assets?name=changelog.md" -F "attachment=@$REL/changelog.md" | jget id)"
    CL_ASSET_URL="$(api GET "/releases/$RELEASE_ID/assets/$CL_ID" | jget browser_download_url)"
    curl -sSL --connect-timeout 30 --max-time 600 --fail-with-body -H "@$AUTH_H" -o "$REL/back-changelog.md" "$CL_ASSET_URL"
    cmp -s "$REL/changelog.md" "$REL/back-changelog.md" || die "downloaded changelog differs"
fi

# publish at the built commit
REQ="$(python3 -I -c 'import json,sys;print(json.dumps({"draft":False,"target_commitish":sys.argv[1]}))' "$SRC_SHA")"
api PATCH "/releases/$RELEASE_ID" -H 'Content-Type: application/json' -d "$REQ" >/dev/null
PUBLISHED=1
TAG_SHA="$(api GET "/tags/$TAG" | jget commit.sha)"
[ "$TAG_SHA" = "$SRC_SHA" ] || die "published tag $TAG points at $TAG_SHA, expected $SRC_SHA"
for i in 1 2 3 4 5; do curl -fsSL --connect-timeout 30 --max-time 600 -o "$REL/anon.zip" "$ZIP_URL" && break; sleep 5; done
[ "$(sha "$REL/anon.zip")" = "$ZIP_SHA" ] || die "anonymous download of $ZIP_URL differs"
if [ -n "$CHANGELOG_FROM_GIT" ]; then
    for i in 1 2 3 4 5; do curl -fsSL --connect-timeout 30 --max-time 600 -o "$REL/anon-changelog.md" "$CHANGELOG_URL" && break; sleep 5; done
    cmp -s "$REL/changelog.md" "$REL/anon-changelog.md" || die "anonymous download of $CHANGELOG_URL differs"
fi
log "published $TAG"
# update.json in main, written on the main just fetched. A commit that
# lands on main between that fetch and the push gets the push rejected: fetch, write and commit again on
# the new tip, a bounded number of times, so a published release does not leave the feed on the old version
feed_commit() {
    git checkout -q -B main FETCH_HEAD
    mkdir -p "$(dirname "$UPDATE_JSON_PATH")"
    python3 -I - "$UPDATE_JSON_PATH" "$VERSION" "$VC" "$ZIP_URL" "$CHANGELOG_URL" <<'PY'
import json, sys
path, version, vc, zip_url, changelog = sys.argv[1:]
with open(path, "w") as f:
    f.write(json.dumps({"version": version, "versionCode": int(vc), "zipUrl": zip_url, "changelog": changelog}, indent=2) + "\n")
PY
    git add -- "$UPDATE_JSON_PATH"
    if declare -F release_files >/dev/null; then
        RELEASE_FILES="" ZIP_SIZE="$(stat -c %s "$ZIP")"
        release_files
        for f in $RELEASE_FILES; do git add -- "$f"; done
    fi
    # nothing staged: main already holds this feed (a push the forge applied while its reply was lost)
    FEED_NEW=0
    git diff --cached --quiet && return
    FEED_NEW=1
    git commit -q -m "update.json: $VERSION (versionCode $VC)"
}
FEED_TRIES=5 try=1
while :; do
    git_auth fetch -q origin main
    feed_commit
    [ "$FEED_NEW" = 1 ] || { log "main already holds update.json for $VERSION: nothing to push"; break; }
    git_auth push -q origin HEAD:refs/heads/main && break
    [ "$try" -lt "$FEED_TRIES" ] || die "push of update.json failed $FEED_TRIES times (main kept moving, or the push is refused): $TAG is published, $UPDATE_JSON_PATH in main is not updated"
    log "push of update.json rejected (try $try of $FEED_TRIES): fetching main again"
    sleep $((try * 5)); try=$((try + 1))
done
got=""
for i in 1 2 3 4 5; do
    got="$(curl -fsS --connect-timeout 30 --max-time 600 "$UPDATE_URL" | jget versionCode || true)"
    [ "$got" = "$VC" ] && break; sleep 5
done
[ "$got" = "$VC" ] || die "$UPDATE_URL answers versionCode '$got', expected $VC"
log "done: $UPDATE_URL -> $TAG"
