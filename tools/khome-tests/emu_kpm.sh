#!/bin/sh
# Show the Apps tab with apps from KPM, using a stand-in kpm and a database in KPM's
# own layout (the emulator has neither). Screenshots go to the output folder.
#   sh tools/khome-tests/emu_kpm.sh [-o outdir]
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT=/tmp/khome-emu-out
[ "$1" = -o ] && OUT="$2"
T="$(mktemp -d /tmp/khome-kpm.XXXXXX)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/packages/kterm" "$T/packages/mytool" "$T/books"
: >"$T/packages/kterm/launch.sh"
cat >"$T/kpm" <<EOF
#!/bin/sh
echo "\$*" >>"$T/calls"
printf '\033[32mKindle Package Manager v0.2.4\033[0m\n'
echo "Installed 1 package(s) succesfully."
EOF
chmod +x "$T/kpm"
python3 - "$T/kpm.db" <<'EOF' || exit 1
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
# Schema copied from KPM's src/kpm.c
db.executescript("""
CREATE TABLE repositories (id TEXT PRIMARY KEY NOT NULL, url TEXT NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL) STRICT;
CREATE TABLE packages (repository TEXT NOT NULL REFERENCES repositories(id) ON DELETE CASCADE, id TEXT NOT NULL, name TEXT NOT NULL, author TEXT NOT NULL, description TEXT NOT NULL, PRIMARY KEY (repository, id)) STRICT;
CREATE TABLE artifacts (repository TEXT NOT NULL, id TEXT NOT NULL, url TEXT NOT NULL, version_major INTEGER NOT NULL, version_minor INTEGER NOT NULL, version_patch INTEGER NOT NULL, PRIMARY KEY (repository, id, url)) STRICT;
CREATE TABLE installed_packages (id TEXT PRIMARY KEY NOT NULL, repository TEXT NOT NULL, name TEXT NOT NULL, author TEXT NOT NULL, description TEXT NOT NULL, version_major INTEGER NOT NULL, version_minor INTEGER NOT NULL, version_patch INTEGER NOT NULL, installed_as_dependency INTEGER NOT NULL) STRICT;
INSERT INTO repositories VALUES ('kindlemodding','https://repo.kindlemodding.org/manifest.v2.json','Official KMC Repo','The official KMC repo');
INSERT INTO packages VALUES ('kindlemodding','kterm','kTerm','B. Fabiszewski','A terminal for the Kindle''s own interface.');
INSERT INTO packages VALUES ('kindlemodding','koreader','KOReader','KOReader Team','Ebook reader');
INSERT INTO packages VALUES ('kindlemodding','jobman','Jobman','KindleTweaks','Looks after a jailbroken Kindle.');
INSERT INTO artifacts VALUES ('kindlemodding','kterm','a/kterm_2.6.0.kpkg',2,6,0);
INSERT INTO artifacts VALUES ('kindlemodding','kterm','a/kterm_2.6.1.kpkg',2,6,1);
INSERT INTO artifacts VALUES ('kindlemodding','koreader','a/koreader_2026.7.1.kpkg',2026,7,1);
INSERT INTO artifacts VALUES ('kindlemodding','jobman','a/jobman_1.3.0.kpkg',1,3,0);
INSERT INTO installed_packages VALUES ('kterm','kindlemodding','kTerm','B. Fabiszewski','A terminal for the Kindle''s own interface.',2,6,0,0);
INSERT INTO installed_packages VALUES ('koreader','kindlemodding','KOReader','KOReader Team','Ebook reader',2026,7,1,0);
INSERT INTO installed_packages VALUES ('mytool','local','MyTool','me','Something installed by hand.',0,1,0,0);
""")
EOF
sh "$HERE/emu.sh" -o "$OUT" -e KHOME_KPM="$T/kpm" -e KHOME_KPM_DB="$T/kpm.db" -e KHOME_KPM_PKGS="$T/packages" \
    -e KHOME_KPM_CALLS="$T/calls" -e KHOME_VAR_TMP="$T" "$HERE/emu/khomeui_kpm.lua" "$T/books"
