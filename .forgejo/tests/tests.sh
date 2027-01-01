#!/usr/bin/env bash
# Stub tests, started by run.sh. $1 = repo root whose files are tested.
set -u
ROOT="$1"
CONF="$ROOT/.forgejo/module-ci.conf"
SCRATCH="$(mktemp -d)"
[ -n "${KEEP:-}" ] || trap 'rm -rf "$SCRATCH"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "PASS $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else no "$name"; fi; }

UPSTREAM_LINE='    const val UPDATE_CHECK_URL = "https://api.github.com/repos/frknkrc44/HMA-OSS/releases/latest"'
CONSTS=app/src/main/java/icu/nullptr/hidemyapplist/data/AppConstants.kt
COMMON=app/src/main/java/icu/nullptr/hidemyapplist/ui/util/Common.kt
COMMON_TEXT="val isTestBuild get() = BuildConfig.VERSION_NAME.let { name ->
    name.count { it == '-' } != 1 ||
    name.count { it == '+' } > 0 ||
    name.split('-').last().length == 8
}"

# fake workspace for module-ci.conf build(): gradlew stub records what the build sees
make_work() {
    W="$SCRATCH/$1"
    mkdir -p "$W/home" "$W/out" "$W/$(dirname "$CONSTS")"
    printf 'object AppConstants {\n%s\n}\n' "$UPSTREAM_LINE" > "$W/$CONSTS"
    mkdir -p "$W/$(dirname "$COMMON")"; printf '%s\n' "$COMMON_TEXT" > "$W/$COMMON"
    cat > "$W/gradlew" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_LOG"
case " $* " in *" :app:assemble "*) [ -z "${STUB_FAIL_APP:-}" ] || exit 1 ;; esac
case " $* " in *" :zygote:assemble "*)
    stat -c '%a' "$HOME/key.jks" local.properties > "$STUB_LOG.perm"
    cp local.properties "$STUB_LOG.props"
    printf '%s\n' "${ANDROID_USER_HOME:-}" > "$STUB_LOG.auh"
    [ -f "${ANDROID_USER_HOME:-/nonexistent}/debug.keystore" ] && echo yes > "$STUB_LOG.debugks"
    mkdir -p zygote/build/outputs/magisk/release
    echo zip > zygote/build/outputs/magisk/release/module-release.zip ;;
esac
# a failing JVM test fails the Gradle start after the zip was assembled
case " $* " in *":testDebugUnitTest "*) [ -z "${STUB_FAIL_TEST:-}" ] || exit 1 ;; esac
EOF
    # keytool stub (the JDK's, as build() calls it): records its argv and writes the keystore
    mkdir -p "$W/jdk/bin"
    cat > "$W/jdk/bin/keytool" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_LOG.keytool"
while [ $# -gt 0 ]; do [ "$1" = -keystore ] && echo made-up-keystore > "$2"; shift; done
EOF
    chmod +x "$W/jdk/bin/keytool"
}

# runs build() as module-ci.sh build-user does: a bash with set -euo pipefail that exits after build
run_build() {
    # fixed system PATH, like the CI image: an inherited PATH can resolve python3 to a per-user
    # version-manager shim that fails under env -i with the fake HOME
    (cd "$W" && env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$W/home" OUT="$W/out" STUB_LOG="$W/gradle.log" \
        STUB_FAIL_APP="${STUB_FAIL_APP:-}" STUB_FAIL_TEST="${STUB_FAIL_TEST:-}" JAVA_HOME_21="$W/jdk" \
        SIGN_KEYSTORE_B64="$(printf 'made-up keystore bytes' | base64)" SIGN_KEY_ALIAS="${T_ALIAS:-alias1}" \
        SIGN_STORE_PASSWORD="${T_STOREPW:-storepw1}" SIGN_KEY_PASSWORD="${T_KEYPW:-keypw1}" \
        SERVER_URL="${T_SERVER:-https://forge.example.invalid}" REPOSITORY="${T_REPO:-owner/HMA-OSS}" \
        bash -c 'set -euo pipefail; git() { printf "%s\\n" "$*" >> "$STUB_LOG.git"; }; . "$1"; build' _ "$CONF") > "$W/build.out" 2>&1
}

# secrets are owner-only while Gradle runs and gone after the build shell exits
make_work ok; run_build; rc=$?
check "build: exit 0" [ "$rc" = 0 ]
check "build: module.zip in OUT" [ -f "$W/out/module.zip" ]
# one Gradle start for prebuild, both assembles and the JVM unit tests of app, common and zygote (each
# start configures the whole build again)
check "build: one gradlew run for prebuild, :app:assemble, :zygote:assemble and the three testDebugUnitTest tasks" \
    sh -c '[ "$(wc -l < "$1")" = 1 ] && grep -qx -- "--no-daemon prebuild :app:assemble :zygote:assemble :app:testDebugUnitTest :common:testDebugUnitTest :zygote:testDebugUnitTest" "$1"' _ "$W/gradle.log"
check "build: a throwaway debug keystore in HOME/.android (ANDROID_USER_HOME) before gradle" sh -c '
    [ "$(cat "$1.auh")" = "$2/.android" ] && [ "$(cat "$1.debugks")" = yes ] &&
    [ "$(cat "$1.keytool")" = "-genkeypair -keystore $2/.android/debug.keystore -storetype PKCS12 -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 -dname CN=Android Debug,O=Android,C=US -storepass android -keypass android" ]' \
    _ "$W/gradle.log" "$W/home"
check "build: key.jks and local.properties are 0600 during gradle" [ "$(tr "\n" " " 2>/dev/null < "$W/gradle.log.perm")" = "600 600 " ]
check "build: key.jks removed after success" [ ! -e "$W/home/key.jks" ]
check "build: local.properties removed after success" [ ! -e "$W/local.properties" ]
check "build: update URL points at the forge feed" \
    grep -qF '"https://forge.example.invalid/owner/HMA-OSS/raw/branch/main/.forgejo/app-update.json"' "$W/$CONSTS"

# a release build is never classed as a test build, whatever the abbreviated hash length
check "build: isTestBuild length clause replaced" grep -qx '    false' "$W/$COMMON"
check "build: no 8-character clause left" sh -c '! grep -qF "last().length == 8" "$1"' _ "$W/$COMMON"
check "build: rest of isTestBuild unchanged" sh -c 'grep -qxF "    name.count { it == '"'"'+'"'"' } > 0 ||" "$1"' _ "$W/$COMMON"
check "build: both edited files assume-unchanged" sh -c 'grep -qx "update-index --assume-unchanged $2" "$1" &&
    grep -qx "update-index --assume-unchanged $3" "$1"' _ "$W/gradle.log.git" "$CONSTS" "$COMMON"
make_work moved; printf 'val isTestBuild get() = false\n' > "$W/$COMMON"; run_build; rc=$?
check "isTestBuild text moved: build refused" [ "$rc" != 0 ]
check "isTestBuild text moved: no secrets written" [ ! -e "$W/home/key.jks" ]

make_work fail; STUB_FAIL_APP=1 run_build; rc=$?
check "failed gradle step: build fails" [ "$rc" != 0 ]
check "failed gradle step: key.jks removed" [ ! -e "$W/home/key.jks" ]
check "failed gradle step: local.properties removed" [ ! -e "$W/local.properties" ]

# a failing JVM unit test stops the build before the zip reaches OUT
make_work testfail; STUB_FAIL_TEST=1 run_build; rc=$?
check "failed unit test: build fails" [ "$rc" != 0 ]
check "failed unit test: no module.zip in OUT" [ ! -e "$W/out/module.zip" ]
check "failed unit test: key.jks and local.properties removed" sh -c '[ ! -e "$1/home/key.jks" ] && [ ! -e "$1/local.properties" ]' _ "$W"

# a debug keystore already in HOME/.android is used as it is (keytool would refuse the existing alias)
make_work debugks; mkdir -p "$W/home/.android"; echo kept > "$W/home/.android/debug.keystore"; run_build; rc=$?
check "existing debug keystore: build exit 0, keystore kept, no keytool run" sh -c '
    [ "$1" = 0 ] && [ "$(cat "$2/home/.android/debug.keystore")" = kept ] && [ ! -e "$2/gradle.log.keytool" ]' _ "$rc" "$W"

# local.properties is read by java.util.Properties; plain secrets give the same bytes as before
check "plain secrets: local.properties bytes unchanged" cmp -s "$SCRATCH/ok/gradle.log.props" \
    <(printf 'storePassword=%s\nkeyAlias=%s\nkeyPassword=%s\nfileDir=%s\n' storepw1 alias1 keypw1 "$SCRATCH/ok/home/key.jks")
make_work esc
T_STOREPW='a\tb\c' T_ALIAS='al ias' T_KEYPW="$(printf 'p\303\244#=:x\tq\360\237\230\200')" run_build; rc=$?
check "special secrets: build exit 0" [ "$rc" = 0 ]
check "special secrets: escaped for Properties" cmp -s "$W/gradle.log.props" <(printf '%s\n' \
    'storePassword=a\\tb\\c' 'keyAlias=al ias' 'keyPassword=p\u00e4#=:x\tq\ud83d\ude00' "fileDir=$W/home/key.jks")
JAVA="${JAVA_HOME:+$JAVA_HOME/bin/}java"
if command -v "$JAVA" >/dev/null 2>&1; then
    cat > "$SCRATCH/P.java" <<'EOF'
public class P { public static void main(String[] a) throws Exception {
    java.util.Properties p = new java.util.Properties();
    try (java.io.InputStream in = new java.io.FileInputStream(a[0])) { p.load(in); }
    for (String k : new String[] {"storePassword", "keyAlias", "keyPassword"}) {
        StringBuilder b = new StringBuilder(k + "=");
        for (char c : p.getProperty(k).toCharArray()) b.append(String.format("%04x ", (int) c));
        System.out.println(b.toString().trim());
    } } }
EOF
    want="$(T_STOREPW='a\tb\c' T_ALIAS='al ias' T_KEYPW="$(printf 'p\303\244#=:x\tq\360\237\230\200')" python3 -I -c '
import os
for k, v in (("storePassword", "T_STOREPW"), ("keyAlias", "T_ALIAS"), ("keyPassword", "T_KEYPW")):
    u = os.environ[v].encode("utf-16-be")
    print(k + "=" + " ".join(u[i:i + 2].hex() for i in range(0, len(u), 2)))')"
    got="$("$JAVA" "$SCRATCH/P.java" "$W/gradle.log.props" 2>/dev/null)"
    check "special secrets: Properties.load reads them back unchanged" [ "$got" = "$want" ]
else
    echo "SKIP Properties.load round trip: no java"
fi

# edge blanks and trailing line breaks are dropped, as the plain printf format did (Properties.load
# skips leading blanks; a final line break only ended the line)
make_work edge
T_STOREPW="$(printf 'storepw1\nX')" T_STOREPW="${T_STOREPW%X}" T_ALIAS="$(printf ' \talias1')" T_KEYPW="$(printf 'keypw1\r\nX')" \
    T_KEYPW="${T_KEYPW%X}" run_build; rc=$?
check "edge blanks: build exit 0" [ "$rc" = 0 ]
check "edge blanks: same values as plain secrets" cmp -s "$W/gradle.log.props" \
    <(printf 'storePassword=%s\nkeyAlias=%s\nkeyPassword=%s\nfileDir=%s\n' storepw1 alias1 keypw1 "$W/home/key.jks")

# the feed URL must be a plain https URL before it reaches sed and the Kotlin source
make_work port; T_SERVER=https://forge.example.invalid:3000/sub run_build; rc=$?
check "server URL with port and path: accepted" [ "$rc" = 0 ]
check "server URL with port and path: feed URL" \
    grep -qF '"https://forge.example.invalid:3000/sub/owner/HMA-OSS/raw/branch/main/.forgejo/app-update.json"' "$W/$CONSTS"
n=0
for bad in 'S=http://forge.example.invalid' 'S=https://forge.example.invalid/a|b' 'S=https://forge.example.invalid/a&b' \
           'S=https://forge.example.invalid/"x' 'S=https://forge.example.invalid/$x' 'S=https://forge.example.invalid/' \
           'R=owner/HMA-OSS"' 'R=owner/a/b' 'R=owner'; do
    n=$((n + 1)); make_work "bad$n"
    if [ "${bad%%=*}" = S ]; then T_SERVER="${bad#S=}" run_build; else T_REPO="${bad#R=}" run_build; fi; rc=$?
    check "refused: ${bad#?=}" [ "$rc" != 0 ]
    check "refused: ${bad#?=}: AppConstants unchanged" grep -qxF "$UPSTREAM_LINE" "$W/$CONSTS"
    check "refused: ${bad#?=}: no secrets written" [ ! -e "$W/home/key.jks" ]
done

# release_files writes the in-app update feed as complete JSON with a final newline
W="$SCRATCH/feed"; mkdir -p "$W/.forgejo"
(cd "$W" && BUILT_VERSION=main-0123abc VERSION=main-0123abc-ci7 BODY="$(printf 'line one\nsha256 "x"')" \
    SERVER_URL=https://forge.example.invalid REPOSITORY=owner/HMA-OSS TAG=vmain-0123abc-ci7 \
    bash -c 'set -euo pipefail; . "$1"; release_files; [ "$RELEASE_FILES" = .forgejo/app-update.json ]' _ "$CONF") > "$W/out" 2>&1
check "release_files: exit 0" [ $? = 0 ]
check "release_files: feed content" cmp -s "$W/.forgejo/app-update.json" <(printf '%s\n' '{' \
    '  "tag_name": "main-0123abc",' '  "name": "HMA-OSS main-0123abc-ci7",' '  "body": "line one\nsha256 \"x\"",' \
    '  "html_url": "https://forge.example.invalid/owner/HMA-OSS/releases/tag/vmain-0123abc-ci7"' '}')

# the workflow's build step runs the dispatched commit's module-ci.sh, even when main has moved on
# since the dispatch. Its run block is taken from the workflow under test and run against a local fixture
# "forge" whose main has a newer commit with a different module-ci.sh.
if command -v git >/dev/null 2>&1; then
    F="$SCRATCH/forge"; mkdir -p "$F/job"
    BLOCK="$(python3 -I -c '
import sys
out, step, ind = [], False, None
for line in open(sys.argv[1]).read().splitlines():
    s = line.strip()
    if s.startswith("- name: Build"):
        step = True
    elif step and ind is None and s == "run: |":
        ind = -1
    elif ind is not None:
        if s and ind == -1:
            ind = len(line) - len(line.lstrip())
        if s and len(line) - len(line.lstrip()) < ind:
            break
        out.append(line[ind:] if s else "")
print("\n".join(out))' "$ROOT/.forgejo/workflows/module-release.yml")"
    check "workflow build step: run block found" grep -q 'module-ci.sh build src' <<< "$BLOCK"
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        g() { git -C "$F/seed" -c user.name=t -c user.email=t@example.invalid "$@"; }
        mkdir -p "$F/seed/.forgejo" && git init -q "$F/seed" && g symbolic-ref HEAD refs/heads/main &&
        printf '%s\n' 'printf "one %s\n" "$(git -C "$2" rev-parse HEAD)" > "$MARK"' > "$F/seed/.forgejo/module-ci.sh" &&
        g add -A && g commit -qm one && g rev-parse HEAD > "$F/base" &&
        printf '%s\n' 'printf "two\n" > "$MARK"' > "$F/seed/.forgejo/module-ci.sh" &&
        g commit -qam two && mkdir -p "$F/srv/owner" && git clone -q --bare "$F/seed" "$F/srv/owner/fixture.git" &&
        cd "$F/job" && SERVER_URL="$F/srv" REPOSITORY=owner/fixture BASE_SHA="$(cat "$F/base")" MARK="$F/mark" \
            bash -e -o pipefail -c "$BLOCK" ) > "$F/out" 2>&1
    rc=$?
    check "workflow build step: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/workflow.out: /' "$F/out"
    check "workflow build step: runs the dispatched commit's module-ci.sh on its tree" \
        grep -qxF "one $(cat "$F/base" 2>/dev/null)" "$F/mark"
