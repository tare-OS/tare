# tare-sources Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the package `tare-sources`: a command that lists, turns on and off, adds, deletes and refreshes the computer's apt sources, with Tare's six definitions.

**Architecture:** A C program in `packages/tare-sources`, built with Meson. A static library holds all the logic and takes its paths from a `TsPaths`, so tests run it on a folder that stands in for `/`; `main.c` always uses the real `/`. Every change goes through one transaction, `TsChange`, which writes whole files, asks apt whether it can still read its sources, and puts everything back if it cannot.

**Tech Stack:** C11, GLib/GIO, json-glib, Meson, debhelper 13, polkit's `pkexec`, `apt-get`, `gpg`.

**Spec:** `../tare-store/doc/package-sources-design.md` (approved 2026-12-30). This plan is step 1 of its "Order of work". The installer's own use of the command is step 2, and the store is steps 3 and 4.

## Global Constraints

- C with GLib. No Python, and no new language or build tool beyond what `tare-icons` uses.
- **Never commit, push or tag.** The owner commits. Each task ends with a suggested message.
- Anything that needs a login, a password window or an installed package is tested in a virtual machine, never on the owner's desktop.
- Programs are started by full path with an argument list (`GSubprocess`), never through a shell. Children get a fixed `PATH` and `LC_ALL=C`.
- Input from standard input or a key file: at most 256 KiB. Longer is refused, not cut.
- Files written: whole and atomically, mode 0644, umask 022.
- `add` accepts one `deb` source, one `http`/`https` address, one suite, and only the fields Types, URIs, Suites, Components, Architectures, Signed-By, X-Tare-Name.
- `debian` and `tare` can be turned off, never deleted. `sources.list` can be neither.
- Definition names: `github-cli`, `mozilla`, `nvidia`, `docker`, `vscode`, `claude-desktop`.
- Paths: definitions in `/usr/share/tare/sources`, copies in `/var/lib/tare-sources`, app entries in `/usr/share/swcatalog`.
- Code style: tabs of 8 and GNU-style names as in `../tare-store/lib`, prefix `ts_`. Comments and messages in the plain English of this repository.
- Shell: `shellcheck` and `shfmt -d` clean (`make check`). Workflows: `actionlint` clean.

## Review Focus

1. **A source file edited by hand** (comments, CRLF, no newline at the end): turning it on or off changes only that, and keeps the rest byte for byte. Task 1.
2. **A paste that is more than the line** (`echo "deb …" | sudo tee …`, several lines, curly quotes, no-break spaces): refused with a reason that says to paste only the part from `deb`. No-break spaces count as spaces. Task 2.
3. **A key that has expired or was revoked**: refused, and the reason says which. Task 3.
4. **A write that fails halfway** (full disk, read-only folder): every file is as it was. Task 4.
5. **Files apt ignores** (`docker.sources.save`, `x.list.dpkg-old`) and one it cannot read: the first are not listed, the second does not stop `list`. Task 5.

## Changes after approval

- **No key text in the repository** (the owner, 2026-12-30). This changes Tasks 5 and 9.
  - `data/sources/NAME.sources` has no `Signed-By`. `data/keys` has a line `NAME FINGERPRINT ADDRESS` for each source.
  - `make-definitions.sh OUT_DIR` downloads each key file, keeps only the key with that fingerprint, and writes the complete definitions. One missing key fails the run.
  - `meson setup` needs `-Ddefinitions=DIR` with that folder. It is what is installed to `/usr/share/tare/sources` and what the tests use, so the installed files are the same as planned.
  - `packages/tare-sources.sh` runs `make-definitions.sh` before the build, so the package build needs a network. `store.yml` does the same before the step with the memory checks.
- **Files that are already there keep their mode** when the command changes them. "Files written: mode 0644" below holds for new files only.
- **`enable` does not destroy what a person wrote:** a changed `.pref` or store entry stays, with a warning. A second copy that also has other suites or components stops the command when it is on, and is left alone when it is off.

## Files

