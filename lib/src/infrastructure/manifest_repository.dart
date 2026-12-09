import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../domain/workspace_manifest.dart';

/// Parses `.dep-sync/manifest.yaml` into validated [WorkspaceManifest] settings.
///
/// Use [load] for a known workspace root or [parse] for YAML already in memory.
/// Workspace settings, exclusions, and changelog naming are accepted. Legacy project
/// lists, invalid field types, and escaping paths fail with [FormatException].
class ManifestRepository {
  /// Creates a stateless manifest reader.
  const ManifestRepository();

  /// Reads and validates the manifest beneath [workspaceRoot]; file errors propagate.
  WorkspaceManifest load({required Directory workspaceRoot}) => parse(
        File(p.join(workspaceRoot.path, '.dep-sync', 'manifest.yaml'))
            .readAsStringSync(),
      );

  /// Validates YAML [source] and applies defaults for omitted settings.
  ///
  /// This performs lexical path checks only; repository discovery separately
  /// checks existing filesystem paths for symlinks.
  WorkspaceManifest parse(String source) {
    final document = loadYaml(source);
    if (document is! YamlMap) {
      throw FormatException(
          'manifest.yaml must be a YAML map. Use workspace: {} for defaults.');
    }
    _keys(document, {'workspace', 'ignore_packages', 'changelogs'}, 'manifest');
    final workspace = document['workspace'] ?? <String, Object>{};
    if (workspace is! Map) {
      throw FormatException('workspace must be a map.');
    }
    _keys(
        workspace,
        {'search_roots', 'default_clone_root', 'use_resolution_workspace'},
        'workspace');
    final searchRoots = workspace.containsKey('search_roots')
        ? _strings(workspace['search_roots'], 'workspace.search_roots')
        : ['apps', 'packages'];
    final cloneRoot = workspace['default_clone_root'] ?? 'packages';
    if (cloneRoot is! String || cloneRoot.trim().isEmpty) {
      throw FormatException(
          'workspace.default_clone_root must be a relative directory.');
    }
    for (final path in [...searchRoots, cloneRoot]) {
      validateRelativePath(path);
    }
    final useResolutionWorkspace =
        workspace.containsKey('use_resolution_workspace')
            ? workspace['use_resolution_workspace']
            : false;
    if (useResolutionWorkspace is! bool) {
      throw FormatException(
          'workspace.use_resolution_workspace must be a boolean.');
    }
    final ignored = document.containsKey('ignore_packages')
        ? _strings(document['ignore_packages'], 'ignore_packages')
        : <String>[];
    for (final name in ignored) {
      if (!RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(name)) {
        throw FormatException(
            'ignore_packages uses exact dependency names, not paths or patterns: $name');
      }
    }
    return WorkspaceManifest(
      changelogs: _changelogs(document['changelogs']),
      searchRoots: searchRoots,
      defaultCloneRoot: cloneRoot,
      ignorePackages: ignored.toSet(),
      useResolutionWorkspace: useResolutionWorkspace,
    );
  }