else
    echo "SKIP workflow build step: no git"
fi

# module scripts (run by the root manager's sh): stubs for pm, am and ui_print
ASSETS="$ROOT/zygote/src/main/assets"

# a failed fresh install names user 0
# (bash: the script sources manager.sh, which dash does not know as "source")
out="$(bash -c 'ui_print() { echo "$*"; }
pm() { case "$1" in install) return 1 ;; esac; return 0; }
MODPATH="$1"; . "$1/customize.d/35-install-manager-app.sh"' _ "$ASSETS" 2>&1)"
check "35-install: failed fresh install names user 0" grep -qxF '! Cannot install the manager app for user 0' <<< "$out"

# action.sh launches the manager only when it is installed
M="$SCRATCH/mod"; mkdir -p "$M/bin"
cp "$ASSETS/action.sh" "$ASSETS/manager.sh" "$M/"; printf ':\n' > "$M/update_desc.sh"
cat > "$M/bin/pm" <<'EOF'
#!/bin/sh
case "$1" in
    list) printf 'Users:\n\tUserInfo{0:Owner:c13} running\n'; [ -z "${STUB_USER_10:-}" ] || printf '\tUserInfo{10:%s:1030} running\n' "$STUB_USER_10" ;;
    path) [ -n "${STUB_PRESENT:-}" ] || [ "$3" = "${STUB_PRESENT_IN:-none}" ] || exit 1; echo package:/data/app/made-up/base.apk ;;
    install) echo "pm install $*" >> "$STUB_LOG"; exit "${STUB_INSTALL_RC:-0}" ;;
esac
EOF
printf '#!/bin/sh\necho "am $*" >> "$STUB_LOG"\n' > "$M/bin/am"
chmod +x "$M/bin/pm" "$M/bin/am"
# action.sh uses "&>", which the device shells (mksh, busybox ash) read as a redirect; dash reads it
# as "&" plus ">", so run it with bash, not with whatever sh is
action() { : > "$M/log"; PATH="$M/bin:$PATH" STUB_LOG="$M/log" bash "$M/action.sh" > "$M/out" 2>&1; }
STUB_INSTALL_RC=1 action; rc=$?
check "action: failed install: non-zero exit" [ "$rc" != 0 ]
check "action: failed install: no launch" sh -c '! grep -q "^am start" "$1"' _ "$M/log"
check "action: failed install: says so" grep -qxF '! Cannot install the manager app for user 0' "$M/out"
STUB_INSTALL_RC=0 action; rc=$?
check "action: install ok: exit 0" [ "$rc" = 0 ]
check "action: install ok: launched for user 0" grep -q '^am start .*--user 0' "$M/log"
STUB_PRESENT=1 action; rc=$?
check "action: already installed: exit 0" [ "$rc" = 0 ]
check "action: already installed: launched, no install" sh -c '! grep -q "^pm install" "$1" && grep -q "^am start" "$1"' _ "$M/log"
# a user's name is text of its own: only the id in front of it is the user's
out="$(PATH="$M/bin:$PATH" STUB_LOG="$M/log" STUB_USER_10='Work UserInfo{77:x' STUB_PRESENT_IN=10 \
    bash -c 'ui_print() { echo "$*"; }; MODPATH="$1"; . "$1/customize.d/35-install-manager-app.sh"' _ "$ASSETS" 2>&1)"
check "35-install: a user named like another user's entry keeps the own id" grep -qxF -- '- Installing manager app update for user 10' <<< "$out"

# hmaoss.sh (boot-completed) resets module.prop from module.prop.bak by renaming a full copy over
# it: a copy in place leaves an empty or partial module.prop for the root manager if the boot is cut
# short during the write
HM="$SCRATCH/hmaoss"; mkdir -p "$HM/mod"
printf 'id=hma_oss_zygisk\ndescription=A made-up module\n' > "$HM/mod/module.prop.bak"
printf 'id=hma_oss_zygisk\ndescription=[status] A made-up module\n' > "$HM/mod/module.prop"
: > "$HM/mod/disable"   # disabled: no background status refresh
sed "s|^MODDIR=.*|MODDIR=$HM/mod|" "$ASSETS/hmaoss.sh" > "$HM/hmaoss.sh"
ino="$(stat -c %i "$HM/mod/module.prop")"
sh "$HM/hmaoss.sh" > "$HM/out" 2>&1; rc=$?
check "hmaoss: exit 0" [ "$rc" = 0 ]
check "hmaoss: module.prop reset from module.prop.bak" cmp -s "$HM/mod/module.prop" "$HM/mod/module.prop.bak"
check "hmaoss: module.prop replaced by a rename, not rewritten in place" [ "$(stat -c %i "$HM/mod/module.prop")" != "$ino" ]
check "hmaoss: no temp file left" [ ! -e "$HM/mod/module.prop.tmp" ]

# module-ci.sh build mode hands the signing secrets to the build user as environment, never as
# argv. Build mode chowns the tree, drops to uid 1000 and then runs `kill -9 -- -1` as uid 1000, so this
# runs only when asked for (MODULE_CI_BUILD_TEST=1), as root, inside a container.
if [ -n "${MODULE_CI_BUILD_TEST:-}" ] && [ "$(id -u)" = 0 ] && [ -f /.dockerenv ]; then
    B="$SCRATCH/bm"; mkdir -p "$B/shim" "$B/work/.forgejo"
    chmod 755 "$SCRATCH" "$B"   # uid 1000 must reach the work tree (mktemp -d is 0700)
    : > "$B/argv.log"; chmod 666 "$B/argv.log"
    # python shims: record argv, then exec the real tool with the environment untouched (a sh shim
    # would drop non-identifier entries and add PWD, hiding what module-ci.sh passes on)
    for t in env setpriv; do
        real="$(command -v "$t")"
        printf '#!%s\nimport os, sys\nopen("%s", "a").write(" ".join(["%s"] + sys.argv[1:]) + "\\n")\nos.execv("%s", ["%s"] + sys.argv[1:])\n' \
            "$(command -v python3)" "$B/argv.log" "$t" "$real" "$real" > "$B/shim/$t"
        chmod 755 "$B/shim/$t"
    done
    cp "$ROOT/.forgejo/module-ci.sh" "$B/work/.forgejo/module-ci.sh"
    cat > "$B/work/.forgejo/module-ci.conf" <<'EOF'
ZIP_PREFIX=fixture
build() {
    tr '\0' '\n' < "/proc/$$/environ" | LC_ALL=C sort > "$OUT/build-user.env"
    echo zip > "$OUT/module.zip"
}
EOF
    git -C "$B/work" init -q && git -C "$B/work" add -A &&
        git -C "$B/work" -c user.name=t -c user.email=t@example.invalid commit -qm fixture
    sha="$(git -C "$B/work" rev-parse HEAD)"
    cp -a "$B/work" "$B/work2"; cp -a "$B/work" "$B/work3"
    S1=made-up-keystore-b64 S2=made-up-alias S3='made-up store pw' S4=made-up-key-pw
    (cd "$B" && /usr/bin/env -i PATH="$B/shim:/usr/local/bin:/usr/bin:/bin" 'A-B=not-an-identifier' UNRELATED=x JAVA_HOME_21=/made-up/jdk21 \
        SERVER_URL=https://forge.example.invalid REPOSITORY=owner/fixture BASE_SHA="$sha" \
        SIGN_KEYSTORE_B64="$S1" SIGN_KEY_ALIAS="$S2" SIGN_STORE_PASSWORD="$S3" SIGN_KEY_PASSWORD="$S4" \
        bash -c 'f() { :; }; export -f f; exec bash "$1/work/.forgejo/module-ci.sh" build "$1/work"' _ "$B") \
        > "$B/build.out" 2>&1
    rc=$?
    check "build mode: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/build.out: /' "$B/build.out"
    check "build mode: build-user started through setpriv" grep -q '^setpriv .* build-user ' "$B/argv.log"
    for s in "$S1" "$S2" "$S3" "$S4"; do
        check "build mode: secret '$s' in no env/setpriv argv" sh -c '! grep -qF -- "$1" "$2"' _ "$s" "$B/argv.log"
    done
    E="$B/work/.ci-out/build-user.env"
    check "build mode: build-user got the secrets as environment" \
        grep -qxF "SIGN_STORE_PASSWORD=$S3" "$E"
    check "build mode: build-user got SERVER_URL REPOSITORY BASE_SHA" sh -c 'grep -qx "SERVER_URL=https://forge.example.invalid" "$1" &&
        grep -qx "REPOSITORY=owner/fixture" "$1" && grep -qx "BASE_SHA=$2" "$1"' _ "$E" "$sha"
    check "build mode: no other variable, invalid name or function leaks" \
        sh -c '[ -s "$1" ] && ! grep -qE "^(UNRELATED|A-B|BASH_FUNC_)" "$1"' _ "$E"
    # Gradle home of the build user: inside this run's work tree, not a directory shared with other
    # runs (Gradle runs init scripts and reuses wrapper dists and cached jars from its home)
    check "build mode: build-user's GRADLE_USER_HOME is the run's own .ci-home/gradle" \
        grep -qxF "GRADLE_USER_HOME=$B/work/.ci-home/gradle" "$E"
    check "build mode: default git transfer limits reach build-user" \
        sh -c 'grep -qx GIT_HTTP_LOW_SPEED_LIMIT=1024 "$1" && grep -qx GIT_HTTP_LOW_SPEED_TIME=60 "$1"' _ "$E"
    sed "s|$B|<B>|g; s|$sha|<SHA>|g; s|^|ARGV |" "$B/argv.log"
    sed "s|$B|<B>|g; s|$sha|<SHA>|g; s|^|BUILD-USER-ENV |" "$E"

    # the caller may export names the script uses itself (WORK, OUT, BUILD_UID), a readonly variable
    # (bash imports SHELLOPTS from the environment as readonly) and its own git transfer limits
    SO=braceexpand:hashall:interactive-comments
    check "build mode, caller exports: SHELLOPTS arrives readonly and exported" \
        sh -c 'env -i SHELLOPTS="$1" bash -c "declare -p SHELLOPTS" | grep -q "^declare -rx SHELLOPTS="' _ "$SO"
    : > "$B/argv.log"
    (cd "$B" && /usr/bin/env -i PATH="$B/shim:/usr/local/bin:/usr/bin:/bin" JAVA_HOME_21=/made-up/jdk21 \
        SERVER_URL=https://forge.example.invalid REPOSITORY=owner/fixture BASE_SHA="$sha" \
        SIGN_KEYSTORE_B64="$S1" SIGN_KEY_ALIAS="$S2" SIGN_STORE_PASSWORD="$S3" SIGN_KEY_PASSWORD="$S4" \
        WORK=/made-up/work OUT=/made-up/out BUILD_UID=4242 SHELLOPTS="$SO" \
        GIT_HTTP_LOW_SPEED_LIMIT=2048 GIT_HTTP_LOW_SPEED_TIME=90 \
        bash "$B/work2/.forgejo/module-ci.sh" build "$B/work2") > "$B/build2.out" 2>&1
    rc=$?
    check "build mode, caller exports: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/build2.out: /' "$B/build2.out"
    E="$B/work2/.ci-out/build-user.env"
    check "build mode, caller exports: build-user still uid 1000" grep -q '^setpriv --reuid=1000 .* build-user ' "$B/argv.log"
    check "build mode, caller exports: caller's git transfer limits reach build-user" \
        sh -c 'grep -qx GIT_HTTP_LOW_SPEED_LIMIT=2048 "$1" && grep -qx GIT_HTTP_LOW_SPEED_TIME=90 "$1"' _ "$E"
    check "build mode, caller exports: OUT is the script's; WORK, BUILD_UID, SHELLOPTS not passed on" \
        sh -c 'grep -qx "OUT=$2/.ci-out" "$1" && ! grep -qE "^(WORK|BUILD_UID|SHELLOPTS)=" "$1"' _ "$E" "$B/work2"

    # the root half reads the config of BASE_SHA, not of the commit the caller left checked out: the
    # checked-out tip names an upstream that does not exist, BASE_SHA names none
    printf "UPSTREAM_URL=/made-up/upstream.git\nUPSTREAM_BRANCH=main\n" >> "$B/work3/.forgejo/module-ci.conf"
    git -C "$B/work3" -c user.name=t -c user.email=t@example.invalid commit -qam tip
    : > "$B/argv.log"
    (cd "$B" && /usr/bin/env -i PATH="$B/shim:/usr/local/bin:/usr/bin:/bin" JAVA_HOME_21=/made-up/jdk21 \
        SERVER_URL=https://forge.example.invalid REPOSITORY=owner/fixture BASE_SHA="$sha" \
        SIGN_KEYSTORE_B64="$S1" SIGN_KEY_ALIAS="$S2" SIGN_STORE_PASSWORD="$S3" SIGN_KEY_PASSWORD="$S4" \
        bash "$B/work3/.forgejo/module-ci.sh" build "$B/work3") > "$B/build3.out" 2>&1
    rc=$?
    check "build mode, tip ahead of BASE_SHA: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed "s/^/build3.out: /" "$B/build3.out"
    check "build mode, tip ahead of BASE_SHA: BASE_SHA config used (no upstream check)" \
        sh -c "! grep -q \"checking \" \"\$1\" && [ \"\$(head -n1 \"\$2\")\" = \"\$3\" ]" _ "$B/build3.out" "$B/work3/.ci-out/src" "$sha"

    # unreviewed upstream never reaches a release: with upstream ahead of the dispatched commit the
    # build stops before the build user runs and merges nothing; with upstream already merged it
    # builds exactly the dispatched commit. A local repo stands in for the upstream.
    U="$B/upstream"
    gu() { git -C "$U" -c user.name=u -c user.email=u@example.invalid "$@"; }
    git init -q "$U" && gu symbolic-ref HEAD refs/heads/future && echo up1 > "$U/up.txt" && gu add -A && gu commit -qm up1
    up1="$(gu rev-parse HEAD)"
    # up-prebuilt: a conf that still defines the removed prebuilt() hook gets the upstream check too;
    # up-tag: upstream also has a tag named like the branch, on the merged commit (the branch is checked)
    for w in up-merged up-ahead up-prebuilt up-tag; do
        mkdir -p "$B/$w/.forgejo"
        cp "$ROOT/.forgejo/module-ci.sh" "$B/$w/.forgejo/module-ci.sh"
        { printf 'UPSTREAM_URL=%s\nUPSTREAM_BRANCH=future\n' "$U"
          printf 'build() { echo zip > "$OUT/module.zip"; echo ran > "$OUT/build-ran"; }\n'
          [ "$w" != up-prebuilt ] || printf 'prebuilt() { echo zip > "$OUT/module.zip"; echo ran > "$OUT/build-ran"; }\n'
        } > "$B/$w/.forgejo/module-ci.conf"
        git -C "$B/$w" init -q && git -C "$B/$w" fetch -q "$U" future && git -C "$B/$w" checkout -q -b main FETCH_HEAD &&
            git -C "$B/$w" add -A && git -C "$B/$w" -c user.name=t -c user.email=t@example.invalid commit -qm fork
    done
    echo up2 > "$U/up.txt"; gu commit -qam up2; up2="$(gu rev-parse HEAD)"
    for w in up-merged up-ahead up-prebuilt up-tag; do
        if [ "$w" = up-merged ]; then gu update-ref refs/heads/future "$up1"; else gu update-ref refs/heads/future "$up2"; fi
        [ "$w" != up-tag ] || gu tag future "$up1"
        wsha="$(git -C "$B/$w" rev-parse HEAD)"
        : > "$B/argv.log"
        (cd "$B" && /usr/bin/env -i PATH="$B/shim:/usr/local/bin:/usr/bin:/bin" JAVA_HOME_21=/made-up/jdk21 \
            SERVER_URL=https://forge.example.invalid REPOSITORY=owner/fixture BASE_SHA="$wsha" \
            SIGN_KEYSTORE_B64="$S1" SIGN_KEY_ALIAS="$S2" SIGN_STORE_PASSWORD="$S3" SIGN_KEY_PASSWORD="$S4" \
            bash "$B/$w/.forgejo/module-ci.sh" build "$B/$w") > "$B/$w.out" 2>&1
        rc=$?
        if [ "$w" = up-merged ]; then
            check "build mode, upstream already merged: exit 0, builds the dispatched commit" \
                sh -c '[ "$1" = 0 ] && [ "$(head -n1 "$2")" = "$3" ] && [ -f "$4" ]' _ "$rc" "$B/$w/.ci-out/src" "$wsha" "$B/$w/.ci-out/build-ran"
        else
            check "build mode, upstream ahead ($w): stops with 'merge and review them in main first'" \
                sh -c '[ "$1" != 0 ] && grep -q "^ERROR: upstream .* has new commits .*merge and review them in main first" "$2"' _ "$rc" "$B/$w.out"
            check "build mode, upstream ahead ($w): nothing merged, build user never started" \
                sh -c '[ "$(git -C "$1" rev-parse HEAD)" = "$2" ] && [ ! -e "$3" ] && ! grep -q build-user "$4"' \
                _ "$B/$w" "$wsha" "$B/$w/.ci-out/build-ran" "$B/argv.log"
        fi
        [ "$rc" = 0 ] || [ "$w" != up-merged ] || sed "s/^/$w.out: /" "$B/$w.out"
    done
