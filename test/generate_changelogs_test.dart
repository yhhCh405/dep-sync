import 'dart:io';

import 'package:dep_sync/src/domain/generate_changelogs.dart';
import 'package:dep_sync/src/infrastructure/manifest_repository.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';

void main() {
  final cliPath = p.join(Directory.current.path, 'bin', 'dep_sync.dart');
  late Fixture f;
  setUp(() => f = Fixture());
  tearDown(() => f.dispose());

  Future<(String, String)> history({bool noisy = false}) async {
    final repo = await f.remote('send-money',
        packageName: 'send_money_utils', packagePath: 'utils');
    File(p.join(repo.path, 'mobile', 'pubspec.yaml'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('name: send_money_mobile\n');
    await f.commit(repo, 'initial mobile');
    final first = await f.head(repo);
    f.pubspec(
        'dependencies:\n${f.dependency('send_money_utils', repo, ref: first, path: 'utils')}${f.dependency('send_money_mobile', repo, ref: first, path: 'mobile')}');
    await git(f.consumer, ['init', '-b', 'main']);
    await f.commit(f.consumer, 'initial app');
    final start = await f.head(f.consumer);
    File(p.join(repo.path, 'utils', 'note.dart')).writeAsStringSync('// note');
    File(p.join(repo.path, 'mobile', 'note.dart')).writeAsStringSync('// note');
    await f.commit(repo, 'feat(notes) \t: Add note UI');
    File(p.join(repo.path, 'unrelated.txt')).writeAsStringSync('unrelated');
    await f.commit(repo, 'fix: Unrelated repository change');
    File(p.join(repo.path, 'utils', 'note.dart')).writeAsStringSync('// fixed');
    await f.commit(repo, 'fix \t : Correct note text');
    if (noisy) {
      for (final subject in [
        'test: Package tests',
        'test(unit)  : Scoped tests',
        'chore-ci!: Package CI',
        'chore: Package cleanup',
        'testimony: Keep exact nonmatch',
        'Update package docs',
        'ADD(scope)  : Custom feature'
      ]) {
        File(p.join(repo.path, 'utils', 'note.dart'))
            .writeAsStringSync(subject);
        await f.commit(repo, subject);
      }
    }
    final last = await f.head(repo);
    f.pubspec(
        'dependencies:\n${f.dependency('send_money_utils', repo, ref: last, path: 'utils')}${f.dependency('send_money_mobile', repo, ref: last, path: 'mobile')}');
    await f.commit(f.consumer, 'refactor: Refactored workspace');
    if (noisy) {
      for (final subject in [
        'TEST(ui)! \t : App tests',
        'chore-release: App release',
        'Update app docs'
      ]) {
        File(p.join(f.consumer.path, 'notes.txt')).writeAsStringSync(subject);
        await f.commit(f.consumer, subject);
      }
    }
    final end = await f.head(f.consumer);
    await f.clone(repo);
    f.manifest('''workspace: {}
changelogs:
  repo-names:
    app: WP Standalone AAR
    sm: Send Money
  groups:
    - key: sm
      name: Default Money Title
      includes: [send_money_utils, send_money_mobile]
''');
    return (start, end);
  }

  test('uses historical pins, path filters, categories and group deduplication',
      () async {
    final (start, end) = await history();
    // Dirty working pubspecs must not affect historical release notes.
    f.pubspec('');
    final result =
        await GenerateChangelogs().generate(start, end, cwd: f.consumer.path);
    expect(result, contains('### WP Standalone AAR'));
    expect(result, contains('\n\n---\n\n### Send Money'));
    expect(RegExp(r'^---$', multiLine: true).allMatches(result), hasLength(1));
    expect(result, contains('#### Features'));
    expect(result, contains('#### Refactor'));
    expect(result, contains('#### Bug Fixed\n\n- Correct note text'));
    expect('Add note UI'.allMatches(result), hasLength(1));
    expect(result, isNot(contains('Unrelated repository change')));
    expect(result, matches(RegExp(r'Add note UI \([0-9a-f]{7}\)')));
    expect(f.pubspecFile.readAsStringSync(), isNot(contains('send_money')));
  });

  test('generation commands and dep-gen support custom output paths', () async {
    final (start, end) = await history();
    for (final command in ['generate', 'g', 'dep-gen']) {
      final result = await Process.run(
          Platform.resolvedExecutable,
          [
            if (command == 'dep-gen')
              p.join(p.dirname(cliPath), 'dep_gen.dart')
            else
              cliPath,
            if (command != 'dep-gen') command,
            'changelogs',
            start,
            end,
            '-o',
            '$command.md'
          ],
          workingDirectory: f.consumer.path);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final replacement = await Process.run(
          Platform.resolvedExecutable,
          [
            if (command == 'dep-gen')
              p.join(p.dirname(cliPath), 'dep_gen.dart')
            else
              cliPath,
            if (command != 'dep-gen') command,
            'changelogs',
            start,
            end,
            '-o',
            '$command.md',
            '--overwrite'
          ],
          workingDirectory: f.consumer.path);
      expect(replacement.exitCode, 0, reason: replacement.stderr.toString());
      expect(File(p.join(f.consumer.path, '$command.md')).readAsStringSync(),
          contains('### Send Money'));
    }
    expect(File(p.join(f.consumer.path, 'CHANGELOG.md')).existsSync(), false);
  });

  test('missing dependency objects fail without writing output', () async {
    final (start, end) = await history();
    f.clonePath('send-money').deleteSync(recursive: true);
    await expectLater(
        GenerateChangelogs().generate(start, end, cwd: f.consumer.path),
        throwsStateError);
    expect(File(p.join(f.consumer.path, 'CHANGELOG.md')).existsSync(), false);
  });

  test('ignore patterns filter types in both app and package logs', () async {
    final (start, end) = await history(noisy: true);
    final manifest =
        File(p.join(f.workspace.path, '.dep-sync', 'manifest.yaml'));
    manifest.writeAsStringSync(manifest.readAsStringSync().replaceFirst(
        'changelogs:',
        'changelogs:\n  ignore:\n    commits: [test, "chore*"]'));
    final result =
        await GenerateChangelogs().generate(start, end, cwd: f.consumer.path);
    for (final omitted in [
      'Package tests',
      'Scoped tests',
      'Package CI',
      'Package cleanup',
      'App tests',
      'App release'
    ]) {
      expect(result, isNot(contains(omitted)));
    }
    for (final kept in [
      'Keep exact nonmatch',
      'Update package docs',
      'Update app docs',
      'Add note UI',
      'Correct note text'
    ]) {
      expect(result, contains(kept));
    }
    manifest.writeAsStringSync(
        manifest.readAsStringSync().replaceFirst('[test, "chore*"]', '["*"]'));
    final allTypes =
        await GenerateChangelogs().generate(start, end, cwd: f.consumer.path);
    expect(allTypes, isNot(contains('Add note UI')));
    expect(allTypes, contains('Update package docs'));
  });

  test('ignored paths exclude metadata-only packages but retain real changes',
      () async {
    final (_, previous) = await history();
    final remote = Directory(p.join(f.root.path, 'remotes', 'send-money.git'));
    File(p.join(remote.path, 'mobile', '.flutter-plugins-dependencies'))
        .writeAsStringSync('generated');
    File(p.join(remote.path, 'mobile', '.fvm', 'config.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{}');
    for (final path in ['root.g.dart', 'lib/nested/model.g.dart']) {
      File(p.join(remote.path, 'mobile', path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('// generated');
    }
    File(p.join(remote.path, 'utils', 'note.dart'))
        .writeAsStringSync('// real feature');
    await f.commit(remote, 'feat: Mixed feature and generated metadata');
    final hash = await f.head(remote);
    await git(f.clonePath('send-money'), ['fetch', 'origin']);
    f.pubspec(
        'dependencies:\n${f.dependency('send_money_utils', remote, ref: hash, path: 'utils')}${f.dependency('send_money_mobile', remote, ref: hash, path: 'mobile')}');
    File(p.join(f.consumer.path, '.flutter-plugins-dependencies'))
        .writeAsStringSync('generated');
    await f.commit(f.consumer, 'chore: Pin mixed feature');
    final end = await f.head(f.consumer);
    f.manifest('workspace: {}\n');
    final unfiltered = await GenerateChangelogs()
        .generate(previous, end, cwd: f.consumer.path);
    expect(unfiltered, contains('### send\\_money\\_mobile'));
    f.manifest(
        'workspace: {}\nchangelogs:\n  ignore:\n    files: [.flutter-plugins-dependencies, ".fvm/**", "**/*.g.dart"]\n');
    final filtered = await GenerateChangelogs()
        .generate(previous, end, cwd: f.consumer.path);
    expect(filtered, isNot(contains('### send\\_money\\_mobile')));
    expect(filtered, contains('### send\\_money\\_utils'));
    expect(filtered, contains('Mixed feature and generated metadata'));
    File(p.join(f.consumer.path, '.flutter-plugins-dependencies'))
        .writeAsStringSync('updated');
    await f.commit(f.consumer, 'feat: Metadata only');
    final metadataEnd = await f.head(f.consumer);
    final metadata = await GenerateChangelogs()
        .generate(end, metadataEnd, cwd: f.consumer.path);
    expect(metadata, contains('No changes.'));
  });

  test('custom prefixes rename and combine categories', () async {
    final (start, end) = await history(noisy: true);
    final manifest =
        File(p.join(f.workspace.path, '.dep-sync', 'manifest.yaml'));
    manifest.writeAsStringSync(manifest.readAsStringSync().replaceFirst(
        'changelogs:',
        'changelogs:\n  prefixes: {feat: Enhancements, add: Enhancements, fix: Corrections}'));
    final result =
        await GenerateChangelogs().generate(start, end, cwd: f.consumer.path);
    expect(result, contains('#### Enhancements'));
    expect(result, contains('Add note UI'));
    expect(result, contains('Custom feature'));
    expect(result, isNot(contains('ADD(scope)')));
    expect(result, contains('#### Corrections\n\n- Correct note text'));
    expect(result, isNot(contains('#### Features')));
    expect(result, isNot(contains('#### Bug Fixed')));
    expect(result, contains('#### Refactor'));
    final money = result.split('### Send Money').last;
    expect('#### Enhancements'.allMatches(money), hasLength(1));
  });

  test('tag headings support namespaces, trimming and annotated tags',
      () async {
    final (start, end) = await history();
    await git(f.consumer, ['tag', 'wp/android/2.1.3-rc.2', start]);
    await git(f.consumer, [
      '-c',
      'user.name=Test',
      '-c',
      'user.email=test@example.com',
      'tag',
      '-a',
      'wp/android/2.2.0-rc.13',
      end,
      '-m',
      'Release'
    ]);
    final generator = GenerateChangelogs();
    final full = await generator.generate(
        'wp/android/2.1.3-rc.2', 'wp/android/2.2.0-rc.13',
        cwd: f.consumer.path);
    expect(full,
        startsWith('## wp/android/2.1.3-rc.2 → wp/android/2.2.0-rc.13\n'));
    final manifest =
        File(p.join(f.workspace.path, '.dep-sync', 'manifest.yaml'));
    manifest.writeAsStringSync(manifest.readAsStringSync().replaceFirst(
        'changelogs:', 'changelogs:\n  tags:\n    trim-prefix: ["wp/*/"]'));
    final trimmed = await generator.generate(
        'refs/tags/wp/android/2.1.3-rc.2', 'wp/android/2.2.0-rc.13',
        cwd: f.consumer.path);
    expect(trimmed, startsWith('## 2.1.3-rc.2 → 2.2.0-rc.13\n'));
    final hashed = await generator.generate(start, end, cwd: f.consumer.path);
    expect(hashed,
        startsWith('## ${start.substring(0, 7)} → ${end.substring(0, 7)}\n'));
    final output = File(p.join(f.consumer.path, 'preview.md'));
    writeChangelog(output, hashed);
    expect(() => writeChangelog(output, trimmed), throwsStateError);
    writeChangelog(output, trimmed, overwrite: true);
    expect(output.readAsStringSync(), trimmed);
    // Recognize pre-tag-heading output too, without a stable range marker.
    output.writeAsStringSync(
        hashed.replaceAll(RegExp(r'\n<!-- dep-sync-range: .* -->\n'), ''));
    writeChangelog(output, trimmed, overwrite: true);
    expect(output.readAsStringSync(), trimmed);
    await git(f.consumer, ['tag', '2.1.3-rc.2', start]);
    await git(f.consumer, ['tag', '2.2.0-rc.13', end]);
    final plain = await generator.generate('2.1.3-rc.2', '2.2.0-rc.13',
        cwd: f.consumer.path);
    expect(plain, startsWith('## 2.1.3-rc.2 → 2.2.0-rc.13\n'));
  });

  test('rejects reversed standalone range', () async {
    final (start, end) = await history();
    await expectLater(
        GenerateChangelogs().generate(end, start, cwd: f.consumer.path),
        throwsStateError);
  });

  test(
      'writes custom output preserving prior notes and refuses duplicate ranges',
      () {
    final output = File(p.join(f.consumer.path, 'releases', 'notes.md'));
    output.parent.createSync();
    output.writeAsStringSync('# Previous notes\n');
    writeChangelog(output, '## abc1234 → def5678\n\nNew notes.\n');
    expect(output.readAsStringSync(), endsWith('# Previous notes\n'));
    expect(() => writeChangelog(output, '## abc1234 → def5678\n'),
        throwsStateError);
  });

  test('overwrite replaces only the matching range in its original position',
      () {
    final file = File(p.join(f.consumer.path, 'CHANGELOG.md'));
    const newer = '# Changelog\n\n## new → newest\n\nKeep newer.\n\n';
    const older = '## old → older\n\nKeep older.\n';
    file.writeAsStringSync(
        '$newer## abc1234 → def5678\n\nOld notes.\n\n$older');
    writeChangelog(file, '## abc1234 → def5678\n\nUpdated notes.\n',
        overwrite: true);
    expect(file.readAsStringSync(),
        '$newer## abc1234 → def5678\n\nUpdated notes.\n\n$older');
    writeChangelog(file, '## old → older\nLast notes.\n', overwrite: true);
    expect(file.readAsStringSync(), endsWith('## old → older\nLast notes.\n'));
    expect(file.readAsStringSync(), isNot(contains('Old notes.')));
  });

  test('manifest rejects overlapping groups and unknown changelog options', () {
    const parser = ManifestRepository();
    for (final tags in [
      '[]',
      '{unknown: []}',
      '{trim-prefix: ["wp/**/"]}',
      '{trim-prefix: [wp]}'
    ]) {
      expect(() => parser.parse('changelogs: {tags: $tags}'),
          throwsFormatException);
    }
    for (final prefixes in ['{Fix: Bugs}', '{fix: 1}', '{fix: ""}']) {
      expect(() => parser.parse('changelogs: {prefixes: $prefixes}'),
          throwsFormatException);
    }
    expect(() => parser.parse('changelogs: {ignore: [test]}'),
        throwsFormatException);
    expect(() => parser.parse('changelogs: {ignore: {unknown: []}}'),
        throwsFormatException);
    expect(() => parser.parse('changelogs: {ignore: {files: ["../outside"]}}'),
        throwsFormatException);
    for (final value in ['test', '[1]', '["test("]', '[""]']) {
      expect(() => parser.parse('changelogs: {ignore: {commits: $value}}'),
          throwsFormatException);
    }
    expect(() => parser.parse('changelogs: {unknown: true}'),
        throwsFormatException);
    expect(() => parser.parse('''changelogs:
  groups:
    - {key: a, name: A, includes: [same]}
    - {key: b, name: B, includes: [same]}
'''), throwsFormatException);
  });
}
