<div align="center">
  <h2>HMA-OSS</h2>
  <p>This is a fork with its own releases: get the module from its <a href="https://git.digtvbg.com/ivangotoy/HMA-OSS/releases">releases page</a> and read <a href="#about-this-fork">About this fork</a> before you install it.</p>

  <img src="HideMyAss-OSS.svg" alt="HMA-OSS Logo" style="max-width:360px;width:60%;height:auto;">

  <p>
    <a href="https://github.com/frknkrc44/HMA-OSS" style="text-decoration:none">
      <img src="https://img.shields.io/github/stars/frknkrc44/HMA-OSS?label=Stars&logo=github">
    </a>
    <a href="https://github.com/frknkrc44/HMA-OSS/actions" style="text-decoration:none">
      <img src="https://img.shields.io/github/actions/workflow/status/frknkrc44/HMA-OSS/main.yml?branch=master&logo=github">
    </a>
    <a href="https://github.com/frknkrc44/HMA-OSS/releases/latest" style="text-decoration:none">
      <img src="https://img.shields.io/github/v/release/frknkrc44/HMA-OSS?label=Release">
    </a>
    <a href="https://github.com/frknkrc44/HMA-OSS/releases/latest" style="text-decoration:none">
      <img src="https://img.shields.io/github/downloads/frknkrc44/HMA-OSS/total">
    </a>
    <a href="https://t.me/aerathfuns" style="text-decoration:none">
      <img src="https://img.shields.io/badge/Telegram-Channel-blue.svg?logo=telegram">
    </a>
    <a href="https://choosealicense.com/licenses/gpl-3.0/" style="text-decoration:none">
      <img src="https://img.shields.io/github/license/frknkrc44/HMA-OSS?label=License">
    </a>
  </p>
</div>

---

- **English**
- [中文（简体）](README_zh_CN.md)
- [Türkçe](README_tr.md)
- [日本語](README_ja.md)
- [Indonesia](README_id.md)
- [Português](README_pt.md)
- [Français](README_fr.md)

## About this module

Although it's bad practice to detect the installation of specific apps, not every app using root provides random package name support. In this case, if apps related to root (such as Fake Location and Storage Isolation) are detected, it is tantamount to detecting that the device is rooted.

Additionally, some apps use various loopholes to acquire your app list, in order to use it as fingerprinting data or for other nefarious purposes.

This module can work as an Zygisk module to hide apps or reject app list requests.

## About HMA-OSS

https://github.com/frknkrc44/HMA-OSS/wiki

