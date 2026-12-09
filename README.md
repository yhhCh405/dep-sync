<div align="center">

# dep_sync

### Keep your Flutter & Dart Git dependencies in sync.

**Clone the right repositories. Check out the right commits. Share changes without copying Git hashes by hand.**

[![pub package](https://img.shields.io/pub/v/dep_sync.svg)](https://pub.dev/packages/dep_sync)
[![pub points](https://img.shields.io/pub/points/dep_sync)](https://pub.dev/packages/dep_sync/score)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-informational)](https://pub.dev/packages/dep_sync)

[**Get started**](#quick-start) · [**See the workflow**](#how-it-works) · [**Configuration**](#configuration) · [**Examples**](example/README.md)

</div>

---

- [Quick start](#quick-start)
- [Manifest configuration](#configuration)
- [CLI reference](#cli-reference)
- [Generate release changelogs](#generate-release-changelogs)
- [Troubleshooting](#troubleshooting)
- [Examples](#examples)
- [Development and contributing](#development-and-contributing)

## Why dep_sync?

If your Flutter app depends on packages stored in **separate Git repositories**, keeping an editable local workspace aligned with `pubspec.yaml` gets repetitive:

- Clone each package repository manually.
- Check out the exact commit required by your app after switching branches.
- Copy new commit hashes into `pubspec.yaml` when a package changes.
- Repeat the process for teammates and across projects.

`flutter pub get` resolves Git dependencies into Pub's cache; it doesn't maintain your **separate, editable Git checkouts**.

`dep_sync` maintains those editable checkouts. Your app's `pubspec.yaml` remains the source of truth for dependency versions, while a small workspace manifest tells the CLI where your repositories live.

| Command | What it does |
| --- | --- |
| `dep-pull` | Find or clone your app's direct Git dependencies, then check out their declared refs. |
| `dep-push` | Pin local dependency commits in the app's `pubspec.yaml` and refresh its `dep-sync.lock` run receipt. |

> **Important:** `dep-push` updates `pubspec.yaml`; it does **not** run `git push` or publish your packages. Commit and push package changes with Git first.

Use **`dep-pull`** and **`dep-push`** for daily work, or the equivalent `dep-sync pull` and `dep-sync push` subcommands.

## Built for multi-repository Flutter teams

The motivating use case is a workspace with **multiple Flutter apps** and **multiple Dart packages per Git repository**. For example:

```text
workspace/
├── .dep-sync/manifest.yaml
├── standalone/
│   ├── customer_app/pubspec.yaml
│   └── store_app/pubspec.yaml
└── packages/
    ├── app-foundation/            # One Git repository
    │   ├── foundation_api/pubspec.yaml
    │   └── foundation_utils/pubspec.yaml
    └── payment-feature/         # Another Git repository
        ├── payment_ui/pubspec.yaml
        └── payment_utils/pubspec.yaml
```

Each app declares the Git packages it needs in its own `pubspec.yaml`. Packages in the same repository share a Git URL and commit hash, with `git.path` identifying the package inside that repository. **dep_sync checks out each repository once** and keeps its local commit aligned with the selected app's declarations.

This is illustrated in [Example 2: multiple packages per repository](example/example-workspace-2/README.md), including optional Pub workspace generation. The examples are templates using placeholder remotes, not live repositories.

## Quick start

### 1. Install

Requires **Dart 3.6 or later, below 4.0**, Git, and access to your Git repositories. Supports macOS, Linux, and Windows.

```bash
dart pub global activate dep_sync
dep-sync --version
```

Ensure Dart and Pub's global executable directory are on `PATH`. The default executable directory is `$HOME/.pub-cache/bin` on macOS/Linux and `%LOCALAPPDATA%\Pub\Cache\bin` on Windows; a custom `PUB_CACHE` changes this location. You don't need to add `dep_sync` to your app dependencies.

The CLI's SDK requirement is independent of the app it synchronizes. Older app SDK constraints are preserved when Pub workspace generation is disabled.

<details>
<summary><strong>Installing from source or troubleshooting PATH</strong></summary>

From a checkout of this repository, run `dart pub global activate --source path .`.

If `dep-pull` reports `dart: command not found`, add your Dart SDK's `bin` directory to `PATH`. A shell alias such as `dart="fvm dart"` cannot be used by Pub's executable launcher.

</details>

### 2. Declare Git dependencies

For example, in `apps/shop_app/pubspec.yaml`:

```yaml
dependencies:
  shared_widgets:
    git:
      url: git@github.com:your-org/shared_widgets.git
      ref: a12bc34de56f7890123456789abcdef012345678
  auth_client:
    git:
      url: git@github.com:your-org/auth_client.git
      ref: b23cd45ef67890123456789abcdef01234567890
```

*The repository URLs and commit hashes above are placeholders.*

### 3. Create a workspace manifest

Create `.dep-sync/manifest.yaml` at the shared workspace root:

```yaml
workspace:
  search_roots: [apps, packages]
  default_clone_root: packages
ignore_packages: []
```

Start with this layout (the `packages/` directory can be empty):

```text
shop_workspace/
├── .dep-sync/
│   └── manifest.yaml
├── apps/
│   └── shop_app/
│       └── pubspec.yaml
└── packages/
```

### 4. Pull the declared versions

```bash
cd shop_workspace/apps/shop_app
dep-pull
```

The CLI searches the configured roots for matching Git origins, reuses existing checkouts, clones missing repositories, and checks out the declared refs.

```text
shop_workspace/
├── .dep-sync/manifest.yaml
├── apps/shop_app/pubspec.yaml
└── packages/
    ├── shared_widgets/   # checked out at the declared ref
    └── auth_client/      # checked out at the declared ref
```

Pull normally checks out commits in **detached HEAD** state. Create a branch inside a package before making changes (for example, `git switch -c fix-login`). Dirty checkouts are protected by default.

## How it works

```text
             App: pubspec.yaml
          (Git URLs + pinned refs)
                     │
             dep-pull
                     ▼
        Local package Git clones
          (checkout matching refs)
                     │
          edit → commit → git push
                     │
             dep-push
                     ▼
             App: pubspec.yaml
          (updated commit hashes)
```

### Share a package change

```bash
# From shop_workspace/apps/shop_app
cd ../../packages/auth_client
git switch -c fix-login
# Edit and test the package.
git add .
git commit -m "Fix login"
git push -u origin fix-login

cd ../../apps/shop_app
dep-push
git diff -- pubspec.yaml
```

`dep-push` pins **every managed Git dependency** to its current local commit, not just the package you edited. Review the entire diff, keep all managed dependency working trees clean, run your usual `flutter pub get` if needed, then commit and push the app changes separately. Your teammates can run `dep-pull` after updating their app checkout.

### The dep-push run receipt

Every successful `dep-push` creates or refreshes `dep-sync.lock` beside the
selected app's pubspec, even if its refs are already pinned or it has no managed
Git dependencies. Commit this receipt with the app's pubspec changes:

```yaml
# Generated by dep-push. Do not edit manually.

lock_version: 1

last_dep_push:
  completed_at_utc: "2026-11-03T02:30:00Z"
  tool_version: "0.2.2"
```

The receipt records the last successful run; dependency commits remain in the
pubspec. Validation or pubspec-save failures leave the previous receipt unchanged.
Both files are replaced atomically individually. If saving the receipt fails
following a successful pubspec save, the command reports that refs were saved and
asks you to fix the error and rerun `dep-push`.

### Develop against the local copies

By default, `pull` **checks out repositories** but does not change how Pub resolves your app's Git dependencies. To use local source while developing, you can add `apps/shop_app/pubspec_overrides.yaml`:

```yaml
dependency_overrides:
  shared_widgets:
    path: ../../packages/shared_widgets
  auth_client:
    path: ../../packages/auth_client
```

Then run `flutter pub get` (or `dart pub get`). Keep local overrides out of version control if that is your team's policy, and remove or update them when returning to the declared Git versions. Alternatively, enable [optional Pub workspace generation](#optional-pub-workspace-generation) for a shared workspace. Without native workspace mode, dep_sync does not run Flutter, FVM, Pub, or Melos commands.

## Configuration

`.dep-sync/manifest.yaml` configures repository discovery, native Pub workspaces,
and changelog presentation. Dependency URLs and pinned versions remain in the
standalone app's pubspec. The nearest ancestor containing the manifest defines
the workspace root. Run commands from an app directory or use `--cwd`.

Folder names are configurable: `apps`, `standalone`, `products`, `libraries`,
and `demos` are all valid choices. See [Example 3](example/example-workspace-3/README.md).

### Complete manifest example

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

### Workspace configuration reference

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

### Editor hover help and completion

The [manifest JSON Schema](schema/manifest.schema.json) provides field descriptions, completion, and validation with the [Red Hat YAML extension](https://marketplace.visualstudio.com/items?itemName=redhat.vscode-yaml).

Automatic detection for `**/.dep-sync/manifest.yaml` has been submitted to [SchemaStore](https://github.com/SchemaStore/schemastore/pull/6582). Once that contribution is merged and published, editors using an up-to-date SchemaStore catalog can recognize the manifest without a schema comment or custom association.

For immediate or offline use, copy `schema/manifest.schema.json` into your workspace's `.dep-sync/` folder and add this first line to the manifest:

```yaml
# yaml-language-server: $schema=./manifest.schema.json
```

In this source repository, `.vscode/settings.json` already associates the schema. Editor configuration is optional for running the CLI.

### Optional Pub workspace generation

If your app uses `resolution: workspace`, enable:

```yaml
workspace:
  search_roots: [packages]
  default_clone_root: packages
  use_resolution_workspace: true
ignore_packages: []
```

After a successful pull, dep_sync prepares the root Pub workspace and missing resolution overrides for the selected app, managed package paths, recursive local path dependencies, explicit nested members, and necessary ancestor packages. Packages declared through `git.path` are listed by their package paths. Nested members are listed only through their parent. Use explicit member paths; workspace globs are not expanded.

Native workspace pulls now run Pub resolution automatically. Consumer FVM pins (`.fvmrc` or `.fvm/fvm_config.json`) take precedence over workspace pins; FVM installs the pinned SDK and runs `flutter pub get --no-example`. Without a pin, Flutter workspaces use `flutter` on PATH and pure Dart workspaces use the running Dart SDK. Use `--skip-pub-get` to prepare checkouts and configuration only. Progress is reported every 10 seconds and output is saved to `.dep-sync/pub-get.log`. Pub resolves workspace member dependencies to their local copies, including dependencies declared with Git sources; those members do not need separate path overrides.

<details>
<summary><strong>Workspace generation requirements and file ownership</strong></summary>

- Every member needs a Dart SDK lower bound of at least 3.6.0, and members must have compatible SDK constraints and unique names. Package SDK constraints are never rewritten.
- Existing user-maintained root pubspecs must already list the required members. Existing user overrides are preserved; add `resolution: workspace` yourself if a conflicting override needs it.
- Generated-file ownership is recorded in `.dep-sync/pub-workspace-state.json`. Keep that state with generated files. Edited generated files produce a conflict instead of being overwritten.
- A later pull updates generated membership for the selected app and removes stale, unchanged generated overrides. It does not include every app in the workspace automatically. Excluded packages are left alone.
- This mode does not fetch transitive Git dependencies. A local path dependency on an ignored package is rejected.
- Untracked legacy `melos.yaml` generated by the shell tool is backed up to `.dep-sync/legacy-melos.yaml` and removed when it generates incompatible package overrides. Tracked or customized legacy configuration requires manual migration. Native resolution does not invoke Melos; use Melos 7 with workspace-compatible configuration if you need Melos scripts.
- Turning the setting off leaves generated configuration in place. It does not undo the Pub workspace setup.
- Pub forbids `dependency_overrides` for packages that are also workspace members, even when the override points to the same local folder. Workspace generation checks these conflicts before checkout.
- Untracked files with the Melos `melos_managed_dependency_overrides` marker can be migrated entry by entry. Only paths that point exactly to selected workspace members are redundant; version pins and paths to non-members are preserved. Extra fields/comments, tracked or staged files, and ordinary user override files are protected.
- Pub allows each dependency to be overridden only once across a workspace. Identical duplicate pins in eligible Melos-generated files are consolidated at the generated root. Paths are compared by their resolved package directories and rewritten relative to the root. Different versions or targets produce a conflict; protected files are not rewritten. An existing user root must already contain the matching shared override, otherwise manual configuration is required.
- The state file records centralized overrides and their origins. Repeated pulls keep them for the selected app, and later edits to origin files require reconciliation rather than silently losing a pin. Preserve this state with the generated workspace configuration.
- An override's path alone does not add that package to the workspace. Overrides for non-members remain intact.
- Exact untracked resolution overrides generated by dep_sync do not block ordinary pull/push. Edited or tracked changes remain protected; `--fresh` still requires `--force` to discard generated local overrides.

</details>

See the [multi-package workspace example](example/example-workspace-2/README.md) for a complete setup.

## CLI reference

The `dep-pull`, `dep-push`, and `dep-gen` aliases display a bordered DEP-SYNC notice with the subtitle **Git Multi-Repos Workspace Dependencies Synchronization**. Terminal color is disabled for redirected output and when `NO_COLOR` is set.

**Recommended everyday commands:**

```bash
dep-pull [options]
dep-push [options]
dep-gen changelogs <commit-from> <commit-to> [options]
```

**Unified CLI alternatives:**

```bash
dep-sync pull [options]
dep-sync push [options]
dep-sync generate changelogs <commit-from> <commit-to> [options]
dep-sync --help
dep-sync --version
```

`dep-pull` and `dep-push` support `--cwd <consumer-directory>` and `--verbose`; `DEP_SYNC_VERBOSE=1` enables verbose output.

| Pull option | Behavior |
| --- | --- |
| `--repo-update` | Fetch and use the remote tip for a declared branch ref; does not reset your local branch. |
| `--pull-branch` | Fetch and use the unique remote branch containing a commit or tag; fails if ambiguous. |
| `--fallback-branch <name>` | Use a fallback remote branch if the requested ref cannot be resolved; does not rewrite the declared ref. |
| `--force` | Discard local tracked changes and untracked files in managed checkouts. |
| `--fresh` | Prepare replacement clones before replacing existing ones, subject to safety checks. |

> **Destructive combination:** `--fresh --force` can discard ignored files and unpublished commits in replaced clones. Use it only for disposable checkouts.

<details>
<summary><strong>Safety guarantees and important boundaries</strong></summary>

- Manages **direct** Git declarations in `dependencies`, `dev_dependencies`, and `dependency_overrides`; it does not recursively fetch transitive Git dependencies.
- Multiple packages in one repository must agree on the Git ref. Package subdirectories can be declared with `git.path`.
- Does not manage the repository containing the selected app.
- Refuses dirty checkouts by default, ambiguous matching clones, unsafe destinations, and conflicting repository refs.
- Ignored dependencies are not cloned, fetched, checked out, or pinned. If ignored and managed packages share a repository, the command fails rather than partially managing that repository.
- A successful `push` preserves unrelated YAML content and checks for concurrent pubspec edits before atomic replacement.
- A failed preparation protects existing working files and HEADs, though fetch metadata or newly created parent folders may remain. Applying changes across multiple repositories is **not** one atomic transaction; rerun after fixing a disk, permission, or concurrent-edit failure.
- `git.tag_pattern` is not supported for managed packages; use an explicit ref or ignore the package.
- `--fresh` refuses worktrees, submodules, and nested Git repositories.

</details>

<details>
<summary><strong>More operational details</strong></summary>

- When a ref is omitted, the remote's default branch is used. Existing local branches normally resolve to their local tips; use `--repo-update` when you want the remote branch tip.
- Removing a Git declaration stops management of that dependency but does not delete its local clone.
- Regular hosted, SDK, and path dependencies are not changed by Git synchronization.
- Package paths and checkout locations must stay within the workspace; symlink checkout locations are rejected. Multiple matching origins are ambiguous, and repositories with colliding clone names must be placed in distinct directories under a search root.
- Existing user Pub workspace configuration is kept intact. Generated overrides may be updated or removed only when their recorded contents remain unchanged. Avoid simultaneous pulls into the same workspace.
- Earlier prototype manifests using `projects`, the `--melos-only` or `--skip-bootstrap` flags, or only `*.code-workspace` identification must be migrated to the `workspace` manifest format.

</details>

## Generate release changelogs

Generate release notes from standalone commits and their pinned package versions,
without collecting repository histories by hand. This command uses the complete
[manifest configuration](#complete-manifest-example) shown above.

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

## Examples

| Example | Best for | What it demonstrates |
| --- | --- | --- |
| **[Example 2: Multiple packages per Git repository](example/example-workspace-2/README.md)** | **Real-world multi-repo Flutter architectures** | Two apps, shared multi-package repositories, `git.path`, and optional Pub workspace generation. |
| [Example 1: One package per repository](example/example-workspace-1/README.md) | Getting started | An app using separate, single-package Git repositories. |
| [Example 3: Custom workspace layouts](example/example-workspace-3/README.md) | Advanced setups | Nested apps, renamed local clones, custom search roots, and ignored dependencies. |

These example directories are **templates**: replace placeholder URLs and commit hashes with accessible Git repositories before running them. For a self-contained test requiring no remote credentials, run from a source checkout:

```bash
dart pub get
dart run example/local_demo.dart
```

The demo creates temporary local Git fixtures and verifies the pull/push workflow.

## Development and contributing

The implementation separates CLI parsing, synchronization use cases, and infrastructure adapters. Git, pubspec, and process execution are injectable for testing. Contributions and bug reports are welcome through [GitHub Issues](https://github.com/yhhCh405/dep-sync/issues).

```bash
dart pub get
dart format --output=none --set-exit-if-changed bin lib test example
dart analyze --fatal-infos
dart test
dart run example/local_demo.dart
dart pub publish --dry-run
```

To test your checkout without publishing:

```sh
dart pub global activate --source path /absolute/path/to/dep-sync
dep-gen changelogs --help
```

Path activation uses the local checkout. If an older generated executable snapshot
is reused after edits, remove only the generated snapshots under
`.dart_tool/pub/bin/dep_sync/`, reactivate, and verify the command again.

CI tests real local Git repository scenarios on macOS, Linux, and Windows with Dart 3.6.2 and stable. For publishing and version tagging, see [RELEASING.md](RELEASING.md).

## License

[MIT](LICENSE) © 2026 Ye Htet Hein.

---

<div align="center">

**Useful for your Flutter team?** [Explore on pub.dev](https://pub.dev/packages/dep_sync) · [Report an issue](https://github.com/yhhCh405/dep-sync/issues)

</div>