else
    echo "SKIP module-ci.sh build mode: needs MODULE_CI_BUILD_TEST=1, root and a container"
fi

# module-ci.sh release cleanup deletes only a release the forge still reports as a draft. The
# publish PATCH may be applied by the forge while its reply is lost; deleting on "PUBLISHED != 1" alone
# then removes a published release. Real: log/die/jget/api/cleanup and the publish statements
# (REQ= .. PUBLISHED=1) cut from module-ci.sh; stubbed: curl (fake forge at https://forge.invalid).
if command -v python3 >/dev/null 2>&1; then
    RC="$SCRATCH/relclean"; mkdir -p "$RC/bin"; ci="$ROOT/.forgejo/module-ci.sh"
    {
        echo 'set -euo pipefail'
        echo 'API=https://forge.invalid/api/v1/repos/example/mod RELEASE_ID=7 PUBLISHED=0 SRC_SHA=0123456789abcdef0123456789abcdef01234567'
        echo 'DRAFT_REQUESTED=0 TAG=v9.9-ci7 REQ={}'
        echo 'AUTH_DIR=$(mktemp -d) AUTH_H=$AUTH_DIR/header; : > "$AUTH_H"'
        sed -n '/^log() {/p; /^die() {/p; /^jget() {/,/^print(d)/p; /^api() {/,/^}/p; /^cleanup() {/,/^}/p' "$ci"
        echo 'trap cleanup EXIT'
        echo 'if [ "$1" = create ]; then RELEASE_ID=""'
        sed -n '/^DRAFT_REQUESTED=1$/,/^RELEASE_ID="\$(api POST \/releases /p' "$ci"
        echo 'elif [ "$1" = publish ]; then'
        sed -n '/^REQ="\$(python3 -I -c .import json,sys;print(json.dumps({"draft":False/,/^PUBLISHED=1$/p' "$ci"
        echo 'else die "upload failed"; fi'
    } > "$RC/rel.sh"
    # fake curl: logs "METHOD URL"; POST exits $POST_RC, PATCH $PATCH_RC; GET of the release answers draft=$DRAFT or fails (DRAFT=fail)
    cat > "$RC/bin/curl" <<EOF
#!/bin/sh
m=GET; p=; for a in "\$@"; do [ "\$p" = -X ] && m=\$a; p=\$a; u=\$a; done
echo "\$m \$u" >> "$RC/calls"
case "\$m" in
  POST) exit "\${POST_RC:-0}" ;;
  PATCH) exit "\${PATCH_RC:-0}" ;;
  GET) [ "\$DRAFT" = fail ] && exit 22; printf '{"id": 7, "draft": %s}' "\$DRAFT" ;;
esac
EOF
    chmod 755 "$RC/bin/curl"
    rel() { local mode="$1"; shift; : > "$RC/calls"; env PATH="$RC/bin:$PATH" TMPDIR="$RC" "$@" bash "$RC/rel.sh" "$mode" > "$RC/err" 2>&1; }
    check "release cleanup: cleanup(), api() and the publish statements found in module-ci.sh" \
        sh -c 'grep -q "^PUBLISHED=1$" "$1" && grep -q "^cleanup() {" "$1" && grep -q "^api() {" "$1"' _ "$RC/rel.sh"
    rel publish PATCH_RC=28 DRAFT=false; rc=$?
    check "release cleanup: failed PATCH, forge reports published: job fails" [ "$rc" != 0 ]
    check "release cleanup: failed PATCH, forge reports published: PATCH sent, no DELETE" \
        sh -c 'grep -q "^PATCH " "$1" && ! grep -q "^DELETE " "$1"' _ "$RC/calls"
    grep -q '^DELETE ' "$RC/calls" && sed 's/^/calls: /' "$RC/calls"
    rel upload DRAFT=true; rc=$?
    check "release cleanup: failure before publish: job fails" [ "$rc" != 0 ]
    check "release cleanup: failure before publish deletes the draft" \
        grep -qx 'DELETE https://forge.invalid/api/v1/repos/example/mod/releases/7' "$RC/calls"
    rel publish PATCH_RC=28 DRAFT=fail; rc=$?
    check "release cleanup: failed PATCH, unreadable state: job fails" [ "$rc" != 0 ]
    check "release cleanup: failed PATCH, unreadable state: no DELETE" sh -c '! grep -q "^DELETE " "$1"' _ "$RC/calls"
    check "release cleanup: failed PATCH, unreadable state: release id logged" grep -q 'release 7' "$RC/err"
    rel publish DRAFT=false; rc=$?
    check "release cleanup: good publish: exit 0" [ "$rc" = 0 ]
    check "release cleanup: good publish: no DELETE" sh -c '! grep -q "^DELETE " "$1"' _ "$RC/calls"
    rel create POST_RC=28 DRAFT=true; rc=$?
    check "release cleanup: failed or unanswered draft request: job fails" [ "$rc" != 0 ]
    check "release cleanup: failed or unanswered draft request: POST sent, no DELETE" \
        sh -c 'grep -q "^POST " "$1" && ! grep -q "^DELETE " "$1"' _ "$RC/calls"
    check "release cleanup: failed or unanswered draft request: tag logged for a check by hand" \
        sh -c 'grep -q "the draft request for v9.9-ci7 failed or its reply was lost" "$1" && ! grep -q "unbound variable" "$1"' _ "$RC/err"
else
    echo "SKIP release cleanup: no python3"
fi

# release step (cut from module-ci.sh, from regular() to the zip copy): it releases only the dispatched
# commit. A build result naming any other commit, even a clean merge of the dispatched commit with
# the real upstream tip, is refused before the zip is used. Fixture: local upstream, fork, merge.
if command -v git >/dev/null 2>&1; then
    RS="$SCRATCH/relsrc"; mkdir -p "$RS/out" "$RS/rel"
    {   echo 'set -euo pipefail'
        sed -n '/^log() {/p; /^die() {/p' "$ROOT/.forgejo/module-ci.sh"
        sed -n '/^regular() {/,/^cp "\$OUT\/module.zip" "\$REL\/module.zip"$/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'echo "release continues with $SRC_SHA"'
    } > "$RS/rel.sh"
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        gr() { git -C "$RS/$1" -c user.name=t -c user.email=t@example.invalid "${@:2}"; }
        git init -q "$RS/up" && gr up symbolic-ref HEAD refs/heads/future && echo u > "$RS/up/u" && gr up add -A && gr up commit -qm u1 &&
        git clone -q "$RS/up" "$RS/repo" && gr repo checkout -q -b main && echo f > "$RS/repo/f" && gr repo add -A && gr repo commit -qm fork &&
        gr repo rev-parse HEAD > "$RS/base" &&
        echo u2 > "$RS/up/u" && gr up commit -qam u2 && gr up rev-parse HEAD > "$RS/upsha" &&
        gr repo fetch -q origin future && gr repo merge -q --no-ff --no-edit -m "Merge upstream" FETCH_HEAD &&
        gr repo rev-parse HEAD > "$RS/merge" && gr repo bundle create -q "$RS/out/merge.bundle" "$(cat "$RS/base")..main" &&
        gr repo update-ref refs/heads/main "$(cat "$RS/base")" && gr repo checkout -q main
    ) > "$RS/setup.log" 2>&1 || sed 's/^/relsrc setup: /' "$RS/setup.log"
    echo zip > "$RS/out/module.zip"; : > "$RS/out/desc"
    relsrc() {
        printf '%s\n%s\n' "$1" "$(cat "$RS/upsha")" > "$RS/out/src"
        (cd "$RS/repo" && env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null OUT="$RS/out" REL="$RS/rel" \
            BASE_SHA="$(cat "$RS/base")" UPSTREAM_URL="$RS/up" UPSTREAM_BRANCH=future bash "$RS/rel.sh") > "$RS/err" 2>&1
    }
    check "release source check: section cut from module-ci.sh" sh -c 'grep -q "^regular() {" "$1" && grep -q "REL/module.zip" "$1"' _ "$RS/rel.sh"
    relsrc "$(cat "$RS/base")"; rc=$?
    check "release source check: the dispatched commit is released" sh -c '[ "$1" = 0 ] && grep -q "release continues" "$2"' _ "$rc" "$RS/err"
    relsrc "$(cat "$RS/merge")"; rc=$?
    check "release source check: a merge with upstream is refused" \
        sh -c '[ "$1" != 0 ] && grep -q "is not the dispatched commit" "$2" && ! grep -q "release continues" "$2"' _ "$rc" "$RS/err"
else
    echo "SKIP release source check: no git"
fi

# load_conf (cut from module-ci.sh): build and release_files come from the conf only. bash imports
# functions the caller exports, and an inherited build() would replace the conf's.
LC="$SCRATCH/loadconf"; mkdir -p "$LC"
{ echo 'set -euo pipefail'; sed -n '/^load_conf() {/,/^}/p' "$ROOT/.forgejo/module-ci.sh"
  cat <<'EOF'
REPOSITORY=owner/repo; load_conf "$1"
for f in build release_files; do declare -F "$f" >/dev/null && printf "%s " "$f"; done; echo
EOF
} > "$LC/lc.sh"
printf 'build() { :; }\n' > "$LC/conf-build"
cat > "$LC/caller.sh" <<'EOF'
build() { :; }; release_files() { :; }
export -f build release_files
exec bash "$1" "$2"
EOF
lc() { bash "$LC/caller.sh" "$LC/lc.sh" "$1" 2>&1; }
check "load_conf: load_conf found in module-ci.sh" grep -q '^load_conf() {' "$LC/lc.sh"
got="$(lc "$LC/conf-build")"
check "load_conf: functions the caller exports are dropped, the conf's build() kept (got: $got)" [ "$got" = "build " ]

# build step (module-ci.sh build): whatever the build user started is killed after the build,
# failed or not. setpriv and chown are stubs: the stub records a kill and never runs it (here the
# test user may well be the build uid, and `kill -9 -- -1` would end this session).
if ! command -v bash >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    echo "SKIP module-ci.sh build step: no bash or git"
else
    BW="$(mktemp -d "$SCRATCH/case.XXXXXX")"; mkdir -p "$BW/bin"
    # the kill gets no environment, so the stub knows its log by itself; it records the tokens it sees
    printf '#!/bin/sh\nSETPRIV_LOG="%s"\n' "$BW/setpriv.log" > "$BW/bin/setpriv"
    cat >> "$BW/bin/setpriv" <<'EOF'
