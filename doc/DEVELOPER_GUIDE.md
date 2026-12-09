# dep-sync developer guide

This guide covers a workspace containing independently versioned Git repositories,
including standalone Flutter apps and shared Dart/Flutter packages. It documents
repository synchronization, native Pub workspaces, and release changelog generation.

## Workspace layout

```text
demo-workspace/
├── .dep-sync/
│   └── manifest.yaml
├── packages/
│   ├── app-foundation/                       # Git repository
│   │   ├── foundation_api/pubspec.yaml
│   │   └── foundation_utils/pubspec.yaml
│   ├── checkout/                         # Git repository
│   │   ├── checkout_utils/pubspec.yaml
│   │   └── checkout_mobile_presentation/pubspec.yaml
│   └── tutorial/pubspec.yaml               # Git repository
└── standalone/
    └── store_app/                            # Git repository
        └── pubspec.yaml
```

Folder names are configurable; `libraries/` and `products/` work too. The nearest
ancestor containing `.dep-sync/manifest.yaml` defines the workspace root.
The standalone app's pubspec selects its direct Git dependencies and their refs.
The manifest configures discovery and presentation; it is not a repository list.

Declare real Git URLs and pinned commit hashes in the standalone pubspec. Multiple
packages in one repository use the same URL and hash, with different `git.path`
values. Do not substitute local relative paths for remote Git URLs merely to make
dep-sync work. See the [example workspaces](../example/README.md).

## Complete manifest example

Save this at `<workspace>/.dep-sync/manifest.yaml`. Replace the names with the
actual `name:` values from your pubspecs, not repository folder names.

```yaml
workspace:
  search_roots:
    - packages
    - standalone
  default_clone_root: packages
  use_resolution_workspace: true

ignore_packages: []

changelogs:
  tags:
    trim-prefix: ["store/*/"]

  repo-names:
    store_app: Demo Store App
    core: Core Packages
    checkout_group: Checkout
    help_feature: Tutorial

  groups:
    - key: core
      name: Core Packages
      includes: [foundation_api, foundation_utils]
    - key: checkout_group
      name: Checkout
      includes:
        - checkout_utils
        - checkout_mobile_presentation

  prefixes:
    feat: Features
    add: Features
    fix: Bug Fixed
    refactor: Refactor
    update: Updates
    restore: Restored

  ignore:
    commits:
      - test
      - "chore*"
    files:
      - .flutter-plugins-dependencies
      - .flutter-plugins
      - ".dart_tool/**"
      - "build/**"
      - ".fvm/**"
      - "**/.DS_Store"
```

The ignore lists above are recommendations, not built-in defaults. Keep any types
or files whose changes you want release reviewers to see.

## Synchronize and resolve dependencies

From the standalone app directory:

```sh
dep-pull
```

With `use_resolution_workspace: true`, pull prepares the native Pub workspace and
runs dependency resolution. `dep-pull --skip-pub-get` prepares it without resolving;
run `flutter pub get` yourself afterward. Melos is not required for this flow.
You may continue using Melos for separate scripts, versioning, or publishing.

After committing changes in dependency repositories:

```sh
dep-push
```

This pins the standalone pubspec refs to local dependency HEADs and writes
`dep-sync.lock`. It does not upload commits; push each repository through Git and
commit the updated standalone pubspec through your normal review process.

Do not hand-edit generated workspace files. Tracked or edited override files may
require manual reconciliation; dep-sync does not indiscriminately delete them.

## Workspace configuration reference

| Field | Default | Behavior |
| --- | --- | --- |
| `workspace.search_roots` | `[apps, packages]` | Recursively search for existing checkouts, matching origin URLs. |
| `workspace.default_clone_root` | `packages` | Parent directory for missing clones; also searched for existing checkouts. |
| `workspace.use_resolution_workspace` | `false` | Prepare a native Pub workspace for the selected app and resolve it during pull unless skipped. |
| `ignore_packages` | `[]` | Exact dependency names excluded from synchronization, pinning, and changelog traversal. |

Workspace paths are relative to the workspace root, use forward slashes, and must
stay inside it. Absolute paths, `..` segments, `.git` segments, and symlink checkout
locations are rejected. Do not configure two searchable checkouts with the same
origin. Packages sharing one Git repository cannot be partially ignored.
Native Pub workspace members need a Dart SDK lower bound of at least 3.6.0;
dep-sync does not rewrite member SDK constraints to satisfy this requirement.

## Generate release notes

Run from the standalone repository, using its two release commits:

