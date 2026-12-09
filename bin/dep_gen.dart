import 'package:dep_sync/src/cli/dep_sync_cli.dart';

/// Provides the generation alias for changelogs and future generators.
Future<void> main(List<String> arguments) async {
  printDepSyncNotice();
  if (arguments.length == 1 && {'--version', '-v'}.contains(arguments.single)) {
    print('dep-gen version $packageVersion');
    return;
  }
  await runDepSync(['generate', ...arguments]);
}