```
packages/tare-sources/
  meson.build
  src/ts-source.{c,h}     read and write both formats of source file
  src/ts-check.{c,h}      what is accepted: pasted text, strict form, names
  src/ts-key.{c,h}        gpg: who a key names, its fingerprint, as text
  src/ts-apt.{c,h}        apt-get: can it read, try one source, update
  src/ts-system.{c,h}     TsPaths, definitions, the list, TsChange
  src/ts-commands.{c,h}   enable, disable, add, remove, refresh
  src/ts-error.{c,h}      error codes
  src/main.c              arguments, JSON, exit status, lock
  tests/test-{source,check,key,apt,change,list,commands,refresh,cli}.c, tests/ts-test.{c,h}
  data/dev.tareos.sources.policy
  data/sources/NAME.sources, NAME.pref, NAME.catalog/{xml,icons}/…
  debian/{control,rules,copyright,source/format,postinst,postrm}
packages/tare-sources.sh  build the package, as packages/icons.sh does
```

**Before Task 1:** the branch had changes to the wallpaper that are not part of this work, in `packages/build.sh`, `packages/branding`, `tests/packages.sh` and `docs/packages-design.md`. Leave them as they are, and keep them out of this work's messages and reviews.

`meson`, `libglib2.0-dev` and `libjson-glib-dev` are not installed on the owner's computer. Ask the owner to run `sudo apt-get install meson pkgconf libglib2.0-dev libjson-glib-dev lintian`.

**Test commands**, from the repository's top, used in every task:

```bash
meson setup dist/ts packages/tare-sources            # once
meson test -C dist/ts --print-errorlogs              # everything, in parallel
meson setup dist/ts-asan packages/tare-sources -Db_sanitize=address,undefined   # once
meson test -C dist/ts-asan --print-errorlogs
```

---

### Task 1: Read and write source files

**Files:** Create `meson.build`, `src/ts-error.{c,h}`, `src/ts-source.{c,h}`, `tests/test-source.c`.

**Interfaces — produces:**

```c
typedef enum { TS_ERROR_USAGE, TS_ERROR_NOT_ROOT, TS_ERROR_UNKNOWN_NAME, TS_ERROR_PROTECTED, TS_ERROR_EXISTS,
               TS_ERROR_INVALID, TS_ERROR_NO_SUITE, TS_ERROR_NO_KEY, TS_ERROR_BAD_KEY, TS_ERROR_DOWNLOAD,
               TS_ERROR_APT_UNREADABLE, TS_ERROR_BUSY, TS_ERROR_FAILED } TsError;
#define TS_ERROR (ts_error_quark ())
const char *ts_error_code (const GError *error);   /* "unknown-name", "no-key"…; "failed" for any other domain */

typedef enum { TS_FORMAT_DEB822, TS_FORMAT_LIST } TsFormat;
typedef struct {
	GStrv types, uris, suites, components, architectures;   /* never NULL, may be empty */
	char *signed_by;      /* a path, or the key as text: indent removed, "." lines empty; or NULL */
	char *title;          /* X-Tare-Name, or NULL */
	GStrv other_fields;   /* names of fields and options that are none of the above */
	gboolean enabled;
} TsEntry;
typedef struct { TsFormat format; char *text; GPtrArray *entries; } TsFile;   /* private line ranges are the implementer's */

TsFile  *ts_file_parse (TsFormat format, const char *text, GError **error);
char    *ts_file_set_enabled (const TsFile *file, gboolean enabled);     /* the new text */
char    *ts_file_without (const TsFile *file, guint index);              /* the new text; NULL when no entry is left */
char    *ts_entry_to_text (const TsEntry *entry);                        /* .sources form, ends in a newline */
gboolean ts_entry_same_place (const TsEntry *a, const TsEntry *b);       /* one address and suite in common */
gboolean ts_entry_same_fields (const TsEntry *a, const TsEntry *b);      /* every field but enabled */
/* plus _free functions with G_DEFINE_AUTOPTR_CLEANUP_FUNC */
```

