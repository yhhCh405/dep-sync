/// Workspace search locations and package exclusions, loaded from the manifest.
///
/// Use `ManifestRepository` to validate user-provided YAML before constructing
/// this model. Directory paths are relative to the shared workspace root;
/// [ignorePackages] contains exact pubspec dependency names, not repository URLs.
/// The consumer pubspec, rather than this configuration, selects repositories.
class WorkspaceManifest {
  /// Creates configuration with `apps`/`packages` search roots and no exclusions.
  const WorkspaceManifest({
    this.searchRoots = const ['apps', 'packages'],
    this.defaultCloneRoot = 'packages',
    this.useResolutionWorkspace = false,
    this.ignorePackages = const {},
    this.changelogs = const ChangelogConfig(),
  });

  /// Relative directories to search recursively for existing Git checkouts.
  final List<String> searchRoots;

  /// Relative parent for new clones; also searched for existing repositories.
  final String defaultCloneRoot;

  /// Whether pull prepares a Pub workspace for the selected consumer.
  final bool useResolutionWorkspace;

  /// Exact dependency names excluded from both synchronization and ref pinning.
  final Set<String> ignorePackages;

  final ChangelogConfig changelogs;
}

/// Display names and explicitly ordered package groups for generated changelogs.
class ChangelogConfig {
  const ChangelogConfig(
      {this.repoNames = const {},
      this.groups = const [],
      this.ignore = const [],
      this.ignorePaths = const [],
      this.prefixes = defaultChangelogPrefixes,
      this.tagTrimPrefixes = const []});
  final Map<String, String> repoNames;
  final List<ChangelogGroup> groups;

  /// Case-insensitive commit-type patterns; * matches any characters.
  final List<String> ignore;

  /// Package-relative Git glob patterns excluded from changelog history.
  final List<String> ignorePaths;

  /// Commit types mapped to section titles.
  final Map<String, String> prefixes;

  /// Leading tag-name glob patterns removed for display only.
  final List<String> tagTrimPrefixes;
}

/// Packages whose changes should share one section.
class ChangelogGroup {
  const ChangelogGroup(
      {required this.key, required this.name, required this.includes});
  final String key;
  final String name;
  final List<String> includes;
}

/// Default headings for recognized Conventional Commit types.
const defaultChangelogPrefixes = {
  'feat': 'Features',
  'refactor': 'Refactor',
  'fix': 'Bug Fixed'
};