```sh
dep-gen changelogs <commit-from> <commit-to>
dep-gen changelogs <commit-from> <commit-to> -o prechangelogs.md
dep-gen changelogs <commit-from> <commit-to> -o prechangelogs.md --overwrite
```

Replace the angle-bracket arguments with real commit hashes or Git revisions.
The starting commit is excluded; the ending commit is included. The starting
commit must be an ancestor of the ending commit.

Equivalent spellings remain available:

```sh
dep-sync generate changelogs <commit-from> <commit-to>
dep-sync g changelogs <commit-from> <commit-to>
```

| Option | Behavior |
| --- | --- |
| `-o`, `--output` | Destination Markdown file; defaults to `CHANGELOG.md`. Relative paths use the standalone directory. |
| `--cwd` | Standalone directory to use instead of the current directory. |
| `--overwrite` | Replace an existing entry for the same range in place, preserving entries for other ranges. |

New ranges are prepended to an existing output. Duplicate ranges fail unless
`--overwrite` is supplied. Regenerate with `--overwrite` after changing naming,
filters, prefixes, or grouping. These settings do not retroactively alter files.

### Tag headings and prefix trimming

Pass exact standalone Git tags, including any namespace:

```sh
dep-gen changelogs store/android/1.0.0-rc.1 store/android/1.1.0-rc.2 -o prechangelogs.md --overwrite
```

The example manifest's `tags.trim-prefix: ["store/*/"]` produces
`## 1.0.0-rc.1 → 1.1.0-rc.2`. Without trimming, full tag names appear.
Lightweight and annotated tags are supported, including explicit `refs/tags/`
arguments. Hash inputs and other revisions such as `HEAD~1` still display short
hashes; the generator does not guess a tag for a hash.

Trim patterns match only the beginning of the tag. The first matching pattern
wins, `*` matches within one slash-separated component, and every pattern must
end in `/`. `**` is not supported. Trimming never removes the complete tag;
unmatched tags retain their names. These are display rules only: passing
`1.0.0-rc.1` cannot select a tag actually named `store/android/1.0.0-rc.1`.

Generated entries contain an invisible HTML comment identifying the full commit
range. Duplicate detection and `--overwrite` use it when labels change, and can
also replace older entries identified by short-hash headings. Preserve this
comment when manually editing notes. Older tag headings without a marker cannot
be reliably matched after their labels change.

### How package commit ranges are found

1. Read the standalone pubspec committed at each endpoint.
2. Match direct Git dependencies by package name and normalized repository URL.
3. Locate the local repository using the manifest's search roots.
4. Read commits between the two pinned dependency hashes, restricted to the
   package's `git.path` and any old package path when it moved.
5. Apply file exclusions and commit-type exclusions, then group and render notes.

Working pubspec edits and dependency checkout HEADs do not determine the release
range. Changed dependency refs must be commit hashes; mutable branch names cannot
provide a reproducible historical package range. Both objects must already exist
locally. The generator does not fetch, clone, check out, run Pub, or run Melos.

Merge commits are omitted; ordinary commits reachable through merges are included.
Commit subjects provide note text, with seven-character commit hashes.
Added/removed dependencies and repository replacements receive Other Changes
entries rather than importing their entire history. Hosted, SDK, local path, and
transitive Git dependencies are not traversed.

### Names and groups

`repo-names` maps standalone/package pubspec names or group keys to display titles.
Without a mapping, the package name is displayed. A group has a unique `key`, a
nonempty `name`, and a nonempty `includes` list of exact package names. A package
can belong to only one group. `repo-names[group-key]` overrides the group's name.

Group keys and ungrouped package identities are separate: a group key matching
a standalone or dependency package name does not implicitly include that package.
Only `includes` selects group members.

A shared commit appears once within a group. Without grouping, a commit that
changes real files in multiple packages may correctly appear in each package's
section. Standalone changes appear first; dependency sections follow package-name
traversal order. Empty sections are omitted. `---` separates displayed sections.

### Commit prefixes and display titles

Default mappings are `feat → Features`, `refactor → Refactor`, and
`fix → Bug Fixed`. `changelogs.prefixes` extends or overrides them. Prefix keys
must be lowercase; commit matching is case-insensitive.

| Subject | With the example manifest |
| --- | --- |
| `feat: Add note UI` | Features: Add note UI |
| `add(scope) : Add note UI` | Features: Add note UI |
| `FIX : Prevent duplicate requests` | Bug Fixed: Prevent duplicate requests |
| `fix(auth)!: Change session handling` | Bug Fixed: Change session handling |
| `update: Refresh copy` | Updates: Refresh copy |
| `Improve copy` | Other Changes: Improve copy |

