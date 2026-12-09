import 'dart:io';
import 'package:args/command_runner.dart';
import '../domain/dep_pull_use_case.dart';
import '../domain/dep_push_use_case.dart';
import '../domain/options.dart';
import '../domain/generate_changelogs.dart';
import 'package:path/path.dart' as p;
import '../infrastructure/git_client.dart';
import '../version.dart';

/// Version printed by all CLI entrypoints; kept in sync with pubspec.yaml by a test.
const packageVersion = depSyncVersion;

/// Formats the alias notice, with optional terminal color and equal-width borders.
String formatDepSyncNotice({bool ansi = false}) {
  const title = 'DEP-SYNC';
  const subtitle = 'Git Multi-Repos Workspace Dependencies Synchronization';
  final width = subtitle.length + 6;
  String center(String text) =>
      text.padLeft(text.length + (width - text.length) ~/ 2).padRight(width);
  String muted(String text) => ansi ? '\x1b[2m$text\x1b[0m' : text;
  final heading = center(title);
  final styledHeading = ansi ? '\x1b[1;36m$heading\x1b[0m' : heading;
  return '\n${muted('╭${'─' * width}╮')}\n'
      '${muted('│')}$styledHeading${muted('│')}\n'
      '${muted('│')}${muted(center(subtitle))}${muted('│')}\n'
      '${muted('╰${'─' * width}╯')}\n';
}

/// Prints the product notice; redirects and NO_COLOR receive no ANSI sequences.
void printDepSyncNotice() {
  final ansi = stdout.hasTerminal &&
      stdout.supportsAnsiEscapes &&
      !Platform.environment.containsKey('NO_COLOR');
  stdout.writeln(formatDepSyncNotice(ansi: ansi));
}

