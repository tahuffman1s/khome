#!/bin/sh
# Check that a release zip has everything a khome install needs, in the places the
# installer, launcher and updater expect. Run on the output of "./kodev release
# kindlehf" (or kindlepw2, kindle, pocketbook, pocketbookhf), or of
# platform/eros/package.py.
#   sh tools/khome-tests/check_release_zip.sh khome-kindlehf-v1.2.0.zip
#   sh tools/khome-tests/check_release_zip.sh khome-pocketbook-v1.2.0.zip
ZIP="${1:?usage: check_release_zip.sh <release.zip>}"
PASS=0
FAIL=0
LIST="$(mktemp)"
trap 'rm -f "$LIST"' EXIT
unzip -Z1 "$ZIP" >"$LIST" 2>/dev/null || { echo "Not a readable zip: $ZIP"; exit 1; }

has() { grep -qx -- "$1" "$LIST"; }
check() {
    d="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); echo "  ok   $d"; else FAIL=$((FAIL + 1)); echo "  FAIL $d"; fi
}
content() { unzip -p "$ZIP" "$1" 2>/dev/null; }

name="$(basename "$ZIP")"

# --- a PocketBook package ------------------------------------------------------------
check_pocketbook() {
    K=applications/khome
    check "named khome-<build>-v<version>.zip" sh -c "echo '$name' | grep -Eq '^khome-(pocketbook|pocketbookhf)(-debug)?-v[0-9]+\.[0-9]+\.[0-9]+(-.*)?\.zip$'"
    for f in applications/khome.app system/bin/khome.app \
        $K/reader.lua $K/luajit $K/fbink $K/unpack $K/git-rev $K/khome-version $K/ota/package.index \
        $K/khome/boot-forwarder.sh $K/khome/release.cfg $K/data/ca-bundle.crt \
        $K/plugins/khome.koplugin/main.lua $K/plugins/khome.koplugin/khome_platform.lua \
        $K/plugins/khome.koplugin/khome_pocketbook.lua $K/plugins/khome.koplugin/khome_selfupdate.lua \
        $K/plugins/khomeui.koplugin/main.lua $K/plugins/inkterm.koplugin/main.lua; do
        check "has $f" has "$f"
    done
    check "only applications/ and system/ at the top level" sh -c "! grep -v -E '^(applications|system)/' '$LIST' | grep -q ."
    check "khome's launcher is the only app in the PocketBook's list" sh -c "[ \"\$(grep -c -E '^applications/[^/]+\.app$' '$LIST')\" = 1 ]"
    check "nothing inside the engine folder is named like an app" sh -c "! grep -q -E '^applications/khome/.*\.app$' '$LIST'"
    check "never ships a home screen: starting with the PocketBook is the owner's switch" sh -c "! grep -q -E '^system/bin/(bookshelf|taskmgr|explorer|scanner)\.app$' '$LIST'"
    check "the only file for the PocketBook's system folder is the 'open with' forwarder" sh -c "[ \"\$(grep -E '^system/' '$LIST' | grep -v '/$' | tr '\n' ' ')\" = 'system/bin/khome.app ' ]"
    check "does not ship test tools or specs" sh -c "! grep -q -E '^applications/khome/(tools|spec)/' '$LIST'"
    check "no file names with spaces (the manifest and updater split on them)" sh -c "! grep -q ' ' '$LIST'"
    check "nothing named like KOReader's own files (both can be on one PocketBook)" sh -c "! grep -q -E '^(applications/koreader(/|\.app$)|system/bin/koreader\.app$)' '$LIST'"
    version="$(content $K/khome-version | head -n 1)"
    check "khome version file says v<major>.<minor>.<patch>... ($version)" sh -c "echo '$version' | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+'"
    check "zip name carries that version" sh -c "echo '$name' | grep -qF -- '-$version.zip'"
    repo="$(content $K/khome/release.cfg | sed -n 's/^RELEASE_REPO=//p')"
    check "update channel is set ($repo)" sh -c "[ -n '$repo' ] && [ '$repo' != OWNER/khome ]"
    check "the launcher is complete (ends with the line the forwarder looks for)" sh -c "[ \"\$(unzip -p '$ZIP' applications/khome.app | tail -n 1)\" = '# khome-launcher-end' ]"
    check "the forwarder is khome's, and marked so" sh -c "unzip -p '$ZIP' $K/khome/boot-forwarder.sh | grep -q '^# khome-boot-forwarder'"
    check "the 'open with' forwarder goes to khome's launcher" sh -c "unzip -p '$ZIP' system/bin/khome.app | grep -q 'applications/khome.app'"
    MAN="$(mktemp)"
    content $K/ota/package.index >"$MAN"
    for f in applications/khome.app $K/reader.lua $K/khome/boot-forwarder.sh; do
        check "manifest lists $f" grep -qx -- "$f" "$MAN"
    done
    check "manifest leaves the PocketBook's system folder alone" sh -c "! grep -q '^system/' '$MAN'"
    rm -f "$MAN"
}
# --- an eros package (platform/eros/package.py) ----------------------------------------
check_eros() {
    K=applications/khome
    check "named khome-eros-v<version>.zip" sh -c "echo '$name' | grep -Eq '^khome-eros-v[0-9]+\.[0-9]+\.[0-9]+(-.*)?\.zip$'"
    for f in $K/reader.lua $K/luajit $K/git-rev $K/khome-version $K/data/ca-bundle.crt \
        $K/eros/khome.sh $K/eros/helper.sh $K/eros/init.lua \
        $K/frontend/device/eros/device.lua $K/frontend/device/eros/powerd.lua \
        $K/frontend/device/eros/framebuffer.lua $K/frontend/device/eros/input.lua \
        $K/frontend/device/eros/eink_h.lua \
        $K/plugins/khome.koplugin/main.lua $K/plugins/khomeui.koplugin/main.lua \
        eros/khome.conf.example; do
        check "has $f" has "$f"
    done
    check "only applications/khome/ and eros/ at the top level" sh -c "! grep -v -E '^(applications/khome|eros)/' '$LIST' | grep -q ."
    check "nothing that needs PocketBook's firmware" sh -c "! grep -q -E '^$K/(libs/libinkview-compat\.so|fbdepth|khome-browser|plugins/pocketbooksync\.koplugin)(/|$)' '$LIST'"
    check "does not ship test tools or specs" sh -c "! grep -q -E '^$K/(tools|spec)/' '$LIST'"
    check "no file names with spaces" sh -c "! grep -q ' ' '$LIST'"
    version="$(content $K/khome-version | head -n 1)"
    check "khome version file says v<major>.<minor>.<patch>... ($version)" sh -c "echo '$version' | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+'"
    check "zip name carries that version" sh -c "echo '$name' | grep -qF -- '-$version.zip'"
    check "the engine is the soft-float ARM build eros runs" sh -c "unzip -p '$ZIP' $K/git-rev | grep -q '_pocketbook$'"
}
case "$name" in
    khome-eros*)
        check_eros
        echo
        echo "passed: $PASS  failed: $FAIL"
        [ "$FAIL" -eq 0 ]
        exit $?
        ;;
    khome-pocketbook*)
        check_pocketbook
        echo
        echo "passed: $PASS  failed: $FAIL"
        [ "$FAIL" -eq 0 ]
        exit $?
        ;;