- [ ] **Step 1: Write the build file.** Project `tare-sources`, C11, `warning_level=2`, `-Werror=implicit-function-declaration`; static library `ts` from every `src/ts-*.c`, executable `tare-sources` in `bindir`, one test executable per `tests/test-*.c`.
- [ ] **Step 2: Write `tests/test-source.c`**, with these cases:
  - `/source/deb822`: Debian's file of two stanzas gives 2 entries; the first has suites `forky`, `forky-updates`.
  - `/source/embedded-key`: a key written into Signed-By comes back from parse → `ts_entry_to_text` → parse unchanged, with its empty line written as ` .`.
  - `/source/list`: `deb [arch=amd64,arm64 signed-by=/k.asc] https://e.com/a stable main` gives both architectures and the path; `# deb https://e.com/a stable main` is an entry that is off; `# a remark` is none.
  - `/source/enabled`: apt's words for false (`no`, `false`, `0`, `off`, `without`, `disable`, any case) are off; no field is on.
  - `/source/set-enabled`: off then on gives back the very same bytes, for a `.sources` file and a `.list` file, each with a comment, CRLF ends and no final newline.
  - `/source/without`: taking entry 0 of 2 leaves the other stanza's bytes as they were; taking the only entry gives NULL.
  - `/source/same-place`: `https://E.com/a` and `https://e.com/a/` with suite `stable` are the same place; `https://e.com/A` is not; suite `/` equals `/`.
  - `/source/same-fields`: a different suite, key path or title is a difference; `enabled` is not.
  - `/source/malformed`: a stanza with no colon on its first line gives `TS_ERROR_INVALID`.
  - `/source/random`: 20,000 texts from a fixed seed, made by cutting and mixing the samples above and random bytes, parse or fail without a crash; what parses can be written and parsed again.
- [ ] **Step 3: Run** `meson test -C dist/ts source`. Expected: does not build, `ts_file_parse` undefined.
- [ ] **Step 4: Implement.** Turning a stanza off sets or inserts `Enabled: no` straight after `Types:`, and turning it on takes that line out; a `.list` line gets or loses the prefix `# `. For the exact round trip, only a line the command itself could have written is taken out; any other `Enabled` line has its value changed.
- [ ] **Step 5: Run** both test commands. Expected: `source` passes, with no report from the sanitizers.

Suggested message: `feat(sources): read and write apt source files`

---

### Task 2: What is accepted

**Files:** Create `src/ts-check.{c,h}`, `tests/test-check.c`.

**Interfaces — consumes:** Task 1. **Produces:**

```c
typedef struct { const char *architecture, *codename; } TsHost;    /* "amd64", "forky" */
TsEntry *ts_check_loose (const char *text, const char *suite, const char *const *components,
                         const TsHost *host, GError **error);       /* pasted text; signed_by set only by a key inside it */
TsEntry *ts_check_strict (const char *text, gssize length, GError **error);   /* the form add takes */
gboolean ts_check_name (const char *name, GError **error);
char    *ts_check_suggest_name (const char *uri, const char *const *taken);   /* "example-com", then "example-com-2" */
```

- [ ] **Step 1: Write `tests/test-check.c`:**
  - `/check/loose/docker`: `deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable` gives `amd64`, `forky`, `stable`, and no signed_by.
  - The other known forms give the same: the codename without quotes, and `$(lsb_release -cs)`.
  - `/check/loose/refused`, each `TS_ERROR_INVALID` with a message naming the cause: `$(curl x)`, `$HOME`, a backquote, `[trusted=yes]`, `deb-src` alone, two lines with two sources, `echo "deb https://e.com s m" | sudo tee /x`, curly quotes, `ftp://`, `file:/x`, `https://user:pw@e.com`.
  - `/check/loose/spaces`: no-break spaces, tabs and spaces around are read as spaces.
  - `/check/loose/address`: only `https://e.com/apt` gives `TS_ERROR_NO_SUITE`; with suite `stable` and component `main` it passes.
  - `/check/loose/block`: a `.sources` block with the key inside keeps it; with a path in Signed-By, signed_by is NULL; `Types: deb deb-src` becomes `deb`.
  - `/check/strict/accepts`: what `ts_entry_to_text` writes for a source with a key; a suite `/` with no Components.
  - `/check/strict/refuses`, each on its own: `Trusted: yes`, `Allow-Insecure: yes`, `Enabled: no`, two stanzas, two URIs, two suites, no Signed-By (`TS_ERROR_NO_KEY`), a path in Signed-By, a private key block, a NUL byte, a title over 64 characters or with a control character, no Components with a suite that does not end in `/`, 256 KiB + 1.
  - `/check/name`: `example-com` passes; `debian`, `tare`, an empty name, `-x`, `A`, `a.b`, `a/b`, `..` and 65 characters do not.
  - `/check/strict/random`: 20,000 mixed texts, as in Task 1. Whatever passes has exactly one address and suite, no `$`, and a key.
