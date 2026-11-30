import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../../config/config_service.dart';
import '../../core/exit_codes.dart';
import '../../core/logger.dart';
import '../../project/release_scaffold.dart';
import '../../quality/tool_runner.dart';
import '../command.dart';

/// `devkit release` — consumer signing / AAB / release stubs.
final class ReleaseCommand extends Command<int> {
  ReleaseCommand({
    required DevKitLogger logger,
    required ConfigService configService,
    required String Function() projectRootProvider,
    ToolRunner? toolRunner,
  }) {
    addSubcommand(
      _ReleaseInitCommand(
        logger: logger,
        configService: configService,
        projectRootProvider: projectRootProvider,
      ),
    );
    addSubcommand(
      _ReleaseBuildCommand(
        logger: logger,
        configService: configService,
        projectRootProvider: projectRootProvider,
        toolRunner: toolRunner,
      ),
    );
    addSubcommand(
      _ReleaseDoctorCommand(
        logger: logger,
        configService: configService,
        projectRootProvider: projectRootProvider,
      ),
    );
  }

  @override
  String get name => 'release';

  @override
  String get description =>
      'Init signing/CI stubs and build a signed prod appbundle.';
}

final class _ReleaseInitCommand extends DevKitCommand {
  _ReleaseInitCommand({
    required super.logger,
    required super.configService,
    required super.projectRootProvider,
  }) {
    argParser
      ..addFlag(
        'force',
        abbr: 'f',
        negatable: false,
        help: 'Overwrite existing release stub files.',
      )
      ..addFlag(
        'signing-only',
        negatable: false,
        help: 'Only apply Android signing scaffold.',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Write Android signing, app CI, and Fastlane/store stubs.';

  @override
  Future<int> run() async {
    final root = projectRootProvider();
    final force = argResults!['force'] as bool;
    final signingOnly = argResults!['signing-only'] as bool;
    final progress = logger.progress('Release init');

    final android = Directory(p.join(root, 'android'));
    if (!android.existsSync()) {
      progress.fail('No android/ folder');
      logger.err(
        'Release init requires an Android host. Create/adopt a Flutter app first.',
      );
      return ExitCodes.usage;
    }

    final touched = await ReleaseScaffold.apply(
      root,
      force: force,
      signing: true,
      appCi: !signingOnly,
      fastlane: !signingOnly,
    );
    progress.complete(
      touched.isEmpty
          ? 'Release pack already present'
          : 'Wrote/patched ${touched.length} path(s)',
    );
    for (final path in touched) {
      logger.info('  $path');
    }
    logger.info(
      'Next: copy android/key.properties.example → android/key.properties, '
      'add keystore, then `devkit release build`.',
    );
    return ExitCodes.success;
  }
}

final class _ReleaseBuildCommand extends DevKitCommand {
  _ReleaseBuildCommand({
    required super.logger,
    required super.configService,
    required super.projectRootProvider,
    ToolRunner? toolRunner,
  }) : _toolRunner = toolRunner {
    argParser
      ..addOption(
        'flavor',
        defaultsTo: 'prod',
        help: 'Android product flavor (default: prod).',
      )
      ..addOption(
        'env',
        defaultsTo: 'prod',
        help: 'Dart-define ENV value (default: prod).',
      );
  }

  final ToolRunner? _toolRunner;

  @override
  String get name => 'build';

  @override
  String get description =>
      'Build a release appbundle (requires key.properties).';

  @override
  Future<int> run() async {
    final root = projectRootProvider();
    final flavor = argResults!['flavor'] as String;
    final env = argResults!['env'] as String;

    if (!Directory(p.join(root, 'android')).existsSync()) {
      logger.err('No android/ folder in $root');
      return ExitCodes.usage;
    }

    final keyProps = File(p.join(root, 'android', 'key.properties'));
    if (!keyProps.existsSync()) {
      logger.err(
        'Missing android/key.properties — refuse unsigned release build.\n'
        'Run: devkit release init\n'
        'Then: cp android/key.properties.example android/key.properties '
        'and add your keystore (see android/DEVKIT_SIGNING.md).',
      );
      return ExitCodes.usage;
    }

    final tools = _toolRunner ?? ProcessToolRunner();
    if (!await tools.isFlutterAvailable()) {
      logger.err('Flutter SDK is not available on PATH.');
      return ExitCodes.failure;
    }

    final progress = logger.progress('Building appbundle ($flavor)');
    final result = await tools.run([
      'flutter',
      'build',
      'appbundle',
      '--release',
      '--flavor',
      flavor,
      '--dart-define=ENV=$env',
    ], workingDirectory: root);
    if (result.success) {
      progress.complete('Appbundle build succeeded');
      if (result.stdout.trim().isNotEmpty) logger.info(result.stdout.trim());
      return ExitCodes.success;
    }
    progress.fail('Appbundle build failed');
    if (result.stdout.trim().isNotEmpty) logger.info(result.stdout.trim());
    if (result.stderr.trim().isNotEmpty) logger.err(result.stderr.trim());
    return ExitCodes.failure;
  }
}

final class _ReleaseDoctorCommand extends DevKitCommand {
  _ReleaseDoctorCommand({
    required super.logger,
    required super.configService,
    required super.projectRootProvider,
  });

  @override
  String get name => 'doctor';

  @override
  String get description => 'Check release signing / CI stub readiness.';

  @override
  Future<int> run() async {
    final root = projectRootProvider();
    final issues = <String>[];

    final android = Directory(p.join(root, 'android'));
    if (!android.existsSync()) {
      logger.err('No android/ folder.');
      return ExitCodes.usage;
    }

    final example = File(p.join(root, 'android', 'key.properties.example'));
    final keyProps = File(p.join(root, 'android', 'key.properties'));
    final guide = File(p.join(root, 'android', 'DEVKIT_SIGNING.md'));
    final workflow = File(
      p.join(root, '.github', 'workflows', 'devkit_app_ci.yml'),
    );

    if (!example.existsSync() && !guide.existsSync()) {
      issues.add('Signing scaffold missing — run `devkit release init`.');
    }
    if (!keyProps.existsSync()) {
      issues.add(
        'android/key.properties not configured (required for `release build`).',
      );
    }
    if (!workflow.existsSync()) {
      issues.add(
        'Consumer CI workflow missing — run `devkit release init` '
        '(or ignore if you use another pipeline).',
      );
    }

    final gradleKts = File(p.join(root, 'android', 'app', 'build.gradle.kts'));
    final gradle = File(p.join(root, 'android', 'app', 'build.gradle'));
    final gradleSource = gradleKts.existsSync()
        ? gradleKts.readAsStringSync()
        : gradle.existsSync()
        ? gradle.readAsStringSync()
        : '';
    if (gradleSource.isNotEmpty &&
        !gradleSource.contains('key.properties') &&
        !gradleSource.contains('signingConfigs')) {
      issues.add(
        'Gradle signingConfigs not wired — run `devkit release init`.',
      );
    }

    if (issues.isEmpty) {
      logger.info('Release doctor: OK (signing props + stubs look ready).');
      return ExitCodes.success;
    }

    logger.warn('Release doctor found ${issues.length} item(s):');
    for (final issue in issues) {
      logger.warn('  - $issue');
    }
    return ExitCodes.success;
  }
}
