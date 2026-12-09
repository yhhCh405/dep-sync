import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../infrastructure/git_client.dart';
import '../infrastructure/git_url_normalizer.dart';
import '../infrastructure/manifest_repository.dart';
import '../infrastructure/pubspec_repository.dart';
import '../infrastructure/repository_locator.dart';
import '../infrastructure/workspace_locator.dart';
import 'git_dependency.dart';
import 'workspace_manifest.dart';

/// Generates release notes from committed consumer and dependency history.
/// Does not fetch, checkout, or modify repositories other than the output file.
class GenerateChangelogs {
  GenerateChangelogs({GitClient? git}) : git = git ?? GitClient();
  final GitClient git;

  Future<String> generate(String from, String to, {String? cwd}) async {
    final consumer = Directory(
        Directory(cwd ?? Directory.current.path).resolveSymbolicLinksSync());
    final workspace = const WorkspaceLocator().findWorkspaceRoot(consumer);
    final manifest = const ManifestRepository().load(workspaceRoot: workspace);
    final root = Directory(
        await git.require(consumer, ['rev-parse', '--show-toplevel']));
    final start = await _commit(root, from);
    final end = await _commit(root, to);
    await _ancestor(root, start, end);
    final pubspecPath = p
        .relative(p.join(consumer.path, 'pubspec.yaml'), from: root.path)
        .replaceAll('\\', '/');
    final before = await git.require(root, ['show', '$start:$pubspecPath']);
    final after = await git.require(root, ['show', '$end:$pubspecPath']);
    final name = (loadYaml(after) as Map)['name'];
    if (name is! String) {
      throw FormatException('Consumer pubspec must have a name.');
    }
    const parser = PubspecRepository();
    Map<String, GitDependency> dependencies(String source) => {
          for (final dep in parser.readGitDependenciesSource(source,
              ignored: manifest.ignorePackages))
            if (!manifest.ignorePackages.contains(dep.name)) dep.name: dep,
        };
    final old = dependencies(before);
    final updated = dependencies(after);
    final config = manifest.changelogs;
    final sections = <String, _Section>{};
    _Section section(String package) {
      final groups =
          config.groups.where((group) => group.includes.contains(package));
      final group = groups.isEmpty ? null : groups.single;
      final key = group?.key ?? package;
      final identity =
          group == null ? 'package:$package' : 'group:${group.key}';
      return sections.putIfAbsent(identity,
          () => _Section(config.repoNames[key] ?? group?.name ?? package));
    }

    section(name).addAll(await _log(
        root,
        start,
        end,
        p.equals(root.path, consumer.path)
            ? '.'
            : p.relative(consumer.path, from: root.path),
        ignore: config.ignore,
        ignorePaths: config.ignorePaths,
        prefixes: config.prefixes));
    final locator = RepositoryLocator(git);
    final index = await locator.index(workspace, manifest);
    const normalizer = GitUrlNormalizer();
    final names = {...old.keys, ...updated.keys}.toList()..sort();
    for (final package in names) {
      final a = old[package];
      final b = updated[package];
      final target = section(package);
      String identity(GitDependency dep) =>
          normalizer.normalize(dep.url, relativeTo: consumer.path);
      if (a == null || b == null || identity(a) != identity(b)) {
        final action = a == null
            ? 'Added'
            : b == null
                ? 'Removed'
                : 'Changed repository for';
        target.add(_Change('dependency:$package', 'Other Changes',
            '$action dependency `$package`'));
        continue;
      }
      if (a.ref == b.ref && a.path == b.path) continue;
      if (!RegExp(r'^[0-9a-fA-F]{7,40}$').hasMatch(a.ref) ||
          !RegExp(r'^[0-9a-fA-F]{7,40}$').hasMatch(b.ref)) {
        throw StateError(
            'Changelog ranges require pinned commit hashes for $package at both endpoints.');
      }
      final repository = locator.find(index, identity(b));
      if (repository == null) {
        throw StateError(
            'No local checkout for $package. Run dep-pull for the target commit first.');
      }
      final first = await _commit(repository, a.ref);
      final last = await _commit(repository, b.ref);
      await _ancestor(repository, first, last);
      // A package move may affect either its old or its new directory.
      target.addAll(await _log(
          repository, first, last, b.path.isEmpty ? '.' : b.path,
          oldPath: a.path.isEmpty ? '.' : a.path,
          ignore: config.ignore,
          ignorePaths: config.ignorePaths,
          prefixes: config.prefixes));
    }
    final fromLabel = await _label(root, from, start, config.tagTrimPrefixes);
    final toLabel = await _label(root, to, end, config.tagTrimPrefixes);
    final buffer =
        StringBuffer('## ${_escape(fromLabel)} → ${_escape(toLabel)}\n'
            '\n<!-- dep-sync-range: $start..$end -->\n');
    var firstSection = true;
    for (final entry
        in sections.values.where((entry) => entry.changes.isNotEmpty)) {
      if (!firstSection) buffer.writeln('\n---');
      firstSection = false;
      buffer.writeln('\n### ${_escape(entry.name)}');
      for (final category in {...config.prefixes.values, 'Other Changes'}) {
        final changes =
            entry.changes.values.where((change) => change.category == category);
        if (changes.isEmpty) continue;
        buffer.writeln('\n#### ${_escape(category)}\n');
        for (final change in changes) {
          buffer.writeln(
              '- ${_escape(change.subject)}${change.hash.startsWith('dependency:') ? '' : ' (${change.hash.substring(0, 7)})'}');
        }
      }
    }
    if (sections.values.every((entry) => entry.changes.isEmpty)) {
      buffer.writeln('\nNo changes.');
    }
    return buffer.toString();
  }