- [ ] **Step 2: Run** `meson test -C dist/ts check`. Expected: does not build.
- [ ] **Step 3: Implement.** The known `$(…)` texts are a fixed table, replaced as text before the line is split. Suites match `/` or `[A-Za-z0-9][A-Za-z0-9._~/+-]*`; components the same without `~`; architectures `[a-z0-9-]+`; addresses are printable ASCII without spaces, `$` or `@`.
- [ ] **Step 4: Run** both test commands. Expected: pass.

Suggested message: `feat(sources): check pasted and strict sources`

---

### Task 3: Keys

**Files:** Create `src/ts-key.{c,h}`, `tests/ts-test.{c,h}`, `tests/test-key.c`.

**Interfaces — produces:**

```c
typedef struct { char *owner, *fingerprint; } TsKey;
GPtrArray *ts_key_read (GBytes *bytes, char **armored, GError **error);   /* of TsKey, one for each primary key */

/* tests/ts-test.h */
typedef struct { char *dir; } TsTestMaker;
TsTestMaker *ts_test_maker_new (const char *owner, const char *expire);   /* a gpg home with a new ed25519 key */
GBytes      *ts_test_maker_key (TsTestMaker *maker, gboolean armored);
char        *ts_test_maker_repository (TsTestMaker *maker, gboolean describes_apps);   /* a signed folder, as file: address */
```

- [ ] **Step 1: Write `tests/test-key.c`:** a key as text and in binary give the same owner, fingerprint and armored text; two keys in one file give two; an expired key and a revoked one give `TS_ERROR_BAD_KEY` with "expired" or "revoked" in the message; a private key, random bytes and an empty file give `TS_ERROR_BAD_KEY`; the temporary folder is gone afterwards.
- [ ] **Step 2: Run** `meson test -C dist/ts key`. Expected: does not build.
- [ ] **Step 3: Implement.** `/usr/bin/gpg --homedir TMP --batch --no-autostart --with-colons --show-keys`, then `--import` and `--export --armor`. Refuse when the export of secret keys would have anything: check for `sec` lines. The test repository is made with `apt-ftparchive release` and `gpg --clearsign`; `describes_apps` adds `main/dep11/Components-amd64.yml` before that.
- [ ] **Step 4: Run** both test commands. Expected: pass.

Suggested message: `feat(sources): read signing keys with gpg`

---

### Task 4: apt, and changes that can be undone

**Files:** Create `src/ts-apt.{c,h}`, `src/ts-system.{c,h}`, `tests/test-apt.c`, `tests/test-change.c`.

**Interfaces — produces:**

```c
typedef struct { char *root, *definitions, *state, *apt_get, *debconf; guint retry_seconds, retries; } TsPaths;
TsPaths *ts_paths_new (const char *root);   /* "/" for the real one: 5 seconds, 60 times */

gboolean ts_apt_can_read (const TsPaths *paths, char **reason);
gboolean ts_apt_try (const TsEntry *entry, gboolean *describes_apps, GError **error);
gboolean ts_apt_update (const TsPaths *paths, GError **error);

typedef struct _TsChange TsChange;
TsChange *ts_change_new (const TsPaths *paths);
void      ts_change_write (TsChange *change, const char *path, GBytes *content);
void      ts_change_delete (TsChange *change, const char *path);
gboolean  ts_change_apply (TsChange *change, char **still_broken, GError **error);
```

- [ ] **Step 1: Write `tests/test-apt.c`:**
  - `can_read` is true for a good folder, and false with apt's own line as the reason for the same address and suite with two keys, and for the same key once inside and once as a path.
  - `ts_apt_try` passes a `ts_test_maker_repository` with its own key, and says whether it describes apps; another maker's key and an address that is not there give `TS_ERROR_DOWNLOAD`.
  - `ts_apt_update` with a stand-in `apt_get` that says `Could not get lock` twice and then works: passes after 3 runs; one that always says it: `TS_ERROR_BUSY` after `retries`.
- [ ] **Step 2: Write `tests/test-change.c`:**
  - Two writes and a delete are all done, with mode 0644.
  - A change that makes apt unable to read gives `TS_ERROR_APT_UNREADABLE`, and every file is as it was, also one that did not exist.
  - With two faults there already, a change that repairs one is kept, `still_broken` has apt's reason, and the result is TRUE.
  - A second write into a folder without write permission fails and the first file is put back (skipped as root).