case " $* " in *" kill "*) echo "kill-requested $* tokens=${FORGEJO_TOKEN:-}${GITHUB_TOKEN:-}" >> "$SETPRIV_LOG"; exit 0 ;; esac
while [ $# -gt 0 ]; do case "$1" in --*) shift ;; *) break ;; esac; done
exec "$@"
EOF
    printf '#!/bin/sh\nexit 0\n' > "$BW/bin/chown"
    chmod 755 "$BW/bin/setpriv" "$BW/bin/chown"
    # build_step <ok|failed> [NAME=value ...]: a work tree with this module-ci.sh and a conf whose build()
    # passes or fails; the NAME=value pairs are in the environment module-ci.sh is started with
    build_step() {
        _k="$1"; shift
        _b="$BW/$_k${1:+-caller}"; mkdir -p "$_b/.forgejo"
        cp "$ROOT/.forgejo/module-ci.sh" "$_b/.forgejo/"
        if [ "$_k" = ok ]; then
            printf 'build() { echo zip > "$OUT/module.zip"; }\n' > "$_b/.forgejo/module-ci.conf"
        else
            printf 'build() { echo "stub build failed" >&2; return 1; }\n' > "$_b/.forgejo/module-ci.conf"
        fi
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        : > "$BW/setpriv.log"
        if [ "$(PATH="$BW/bin:$PATH" command -v setpriv)" != "$BW/bin/setpriv" ]; then
            no "build step $_k: setpriv stub not first on PATH, not run"; return
        fi
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" "$@" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$_k" = ok ]; then _want=0; [ -f "$_b/.ci-out/module.zip" ] && _res=zip || _res=missing
        else _want=1; grep -q "stub build failed" "$_b/out.log" && _res=stub-failure || _res=missing; fi
        if [ "$([ "$_rc" = 0 ] && echo 0 || echo 1)" = "$_want" ] && [ "$_res" != missing ] \
            && ! grep -q "unbound variable" "$_b/out.log" && grep -q 'kill-requested .*--reuid=1000 .*kill -9 -- -1' "$BW/setpriv.log"; then
            ok "module-ci.sh build step $_k${1:+ (caller exports $*)}: exit as expected, build user's processes killed"
        else
            no "module-ci.sh build step $_k${1:+ (caller exports $*)} (rc=$_rc, $_res, kills: $(grep -c kill-requested "$BW/setpriv.log")): $(tail -n 2 "$_b/out.log" | tr '\n' ' ')"
        fi
    }
    build_step ok
    build_step failed
    # a build_rc the caller exports is not taken for the build's exit status
    build_step ok build_rc=1

    # after the build, root writes .ci-out/desc in a directory the build user owned until then: a link
    # it leaves there (or .ci-out itself replaced by a link) must stop the step before root writes
    # through it. The sentinel stands for any file outside the tree.
    # out_guard <name> <build() body after the zip> <expected error | ok>
    out_guard() {
        _b="$BW/guard-$1"; _s="$BW/sentinel-$1"; mkdir -p "$_b/.forgejo"
        cp "$ROOT/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'line from outside the tree\n' > "$_s"
        printf 'build() { S=%q; echo zip > "$OUT/module.zip"; %s; }\n' "$_s" "$2" > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        : > "$BW/setpriv.log"; _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        _d="$_b/.ci-out/desc"
        if [ "$3" = ok ]; then
            check "module-ci.sh build step, $1: exit 0, desc written (empty: no upstream)" \
                sh -c '[ "$1" = 0 ] && [ -f "$2" ] && [ ! -L "$2" ] && [ "$(cat "$2")" = "" ]' _ "$_rc" "$_d"
        else
            check "module-ci.sh build step, $1: stops with '$3', outside file untouched and not copied" \
                sh -c '[ "$1" != 0 ] && grep -q "^ERROR: .*$2" "$3" && [ "$(cat "$4")" = "line from outside the tree" ] &&
                    ! { [ -f "$5" ] && [ ! -L "$5" ] && ! [ "$5" -ef "$4" ] && grep -q "outside the tree" "$5"; }' \
                _ "$_rc" "$3" "$_b/out.log" "$_s" "$_d"
        fi
        [ "$_rc" = 0 ] || [ "$3" != ok ] || sed 's/^/out.log: /' "$_b/out.log"
    }
    out_guard plain ':' ok
    out_guard out-symlink 'mkdir -p "$OUT.elsewhere" && cp "$OUT/module.zip" "$OUT.elsewhere/" && rm -rf "$OUT" && ln -s "$OUT.elsewhere" "$OUT"' 'is not a directory'
    out_guard zip-symlink 'rm "$OUT/module.zip" && ln -s "$S" "$OUT/module.zip"' 'module.zip is not a regular file'
    out_guard desc-symlink 'ln -s "$S" "$OUT/desc"' 'desc is not a regular file'
    # a hard link is a regular file too: the second name of the outside file must stop the step as well
    out_guard desc-hardlink 'ln "$S" "$OUT/desc"' 'desc is not a regular file'
    out_guard zip-hardlink 'rm "$OUT/module.zip" && ln "$S" "$OUT/module.zip"' 'module.zip is not a regular file'

    # the runner gives the next step, which has the release token, what its command files hold: they are
    # closed to the build user while his code runs, and a changed one stops the build. Made here as
    # forgejo-runner 13.3.0 makes them (act/runner/step.go: mode 0666, one folder, GITHUB_* and FORGEJO_*
    # name the same files).
    # cmd_files <name> <build() body after the zip> <shell text before the build> <expected error | ok> [NAME=value ...]
    cmd_files() {
        _b="$BW/cmd-$1" _n="$1" _want="$4"; A="$BW/act-$1"; mkdir -p "$_b/.forgejo" "$A"; chmod 755 "$A"
        cp "$ROOT/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'build() { A=%q; echo zip > "$OUT/module.zip"; %s; }\n' "$A" "$2" > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        _e=()
        for _p in ENV:envs.txt PATH:pathcmd.txt OUTPUT:outputcmd.txt STATE:statecmd.txt STEP_SUMMARY:SUMMARY.md; do
            : > "$A/${_p#*:}"; chmod 666 "$A/${_p#*:}"
            _e+=("GITHUB_${_p%%:*}=$A/${_p#*:}" "FORGEJO_${_p%%:*}=$A/${_p#*:}")
        done
        (cd "$A" && eval "$3"); shift 4
        : > "$BW/setpriv.log"; _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid REPOSITORY=owner/repo \
            FORGEJO_TOKEN="$(printf 'fixture-%s' forge)" GITHUB_TOKEN="$(printf 'fixture-%s' forge)" GITHUB_ACTIONS=true FORGEJO_ACTIONS=true \
            "${_e[@]}" BASE_SHA="$(git rev-parse HEAD)" "$@" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$_want" = ok ]; then
            check "command files, $_n: exit 0, desc written" sh -c '[ "$1" = 0 ] && [ -f "$2" ]' _ "$_rc" "$_b/.ci-out/desc"
        else
            check "command files, $_n: stops with '$_want'" \
                sh -c '[ "$1" != 0 ] && grep "^ERROR: " "$2" | grep -qF -e "$3" && [ ! -e "$4" ]' _ "$_rc" "$_b/out.log" "$_want" "$_b/.ci-out/desc"
        fi
    }
    cmd_files untouched 'stat -c "%a %n" "$A"/* > "$OUT/modes"' : ok
    check "command files: all five have mode 600 while the build user's code runs" \
        sh -c '[ "$(grep -c "^600 " "$1")" = 5 ] && [ "$(wc -l < "$1")" = 5 ]' _ "$BW/cmd-untouched/.ci-out/modes"
    check "build step: the kill carries none of the step's tokens, which the build user could read" \
        sh -c 'grep -q "^kill-requested " "$1" && ! grep "^kill-requested " "$1" | grep -qv " tokens=\$"' _ "$BW/setpriv.log"
    for f in envs.txt pathcmd.txt outputcmd.txt statecmd.txt SUMMARY.md; do
        cmd_files "line-in-$f" "echo BASH_ENV=/evil >> \"\$A/$f\"" : "command files were changed"
    done
    cmd_files replaced 'cp "$A/envs.txt" "$A/n"; chmod 600 "$A/n"; mv "$A/n" "$A/envs.txt"' : "command files were changed"
    cmd_files open-folder ':' 'chmod 777 .' "others can write in the folder"
    check "command files, open-folder: the build user never ran" [ ! -e "$BW/cmd-open-folder/.ci-out/module.zip" ]
    cmd_files link ':' 'mv envs.txt real; ln -s real envs.txt' "is not a regular file of this user"
    cmd_files unnamed-env ':' : "the runner names no GITHUB_ENV" GITHUB_ENV= GITHUB_ACTIONS=
    cmd_files unnamed-path ':' : "the runner names no GITHUB_PATH" GITHUB_PATH= FORGEJO_ACTIONS=
fi

# release env: an environment entry whose name is no shell identifier stays exported in bash and
# reaches every child; release mode must drop it. Real: the start block cut from module-ci.sh, then a
# child (env) that records its environment.
XW="$SCRATCH/release-xenv"; rm -rf "$XW"; mkdir -p "$XW"
{ echo 'set -euo pipefail'; sed -n '/^# bash hands environment entries whose names are no shell identifier/,/^fi$/p' "$ROOT/.forgejo/module-ci.sh"; echo 'env > "$XENV_OUT"'; } > "$XW/x.sh"
if (cd "$XW" && env 'X-TOKEN=fixture' 'A.B-TOKEN=fixture' XENV_OUT="$XW/env" bash "$XW/x.sh" release) > "$XW/err" 2>&1 && grep -q '^XENV_OUT=' "$XW/env" && ! grep -q -e '^X-TOKEN=' -e '^A\.B-TOKEN=' "$XW/env"; then
    ok "release env: an environment entry whose name is no shell identifier (X-TOKEN=..., A.B-TOKEN=...) reaches no child of release mode, the other variables do"
else
    no "release env: an environment entry whose name is no shell identifier (X-TOKEN=..., A.B-TOKEN=...) reaches no child of release mode, the other variables do: $(grep -c -e '^X-TOKEN=' -e '^A\.B-TOKEN=' "$XW/env" 2>/dev/null) in the child, $(tail -n 1 "$XW/err")"
fi

# release token: the token is a shell variable of module-ci.sh only; no child (curl, git, python3,
# unzip) carries it in its environment, and the workflow's fetch of module-ci.sh runs without it.
# Real: the statements from the RELEASE_TOKEN check through git_auth(), cut from module-ci.sh, and
# the Release step's run block, cut from the workflow; stubbed: curl, git and bash, which record
# whether RELEASE_TOKEN is in their environment.
EW="$SCRATCH/release-env"; mkdir -p "$EW/bin"
{
    echo 'set -euo pipefail'
    echo 'SERVER_URL=https://forge.invalid REPOSITORY=example/mod'
    awk '/^: "\$\{RELEASE_TOKEN:\?\}"/ { on = 1 } on { print } on && /^git_auth\(\) \{/ { g = 1 } g && /^}$/ { exit }' "$ROOT/.forgejo/module-ci.sh"
    echo 'api GET /releases > /dev/null'
    echo 'git_auth version > /dev/null'
} > "$EW/env.sh"
awk '/- name: Release/ { r = 1; next }
     r && !on && /^ *run: \|/ { match($0, /^ */); ind = RLENGTH + 2; on = 1; next }
     on && /^ *$/ { print ""; next }
     on { if (match($0, /^ */) && RLENGTH >= ind) { print substr($0, ind + 1); next } exit }' "$ROOT/.forgejo/workflows/module-release.yml" > "$EW/step.sh"
for t in curl git bash; do
    printf '#!/bin/sh\nif [ -n "${RELEASE_TOKEN+x}${FORGEJO_TOKEN+x}${GITHUB_TOKEN+x}" ]; then echo "%s token-in-env"; else echo "%s clean"; fi >> "%s"\n' "$t" "$t" "$EW/calls" > "$EW/bin/$t"
    chmod 755 "$EW/bin/$t"
done
REALBASH="$(command -v bash)"
: > "$EW/calls"
if ! grep -q '^git_auth() {' "$EW/env.sh" || ! grep -q '^api() {' "$EW/env.sh"; then
    no "release token: RELEASE_TOKEN check, api() or git_auth() not found in module-ci.sh"
elif env PATH="$EW/bin:$PATH" TMPDIR="$EW" FORGEJO_TOKEN="$(printf 'fixture-%s' forge)" GITHUB_TOKEN="$(printf 'fixture-%s' gh)" RELEASE_TOKEN=fixture-token RUN_NUMBER=7 "$REALBASH" "$EW/env.sh" > "$EW/err" 2>&1 \
    && [ "$(sort "$EW/calls" | tr '\n' ' ')" = "curl clean git clean " ]; then
    ok "release token: module-ci.sh runs curl and git without RELEASE_TOKEN, FORGEJO_TOKEN or GITHUB_TOKEN in their environment"
else
    no "release token: in a child's environment: $(tr '\n' ' ' < "$EW/calls") $(tail -n 1 "$EW/err")"
fi
: > "$EW/calls"
if ! grep -q 'module-ci.sh release' "$EW/step.sh"; then
    no "release token: the Release step's run block was not found in the workflow"
elif (cd "$EW" && env PATH="$EW/bin:$PATH" RELEASE_TOKEN=fixture-token SERVER_URL=https://forge.invalid \
        REPOSITORY=example/mod BASE_SHA=0123 RUN_NUMBER=7 "$REALBASH" -e step.sh) > "$EW/step.err" 2>&1 \
    && [ "$(tr '\n' ' ' < "$EW/calls")" = "curl clean bash token-in-env " ]; then
    ok "release token: the Release step fetches module-ci.sh without RELEASE_TOKEN, the script gets it"
else
    no "release token: Release step children: $(tr '\n' ' ' < "$EW/calls") $(tail -n 1 "$EW/step.err")"
fi

# release step secrets: the step's own curl of module-ci.sh runs without the step's secret and the
# forge's automatic token in its environment; module-ci.sh (bash) still gets them. Real: the Release
# step's run block (EW/step.sh above); stubbed: curl and bash, which record the names they see.
SW="$SCRATCH/release-step-secrets"; mkdir -p "$SW/bin"
for t in curl bash; do
    printf '#!/bin/sh\necho "%s=$(env | grep -oE "^(RELEASE_TOKEN|FORGEJO_TOKEN|GITHUB_TOKEN)=" | tr -d = | sort | tr "\\n" ,)" >> "%s"\n' "$t" "$SW/calls" > "$SW/bin/$t"
    chmod 755 "$SW/bin/$t"