/// Parses CLI arguments, dispatches commands, and reports expected failures.
///
/// Executable entrypoints call this with their argument list. Usage, input, Git,
/// and filesystem failures are translated into messages and process exit codes;
/// the function does not call `exit`, allowing outstanding cleanup to complete.
Future<void> runDepSync(List<String> arguments) async {
  final runner = CommandRunner<int>('dep-sync',
      'Synchronize Git dependencies across Dart and Flutter repositories.')
    ..argParser.addFlag('version',
        abbr: 'v', negatable: false, help: 'Show version information.')
    ..addCommand(_PullCommand())
    ..addCommand(_PushCommand())
    ..addCommand(_GenerateCommand());
  try {
    final results = runner.parse(arguments);
    if (results.flag('version')) {
      stdout.writeln('dep-sync version $packageVersion');
      return;
    }
    exitCode = await runner.runCommand(results) ?? 0;
  } on UsageException catch (error) {
    stderr.writeln(error);
    exitCode = 64;
  } on ProcessException catch (error) {
    stderr.writeln(
        '[x] Could not run ${error.executable}. Ensure the executable is installed and available on PATH. ${redact(error.message)}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln('[x] ${error.message}: ${error.path ?? ''}');
    exitCode = 1;
  } on FormatException catch (error) {
    stderr.writeln('[x] ${redact(error.message)}');
    exitCode = 65;
  } on StateError catch (error) {
    stderr.writeln('[x] ${redact(error.message)}');
    exitCode = 1;
  }
}

/// Maps `dep-sync pull` flags to [PullOptions] and invokes [DepPullUseCase].
///
/// Registered by [runDepSync]; let the command runner parse arguments before
/// calling [run]. Repository and filesystem behavior stays in the use case.
class _PullCommand extends Command<int> {
  /// Registers checkout, replacement, fallback, directory, and verbosity options.
  _PullCommand() {
    argParser
      ..addFlag('skip-pub-get',
          negatable: false,
          help:
              'Prepare the native Pub workspace without resolving dependencies.')
      ..addFlag('repo-update',
          negatable: false,
          help: 'Fetch and use the remote tip for branch refs.')
      ..addFlag('pull-branch',
          aliases: ['pull-branch-latest'],
          negatable: false,
          help: 'Use the tip of the unique remote branch containing the ref.')
      ..addFlag('force',
          negatable: false,
          help:
              'Discard tracked changes and untracked files in managed dependencies.')
      ..addFlag('fresh',
          aliases: ['reclone'],
          negatable: false,
          help:
              'Replace managed clones only after replacement clones and refs are validated.')
      ..addOption('fallback-branch',
          help: 'Use this remote branch when a declared ref is missing.')
      ..addOption('cwd',
          help: 'Consumer package directory (defaults to current directory).')
      ..addFlag('verbose', negatable: false, help: 'Enable diagnostic output.');
  }

  /// Subcommand token accepted by the command runner.
  @override
  String get name => 'pull';

  /// Summary shown in CLI help.
  @override
  String get description =>
      'Clone and check out dependencies declared in the consumer pubspec.yaml.';

  /// Validates positional arguments and delegates parsed options to the use case.
  /// Returns zero on success; failures propagate to [runDepSync].
  @override
  Future<int> run() async {
    if (argResults!.rest.isNotEmpty) {
      usageException('Unexpected positional arguments.');
    }
    await DepPullUseCase().run(PullOptions(
      skipPubGet: argResults!.flag('skip-pub-get'),
      repoUpdate: argResults!.flag('repo-update'),
      pullBranchLatest: argResults!.flag('pull-branch'),
      force: argResults!.flag('force'),
      fresh: argResults!.flag('fresh'),
      verbose: argResults!.flag('verbose') || _envVerbose(),
      fallbackBranch: argResults!['fallback-branch'] as String?,
      cwd: argResults!['cwd'] as String?,
    ));
    return 0;
  }
}

/// Maps `dep-sync push` options to local commit pinning via [DepPushUseCase].
///
/// Registered by [runDepSync]. The command name refers to writing refs back into
/// the consumer pubspec; uploading commits remains a separate Git operation.
class _PushCommand extends Command<int> {
  /// Registers consumer-directory and verbosity options for ref pinning.
  _PushCommand() {
    argParser
      ..addOption('cwd',
          help: 'Consumer package directory (defaults to current directory).')
      ..addFlag('verbose', negatable: false, help: 'Enable diagnostic output.');
  }

  /// Subcommand token accepted by the command runner.
  @override
  String get name => 'push';

  /// Summary shown in CLI help.
  @override
  String get description =>
      'Pin dependency refs to local HEAD commits. Does not run git push.';

  /// Validates positional arguments and delegates parsed options to the use case.
  /// Returns zero on success; failures propagate to [runDepSync].
  @override
  Future<int> run() async {
    if (argResults!.rest.isNotEmpty) {
      usageException('Unexpected positional arguments.');
    }
    await DepPushUseCase().run(PushOptions(
      verbose: argResults!.flag('verbose') || _envVerbose(),
      cwd: argResults!['cwd'] as String?,
    ));
    return 0;
  }
}

/// Recognizes the supported truthy values of `DEP_SYNC_VERBOSE`, ignoring case.
bool _envVerbose() => const {'1', 'true', 'yes', 'on'}
    .contains((Platform.environment['DEP_SYNC_VERBOSE'] ?? '').toLowerCase());

/// Release-document generation commands.
class _GenerateCommand extends Command<int> {
  _GenerateCommand() {
    addSubcommand(_ChangelogsCommand());
  }
  @override
  String get name => 'generate';
  @override
  List<String> get aliases => ['g'];
  @override
  String get description => 'Generate release documents from Git history.';
}

class _ChangelogsCommand extends Command<int> {
  _ChangelogsCommand() {
    argParser
      ..addFlag('overwrite',
          negatable: false,
          help:
              'Replace an existing entry for this commit range, preserving other entries.')
      ..addOption('output',
          abbr: 'o',
          defaultsTo: 'CHANGELOG.md',
          help: 'Output Markdown file, relative to the consumer directory.')
      ..addOption('cwd',
          help:
              'Standalone package directory (defaults to current directory).');
  }
  @override
  String get name => 'changelogs';
  @override
  String get description =>
      'Generate changelogs for <commit-from> <commit-to>, including pinned Git packages.';
  @override
  Future<int> run() async {
    final args = argResults!;
    if (args.rest.length != 2) {
      usageException('Expected <commit-from> <commit-to>.');
    }
    final cwd = args['cwd'] as String?;
    final output = args['output'] as String;
    if (output.trim().isEmpty) usageException('Output path must not be empty.');
    final content = await GenerateChangelogs()
        .generate(args.rest[0], args.rest[1], cwd: cwd);
    final file = File(p.isAbsolute(output)
        ? output
        : p.join(cwd ?? Directory.current.path, output));
    writeChangelog(file, content, overwrite: args.flag('overwrite'));
    stdout.writeln('Generated changelogs: ${file.path}');
    return 0;
  }
}