- [ ] **Step 3: Run** `meson test -C dist/ts apt change`. Expected: does not build.
- [ ] **Step 4: Implement.** `can_read` runs `apt-get indextargets`; with another root than `/`, `-o Dir=ROOT/`. `try` uses a new folder of mode 0755, `Dir::Etc::sourcelist`, `sourceparts`, `preferencesparts`, `Dir::State::lists` and `Dir::Cache` in it, and `APT::Update::Error-Mode=any`; it describes apps when the downloaded InRelease has `dep11/`. `apply` asks `can_read` before and after, keeps the old bytes in memory, and writes with `g_file_set_contents_full (…, G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE, 0644, …)`.
- [ ] **Step 5: Run** both test commands. Expected: pass.

Suggested message: `feat(sources): change apt's files and undo what breaks it`

---

### Task 5: Tare's definitions and the list

**Files:** Create `data/sources/…`, `tests/test-list.c`; extend `src/ts-system.{c,h}`.

**Interfaces — produces:**

```c
typedef struct { char *name, *title, *address, *path; TsFile *file;
                 gboolean present, enabled, predefined, can_switch, can_remove; } TsRow;
GPtrArray *ts_list (const TsPaths *paths, GError **error);        /* of TsRow: present ones by title, then the rest */
TsEntry   *ts_definition_entry (const TsPaths *paths, const char *name, GError **error);
GStrv      ts_definition_names (const TsPaths *paths);
const TsEntry *ts_legacy_entry (const char *name);                /* what the installers wrote; NULL for no such name */
```

- [ ] **Step 1: Write the six definitions**, all `Types: deb`, `Architectures: amd64`, with the key as text in Signed-By:

| Name | X-Tare-Name | URIs | Suites | Components | Key's fingerprint |
|---|---|---|---|---|---|
| `github-cli` | GitHub CLI | `https://cli.github.com/packages` | `stable` | `main` | `7F38BBB59D064DBCB3D84D725612B36462313325` |
| `mozilla` | Firefox | `https://packages.mozilla.org/apt` | `mozilla` | `main` | `35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3` |
| `nvidia` | NVIDIA | `https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/` | `/` | none | `02182E60104FCDC26EAE1B8597A5D4CB8793F200` |
| `docker` | Docker | `https://download.docker.com/linux/debian` | `trixie` | `stable` | `9DC858229FC7DD38854AE2D88D81803C0EBFCD88` |
| `vscode` | VS Code | `https://packages.microsoft.com/repos/code` | `stable` | `main` | `BC528686B50D79E339D3721CEB3E94ADBE1229CF` |
| `claude-desktop` | Claude | `https://downloads.claude.ai/claude-desktop/apt/stable` | `stable` | `main` | `31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE` |

  Download each key from the address in `installers/install.sh` (`step_packages`) or `installers/debian-late.sh` (`offer_vscode`, `offer_claude`), and export only the key with that fingerprint. Copy the three `.pref` files from `step_packages`. Copy the entries and icons of `vscode`, `claude-desktop` and `mozilla` from `debian-late.sh` (`offer_*` and `*_icon`), byte for byte, to the same paths under `NAME.catalog/` as they have under `/usr/share/swcatalog`.
- [ ] **Step 2: Write `ts_legacy_entry`**: the table above with no title, and Signed-By `/etc/apt/keyrings/` + `github-cli.gpg`, `mozilla.gpg`, `nvidia.gpg`, `docker.gpg`, `packages.microsoft.asc`, `downloads.claude.ai.asc`.
- [ ] **Step 3: Write `tests/test-list.c`:**
  - Every definition passes `ts_check_strict`, its key has the fingerprint above, and apt can read all six together.
  - An old computer's folder (`debian.sources`, `tare.sources`, the six in their legacy form) gives 8 rows, all present. Titles are `Claude`, `Debian`, `Docker`, `Firefox`, `GitHub CLI`, `NVIDIA`, `Tare`, `VS Code`, also without X-Tare-Name.
  - `debian` and `tare`: can_switch, not can_remove. `/etc/apt/sources.list`: name `sources.list`, title `Debian`, neither. The six and any other: both.
  - Without `docker.sources`, Docker is a row with present and enabled false.
  - Only `claude-desktop.list` there: one row for Claude, named `claude-desktop`, present. With `claude-desktop.sources` too: a second row named `claude-desktop.list`.
  - `docker.sources.save` and `x.list.dpkg-old` are not listed. A malformed `x.sources` is left out with a warning on standard error, and the rest is listed.
  - A source with no title has its address's host as its title.