## I want to contribute translation
You can contribute translation [here](https://crowdin.com/project/frknkrc44-hma-oss).

## Update log
[Reference to the commits page](https://github.com/frknkrc44/HMA-OSS/commits)

## More KernelSU modules

Check out my other great KernelSU modules here: https://git.digtvbg.com/explore/repos?q=kernelsu-module&topic=1

## About this fork

This repository builds HMA-OSS from upstream [frknkrc44/HMA-OSS](https://github.com/frknkrc44/HMA-OSS) (branch `future`, taken in through reviewed merges) and publishes the Zygisk module zip on its [releases page](https://git.digtvbg.com/ivangotoy/HMA-OSS/releases).

### Install

- Download `HMA-OSS-ZYGISK-v<version>.zip` from the releases page and install it with your root manager (Zygisk is required).
- To check a download: `sha256sum HMA-OSS-ZYGISK-v<version>.zip` prints the sha256 that the release notes give for it. The manager app in the zip is signed with this fork's key: `unzip -p HMA-OSS-ZYGISK-v<version>.zip manager.apk > manager.apk && apksigner verify --print-certs manager.apk` (`apksigner` comes with the Android SDK build-tools) prints `certificate SHA-256 digest: 502e6805547cb8750c3498efc473176ca62a503e03273b796182699ca33b830c`.
- The zip carries the manager app (`manager.apk`): a fresh install puts it into the current user, an update replaces it in every user that has it except user 999 (a dual apps space).
- Switching from an upstream build: the manager app here is signed with this fork's key under the same package name (`org.frknkrc44.hma_oss`), and the module answers only a manager signed with that key. Android does not update an app with a package signed by another key, so uninstall the upstream manager app before you install this module.

### Updates

- The module's `updateJson` points at [`.forgejo/update.json`](.forgejo/update.json) of this repository, so the root manager offers each new release.
- Each release lists the commits since the previous release in its `changelog.md` asset, each linked to its commit page; the root manager shows it as the update's changelog, and the release notes end with the same list. Commits that change only the CI scripts, tests or docs (`.forgejo/` except `translators.json`, `*/src/test/`, `*.md`, `.github/`) are not listed one by one: one line counts them. Under an upstream merge line come the upstream commits it brings in (at most 30).
- The manager app checks [`.forgejo/app-update.json`](.forgejo/app-update.json) for a newer release; its update dialog shows the list of changes first, then the release's versionCode, sha256 and updateJson lines, and its button opens the release page with the module zip.

### Where this fork behaves differently from upstream

Besides the release pipeline under `.forgejo/` and the JVM unit tests, the fork keeps these changes in upstream's code that upstream does not have (`git diff upstream/future main` shows all of them). Report a problem with one of these here, everything else upstream. The issue form here is upstream's and asks for a debug version: give the release tag (`v<version>`) as the version.

Module (hooks in system_server):

- Activity starts: a start of a hidden activity is answered the way the system answers a start of an activity that does not exist.
- Broadcasts: a receiver hidden from the sender is skipped through the system's broadcast skip policy on the per-process broadcast queues (the default from Android 14), as if a permission kept it out, instead of the broadcast being rewritten; on the legacy queues a broadcast that replaces a queued one is filtered too.
- Device policy: device and profile owners and the supervision component are hidden in the replies of the device policy service's binder methods, not in its internal owner records, which the service also reads for its own checks.
- Installer: the Play Store itself never gets the faked installer answer, which would give it an installer's rights over every user app; the answers for system apps stay faked. The Play Store's signature in the faked answer is looked up as the system, not as the app that asks first.
- Package manager: `getPackageSetting` is not hooked, so a hidden package always passes through the visibility filter; on Android 13 and later that filter looks up the caller's packages on each query instead of in the cache, so an app installed again into a shared uid counts at once; a hidden name in the native service's `getNamesForUids` is an empty string on every Android version, as the system answers for an unknown uid.
- Sync adapters: the sync adapter types are filtered at the binder methods, where the caller can still be told apart.
- Input method: the spoofed keyboard is resolved by its service, not only by its package (a package can declare several), and the public enabled-subtype-list method is hooked first (from Android 16 the internal one no longer sees the caller); on Android 10-13, whose current and last subtype methods take no user id, the subtype is spoofed for callers in every user, not only in user 0; the enabled subtype list is spoofed for apps of every user too.
- Accessibility: system_server's own accessibility client is never answered as a spoofed caller, and a client an app adds again gets no further death link.
- Settings: the method of a settings call is taken from its place among the arguments, not from the first text that looks like one.
- Preferred activities (Android 10 and 11): the system fills the list and the hidden apps are taken out of it, instead of the list being built by the module.
- Caches: the number of hidden names kept for a caller and the number of uids whose packages are kept have a limit, and the packages of a uid are looked up again after an install.
- Usage stats: the filtered events are returned as a new event list whose string pool is built from the kept events.
- App zygote services: the app zygote flag is set on a copy of the service info, not on the package's own.
- Storage isolation: with the alternative data isolation and system apps skipped, every system app stays out of the storage remount, not only the first one found.
- Service: the status and filter statistics files and a migrated config are replaced through a temporary file and a rename, as upstream does for a saved config, and config and status reach the disk before the rename; the new config is watched after each save; the manager's content provider is released after the service binder is handed over (it kept the manager at foreground priority); start-up waits for the system server's class loader without a time limit and looks up the package manager inside its error handling; exceptions rethrown by the service carry no frame of its reflective call.
- Presets: a package event checks every preset, also for a package that is already in one, and finds a package installed in another user only; a GMS connection found on a package event is saved; system apps never go into the accessibility preset; removed apps are dropped from the known app list at boot.
- Module scripts: the action prints the error of a failed manager install and does not launch the manager after it, and the module.prop reset renames a full copy over the file instead of writing it in place; a user's id is the first one on its line of the user list, not one that stands in the user's name.

Manager app:

- Start: the extras of the Intent that starts the app are dropped, so another app cannot pick the screen it opens with.
- Service connection: one death link per service binder, and the app closes its end of the pipe after a config write.
- Updates come from this repository's feed (see Updates); a malformed feed does not crash the app, and the update dialog shows once per process.
- Backups are written safely, a failed export is reported and keeps the selection, so does editing the app config for new apps from that screen, and restoring honours the settings templates switch; a failed log export is reported as failed.
- Templates and settings templates are never saved under a name that is already taken, an edited setting replaces the original, and settings that share a name across databases are kept.
- Lists: tapping an app opens that app, also after the risky-app warning; the log viewer shows every log level (an unknown one no longer crashes it); the filter statistics refresh every row after re-sorting; preset headers and preset rows keep their own look.
- Launching an app from its settings uses the user that was picked.
- Screens the system re-creates (settings sub-screens, log tabs, per-app settings) come back instead of crashing, and lists, template editors and toolbar menus stop updating with their view.
- A new process starts at the home screen; "force clean env" runs `su` off the main thread and closes the `su` process afterwards.
- The translator list on the About screen comes from a reviewed copy (see Build and test).

Build files:

- `zygote/build.gradle.kts` replaces `/` in the version name where it is part of a file name, as upstream's `app/build.gradle.kts` does.
- `.github/workflows` (not run on this forge): the secrets reach the key step as environment variables, `curl` gets the Telegram bot URL on stdin and prints no verbose log, and the `docs:` check of pull requests reads their title.

### Build and test

- Offline tests of the release scripts and the module shell scripts: `sh .forgejo/tests/run.sh` (needs bash, python3 and base64; the cases that need git, unzip or java are skipped without them, and two kinds run only when asked for: the module-ci.sh build-mode cases with `MODULE_CI_BUILD_TEST=1` as root in a container, the translator-list cases with `TRANSLATORS_GRADLE_TEST=1`, a JDK (`JAVA_HOME`), the Android SDK (`ANDROID_HOME`), a Gradle home that holds the dependencies (`GRADLE_USER_HOME`) and the `external/` submodules). The `tests` workflow ([`.forgejo/workflows/tests.yml`](.forgejo/workflows/tests.yml)) runs them on every push to `main`.
- Upstream watch: [`.forgejo/workflows/upstream-watch.yml`](.forgejo/workflows/upstream-watch.yml) runs weekly and by hand; while upstream `future` has commits that `main` does not contain, it keeps one open issue that lists them and says what the merge needs: whether it merges cleanly (else the conflicted files), which Gradle build, version or submodule files upstream changed (then `gradle/verification-metadata.xml` is regenerated in the merge), whether upstream still has the two lines the release build rewrites, and whether upstream's `translators.json` release asset differs from the reviewed copy ([`.forgejo/upstream-watch.sh`](.forgejo/upstream-watch.sh)); when upstream moves again while the issue is open, it also adds a comment naming the new upstream commit, and it closes the issue once `main` contains them. It uses only the job's automatic token and never merges or pushes.
- Before the Gradle commands below, in a fresh clone: `git submodule update --init --recursive && git update-ref refs/remotes/origin/master HEAD` (the build reads a file of the submodule and counts the commits on that ref, which this repository lacks; the release build does both itself).
- JVM unit tests: `./gradlew :common:testDebugUnitTest :zygote:testDebugUnitTest :app:testDebugUnitTest` (JDK 21, Android SDK, a `local.properties` file (an empty one works) and the usual debug keystore `~/.android/debug.keystore`).
- Module zip: `./gradlew prebuild :app:assemble :zygote:assemble` writes `zygote/build/outputs/magisk/release/*.zip`; the signing key comes from `local.properties` (`storePassword`, `keyAlias`, `keyPassword`, `fileDir`). The release build ([`.forgejo/module-ci.conf`](.forgejo/module-ci.conf) `build()`) runs the JVM unit tests in the same Gradle start (`prebuild :app:assemble :zygote:assemble :app:testDebugUnitTest :common:testDebugUnitTest :zygote:testDebugUnitTest`), so a failing test stops the release; it creates a throwaway debug keystore for them under the build user's home when there is none.
- The translator list on the About screen comes from [`.forgejo/translators.json`](.forgejo/translators.json), a reviewed copy of upstream's `translators.json` release asset, refreshed with each upstream merge; a build without a Crowdin key reads it instead of downloading upstream's latest one and stops when it is missing or malformed.
- Dependencies are checked against [`gradle/verification-metadata.xml`](gradle/verification-metadata.xml). After adding or updating a dependency, regenerate it from an empty Gradle home: `./gradlew --write-verification-metadata sha256 prebuild :app:assemble :zygote:assemble :app:testDebugUnitTest :common:testDebugUnitTest :zygote:testDebugUnitTest`.