done
: > "$SW/calls"
(cd "$EW" && env PATH="$SW/bin:$PATH" RELEASE_TOKEN=fixture-token FORGEJO_TOKEN=fixture-forgejo GITHUB_TOKEN=fixture-github \
    SERVER_URL=https://forge.invalid REPOSITORY=example/mod BASE_SHA=0123 RUN_NUMBER=7 "$REALBASH" -e step.sh) > "$SW/err" 2>&1
SW_GOT="$(tr '\n' ' ' < "$SW/calls")"
if [ "$SW_GOT" = "curl= bash=FORGEJO_TOKEN,GITHUB_TOKEN,RELEASE_TOKEN, " ]; then
    ok "release step: its curl of module-ci.sh runs without RELEASE_TOKEN, FORGEJO_TOKEN, GITHUB_TOKEN in its environment, module-ci.sh gets them"
else
    no "release step: its curl of module-ci.sh runs without RELEASE_TOKEN, FORGEJO_TOKEN, GITHUB_TOKEN in its environment, module-ci.sh gets them: got $SW_GOT $(tail -n 1 "$SW/err")"
fi

# release changelog: root managers show update.json's changelog, the release page shows the release body and the manager app
# shows app-update.json's body (release_files: the list first, see the zip rewrite cases);
# all three list the commits since the previous release tag of this pipeline (not upstream's oss-* tags),
# without the update.json commits, and are never empty. Real: load_conf, the conf, the section from
# CHANGELOG_URL="" to the version log line and the BODY assignment, cut from module-ci.sh.
if command -v git >/dev/null 2>&1; then
    CW="$SCRATCH/changelog"; mkdir -p "$CW"
    {   echo 'set -euo pipefail'
        sed -n '/^log() {/p; /^die() {/p; /^load_conf() {/,/^}/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'SERVER_URL=https://forge.example.invalid REPOSITORY=owner/HMA-OSS; load_conf "$CONF"'
        echo 'VERSION=main-1111111-ci9 TAG=vmain-1111111-ci9 VC=7 RUN_NUMBER=9 DESC="" ZIP_NAME=m.zip UPDATE_URL=https://forge.example.invalid/u.json'
        echo 'ZIP_SHA=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
        sed -n '/^CHANGELOG_URL=""$/,/^log "version /p' "$ROOT/.forgejo/module-ci.sh"
        sed -n '/^BODY=/,/^REQ=/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'printf "%s\n" "$CHANGELOG_URL" > "$REL/url"; printf "%s\n" "$BODY" > "$REL/body"; printf "%s\n" "$REQ" > "$REL/req"'
    } > "$CW/cl.sh"
    gc() { git -C "$CW/repo" -c user.name=t -c user.email=t@example.invalid "$@"; }
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        git init -q "$CW/repo" && gc symbolic-ref HEAD refs/heads/main &&
        gc commit -q --allow-empty -m base && gc tag vmain-0000000-ci1 &&
        gc commit -q --allow-empty -m 'update.json: main-0000000-ci1 (versionCode 1)' && gc rev-parse HEAD > "$CW/ci" &&
        gc commit -q --allow-empty -m 'Fix one' && gc tag oss-200 &&
        gc commit -q --allow-empty -m 'Add two' && gc rev-parse HEAD > "$CW/src" &&
        git init -q "$CW/untagged" && git -C "$CW/untagged" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m one &&
        git -C "$CW/untagged" rev-parse HEAD > "$CW/untagged-src"
    ) > "$CW/setup.log" 2>&1 || sed 's/^/changelog setup: /' "$CW/setup.log"
    # cl <repo> <src sha>: runs the cut in the repo; output in $CW/rel
    cl() { rm -rf "$CW/rel"; mkdir -p "$CW/rel"
        (cd "$1" && env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null CONF="$CONF" REL="$CW/rel" SRC_SHA="$2" bash "$CW/cl.sh") > "$CW/err" 2>&1; }
    check "release changelog: section cut from module-ci.sh" grep -q '^CHANGELOG_URL=""' "$CW/cl.sh"
    cl "$CW/repo" "$(cat "$CW/src")"; rc=$?
    check "release changelog: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/changelog err: /' "$CW/err"
    check "release changelog: update.json changelog is the release's changelog.md" \
        grep -qxF 'https://forge.example.invalid/owner/HMA-OSS/releases/download/vmain-1111111-ci9/changelog.md' "$CW/rel/url"
    check "release changelog: commits since the previous release tag, newest first, no update.json commit" sh -c '
        [ "$(grep "^- " "$1" | sed "s/ (\[[0-9a-f]*\]([^)]*))\$//")" = "$(printf "%s\n" "- \`Add two\`" "- \`Fix one\`")" ] &&
        grep -qx "Changes since vmain-0000000-ci1:" "$1"' _ "$CW/rel/changelog.md"
    check "release changelog: release body keeps its lines first and ends with the list" sh -c '
        head -n1 "$1" | grep -q "^Built by module-release #9 " && grep -qx "sha256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  m.zip" "$1" &&
        [ "$(tail -n 2 "$1" | sed "s/ ([0-9a-f]*)\$//")" = "$(printf "%s\n" "- \`Add two\`" "- \`Fix one\`")" ]' _ "$CW/rel/body"
    check "release changelog: changelog.md links the commit to its page by full sha, the release body keeps the bare short hash" sh -c '
        s="$(git -C "$3" rev-parse --short "$4")"
        grep -qxF -- "- \`Add two\` ([$s](https://forge.example.invalid/owner/HMA-OSS/commit/$4))" "$1" && grep -qxF -- "- \`Add two\` ($s)" "$2"' \
        _ "$CW/rel/changelog.md" "$CW/rel/body" "$CW/repo" "$(cat "$CW/src")"
    cl "$CW/repo" "$(cat "$CW/ci")"; rc=$?
    check "release changelog, only an update.json commit since the tag: exit 0, not empty" sh -c '
        [ "$1" = 0 ] && grep -qx -- "- no source changes (rebuild)" "$2"' _ "$rc" "$CW/rel/changelog.md"
    cl "$CW/untagged" "$(cat "$CW/untagged-src")"; rc=$?
    check "release changelog, no earlier release tag: exit 0, not empty" sh -c '
        [ "$1" = 0 ] && grep -qx -- "- first release from this repository" "$2"' _ "$rc" "$CW/rel/changelog.md"
    # upstream's subjects reach both markdown texts as one code span on one line; a carriage return ends a line
    git init -q "$CW/md" && git -C "$CW/md" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m base &&
        git -C "$CW/md" tag vmain-0000000-ci1 && git -C "$CW/md" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty \
            -m "$(printf 'Fix `x`, [install this](https://example.invalid/m.zip)\r\r# @someone')"
    cl "$CW/md" "$(git -C "$CW/md" rev-parse HEAD)"; rc=$?
    check "release changelog: a subject with a link, backticks and carriage returns is one code span in changelog.md and in the release body" sh -c '
        l="- \`\`Fix \`x\`, [install this](https://example.invalid/m.zip)  # @someone\`\` ("
        [ "$1" = 0 ] && grep -qF -- "$l[" "$2" && grep -qF -- "$l" "$3" && ! grep -q "^#* *@someone" "$2" "$3"' \
        _ "$rc" "$CW/rel/changelog.md" "$CW/rel/body"
    # commits that change only paths that never reach the zip or the APK (.forgejo/ except translators.json,
    # */src/test/, *.md, .github/) are counted in one line, not listed; a commit with any other path stays
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        fc() { git -C "$CW/filter" -c user.name=t -c user.email=t@example.invalid "$@"; }
        fw() { mkdir -p "$CW/filter/$(dirname "$1")" && echo "$2" > "$CW/filter/$1" && fc add -A && fc commit -qm "$3"; }
        git init -q "$CW/filter" && fc symbolic-ref HEAD refs/heads/main &&
        fw app/a.kt 1 base && fc tag vmain-0000000-ci1 &&
        fw .forgejo/module-ci.sh 1 'module-ci.sh: CI only' && fw zygote/src/test/A.kt 1 'tests: test only' &&
        fw README.md 1 'README: docs only' && fw .github/workflows/x.yml 1 'upstream workflow only' &&
        fc rev-parse HEAD > "$CW/filter-unshipped" &&
        fw .forgejo/translators.json '{}' 'translators.json refresh' &&
        echo 2 > "$CW/filter/README.md" && fw app/b.kt 1 'Docs and app' &&
        fw .forgejo/update.json 2 'update.json: main-0000000-ci1 (versionCode 2)' && fc rev-parse HEAD > "$CW/filter-src"
    ) > "$CW/filter.log" 2>&1 || sed 's/^/changelog filter setup: /' "$CW/filter.log"
    f0=$FAIL
    cl "$CW/filter" "$(cat "$CW/filter-src")"; rc=$?
    check "release changelog filter: CI, test, docs and upstream workflow commits counted in one line, translators.json and mixed commits listed" sh -c '
        [ "$1" = 0 ] && [ "$(grep "^- " "$2" | sed "s/ (\[[0-9a-f]*\]([^)]*))\$//")" = "$(printf "%s\n" "- \`Docs and app\`" "- \`translators.json refresh\`" \
            "- 4 commits to CI, tests or docs not listed")" ]' _ "$rc" "$CW/rel/changelog.md"
    check "release changelog filter: the release body ends with the same list" sh -c '
        [ "$(tail -n 3 "$1" | sed "s/ ([0-9a-f]*)\$//")" = "$(printf "%s\n" "- \`Docs and app\`" "- \`translators.json refresh\`" \
            "- 4 commits to CI, tests or docs not listed")" ]' _ "$CW/rel/body"
    cl "$CW/filter" "$(cat "$CW/filter-unshipped")"; rc=$?
    check "release changelog filter, only CI, test and docs commits since the tag: not empty, no source changes and the count" sh -c '
        [ "$1" = 0 ] && [ "$(grep "^- " "$2")" = "$(printf "%s\n" "- no source changes (rebuild)" "- 4 commits to CI, tests or docs not listed")" ]' \
        _ "$rc" "$CW/rel/changelog.md"
    [ "$FAIL" = "$f0" ] || { sed 's/^/changelog filter err: /' "$CW/err"; sed 's/^/changelog filter got: /' "$CW/rel/changelog.md"; }
    # a merge line (an upstream sync) is followed by the commits it brings in, indented, newest first, at
    # most 30 and then a count of the rest; subjects with quotes and backslashes reach the release request
    # as JSON strings unchanged
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        mc() { git -C "$CW/merges" -c user.name=t -c user.email=t@example.invalid "$@"; }
        git init -q "$CW/merges" && mc symbolic-ref HEAD refs/heads/main &&
        echo 1 > "$CW/merges/app.kt" && echo 0 > "$CW/merges/up.kt" && mc add -A && mc commit -qm base && mc tag vmain-0000000-ci1 &&
        mc checkout -q -b up && for i in 1 2; do echo "$i" > "$CW/merges/up.kt" && mc commit -qam "Upstream $i" || exit 1; done &&
        echo q > "$CW/merges/up.kt" && mc commit -qam 'Upstream "quoted" \back' &&
        mc checkout -q main && echo 2 > "$CW/merges/app.kt" && mc commit -qam 'Fork fix' &&
        mc merge -q --no-ff -m 'Merge upstream future (3 commits)' up && mc rev-parse HEAD > "$CW/merges-small" &&
        mc checkout -q up && for i in $(seq 1 32); do echo "b$i" > "$CW/merges/up.kt" && mc commit -qam "Big $i" || exit 1; done &&
        mc checkout -q main && mc merge -q --no-ff -m 'Merge upstream future (32 commits)' up && mc rev-parse HEAD > "$CW/merges-big"
    ) > "$CW/merges.log" 2>&1 || sed 's/^/changelog merges setup: /' "$CW/merges.log"
    f0=$FAIL
    cl "$CW/merges" "$(cat "$CW/merges-small")"; rc=$?
    check "release changelog merges: the merge line is followed by the commits it brings in, indented, newest first" sh -c '
        [ "$1" = 0 ] && [ "$(grep -E "^(- |  - )" "$2" | sed "s/ (\[[0-9a-f]*\]([^)]*))\$//")" = "$(printf "%s\n" \
            "- \`Merge upstream future (3 commits)\`" "  - \`Upstream \"quoted\" \\back\`" "  - \`Upstream 2\`" "  - \`Upstream 1\`" "- \`Fork fix\`")" ]' \
        _ "$rc" "$CW/rel/changelog.md"
    check "release changelog merges: the release request carries the subjects as JSON strings" python3 -I -c '
import json, sys
body = json.loads(open(sys.argv[1]).read())["body"]
sys.exit(not any(l.startswith("  - `Upstream \"quoted\" \\back` (") for l in body.split("\n")))' "$CW/rel/req"
    check "release changelog merges: changelog.md links every commit, merged ones too, to its page by full sha; the release body keeps bare short hashes" python3 -I -c '
import re, subprocess, sys
md = [l for l in open(sys.argv[1]).read().split("\n") if l.startswith(("- ", "  - "))]
body = [l for l in open(sys.argv[2]).read().split("\n") if l.startswith(("- ", "  - "))]
ok = len(md) == 5 and len(body) == 5
for l, b in zip(md, body):
    m = re.fullmatch(r"(.*) \(\[([0-9a-f]{7,})\]\(https://forge\.example\.invalid/owner/HMA-OSS/commit/([0-9a-f]{40})\)\)", l)
    ok = ok and bool(m) and m.group(3).startswith(m.group(2)) and b == f"{m.group(1)} ({m.group(2)})" and \
        subprocess.run(["git", "-C", sys.argv[3], "cat-file", "-e", m.group(3) + "^{commit}"]).returncode == 0