- [ ] **Step 4: Run** `meson test -C dist/ts list`. Expected: fails, `ts_list` undefined.
- [ ] **Step 5: Implement, and run** both test commands. Expected: pass.

Suggested message: `feat(sources): add Tare's definitions and the list of sources`

---

### Task 6: Turn on, turn off, add, delete

**Files:** Create `src/ts-commands.{c,h}`, `tests/test-commands.c`.

**Interfaces — produces:**

```c
typedef struct { char *still_broken, *update_failed; gboolean describes_apps; } TsOutcome;   /* what went well enough, but is worth saying */
gboolean ts_enable  (const TsPaths *paths, const char *const *names, gboolean update, TsOutcome *outcome, GError **error);
gboolean ts_disable (const TsPaths *paths, const char *const *names, TsOutcome *outcome, GError **error);
gboolean ts_add     (const TsPaths *paths, const char *name, const char *text, gssize length, TsOutcome *outcome, GError **error);
gboolean ts_remove  (const TsPaths *paths, const char *name, TsOutcome *outcome, GError **error);
```

- [ ] **Step 1: Write `tests/test-commands.c`.** `apt_get` is the real one except where a case says otherwise, always with `update` false or a stand-in; `debconf` is a stand-in that keeps what it is given.
  - **Enable:** `docker` on an empty computer writes `docker.sources`, `docker.pref` and the copy `STATE/docker.sources`; `vscode` also writes its entry and icon, and gives debconf `code code/add-microsoft-repo boolean false`.
  - `claude-desktop` writes `CLAUDE_DESKTOP_ADD_REPO="false"` to `etc/default/claude-desktop`; a file with other lines keeps them; one that already sets it, also as `export CLAUDE_DESKTOP_ADD_REPO=true`, is not touched.
  - With `claude-desktop.list` there, in the form Claude's package writes, `enable claude-desktop` leaves only the `.sources` file, and apt can read. A second copy inside a file with another entry goes alone.
  - A source of the user's that is off is turned on in place. An unknown name gives `TS_ERROR_UNKNOWN_NAME` and changes nothing, also when a good name comes before it.
  - An update that fails: TRUE, and `update_failed` has the reason. A debconf that fails: a warning, and TRUE.
  - **Disable:** keeps every file. `debian` works. `sources.list` gives `TS_ERROR_PROTECTED`.
  - **Add:** a good source from `ts_test_maker` is there after it, with nothing left in the temporary folder. The strict check forbids `file:`, so this case calls the part after that check, which `ts-commands.h` declares for tests: `ts_add_entry (paths, name, entry, outcome, error)`.
  - The same address and suite again gives `TS_ERROR_EXISTS` with the title of the one that is there, also when that one is off. A name that is taken gives the same. A wrong key gives `TS_ERROR_DOWNLOAD`, and no file is written.
  - **Remove:** `docker` in its new form, and in its legacy form, takes the source, `docker.pref`, the copy, and `etc/apt/keyrings/docker.gpg`. A key file that a second source names stays. A `docker.pref` the user changed stays, with a warning. `vscode` takes its entry and icon, and `etc/default/claude-desktop` stays after `claude-desktop`.
  - `debian`, `tare` and `sources.list` give `TS_ERROR_PROTECTED`. Only key files directly in `etc/apt/keyrings` are ever deleted.
- [ ] **Step 2: Run** `meson test -C dist/ts commands`. Expected: does not build.
- [ ] **Step 3: Implement** with one `TsChange` for each command, so that several names are one change. Order in `add`: strict check, name, already there, `ts_apt_try`, change, update.
- [ ] **Step 4: Run** both test commands. Expected: pass.

Suggested message: `feat(sources): turn sources on and off, add and delete them`

---

### Task 7: The program and the password

**Files:** Create `src/main.c`, `data/dev.tareos.sources.policy`, `tests/test-cli.c`.

**Interfaces — produces**, for the store in steps 3 and 4:

```
tare-sources list [--json]
tare-sources check [--json] [--key FILE] [--title TITLE] [--suite SUITE] [--component COMPONENT]…   < pasted text
tare-sources enable  NAME…|--all [--no-update] [--json]
tare-sources disable NAME…|--all [--json]
tare-sources add NAME [--json]   < what check printed
tare-sources remove NAME [--json]
tare-sources refresh
```