  Future<String> _label(Directory repo, String input, String hash,
      List<String> trimPrefixes) async {
    final tag = input.startsWith('refs/tags/') ? input.substring(10) : input;
    final result = await git.run(repo, [
      'rev-parse',
      '--verify',
      '--end-of-options',
      'refs/tags/$tag^{commit}'
    ]);
    if (!result.succeeded || result.stdout.trim() != hash) {
      return hash.substring(0, 7);
    }
    for (final pattern in trimPrefixes) {
      final expression =
          RegExp('^${pattern.split('*').map(RegExp.escape).join('[^/]*')}');
      final match = expression.firstMatch(tag);
      if (match != null && match.end < tag.length) {
        return tag.substring(match.end);
      }
    }
    return tag;
  }

  Future<String> _commit(Directory repo, String value) async {
    if (value.isEmpty ||
        value.startsWith('-') ||
        RegExp(r'[\x00-\x1f]').hasMatch(value)) {
      throw FormatException('Invalid commit: $value');
    }
    return git.require(
        repo, ['rev-parse', '--verify', '--end-of-options', '$value^{commit}']);
  }

  Future<void> _ancestor(Directory repo, String from, String to) async {
    final result =
        await git.run(repo, ['merge-base', '--is-ancestor', from, to]);
    if (!result.succeeded) {
      throw StateError(
          'Commit $from is not an ancestor of $to in ${repo.path}. Use a forward commit range.');
    }
  }