  ChangelogConfig _changelogs(Object? value) {
    if (value == null) return const ChangelogConfig();
    if (value is! Map) throw FormatException('changelogs must be a map.');
    _keys(value, {'repo-names', 'groups', 'ignore', 'prefixes', 'tags'},
        'changelogs');
    final tags = value.containsKey('tags') ? value['tags'] : <String, Object>{};
    if (tags is! Map) throw FormatException('changelogs.tags must be a map.');
    _keys(tags, {'trim-prefix'}, 'changelogs.tags');
    final trimPrefixes = tags.containsKey('trim-prefix')
        ? _strings(tags['trim-prefix'], 'changelogs.tags.trim-prefix')
        : <String>[];
    for (final pattern in trimPrefixes) {
      if (!pattern.endsWith('/') ||
          pattern.contains('**') ||
          RegExp(r'[\\\x00-\x1f]').hasMatch(pattern)) {
        throw FormatException(
            'changelogs.tags.trim-prefix patterns must end in /; * matches within one path component, and ** is not supported.');
      }
    }
    final ignored =
        value.containsKey('ignore') ? value['ignore'] : <String, Object>{};
    if (ignored is! Map) {
      throw FormatException(
          'changelogs.ignore must be a map with commits and files lists.');
    }
    _keys(ignored, {'commits', 'files'}, 'changelogs.ignore');
    final ignore = ignored.containsKey('commits')
        ? _strings(ignored['commits'], 'changelogs.ignore.commits')
        : <String>[];
    for (final pattern in ignore) {
      if (!RegExp(r'^[a-zA-Z0-9_*-]+$').hasMatch(pattern)) {
        throw FormatException(
            'changelogs.ignore.commits uses commit types with optional * wildcards: $pattern');
      }
    }
    final ignorePaths = ignored.containsKey('files')
        ? _strings(ignored['files'], 'changelogs.ignore.files')
        : <String>[];
    for (final pattern in ignorePaths) {
      validateRelativePath(pattern);
      if (pattern.endsWith('/')) {
        throw FormatException(
            'Use a glob such as dir/** to ignore a directory: $pattern');
      }
    }
    final configuredPrefixes = value['prefixes'] ?? {};
    if (configuredPrefixes is! Map ||
        configuredPrefixes.entries.any((e) =>
            e.key is! String ||
            !RegExp(r'^[a-z][a-z0-9_-]*$').hasMatch(e.key as String) ||
            e.value is! String ||
            (e.value as String).trim().isEmpty ||
            RegExp(r'[\r\n]').hasMatch(e.value as String))) {
      throw FormatException(
          'changelogs.prefixes must map lowercase commit types to nonempty single-line section titles.');
    }
    final prefixes = {
      ...defaultChangelogPrefixes,
      ...configuredPrefixes.cast<String, String>()
    };
    final names = value['repo-names'] ?? {};
    if (names is! Map ||
        names.entries.any((e) =>
            e.key is! String ||
            (e.key as String).trim().isEmpty ||
            e.value is! String ||
            (e.value as String).trim().isEmpty ||
            (e.value as String).contains('\n'))) {
      throw FormatException(
          'changelogs.repo-names must map package/group keys to nonempty single-line names.');
    }
    final groups = value['groups'] ?? [];
    if (groups is! List) {
      throw FormatException('changelogs.groups must be a list.');
    }
    final keys = <String>{};
    final packages = <String>{};
    final parsed = <ChangelogGroup>[];
    for (final group in groups) {
      if (group is! Map) {
        throw FormatException('Each changelog group must be a map.');
      }
      _keys(group, {'name', 'key', 'includes'}, 'changelog group');
      final key = group['key'];
      final name = group['name'];
      if (key is! String ||
          key.trim().isEmpty ||
          !keys.add(key) ||
          name is! String ||
          name.trim().isEmpty ||
          name.contains('\n')) {
        throw FormatException(
            'Changelog groups require unique keys and nonempty single-line names.');
      }
      final includes = _strings(group['includes'], 'changelog group includes');
      if (includes.isEmpty || includes.any((item) => !packages.add(item))) {
        throw FormatException(
            'Each package may appear in only one changelog group; includes must not be empty.');
      }
      parsed.add(ChangelogGroup(key: key, name: name, includes: includes));
    }
    return ChangelogConfig(
        repoNames: names.cast<String, String>(),
        groups: parsed,
        ignore: ignore,
        ignorePaths: ignorePaths,
        prefixes: prefixes,
        tagTrimPrefixes: trimPrefixes);
  }

  /// Rejects unsupported keys so configuration mistakes cannot silently take effect.
  void _keys(Map map, Set<String> allowed, String location) {
    for (final key in map.keys) {
      if (!allowed.contains(key)) {
        throw FormatException(
            'Unknown $location key "$key". Repository lists (projects) are no longer supported; declare dependencies in the consumer pubspec.yaml.');
      }
    }
  }

  /// Checks that a YAML field is a list of nonempty strings, or throws.
  List<String> _strings(Object? value, String field) {
    if (value is! List ||
        value.any((item) => item is! String || item.trim().isEmpty)) {
      throw FormatException('$field must be a list of nonempty strings.');
    }
    return value.cast<String>();
  }
}

/// Rejects absolute, traversing, Git-metadata, or unsupported path spellings.
///
/// Use for manifest directories and repository-relative package paths before
/// joining them to a trusted root. This lexical check does not inspect symlinks.
void validateRelativePath(String path) {
  if (path.trim().isEmpty ||
      p.posix.isAbsolute(path) ||
      p.windows.isAbsolute(path) ||
      path.contains('\\') ||
      path.split('/').contains('..') ||
      path.split('/').contains('.git') ||
      path.contains(':') ||
      RegExp(r'[\x00-\x1f]').hasMatch(path)) {
    throw FormatException(
        'Paths must stay inside the workspace and use relative forward-slash paths: $path');
  }
}