- The command is always the first argument, since polkit looks at that one.
- Exit status: 0 done, 1 failed, 2 wrong use. A failure is one line on standard error, `tare-sources: …`.
- `list --json`: an array of `{"name","title","address","present","enabled","predefined","can_switch","can_remove"}`.
- `check --json`: `{"name","source","keys":[{"owner","fingerprint"}]}`. Without `--json`: the source on standard output, each key's owner and fingerprint on standard error.
- The others with `--json`: `{"still_broken":null|text,"update_failed":null|text}`, and for `add` also `"describes_apps":bool`.
- Any failure with `--json` also prints `{"error":{"code":"no-key","message":"…"}}` on standard output, so that the store can translate it by its code.

- [ ] **Step 1: Write `tests/test-cli.c`**, which runs the built program: no argument and an unknown command end with 2; `list --json` is an array that json-glib reads; `check` on Docker's line with a test key gives name `download-docker-com` and a source that `ts_check_strict` accepts; without a key the code is `no-key`; `enable docker` as a normal user ends with 1 and the code `not-root`; 256 KiB + 1 on standard input is refused; `--json enable docker` ends with 2.
- [ ] **Step 2: Test the policy** in the same file: with GMarkup, exactly four actions, `dev.tareos.sources.enable`, `.disable`, `.remove`, `.add`. Each has `exec.path` `/usr/bin/tare-sources` and `exec.argv1` equal to its last word. `add` is `auth_admin` in all three defaults. The others have `auth_admin_keep` for `allow_active`, `auth_admin` for the rest, and `imply` names the other two and never `add`. No `allow_gui`.
- [ ] **Step 3: Run** `meson test -C dist/ts cli`. Expected: fails.
- [ ] **Step 4: Implement.** `main` clears the environment, sets umask 022, and always uses `ts_paths_new ("/")`. Commands that change something need root and hold `flock` on `/var/lib/tare-sources/lock` (the folder is made if it is missing; `/run` may not be there during an install), waiting up to 5 minutes, then `TS_ERROR_BUSY`. `--all` is `ts_definition_names`; for `disable`, those that are present. The policy's messages: "Authentication is required to turn on a software repository", "… to turn off …", "… to remove …", "… to add … from an address you gave".
- [ ] **Step 5: Run** both test commands. Expected: pass.

Suggested message: `feat(sources): add the tare-sources command and its polkit actions`

---

### Task 8: Refresh

**Files:** Extend `src/ts-commands.{c,h}` with `gboolean ts_refresh (const TsPaths *paths, GError **error);`. Create `tests/test-refresh.c`, `debian/postinst`, `debian/postrm`.

- [ ] **Step 1: Write `tests/test-refresh.c`:**
  - The six in legacy form become the definitions, the six key files go, the copies are there, and apt can read. One that was off stays off.
  - Docker with suite `forky`, which the user changed, is left byte for byte, and its key file stays.
  - A legacy file as PackageKit rewrites it when turned off and on (fields in another order, no `Enabled`) is replaced.
  - One that matches its copy but not a newer definition is replaced, and so is one that the setup, run again, wrote in the legacy form. One that differs from both is left.
  - A source that is not on the computer is not added.
  - With another file that has Mozilla's address, suite and old key path, `mozilla` is left as it was, the other five are replaced, and apt can still read.
  - `claude-desktop` present: the setting in `etc/default` is written. debconf is never called, since its database is locked while dpkg runs.
  - A second run changes no file.
- [ ] **Step 2: Run** `meson test -C dist/ts refresh`. Expected: does not build.
- [ ] **Step 3: Implement** with one `TsChange` for each source, so that one that fails does not stop the others.
- [ ] **Step 4: Write the scripts.** `postinst configure`: `tare-sources refresh ||` a line on standard error, never a failure, and nothing when `DPKG_ROOT` is set. `postrm purge`: delete `/var/lib/tare-sources`. The sources themselves stay: apps get their updates from them.
- [ ] **Step 5: Run** both test commands, and `shellcheck` and `shfmt -d` on the two scripts. Expected: pass.

Suggested message: `feat(sources): bring installed sources up to date with the package`

---

### Task 9: Build the package