  Future<List<_Change>> _log(
      Directory repo, String from, String to, String path,
      {String? oldPath,
      List<String> ignore = const [],
      List<String> ignorePaths = const [],
      Map<String, String> prefixes = defaultChangelogPrefixes}) async {
    final result = await git.require(repo, [
      'log',
      '--reverse',
      '--no-merges',
      '--format=%H%x00%s',
      '$from..$to',
      '--',
      path,
      if (oldPath != null && oldPath != path) oldPath,
      for (final base in {path, if (oldPath != null) oldPath})
        for (final pattern in ignorePaths)
          ':(glob,exclude)${p.posix.join(base.replaceAll('\\', '/'), pattern)}',
    ]);
    final patterns = ignore
        .map((pattern) => RegExp(
            '^${pattern.split('*').map(RegExp.escape).join('.*')}\$',
            caseSensitive: false))
        .toList();
    return result
        .split('\n')
        .where((line) => line.contains('\x00'))
        .where((line) {
      final subject = line.substring(line.indexOf('\x00') + 1);
      final type = RegExp(r'^([a-zA-Z][a-zA-Z0-9_-]*)(?:\([^)]*\))?!?[ \t]*:')
          .firstMatch(subject)?[1];
      return type == null || !patterns.any((pattern) => pattern.hasMatch(type));
    }).map((line) {
      final split = line.indexOf('\x00');
      final subject = line.substring(split + 1);
      final prefix = RegExp(
              r'^([a-zA-Z][a-zA-Z0-9_-]*)(?:\([^)]*\))?!?[ \t]*:\s*(.*)$',
              caseSensitive: false)
          .firstMatch(subject);
      final mapped = prefixes[prefix?[1]?.toLowerCase()];
      final category = mapped ?? 'Other Changes';
      return _Change('${repo.path}:${line.substring(0, split)}', category,
          mapped == null ? subject : prefix![2]!,
          commit: line.substring(0, split));
    }).toList();
  }
}

class _Section {
  _Section(this.name);
  final String name;
  final changes = <String, _Change>{};
  void add(_Change change) => changes[change.identity] = change;
  void addAll(List<_Change> values) {
    for (final value in values) {
      add(value);
    }
  }
}

class _Change {
  _Change(this.identity, this.category, this.subject, {String? commit})
      : hash = commit ?? identity;
  final String identity;
  final String hash;
  final String category;
  final String subject;
}

String _escape(String text) => text.replaceAllMapped(
    RegExp(r'[\\`*_\[\]<>#]'), (match) => '\\${match[0]}');

/// Prepends a generated range once, preserving existing changelog content.
void writeChangelog(File file, String content, {bool overwrite = false}) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
      FileSystemEntityType.link) {
    throw StateError('Changelog output must not be a symlink.');
  }
  final existing = file.existsSync() ? file.readAsStringSync() : '';
  final heading = content.split('\n').first;
  final marker = RegExp(
          r'^<!-- dep-sync-range: ([0-9a-f]+)\.\.([0-9a-f]+) -->$',
          multiLine: true)
      .firstMatch(content);
  var entry = RegExp('^${RegExp.escape(heading)}\\r?\$', multiLine: true)
      .firstMatch(existing);
  if (marker != null) {
    final existingMarker = existing.indexOf(marker[0]!);
    if (existingMarker >= 0) {
      final headings = RegExp(r'^##[ \t]+[^\r\n]*', multiLine: true)
          .allMatches(existing.substring(0, existingMarker));
      if (headings.isNotEmpty) entry = headings.last;
    } else if (entry == null) {
      final oldHeading =
          '## ${marker[1]!.substring(0, 7)} → ${marker[2]!.substring(0, 7)}';
      entry = RegExp('^${RegExp.escape(oldHeading)}\\r?\$', multiLine: true)
          .firstMatch(existing);
    }
  }
  String updated;
  if (entry != null) {
    if (!overwrite) {
      throw StateError(
          'This commit range already exists in ${file.path}. Use --overwrite to replace that entry.');
    }
    final next = RegExp(r'^##[ \t]+', multiLine: true)
        .firstMatch(existing.substring(entry.end));
    final end = next == null ? existing.length : entry.end + next.start;
    updated = existing.substring(0, entry.start) +
        content +
        (end < existing.length ? '\n${existing.substring(end)}' : '');
  } else {
    updated = '$content${existing.isEmpty ? '' : '\n$existing'}';
  }
  file.parent.createSync(recursive: true);
  final temporary = file.parent.createTempSync('.dep-sync-changelog-');
  try {
    final staged = File(p.join(temporary.path, 'CHANGELOG.md'));
    staged.writeAsStringSync(updated, flush: true);
    staged.renameSync(file.path);
  } finally {
    temporary.deleteSync(recursive: true);
  }
}