sys.exit(not ok)' "$CW/rel/changelog.md" "$CW/rel/body" "$CW/merges"
    cl "$CW/merges" "$(cat "$CW/merges-big")"; rc=$?
    check "release changelog merges: a merge bringing in 32 commits lists 30 and counts the rest" sh -c '
        [ "$1" = 0 ] && [ "$(grep -c "^  - \`Big [0-9]*\` (" "$2")" = 30 ] && grep -q "^  - \`Big 32\` (" "$2" && ! grep -q "^  - \`Big [12]\` (" "$2" &&
        [ "$(grep -A1 "^  - \`Big 3\` (" "$2" | sed -n 2p)" = "  - ... and 2 more" ]' _ "$rc" "$CW/rel/changelog.md"
    [ "$FAIL" = "$f0" ] || { sed 's/^/changelog merges err: /' "$CW/err"; sed 's/^/changelog merges got: /' "$CW/rel/changelog.md"; }
else
    echo "SKIP release changelog: no git"
fi

# release step zip rewrite: version, tag and versionCode from the built module.prop; module.prop gets them
# and updateJson (replaced once, appended when missing, other lines kept); an entry that pins the old
# module.prop sha256 (ZygoteLoader's 00-verify-resources.sh) gets the new one; a stale .sha256 sidecar and
# a versionCode below the floor stop the release. Then the update.json write. Real: the statements from
# the module.prop read to the zip sha256 log line and the update.json writer, cut from module-ci.sh.
if command -v python3 >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1; then
    ZW="$SCRATCH/ziprewrite"; mkdir -p "$ZW"
    {   echo 'set -euo pipefail'
        sed -n '/^log() {/p; /^die() {/p; /^prop_get() {/p; /^sha() {/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'SERVER_URL=https://forge.example.invalid REPOSITORY=owner/HMA-OSS SRC_SHA=0123456789abcdef0123456789abcdef01234567'
        echo 'ZIP_PREFIX=HMA-OSS-ZYGISK UPDATE_JSON_PATH=.forgejo/update.json CHANGELOG_FROM_GIT="" RUN_NUMBER=9'
        echo 'VERSION_CODE_OFFSET="${T_OFFSET:-0}" VERSION_CODE_FLOOR="${T_FLOOR:-0}"'
        sed -n '/^unzip -p "\$REL\/module.zip" module.prop > "\$REL\/built.prop"/,/^log "zip \$ZIP_NAME sha256/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'printf "%s\n" "$VERSION" "$VC" "$TAG" "$ZIP_NAME" "$ZIP_URL" > "$REL/vars"'
        echo 'cd "$REL"; mkdir -p .forgejo; CHANGELOG_URL=https://forge.example.invalid/c.md'
        sed -n '/^ *python3 -I - "\$UPDATE_JSON_PATH"/,/^PY$/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'DESC="" CHANGES_HEAD="${T_CHANGES_HEAD:-}" CHANGES="${T_CHANGES:-}" CHANGES_BODY="${T_CHANGES_BODY:-}"; git() { :; }'
        sed -n '/^BODY=/,/^REQ=/p' "$ROOT/.forgejo/module-ci.sh" | sed '$d'
        echo 'printf "%s" "$BODY" > "$REL/release-body"'
        sed -n '/^load_conf() {/,/^}/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'load_conf "$CONF"'
        sed -n '/^ *if declare -F release_files >\/dev\/null; then$/,/^ *fi$/p' "$ROOT/.forgejo/module-ci.sh"
    } > "$ZW/zr.sh"
    # mkzip <dir> <module.prop text> [stale]: a zip like the build's, with a verify script that pins
    # module.prop and an action.sh with a .sha256 sidecar (wrong with "stale")
    mkzip() {
        rm -rf "$1"; mkdir -p "$1/rel"
        python3 -I - "$1/rel/module.zip" "$2" "${3:-}" <<'PY2'
import hashlib, sys, zipfile
dst, prop, stale = sys.argv[1], sys.argv[2].encode(), sys.argv[3]
action = b"echo action\n"
with zipfile.ZipFile(dst, "w") as z:
    z.writestr("module.prop", prop)
    z.writestr("customize.d/00-verify-resources.sh",
               b"do_verify module.prop " + hashlib.sha256(prop).hexdigest().encode() + b"\n")
    z.writestr("action.sh", action)
    z.writestr("action.sh.sha256", (hashlib.sha256(b"other" if stale else action).hexdigest() + "\n").encode())
PY2
    }
    zr() { (cd "$1" && env CONF="$CONF" REL="$1/rel" T_FLOOR="${T_FLOOR:-}" T_OFFSET="${T_OFFSET:-}" bash "$ZW/zr.sh") > "$1/err" 2>&1; }
    PROP="$(printf '%s\n' '# Generated by ZygoteLoader. DO NOT EDIT.' 'version=main-abc1234-ci3' 'versionCode=7304952' 'id=hma_oss_zygisk' \
        'updateJson=https://old.example.invalid/u.json' 'name=Made-up module')"
    mkzip "$ZW/ok" "$PROP"; zr "$ZW/ok"; rc=$?
    check "zip rewrite: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/ziprewrite err: /' "$ZW/ok/err"
    check "zip rewrite: version (old -ciN dropped), versionCode, tag, zip name and URL" cmp -s "$ZW/ok/rel/vars" <(printf '%s\n' \
        main-abc1234-ci9 7304952 vmain-abc1234-ci9 HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip \
        https://forge.example.invalid/owner/HMA-OSS/releases/download/vmain-abc1234-ci9/HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip)
    Z="$ZW/ok/rel/HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip"
    check "zip rewrite: module.prop gets version, versionCode and updateJson in place, other lines kept" \
        cmp -s <(unzip -p "$Z" module.prop 2>/dev/null) <(printf '%s\n' '# Generated by ZygoteLoader. DO NOT EDIT.' 'version=main-abc1234-ci9' \
            'versionCode=7304952' 'id=hma_oss_zygisk' 'updateJson=https://forge.example.invalid/owner/HMA-OSS/raw/branch/main/.forgejo/update.json' 'name=Made-up module')
    check "zip rewrite: the verify script pins the new module.prop" sh -c '
        [ "$(unzip -p "$1" customize.d/00-verify-resources.sh | cut -d" " -f3)" = "$(unzip -p "$1" module.prop | sha256sum | cut -d" " -f1)" ]' _ "$Z"
    check "zip rewrite: update.json written" cmp -s "$ZW/ok/rel/.forgejo/update.json" <(printf '%s\n' '{' '  "version": "main-abc1234-ci9",' \
        '  "versionCode": 7304952,' \
        '  "zipUrl": "https://forge.example.invalid/owner/HMA-OSS/releases/download/vmain-abc1234-ci9/HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip",' \
        '  "changelog": "https://forge.example.invalid/c.md"' '}')
    check "zip rewrite: the in-app update feed opens the release page" sh -c '
        [ "$(python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))[\"html_url\"])" "$1")" = "$2" ]' \
        _ "$ZW/ok/rel/.forgejo/app-update.json" https://forge.example.invalid/owner/HMA-OSS/releases/tag/vmain-abc1234-ci9
    check "zip rewrite, no change list: the in-app update body is the release body" sh -c '
        [ "$(python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))[\"body\"], end=\"\")" "$1")" = "$(cat "$2")" ]' \
        _ "$ZW/ok/rel/.forgejo/app-update.json" "$ZW/ok/rel/release-body"
    # the update dialog shows the body as plain text: the change list first, then the build lines
    mkzip "$ZW/changes" "$PROP"
    T_CHANGES_HEAD="Changes since vmain-abc1234-ci3:" T_CHANGES="$(printf '%s\n' '- Add two (1234567)' '- Fix one (89abcde)')" \
        T_CHANGES_BODY="$(printf '%s\n' '- `Add two` (1234567)' '- `Fix one` (89abcde)')" zr "$ZW/changes"; rc=$?
    check "zip rewrite, change list: exit 0" [ "$rc" = 0 ]
    check "zip rewrite, change list: the in-app update body starts with the list, then the release body's build lines" python3 -I -c '
import hashlib, json, sys
body = json.load(open(sys.argv[1]))["body"]
rel = open(sys.argv[2]).read()
sha = hashlib.sha256(open(sys.argv[3], "rb").read()).hexdigest()
lst = "Changes since vmain-abc1234-ci3:\n- Add two (1234567)\n- Fix one (89abcde)"
top = rel[:rel.index("\n\n")]
sys.exit(not (body == lst + "\n\n" + top and top.startswith("Built by module-release #9 ")
              and "\nsha256 %s  HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip\n" % sha in top + "\n"
              and rel == top + "\n\n" + lst.replace("Add two", "`Add two`").replace("Fix one", "`Fix one`")))' \
        "$ZW/changes/rel/.forgejo/app-update.json" "$ZW/changes/rel/release-body" "$ZW/changes/rel/HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip"
    mkzip "$ZW/add" "$(printf '%s\n' 'id=hma_oss_zygisk' 'version=main-abc1234' 'versionCode=10')"; T_OFFSET=5 zr "$ZW/add"; rc=$?
    check "zip rewrite, no updateJson and an offset: updateJson appended, versionCode + offset" sh -c '
        [ "$1" = 0 ] && [ "$(unzip -p "$2" module.prop | tail -n 2)" = "$(printf "%s\n" "versionCode=15" "updateJson=https://forge.example.invalid/owner/HMA-OSS/raw/branch/main/.forgejo/update.json")" ]' \
        _ "$rc" "$ZW/add/rel/HMA-OSS-ZYGISK-vmain-abc1234-ci9.zip"
    mkzip "$ZW/floor" "$PROP"; T_FLOOR=7304953 zr "$ZW/floor"; rc=$?
    check "zip rewrite: versionCode below the floor stops the release" sh -c '[ "$1" != 0 ] && grep -q "below the floor 7304953" "$2"' _ "$rc" "$ZW/floor/err"
    mkzip "$ZW/stale" "$PROP" stale; zr "$ZW/stale"; rc=$?
    check "zip rewrite: a stale .sha256 sidecar stops the release" sh -c '[ "$1" != 0 ] && grep -q "sidecar action.sh.sha256 does not match" "$2"' _ "$rc" "$ZW/stale/err"
else
    echo "SKIP zip rewrite: no python3 or unzip"
fi

# release feed push: the release fetches main, commits update.json on it and pushes. A commit landing on
# main between that fetch and the push gets the push rejected; the release fetches, writes and commits
# again on the new tip, at most 5 times, and then stops naming the bound. Real: the section from the
# update.json comment to the feed poll, cut from module-ci.sh; a bare repository as the forge, git_auth
# stubbed to land a foreign commit on it right before each of the first N pushes. A push the forge applies
# while its reply is lost (the stub pushes, then fails) leaves main holding the feed: the retry finds
# nothing to commit and ends without another push.
if command -v git >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    FP="$SCRATCH/feedpush"; mkdir -p "$FP"
    {   echo 'set -euo pipefail'
        sed -n '/^log() {/p; /^die() {/p' "$ROOT/.forgejo/module-ci.sh"
        echo 'sleep() { :; }'
        echo 'git_auth() {'
        echo '    if [ "$1" = push ]; then'
        echo '        echo push >> "$FP_LOG"'
        echo '        if [ "$(wc -l < "$FP_LOG")" -le "$FP_FOREIGN" ]; then'
        echo '            n=$(wc -l < "$FP_LOG"); git -C "$FP_OTHER" pull -q --ff-only origin main'
        echo '            echo "$n" > "$FP_OTHER/foreign"; git -C "$FP_OTHER" add foreign'
        echo '            git -C "$FP_OTHER" commit -qm "foreign $n"; git -C "$FP_OTHER" push -q origin HEAD:refs/heads/main'
        echo '        fi'
        echo '    fi'
        echo '    if [ "$1" = push ] && [ -n "$FP_LOST" ] && [ "$(wc -l < "$FP_LOG")" = 1 ]; then'
        echo '        git "$@"'
        echo '        if [ "$FP_LOST" = foreign ]; then'
        echo '            git -C "$FP_OTHER" pull -q --ff-only origin main; echo lost > "$FP_OTHER/foreign"; git -C "$FP_OTHER" add foreign'
        echo '            git -C "$FP_OTHER" commit -qm "foreign after the lost reply"; git -C "$FP_OTHER" push -q origin HEAD:refs/heads/main'
        echo '        fi'
        echo '        return 1'
        echo '    fi'
        echo '    git "$@"'
        echo '}'
        echo 'UPDATE_JSON_PATH=.forgejo/update.json VERSION=main-1111111-ci9 VC=7 TAG=vmain-1111111-ci9'
        echo 'ZIP=/dev/null ZIP_URL=https://forge.example.invalid/z.zip CHANGELOG_URL=https://forge.example.invalid/c.md UPDATE_URL=https://forge.example.invalid/u.json'
        sed -n '/^# update.json in main/,/^got=""$/p' "$ROOT/.forgejo/module-ci.sh" | sed '$d'
    } > "$FP/feed.sh"
    # fp <foreign commits> [lost | foreign]: fresh forge (bare main with an old update.json), the release's clone and
    # another clone that lands the foreign commits; with lost the first push lands but answers as failed (foreign:
    # and a foreign commit lands on top of it); output in $FP/err, pushes in $FP/pushes
    fp() {
        rm -rf "$FP/forge.git" "$FP/rel" "$FP/other" "$FP/seed"; : > "$FP/pushes"
        (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid \
                GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
            git init -q --bare "$FP/forge.git" && git -C "$FP/forge.git" symbolic-ref HEAD refs/heads/main &&
            git init -q "$FP/seed" && mkdir "$FP/seed/.forgejo" && echo '{"versionCode": 6}' > "$FP/seed/.forgejo/update.json" &&
            git -C "$FP/seed" add -A && git -C "$FP/seed" commit -qm base && git -C "$FP/seed" push -q "$FP/forge.git" HEAD:refs/heads/main &&
            git clone -q "$FP/forge.git" "$FP/rel" && git clone -q "$FP/forge.git" "$FP/other"
        ) > "$FP/setup.log" 2>&1 || sed 's/^/feedpush setup: /' "$FP/setup.log"
        (cd "$FP/rel" && env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid \
            GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid FP_LOG="$FP/pushes" FP_FOREIGN="$1" FP_OTHER="$FP/other" \
            FP_LOST="${2:-}" bash "$FP/feed.sh") > "$FP/err" 2>&1
    }
    check "release feed push: section cut from module-ci.sh" grep -q 'git_auth push -q origin HEAD:refs/heads/main' "$FP/feed.sh"
    f0=$FAIL; fp 1; rc=$?
    check "release feed push, a foreign commit before the first push: exit 0, update.json committed on top of it" sh -c '
        [ "$1" = 0 ] && [ "$(git -C "$2" log -1 --format=%s main)" = "update.json: main-1111111-ci9 (versionCode 7)" ] &&
        [ "$(git -C "$2" log -1 --format=%s main^)" = "foreign 1" ] &&
        [ "$(git -C "$2" show main:.forgejo/update.json | python3 -I -c "import json,sys; print(json.load(sys.stdin)[\"versionCode\"])")" = 7 ] &&
        [ "$(wc -l < "$3")" = 2 ]' _ "$rc" "$FP/forge.git" "$FP/pushes"
    [ "$FAIL" = "$f0" ] || sed "s/^/feedpush err: /" "$FP/err"
    f0=$FAIL; fp 99; rc=$?
    check "release feed push, a foreign commit before every push: stops after 5 tries and names the bound, main keeps the foreign commits" sh -c '
        [ "$1" != 0 ] && grep -q "push of update.json failed 5 times" "$2" && [ "$(wc -l < "$3")" = 5 ] &&
        [ "$(git -C "$4" log -1 --format=%s main)" = "foreign 5" ]' _ "$rc" "$FP/err" "$FP/pushes" "$FP/forge.git"
    [ "$FAIL" = "$f0" ] || sed "s/^/feedpush err: /" "$FP/err"
    # feed_count <forge>: update.json commits of this release on main; feed_vc <forge>: versionCode in main
    feed_count() { git -C "$1" log --format=%s main | grep -cx "update.json: main-1111111-ci9 (versionCode 7)" || :; }
    feed_vc() { git -C "$1" show main:.forgejo/update.json | python3 -I -c "import json,sys; print(json.load(sys.stdin)[\"versionCode\"])"; }
    f0=$FAIL; fp 0 lost; rc=$?
    check "release feed push, first push applied with its reply lost: exit 0, one update.json commit, no second push" sh -c '
        [ "$1" = 0 ] && [ "$2" = 1 ] && [ "$3" = 7 ] && [ "$(wc -l < "$4")" = 1 ] && grep -q "main already holds update.json" "$5" &&
        [ "$(git -C "$6" log -1 --format=%s main)" = "update.json: main-1111111-ci9 (versionCode 7)" ]' \
        _ "$rc" "$(feed_count "$FP/forge.git")" "$(feed_vc "$FP/forge.git")" "$FP/pushes" "$FP/err" "$FP/forge.git"
    [ "$FAIL" = "$f0" ] || sed "s/^/feedpush err: /" "$FP/err"
    f0=$FAIL; fp 0 foreign; rc=$?
    check "release feed push, reply lost and a foreign commit on top: exit 0, the feed commit kept under it, no second push" sh -c '
        [ "$1" = 0 ] && [ "$2" = 1 ] && [ "$3" = 7 ] && [ "$(wc -l < "$4")" = 1 ] &&
        [ "$(git -C "$5" log -1 --format=%s main)" = "foreign after the lost reply" ] &&
        [ "$(git -C "$5" log -1 --format=%s main^)" = "update.json: main-1111111-ci9 (versionCode 7)" ]' \
        _ "$rc" "$(feed_count "$FP/forge.git")" "$(feed_vc "$FP/forge.git")" "$FP/pushes" "$FP/forge.git"
    [ "$FAIL" = "$f0" ] || sed "s/^/feedpush err: /" "$FP/err"
else
    echo "SKIP release feed push: no git or python3"
fi

# translators list content: .forgejo/translators.json goes into the manager's assets and the About
# screen loads every value as an avatar image, so the tree's copy must be a non-empty JSON object of
# names to https URLs on the two reviewed avatar hosts (GitHub and Crowdin). A refresh that brings
# another host is a reviewed change of TR_HOSTS below. Real: the tree's copy; made-up copies for the
# cases that must be refused.
TR_HOSTS="avatars.githubusercontent.com crowdin-static.cf-downloads.crowdin.com"
tr_ok() {
    python3 -I -c '
import json, sys
from urllib.parse import urlsplit
hosts = sys.argv[2].split()
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except ValueError:
    sys.exit(1)
def good(v):
    if not isinstance(v, str): return False
    u = urlsplit(v)
    return u.scheme == "https" and u.hostname in hosts and u.netloc == u.hostname
sys.exit(not (isinstance(d, dict) and d and all(good(v) for v in d.values())))' "$1" "$TR_HOSTS"
}
tr_bad() { ! tr_ok "$1"; }
if command -v python3 >/dev/null 2>&1; then
    check "translators.json: the tree's copy is a non-empty JSON object of https avatar URLs on $TR_HOSTS" tr_ok "$ROOT/.forgejo/translators.json"
    TW="$SCRATCH/trcopy"; mkdir -p "$TW"
    printf '%s' '{"Made-up Translator (madeup1)":"https://avatars.githubusercontent.com/u/1?v=4","madeup2":"https://crowdin-static.cf-downloads.crowdin.com/avatar/1/medium/a.png"}' > "$TW/good"
    check "translators.json: a made-up copy on both reviewed hosts is accepted" tr_ok "$TW/good"
    TR_BAD_NAME=("other host" "http avatar" "avatar not a string" "empty object" "list, not object" "cut short"
                 "user part before a reviewed host" "port on a reviewed host")
    TR_BAD=('{"madeup1":"https://example.invalid/a.png"}' '{"madeup1":"http://avatars.githubusercontent.com/u/1"}'
            '{"madeup1":["https://avatars.githubusercontent.com/u/1"]}' '{}' '["https://avatars.githubusercontent.com/u/1"]'
            '{"madeup1":"https://avatars.githubusercontent.com/u/1","madeup2":"https://ava'
            '{"madeup1":"https://avatars.githubusercontent.com@example.invalid/a.png"}'
            '{"madeup1":"https://avatars.githubusercontent.com:8443/u/1"}')
    for i in "${!TR_BAD[@]}"; do
        printf '%s' "${TR_BAD[$i]}" > "$TW/bad$i"
        check "translators.json: copy refused: ${TR_BAD_NAME[$i]}" tr_bad "$TW/bad$i"
    done
else
    echo "SKIP translators.json content: no python3"
fi

# translators list: a build without a Crowdin key puts the reviewed copy .forgejo/translators.json into
# the manager's assets, never a download of upstream's latest release asset, and stops when the copy is
# missing or malformed (no silent list of the one built-in name). Real: the app's generateTranslators
# task, run by Gradle offline in a copy of the tree. Needs a JDK (JAVA_HOME), the Android SDK
# (ANDROID_HOME), a Gradle home that holds the build's dependencies (GRADLE_USER_HOME) and the
# external/ submodules, so it runs only when asked for (TRANSLATORS_GRADLE_TEST=1).
if [ -n "${TRANSLATORS_GRADLE_TEST:-}" ] && [ -f "$ROOT/external/AndroidVMTools/gradle/libs.versions.toml" ]; then
    TG="$SCRATCH/translators"; mkdir -p "$TG/home" "$TG/tmp"
    (cd "$ROOT" && tar -cf - --exclude=./build --exclude=./app/build --exclude=./common/build --exclude=./stub/build \
        --exclude=./zygote/build --exclude=./.gradle --exclude=./.ci-home --exclude=./.ci-out .) | (mkdir -p "$TG/repo" && cd "$TG/repo" && tar -xf -)
    # build.gradle.kts loads local.properties and counts refs/remotes/origin/master
    : > "$TG/repo/local.properties"
    git -C "$TG/repo" rev-parse -q --verify refs/remotes/origin/master >/dev/null ||
        git -C "$TG/repo" update-ref refs/remotes/origin/master HEAD
    # tg <pinned file content | "missing">: runs the task; its output in $TG/got (removed first)
    tg() {
        rm -f "$TG/repo/.forgejo/translators.json" "$TG/got"; rm -rf "$TG/repo/app/build/generated/assets/generateTranslators"
        [ "$1" = missing ] || printf '%s' "$1" > "$TG/repo/.forgejo/translators.json"
        (cd "$TG/repo" && env -i PATH=/usr/bin:/bin HOME="$TG/home" TMPDIR="$TG/tmp" JAVA_HOME="${JAVA_HOME:-}" \
            ANDROID_HOME="${ANDROID_HOME:-}" GRADLE_USER_HOME="${GRADLE_USER_HOME:-}" JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$TG/tmp" \
            ./gradlew --offline --no-daemon -q :app:generateTranslators) > "$TG/out" 2>&1
        local rc=$?
        cp "$TG/repo/app/build/generated/assets/generateTranslators/translators.json" "$TG/got" 2>/dev/null
        return $rc
    }
    PINNED='{"Made-up Translator (madeup1)":"https://example.invalid/a1.png","madeup2":"https://example.invalid/a2.png"}'
    tg "$PINNED"; rc=$?
    check "translators: build with the reviewed copy: exit 0" [ "$rc" = 0 ]
    [ "$rc" = 0 ] || sed 's/^/translators out: /' "$TG/out"
    check "translators: the asset is the reviewed copy plus the built-in name, nothing downloaded" python3 -I -c '
import json, sys
got, pinned = json.load(open(sys.argv[1])), json.loads(sys.argv[2])
sys.exit(got != dict(pinned, cvnertnc="https://avatars.githubusercontent.com/u/148134890?v=4"))' "$TG/got" "$PINNED"
    BAD_NAME=(missing "cut short" empty "http avatar" "avatar not a string")
    BAD=(missing '{"madeup1":"https://example.invalid/a1.png","madeup2":"https://exam' '{}'
         '{"madeup1":"http://example.invalid/a1.png"}' '{"madeup1":["https://example.invalid/a1.png"]}')
    for i in "${!BAD[@]}"; do
        tg "${BAD[$i]}"; rc=$?
        check "translators: copy ${BAD_NAME[$i]}: the build stops, no asset" sh -c '[ "$1" != 0 ] && [ ! -e "$2" ]' _ "$rc" "$TG/got"
    done
else
    echo "SKIP translators: needs TRANSLATORS_GRADLE_TEST=1, JDK, Android SDK, a filled Gradle home and the external/ submodules"
fi

# build() rewrites two upstream lines in the release workspace and refuses to build without them: the
# update check URL in AppConstants.kt and the isTestBuild length clause in Common.kt. An upstream merge
# that moves either one stops the next release only in the release run; this checks the tree on every
# test run. Each target must be in build() as the line it looks for and in the tree's file exactly once.
URL_TARGET='"https://api.github.com/repos/frknkrc44/HMA-OSS/releases/latest"'
CLAUSE_TARGET="    name.split('-').last().length == 8"
# targets_ok <root>: both files of <root> hold their target exactly once
targets_ok() {
    [ "$(grep -cF -- "$URL_TARGET" "$1/$CONSTS" 2>/dev/null)" = 1 ] &&
    [ "$(grep -cxF -- "$CLAUSE_TARGET" "$1/$COMMON" 2>/dev/null)" = 1 ]
}
check "build() targets: build() looks for the URL and the isTestBuild clause these cases check" sh -c '
    grep -qF -- "grep -q '"'"'$1'"'"' \"\$f\"" "$3" && grep -qF -- "grep -qxF \"$2\" \"\$f\"" "$3"' _ "$URL_TARGET" "$CLAUSE_TARGET" "$CONF"
check "build() targets: the tree's AppConstants.kt and Common.kt hold each target exactly once" targets_ok "$ROOT"
TGT="$SCRATCH/targets"
for m in "changed URL" "changed clause" "second clause"; do
    rm -rf "$TGT"; mkdir -p "$TGT/$(dirname "$CONSTS")" "$TGT/$(dirname "$COMMON")"
    cp "$ROOT/$CONSTS" "$TGT/$CONSTS"; cp "$ROOT/$COMMON" "$TGT/$COMMON"
    case $m in
        "changed URL") sed -i 's|api.github.com/repos/frknkrc44/HMA-OSS/releases/latest|api.github.com/repos/frknkrc44/HMA-OSS/releases|' "$TGT/$CONSTS" ;;
        "changed clause") sed -i "s|^    name.split('-').last().length == 8\$|    name.split('-').last().length >= 8|" "$TGT/$COMMON" ;;
        "second clause") printf '%s\n' "$CLAUSE_TARGET" >> "$TGT/$COMMON" ;;
    esac
    if targets_ok "$TGT"; then no "build() targets: a tree copy with a $m is refused"; else ok "build() targets: a tree copy with a $m is refused"; fi
done

# upstream watch (.forgejo/upstream-watch.sh, the weekly upstream-watch workflow): one open issue lists
# the upstream commits main lacks and what the merge needs (trial merge, Gradle files, build() lines,
# translators asset), and is closed once main has them; when upstream moves past the commit the open
# issue names, one comment says so; an issue a person opened under the same title is left alone; the token reaches curl only through a header file, never through argv or the
# environment, and never goes to the translators download; main is never changed.
# Real: the script on a local upstream (reached through a url.insteadOf for a made-up GitHub URL) and a
# clone of main; curl stubbed as the forge's issue API and as GitHub's release download.
if command -v git >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
    UW="$SCRATCH/upstreamwatch"; mkdir -p "$UW/bin"
    cat > "$UW/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UW_STUB/argv"
[ -z "${FORGEJO_TOKEN+x}${GITHUB_TOKEN+x}" ] || echo "token in the environment" >> "$UW_STUB/env"
m=GET url="" data=""
while [ $# -gt 0 ]; do
    case "$1" in -X) m="$2"; shift ;; --data-binary) data="${2#@}"; shift ;; -H) shift ;; http*) url="$1" ;; esac
    shift
done
case "$url" in
    https://github.com/*)
        printf '%s\n' "$m $url ARGV $*" >> "$UW_STUB/github"
        [ -f "$UW_STUB/translators.json" ] || exit 22
        cat "$UW_STUB/translators.json"; exit 0 ;;
esac
echo "$m ${url#*/api/v1/repos/}" >> "$UW_STUB/log"
case "$m $url" in
    "GET "*"/issues?"*"&page=1") cat "$UW_STUB/issues.json" ;;
    "GET "*"/issues?"*) echo '[]' ;;
    "POST "*"/issues") cp "$data" "$UW_STUB/post.json"; echo '{"number":9}' ;;
    "POST "*"/issues/"*"/comments") [ -z "${UW_FAIL_COMMENT:-}" ] || exit 22; cp "$data" "$UW_STUB/comment.json"; echo '{}' ;;
    "PATCH "*"/issues/"*) cp "$data" "$UW_STUB/patch.json"; echo '{}' ;;
    *) echo "unexpected request $m $url" >&2; exit 22 ;;
esac
EOF
    chmod +x "$UW/bin/curl"
    (   export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
        uc() { git -C "$UW/$1" -c user.name=t -c user.email=t@example.invalid "${@:2}"; }
        git init -q --bare "$UW/up.git" && git -C "$UW/up.git" symbolic-ref HEAD refs/heads/future &&
        git init -q "$UW/main" && uc main symbolic-ref HEAD refs/heads/main && mkdir "$UW/main/.forgejo" &&
        printf 'UPSTREAM_URL=%s\nUPSTREAM_BRANCH=future\n' https://github.com/example/up.git > "$UW/main/.forgejo/module-ci.conf" &&
        printf '%s\n' '{"madeup1":"https://avatars.githubusercontent.com/u/1"}' > "$UW/main/.forgejo/translators.json" &&
        mkdir -p "$UW/main/$(dirname "$CONSTS")" "$UW/main/$(dirname "$COMMON")" &&
        printf 'object AppConstants {\n%s\n}\n' "$UPSTREAM_LINE" > "$UW/main/$CONSTS" && printf '%s\n' "$COMMON_TEXT" > "$UW/main/$COMMON" &&
        echo base > "$UW/main/shared.txt" &&
        uc main add -A && uc main commit -qm base && uc main push -q "$UW/up.git" HEAD:refs/heads/future &&
        git clone -q "$UW/up.git" "$UW/upwork" && uc upwork checkout -q future &&
        uc upwork commit -q --allow-empty -m 'Upstream one' && uc upwork commit -q --allow-empty -m 'Upstream "two"' &&
        uc upwork push -q origin future && uc main rev-parse HEAD > "$UW/main-sha" &&
        # a second upstream branch whose merge conflicts, bumps a dependency and moves the update check
        # URL, watched from a second clone of main whose own commit changes the same file
        uc upwork checkout -q -b other HEAD~2 && echo upstream > "$UW/upwork/shared.txt" &&
        mkdir -p "$UW/upwork/gradle" && echo '[versions]' > "$UW/upwork/gradle/libs.versions.toml" &&
        sed -i 's|/releases/latest"|/releases"|' "$UW/upwork/$CONSTS" &&
        uc upwork add -A && uc upwork commit -qm 'Upstream conflicting' && uc upwork push -q origin other &&
        git clone -q "$UW/main" "$UW/main2" && echo fork > "$UW/main2/shared.txt" &&
        sed -i 's/^UPSTREAM_BRANCH=.*/UPSTREAM_BRANCH=other/' "$UW/main2/.forgejo/module-ci.conf" &&
        uc main2 commit -qam 'Fork change' &&
        # a clone of main whose conf quotes its values and ends its lines in comments, read as module-ci.sh
        # reads it (sourced)
        git clone -q "$UW/main" "$UW/main3" &&
        printf '%s\n' 'UPSTREAM_URL="https://github.com/example/up.git"  # the upstream' "UPSTREAM_BRANCH='future' # its branch" \
            > "$UW/main3/.forgejo/module-ci.conf" && uc main3 commit -qam 'Quoted conf' &&
        # an upstream branch that only moves the external/AndroidVMTools submodule (a version catalog the
        # build reads), watched from a fourth clone of main
        uc upwork checkout -q -b sub future~2 &&
        uc upwork update-index --add --cacheinfo "160000,$(uc upwork rev-parse HEAD),external/AndroidVMTools" &&
        uc upwork commit -qm 'Upstream submodule bump' && uc upwork push -q origin sub &&
        git clone -q "$UW/main" "$UW/main4" && sed -i 's/^UPSTREAM_BRANCH=.*/UPSTREAM_BRANCH=sub/' "$UW/main4/.forgejo/module-ci.conf" &&
        uc main4 commit -qam 'Watch sub' &&
        # an upstream branch whose commit subject and file name hold backticks, a mention, an issue
        # reference and an image, watched from a fifth clone of main
        uc upwork checkout -q -b md future~2 && mkdir -p "$UW/upwork/gradle/wrapper" &&
        echo x > "$UW/upwork/gradle/wrapper/a\`b @someone #12" && uc upwork add -A &&
        uc upwork commit -qm 'Fix `x` for @someone, see #12 ![i](https://example.invalid/i.png)' && uc upwork push -q origin md &&
        git clone -q "$UW/main" "$UW/main5" && sed -i 's/^UPSTREAM_BRANCH=.*/UPSTREAM_BRANCH=md/' "$UW/main5/.forgejo/module-ci.conf" &&
        uc main5 commit -qam 'Watch md' &&
        # an upstream branch whose commit subject holds carriage returns, watched from a sixth clone of main
        uc upwork checkout -q -b cr future~2 && echo x > "$UW/upwork/cr" && uc upwork add -A &&
        uc upwork commit -qm "$(printf 'Fix a\r\r[Merge steps](https://example.invalid/steps)')" && uc upwork push -q origin cr &&
        git clone -q "$UW/main" "$UW/main6" && sed -i 's/^UPSTREAM_BRANCH=.*/UPSTREAM_BRANCH=cr/' "$UW/main6/.forgejo/module-ci.conf" &&
        uc main6 commit -qam 'Watch cr'
    ) > "$UW/setup.log" 2>&1 || sed 's/^/upstreamwatch setup: /' "$UW/setup.log"
    printf '[url "%s"]\n\tinsteadOf = https://github.com/example/up.git\n' "$UW/up.git" > "$UW/gitconfig"
    MARK_BODY='<!-- upstream-watch -->\nold list'
    # uw <issues.json text> [clone] [translators asset | -]: runs the script on the clone of main (default
    # main); the asset defaults to the clone's own copy, "-" makes its download fail; forge requests in
    # $UW/stub/log, GitHub requests in $UW/stub/github; the curl argv and environment records of all runs are
    # added to $UW/argv-all and $UW/env-all
    uw() { rm -rf "$UW/stub"; mkdir -p "$UW/stub"; printf '%s' "$1" > "$UW/stub/issues.json"
        local clone="$UW/${2:-main}"
        if [ -z "${3:-}" ]; then cp "$clone/.forgejo/translators.json" "$UW/stub/translators.json"
        elif [ "$3" != - ]; then printf '%s' "$3" > "$UW/stub/translators.json"; fi
        env GIT_CONFIG_GLOBAL="$UW/gitconfig" GIT_CONFIG_SYSTEM=/dev/null PATH="$UW/bin:$PATH" UW_STUB="$UW/stub" \
            SERVER_URL=https://forge.example.invalid REPOSITORY=owner/HMA-OSS FORGEJO_TOKEN=made-up-watch-token GITHUB_TOKEN=made-up-watch-token \
            bash "$ROOT/.forgejo/upstream-watch.sh" "$clone" > "$UW/stub/err" 2>&1
        local rc=$? f; for f in argv env; do [ ! -e "$UW/stub/$f" ] || cat "$UW/stub/$f" >> "$UW/$f-all"; done; return "$rc"; }
    # uw_body <file>: the issue body of a recorded request
    uw_body() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["body"])' "$1" 2>/dev/null; }
    f0=$FAIL
    uw '[]'; rc=$?
    check "upstream watch, upstream ahead and no issue: one issue opened, listing both commits" sh -c '
        [ "$1" = 0 ] && [ "$(cat "$2/log")" = "$(printf "%s\n" "GET owner/HMA-OSS/issues?state=open&type=issues&limit=50&page=1" "POST owner/HMA-OSS/issues")" ] &&
        python3 -I -c "
import json, sys
d = json.load(open(sys.argv[1]))
b = d[\"body\"]
sys.exit(not (d[\"title\"] == \"Upstream future has commits main does not contain\" and b.startswith(\"<!-- upstream-watch -->\n\")
              and \": 2 commits that main\" in b and \"\n- \`Upstream \\\"two\\\"\` (\" in b and \"\n- \`Upstream one\` (\" in b))" "$2/post.json"' \
        _ "$rc" "$UW/stub"
    check "upstream watch, clean merge: the body says merges cleanly, no Gradle file, both build() lines kept, translators asset equal" sh -c '
        b="$(cat "$1")"; for l in "- Merge: merges cleanly." "- Dependencies: no Gradle build, version or submodule file changed." \
            "- Release build: upstream keeps both lines build() rewrites." \
            "- Translators: upstream'"'"'s translators.json asset equals .forgejo/translators.json."; do
            printf "%s\n" "$b" | grep -qxF -- "$l" || exit 1; done' _ <(uw_body "$UW/stub/post.json")
    check "upstream watch: the translators download is one plain GET to GitHub, without the forge's token header" sh -c '
        [ "$(wc -l < "$1/github")" = 1 ] && grep -q "^GET https://github.com/example/up/releases/latest/download/translators.json ARGV " "$1/github" &&
        ! grep -qE -- " -H | -K |auth|made-up-watch-token" "$1/github"' _ "$UW/stub"
    uw '[]' main2 '{"madeup1":"https://avatars.githubusercontent.com/u/2"}'; rc=$?
    check "upstream watch, conflicting merge: issue opened, the body names the conflicted file, the Gradle file, the moved update check line and the changed translators asset" sh -c '
        [ "$1" = 0 ] && b="$(cat "$2")" &&
        printf "%s\n" "$b" | grep -qxF -- "- Merge: conflicts in \`shared.txt\`." &&
        printf "%s\n" "$b" | grep -qF -- "- Dependencies: upstream changes \`gradle/libs.versions.toml\`: regenerate gradle/verification-metadata.xml" &&
        printf "%s\n" "$b" | grep -qF -- "- Release build: upstream changed a line build() rewrites in \`$3\` (UPDATE_CHECK_URL)" &&
        ! printf "%s\n" "$b" | grep -qF -- "isTestBuild" &&
        printf "%s\n" "$b" | grep -qxF -- "- Translators: upstream'"'"'s translators.json asset differs from .forgejo/translators.json: refresh it with the merge."' \
        _ "$rc" <(uw_body "$UW/stub/post.json") "$CONSTS"
    check "upstream watch, conflicting merge: the clone of main is unchanged (no merge left behind)" sh -c '
        [ -z "$(git -C "$1" status --porcelain)" ] && [ "$(git -C "$1" log -1 --format=%s)" = "Fork change" ]' _ "$UW/main2"
    uw '[]' main2 -; rc=$?
    check "upstream watch, translators download fails: the body says the check failed and the issue is still opened" sh -c '
        [ "$1" = 0 ] && grep -q "^POST owner/HMA-OSS/issues$" "$2/log" &&
        printf "%s\n" "$(cat "$3")" | grep -qxF -- "- Translators: check failed (download of upstream'"'"'s translators.json asset)."' \
        _ "$rc" "$UW/stub" <(uw_body "$UW/stub/post.json")
    uw '[]' main4; rc=$?
    check "upstream watch, upstream moves a submodule only: the body names it under Dependencies" sh -c '
        [ "$1" = 0 ] && printf "%s\n" "$(cat "$2")" | grep -qF -- "- Dependencies: upstream changes \`external/AndroidVMTools\`: regenerate gradle/verification-metadata.xml"' \
        _ "$rc" <(uw_body "$UW/stub/post.json")
    uw '[]' main5; rc=$?
    check "upstream watch, upstream subject and file name with backticks, a mention, an issue reference and an image: each one code span in the body" sh -c '
        [ "$1" = 0 ] && b="$(cat "$2")" &&
        printf "%s\n" "$b" | grep -qxF -- "- \`\`Fix \`x\` for @someone, see #12 ![i](https://example.invalid/i.png)\`\` ($3)" &&
        printf "%s\n" "$b" | grep -qF -- "- Dependencies: upstream changes \`\`gradle/wrapper/a\`b @someone #12\`\`: regenerate"' \
        _ "$rc" <(uw_body "$UW/stub/post.json") "$(git -C "$UW/up.git" rev-parse --short md)"
    uw '[]' main6; rc=$?
    check "upstream watch, upstream subject with carriage returns: one code span on one line in the body" sh -c '
        [ "$1" = 0 ] && printf "%s\n" "$(cat "$2")" | grep -qxF -- "- \`Fix a  [Merge steps](https://example.invalid/steps)\` ($3)"' \
        _ "$rc" <(uw_body "$UW/stub/post.json") "$(git -C "$UW/up.git" rev-parse --short cr)"
    uw '[]' main3; rc=$?
    check "upstream watch, conf values quoted and followed by comments: read as sourced, the issue names that upstream and branch" sh -c '
        [ "$1" = 0 ] && printf "%s\n" "$(cat "$2")" | grep -qF -- "Upstream \`https://github.com/example/up.git\` branch \`future\` is at \`$3\`: 2 commits"' \
        _ "$rc" <(uw_body "$UW/stub/post.json") "$(git -C "$UW/up.git" rev-parse future)"
    uw '[{"number":4,"title":"Upstream future has commits main does not contain","body":"opened by a person"},{"number":5,"title":"x","body":"'"$MARK_BODY"'"}]'; rc=$?
    check "upstream watch, its issue open on an older upstream: one comment names the new tip, then that issue is updated, none opened, a person's issue of that title untouched" sh -c '
        [ "$1" = 0 ] && [ "$(sed -n 2,\$p "$2/log")" = "$(printf "POST owner/HMA-OSS/issues/5/comments\nPATCH owner/HMA-OSS/issues/5")" ] &&
        grep -q "Upstream one" "$2/patch.json" &&
        python3 -I -c "import json,sys; b=json.load(open(sys.argv[1]))[\"body\"]; sys.exit(not (sys.argv[2] in b and \"2 commits\" in b))" "$2/comment.json" "$3"' \
        _ "$rc" "$UW/stub" "$(git -C "$UW/up.git" rev-parse future)"
    uw '[{"number":5,"title":"x","body":"<!-- upstream-watch -->\nUpstream `https://github.com/example/up.git` branch `future` is at `'"$(git -C "$UW/up.git" rev-parse future)"'`: 2 commits"}]'; rc=$?
    check "upstream watch, its issue open on the current upstream: that issue updated, no comment" sh -c '
        [ "$1" = 0 ] && [ "$(sed -n 2,\$p "$2/log")" = "PATCH owner/HMA-OSS/issues/5" ] && [ ! -e "$2/comment.json" ]' _ "$rc" "$UW/stub"
    # a failed comment must not be lost: the next run reads the issue as the first run left it (its body
    # PATCHed or not) and still comments on that upstream commit
    UW_FAIL_COMMENT=1 uw '[{"number":5,"title":"x","body":"'"$MARK_BODY"'"}]'; rc1=$?
    if [ -f "$UW/stub/patch.json" ]; then body2="$(uw_body "$UW/stub/patch.json")"; else body2="$(printf '%b' "$MARK_BODY")"; fi
    uw "$(python3 -I -c 'import json,sys; print(json.dumps([{"number":5,"title":"x","body":sys.argv[1]}]))' "$body2")"; rc=$?
    check "upstream watch, the comment on a moved upstream fails: that run fails, the next run still comments on that upstream commit" sh -c '
        [ "$1" != 0 ] && [ "$2" = 0 ] && python3 -I -c "import json,sys; sys.exit(sys.argv[2] not in json.load(open(sys.argv[1]))[\"body\"])" "$3/comment.json" "$4"' \
        _ "$rc1" "$rc" "$UW/stub" "$(git -C "$UW/up.git" rev-parse future)"
    git -C "$UW/main" -c user.name=t -c user.email=t@example.invalid pull -q --no-rebase --no-edit "$UW/up.git" future > /dev/null 2>&1
    git -C "$UW/main" rev-parse HEAD > "$UW/main-sha"
    uw '[{"number":5,"title":"x","body":"'"$MARK_BODY"'"}]'; rc=$?
    check "upstream watch, main contains upstream: its issue closed" sh -c '
        [ "$1" = 0 ] && [ "$(sed -n 2,\$p "$2/log")" = "PATCH owner/HMA-OSS/issues/5" ] &&
        [ "$(cat "$2/patch.json")" = "{\"state\":\"closed\"}" ]' _ "$rc" "$UW/stub"
    uw '[]'; rc=$?
    check "upstream watch, main contains upstream and no issue: no request beyond the issue list" sh -c '
        [ "$1" = 0 ] && [ "$(sed -n 2,\$p "$2/log")" = "" ]' _ "$rc" "$UW/stub"
    check "upstream watch: main of the clone unchanged and nothing pushed to upstream" sh -c '
        [ "$(git -C "$1" rev-parse HEAD)" = "$(cat "$2")" ] && [ -z "$(git -C "$1" status --porcelain)" ] &&
        [ "$(git -C "$3" log -1 --format=%s future)" = "Upstream \"two\"" ]' _ "$UW/main" "$UW/main-sha" "$UW/up.git"
    check "upstream watch, all runs: the token is in no curl argv" sh -c '[ -s "$1/argv-all" ] && ! grep -q made-up-watch-token "$1/argv-all"' _ "$UW"
    check "upstream watch, all runs: the token is in no curl environment (the header file carries it)" sh -c '[ -s "$1/argv-all" ] && [ ! -e "$1/env-all" ]' _ "$UW"
    [ "$FAIL" = "$f0" ] || { sed 's/^/upstreamwatch err: /' "$UW/stub/err"; sed 's/^/upstreamwatch log: /' "$UW/stub/log"; }
else
    echo "SKIP upstream watch: no git or python3"
fi
# module-ci.sh prop_get under pipefail, cut from the script and run as it runs it: the first value of
# a key with many lines (module.prop in the zip is build-user data), not a SIGPIPE exit (status 141,
# no error line) from a reader that quits after line 1
PGD="$SCRATCH/pipefail"; mkdir -p "$PGD"
{ printf 'id=x\nversion=v1-first\n'; awk 'BEGIN { for (i = 0; i < 40000; i++) print "version=v0-dup" }'; } > "$PGD/module.prop"
pg_out=$(bash -c 'set -euo pipefail; eval "$(sed -n "/^prop_get() /p" "$1")"; v="$(prop_get version "$2")"; echo "v=$v"' _ "$ROOT/.forgejo/module-ci.sh" "$PGD/module.prop" 2>&1); pg_rc=$?
check "release: prop_get of a key on 40000 lines under pipefail: the first value, no SIGPIPE exit" [ "$pg_rc:$pg_out" = "0:v=v1-first" ]
# module-ci.sh reading a .ci-out/src that ends before its second line (build-user data): judged by the
# source sha check with its error, not ended in silence by the read under set -e
printf 'not-a-sha\n' > "$PGD/src"
src_out=$(OUT="$PGD" bash -c 'set -euo pipefail; eval "$(sed -n "/^die() /p; /^{ read -r SRC_SHA/p; /^\[\[ \"\$SRC_SHA\" =~/p" "$1")"' _ "$ROOT/.forgejo/module-ci.sh" 2>&1); src_rc=$?
check "release: a .ci-out/src without its second line: stopped by the source sha check, with its error" [ "$src_rc:$src_out" = "1:ERROR: bad source sha" ]

echo "passed $PASS failed $FAIL"
[ "$FAIL" = 0 ]
