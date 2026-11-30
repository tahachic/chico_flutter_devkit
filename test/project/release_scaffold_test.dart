import 'dart:io';

import 'package:chico_flutter_devkit/src/project/release_scaffold.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('devkit_release_');
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test(
    'applySigning patches kts gradle and writes example + gitignore',
    () async {
      final gradle = File(
        p.join(tempRoot.path, 'android', 'app', 'build.gradle.kts'),
      );
      await gradle.parent.create(recursive: true);
      await gradle.writeAsString('''
plugins {
    id("com.android.application")
}
android {
    namespace = "com.example.app"
    defaultConfig {
        applicationId = "com.example.app"
    }
    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
}
''');
      await File(p.join(tempRoot.path, '.gitignore')).writeAsString('*.iml\n');

      final touched = await ReleaseScaffold.applySigning(tempRoot.path);
      expect(touched, contains('android/key.properties.example'));
      expect(touched, contains('android/DEVKIT_SIGNING.md'));
      expect(touched, contains('.gitignore'));
      expect(touched, contains('android/app/build.gradle.kts'));

      final out = gradle.readAsStringSync();
      expect(out, contains('devkit:signing'));
      expect(out, contains('signingConfigs'));
      expect(out, contains('key.properties'));
      expect(
        out,
        contains('signingConfig = signingConfigs.getByName("release")'),
      );

      final ignore = File(
        p.join(tempRoot.path, '.gitignore'),
      ).readAsStringSync();
      expect(ignore, contains('android/key.properties'));
      expect(ignore, contains('*.jks'));

      // Idempotent
      final again = await ReleaseScaffold.applySigning(tempRoot.path);
      expect(again, isNot(contains('android/app/build.gradle.kts')));
    },
  );

  test('applySigning patches groovy build.gradle', () async {
    final gradle = File(
      p.join(tempRoot.path, 'android', 'app', 'build.gradle'),
    );
    await gradle.parent.create(recursive: true);
    await gradle.writeAsString('''
android {
    defaultConfig {
        applicationId "com.example.app"
    }
    buildTypes {
        release {
            minifyEnabled false
        }
    }
}
''');

    final touched = await ReleaseScaffold.applySigning(tempRoot.path);
    expect(touched, contains('android/app/build.gradle'));
    final out = gradle.readAsStringSync();
    expect(out, contains('signingConfigs'));
    expect(out, contains('signingConfig signingConfigs.release'));
  });

  test('applySigning no-ops without android folder', () async {
    final touched = await ReleaseScaffold.applySigning(tempRoot.path);
    expect(touched, isEmpty);
  });

  test('applyAppCi writes workflow with analyze and appbundle prod', () async {
    final touched = await ReleaseScaffold.applyAppCi(tempRoot.path);
    expect(touched, contains('.github/workflows/devkit_app_ci.yml'));
    final yml = File(
      p.join(tempRoot.path, '.github', 'workflows', 'devkit_app_ci.yml'),
    ).readAsStringSync();
    expect(yml, contains('flutter analyze'));
    expect(yml, contains('appbundle'));
    expect(yml, contains('--flavor prod'));
  });

  test('applyFastlane writes stubs without upload commands active', () async {
    await Directory(p.join(tempRoot.path, 'android')).create(recursive: true);
    await Directory(p.join(tempRoot.path, 'ios')).create(recursive: true);

    final touched = await ReleaseScaffold.applyFastlane(tempRoot.path);
    expect(touched, contains('android/fastlane/Fastfile'));
    expect(touched, contains('STORE_CHECKLIST.md'));
    expect(touched, contains('ios/fastlane/README.md'));

    final fastfile = File(
      p.join(tempRoot.path, 'android', 'fastlane', 'Fastfile'),
    ).readAsStringSync();
    expect(fastfile, contains('lane :build'));
    expect(fastfile, contains('# upload_to_play_store'));
    expect(fastfile, isNot(contains('\n    upload_to_play_store')));
    expect(fastfile, contains('Stub:'));
  });
}