esac

# --- a Kindle package ----------------------------------------------------------------
check "named khome-<build>-v<version>.zip" sh -c "echo '$name' | grep -Eq '^khome-(kindle|kindlehf|kindlepw2|kindle-legacy)(-debug)?-v[0-9]+\.[0-9]+\.[0-9]+(-.*)?\.zip$'"

for f in khome/reader/reader.lua khome/reader/koreader.sh khome/reader/luajit khome/reader/fbink khome/reader/git-rev \
    khome/reader/khome-version khome/reader/ota/package.index \
    khome/reader/plugins/khome.koplugin/main.lua khome/reader/plugins/inkterm.koplugin/main.lua \
    khome/khome.conf khome/khome.cfg.sample khome/release.cfg \
    khome/bin/khome.sh khome/bin/khomelib.sh khome/bin/khomerecovery.sh khome/bin/khomectl.sh khome/bin/khomeupdate.sh \
    documents/khome.sh documents/khome-install.sh documents/khome-update.sh documents/khome-check.sh documents/khome-uninstall.sh \
    extensions/khome/config.xml extensions/khome/menu.json; do
    check "has $f" has "$f"
done

check "does not ship the user's settings file (updates must never replace it)" sh -c "! grep -qx 'khome/khome.cfg' '$LIST'"
check "does not ship test tools or specs" sh -c "! grep -q -E '^khome/reader/(tools|spec)/' '$LIST'"
check "only khome's folders at the top level" sh -c "! grep -v -E '^(khome|documents|extensions)/' '$LIST' | grep -q ."
check "nothing named like KOReader's own files (both can be on one Kindle)" sh -c "! grep -q -E '^(koreader|extensions/koreader)(/|$)' '$LIST'"
check "in documents/ and extensions/, only khome's own items" sh -c "! grep -E '^(documents|extensions)/.' '$LIST' | grep -v -E '^(documents/khome|extensions/khome/)' | grep -q ."
check "no file names with spaces (the manifest and updater split on them)" sh -c "! grep -q ' ' '$LIST'"

version="$(content khome/reader/khome-version | head -n 1)"
check "khome version file says v<major>.<minor>.<patch>... ($version)" sh -c "echo '$version' | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+'"
check "zip name carries that version" sh -c "echo '$name' | grep -qF -- '-$version.zip'"
repo="$(content khome/release.cfg | sed -n 's/^RELEASE_REPO=//p')"
check "update channel is set ($repo)" sh -c "[ -n '$repo' ] && [ '$repo' != OWNER/khome ]"
check "boot job holds the Kindle interface back" sh -c "unzip -p '$ZIP' khome/khome.conf | grep -q '^start on starting lab126_gui'"

# The manifest drives the removal of stale files on update: it must list khome's files too.
MAN="$(mktemp)"
content khome/reader/ota/package.index >"$MAN"
for f in khome/reader/reader.lua khome/bin/khome.sh documents/khome-install.sh extensions/khome/menu.json; do
    check "manifest lists $f" grep -qx -- "$f" "$MAN"
done
rm -f "$MAN"

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