**Files:** Create `debian/{control,rules,copyright,source/format}`, `packages/tare-sources.sh`. Modify `Makefile`, `.github/workflows/store.yml`, `tests/packages.sh`, `test`.

- [ ] **Step 1: Write the packaging.** `Architecture: any`; Build-Depends `debhelper-compat (= 13)`, `libglib2.0-dev (>= 2.76)`, `libjson-glib-dev`, `meson`, `pkgconf`, and for the tests `apt-utils`, `gpg`, `gpg-agent`; Depends `${shlibs:Depends}`, `${misc:Depends}`, `apt`, `debconf`, `gpg`, `pkexec`; `export DEB_BUILD_MAINT_OPTIONS = hardening=+all` in `rules`.
- [ ] **Step 2: Write `test_packages_sources`** in `tests/packages.sh`, after `test_packages_icons` and in its manner, and add it to `all_tests` in `test`. `packages_tree` replaces the program's source with a stand-in that compiles nothing, as it does for the icon service. It checks: the one file `tare-sources_0.1.0~test_ARCH.deb`; the files in it; that a missing build package is named; `unpack`; the lines in `Makefile` and `store.yml`. Update `test_packages_keyring`'s list from nine packages to ten.
- [ ] **Step 3: Run** `bash test test_packages_sources test_packages_keyring`. Expected: both fail.
- [ ] **Step 4: Write `packages/tare-sources.sh VERSION OUT_DIR | unpack DIR`**, after `packages/icons.sh` but with no download: the source is the folder beside it, and the version is Tare's own. Call it from `make packages` and `make setup`, and from `store.yml` in the same three places as `icons.sh`. In `store.yml` add a step that runs the tests with `-Db_sanitize=address,undefined`.
- [ ] **Step 5: Run** the two tests again, `make check`, and `packages/tare-sources.sh 0~dev dist/packages`, then `lintian --fail-on error dist/packages/tare-sources_*.deb`. Expected: pass, one package, no error.

Suggested message: `feat(packages): build tare-sources`

---

### Task 10: Put it in the release and on the image

`test_debian_install` in `tests/iso.sh` (lines 616–632) requires one list of packages in every place that names them, so the package joins all of them at once. The installer still writes its sources itself until step 2; `refresh` then turns those of VS Code and Claude, which are written before it, into the new form.

**Files:** Modify `installers/debian-late.sh:711`, `installers/debian-hooks.sh:41`, `installers/build-debian-iso.sh:90,169`, `installers/install-test.sh:60`, `.github/workflows/release.yml:96,148`, `.github/workflows/repository.yml:63`, `tests/iso.sh`, `docs/development.md`.

- [ ] **Step 1: Change the tests first.** `tare-sources` goes after `tare-icons` in `tare_package_names`, and "nine" becomes "ten" where it counts the packages.
- [ ] **Step 2: Run** `bash test test_debian_install test_debian_iso test_packages_repository`. Expected: fail on the lists.
- [ ] **Step 3: Add the name** in the same position in every file above, also in the loop at `build-debian-iso.sh:169`, so that the image has the libraries and `gpg` it depends on. In `install-test.sh`, beside the icon service's check, add one that `tare-sources list --json` has the title `Debian` and exits 0.
- [ ] **Step 4: Document it** in `docs/development.md`: its row in the table, the counts, how it is built, and how to add a definition (one `.sources` file with `X-Tare-Name` and the key inside).
- [ ] **Step 5: Run** `make check test`. Expected: every test passes.

Suggested message: `feat(installer): bring tare-sources with the image`

---

### Task 11: Try it for real, in a virtual machine

- [ ] **Step 1:** `make iso`, then `make install-test`. Expected: both end with OK.
- [ ] **Step 2: In the installed machine**, in a GNOME session, with `pkexec tare-sources …` from one terminal:
  - `disable docker`, then `enable docker` within a minute: one password for both.
  - `add` straight afterwards: asks again. This is the one that matters: a remembered password must never do for `add`.
  - `remove docker`, then `enable docker`: the source is back and `apt-get update` works.
  - `check` then `add` for GitHub CLI's published line, after `remove github-cli`: added, and `sudo apt-get update` works.
  - Turn Claude off and install its `.deb`: no `claude-desktop.list` appears.
  - Turn a source off in the store's window: `tare-sources list` agrees.
- [ ] **Step 3: Write down** what was run and seen, with anything that failed, for the owner.