Spaces or tabs before `:` are accepted. Mapped prefixes are removed from displayed
subjects. Unknown types remain under Other Changes with their original subjects.
Prefixes with the same title share one category. Default category order is
Features, Refactor, Bug Fixed; additional configured categories follow, then
Other Changes. Breaking-change `!` is accepted but does not create a separate
breaking-changes section.

### Ignore commits

`changelogs.ignore.commits` matches the original commit **type**, not the whole
subject and not the configured display title. Matching is case-insensitive.

- `test` excludes `test:`, `test(unit):`, and `test! :`.
- `chore*` excludes `chore:`, `chore(ci):`, and `chore-release:`.
- `test` does not exclude `testimony:`.
- `*` excludes all recognized prefixed subjects; unprefixed subjects remain.

Only `*` is supported as a wildcard for commit-type filters. Quote patterns that
start with `*` because YAML otherwise interprets them as aliases.

### Ignore files

`changelogs.ignore.files` uses case-sensitive Git glob patterns relative to each
package root, or the standalone root for standalone commits.

| Pattern | Matches |
| --- | --- |
| `.flutter-plugins-dependencies` | That exact metadata file at the package root. |
| `.fvm/**` | Files under the root FVM directory. |
| `build/**` | Files under the root build directory. |
| `**/*.g.dart` | Generated Dart files at the root or any nested depth. |
| `**/.DS_Store` | Finder metadata at any depth. |
| `assets/icon?.png` | One-character variants such as `assets/icon1.png`. |

`*` matches within a path component; `**` crosses directories; `?` matches one
character. To exclude a directory, use `directory/**`, not a trailing slash.
Absolute patterns and `..` traversal are rejected.

A commit is omitted from a package only if **all changes within that package**
are ignored. For example, a mobile feature commit that also updates the web package's
`.flutter-plugins-dependencies` appears under mobile but not web when that file is
ignored. An actual web source change in the same commit keeps the web entry.

Avoid blanket exclusions for assets, `pubspec.yaml`, lockfiles, or generated Dart
source unless your team has decided to hide those changes. They can describe
meaningful behavior or dependency updates.

### Example output

The following uses illustrative hashes:

```markdown
## 1234567 → 89abcde

### Demo Store App

#### Bug Fixed

- Prevent duplicate requests (123abcd)

---

### Checkout

#### Features

- Add note UI (456abcd)
```

## Migrate earlier development configuration

Earlier unreleased revisions used a list under `changelogs.ignore` and a separate
`changelogs.ignore-paths`. Replace them with:

```yaml
changelogs:
  ignore:
    commits: [test, "chore*"]
    files: [.flutter-plugins-dependencies, ".fvm/**"]
```

The old layout is rejected; it is not silently interpreted as the new layout.

## YAML hover documentation

The [manifest schema](../schema/manifest.schema.json) documents each option for
YAML editors. For a self-contained workspace, copy it to
`.dep-sync/manifest.schema.json` and add this first line to the manifest:

```yaml
# yaml-language-server: $schema=./manifest.schema.json
```

Use a YAML extension that supports JSON Schema, such as Red Hat YAML in VS Code.
Keep the local schema copy current when updating dep-sync. See the
[README's schema setup](../README.md#editor-hover-help-and-completion) for additional context.

## Troubleshooting

| Symptom | Action |
| --- | --- |
| This commit range already exists | Add `--overwrite` to replace that range. |
| Package appears because only tool metadata changed | Add a package-relative pattern to `ignore.files`, then regenerate. |
| `fix :` appears as Other Changes | Update to the implementation accepting whitespace; use `prefixes` for additional types. |
| Missing repository or object | Make the target checkout and both historical objects available locally through normal Git operations. |
| Non-forward or divergent range | Check endpoint order and history; the generator requires ancestry in app and changed package ranges. |
| Multiple checkouts match a dependency | Narrow search roots or remove the ambiguity. |
| Ignore option fails validation | Check the nested layout and distinguish commit-type patterns from file globs. |
| Changed notes are not reflected | Regenerate the same output with `--overwrite`; existing Markdown is not updated automatically. |

## Work on dep-sync itself

```sh
dart pub get
dart analyze
dart test
dart pub global activate --source path /absolute/path/to/dep-sync
dep-gen changelogs --help
```

Path activation uses the local checkout. If an older generated executable snapshot
is reused after edits, remove only the generated snapshots under
`.dart_tool/pub/bin/dep_sync/`, reactivate, and verify the command again.
Do not publish or merge to test locally. See [RELEASING.md](../RELEASING.md) for
the repository's release process.
