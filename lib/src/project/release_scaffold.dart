import 'dart:io';

import 'package:path/path.dart' as p;

/// Consumer-app release plumbing: Android signing, CI, Fastlane stubs.
///
/// Does not upload to stores. Secrets stay out of git.
abstract final class ReleaseScaffold {
  /// Applies the full release pack (signing + CI + Fastlane + checklist).
  static Future<List<String>> apply(
    String projectRoot, {
    bool force = false,
    bool signing = true,
    bool appCi = true,
    bool fastlane = true,
  }) async {
    final root = p.normalize(projectRoot);
    final touched = <String>[];

    if (signing) {
      touched.addAll(await applySigning(root, force: force));
    }
    if (appCi) {
      touched.addAll(await applyAppCi(root, force: force));
    }
    if (fastlane) {
      touched.addAll(await applyFastlane(root, force: force));
    }

    return touched;
  }

  /// Android signing scaffold only (Slice A surface).
  static Future<List<String>> applySigning(
    String projectRoot, {
    bool force = false,
  }) async {
    final root = p.normalize(projectRoot);
    final androidDir = Directory(p.join(root, 'android'));
    if (!androidDir.existsSync()) return const [];

    final touched = <String>[];

    final example = await _writeIfAbsent(
      root,
      'android/key.properties.example',
      _keyPropertiesExample,
      force: force,
    );
    if (example != null) touched.add(example);

    final guide = await _writeIfAbsent(
      root,
      'android/DEVKIT_SIGNING.md',
      _signingGuide,
      force: force,
    );
    if (guide != null) touched.add(guide);

    final gitignore = await _ensureGitignore(root);
    if (gitignore != null) touched.add(gitignore);

    final gradle = await _patchAndroidSigning(root);
    if (gradle != null) touched.add(gradle);

    return touched;
  }

  /// Consumer GitHub Actions template (analyze/test + signed AAB on tag).
  static Future<List<String>> applyAppCi(
    String projectRoot, {
    bool force = false,
  }) async {
    final root = p.normalize(projectRoot);
    final path = await _writeIfAbsent(
      root,
      '.github/workflows/devkit_app_ci.yml',
      _appCiWorkflow,
      force: force,
    );
    return path == null ? const [] : [path];
  }

  /// Fastlane stubs + store checklist (no upload executed).
  static Future<List<String>> applyFastlane(
    String projectRoot, {
    bool force = false,
  }) async {
    final root = p.normalize(projectRoot);
    final touched = <String>[];

    if (Directory(p.join(root, 'android')).existsSync()) {
      for (final entry in {
        'android/fastlane/Appfile': _androidAppfile,
        'android/fastlane/Fastfile': _androidFastfile,
        'android/fastlane/README.md': _androidFastlaneReadme,
      }.entries) {
        final path = await _writeIfAbsent(
          root,
          entry.key,
          entry.value,
          force: force,
        );
        if (path != null) touched.add(path);
      }
    }

    if (Directory(p.join(root, 'ios')).existsSync()) {
      final iosNote = await _writeIfAbsent(
        root,
        'ios/fastlane/README.md',
        _iosFastlaneReadme,
        force: force,
      );
      if (iosNote != null) touched.add(iosNote);
    }

    final checklist = await _writeIfAbsent(
      root,
      'STORE_CHECKLIST.md',
      _storeChecklist,
      force: force,
    );
    if (checklist != null) touched.add(checklist);

    final shots = await _writeIfAbsent(
      root,
      'store/screenshots/.gitkeep',
      '',
      force: force,
    );
    if (shots != null) touched.add(shots);

    return touched;
  }

  static Future<String?> _writeIfAbsent(
    String root,
    String relative,
    String contents, {
    required bool force,
  }) async {
    final file = File(p.join(root, relative));
    if (file.existsSync() && !force) return null;
    await file.parent.create(recursive: true);
    await file.writeAsString(contents);
    return relative.replaceAll(r'\', '/');
  }

  static Future<String?> _ensureGitignore(String root) async {
    final file = File(p.join(root, '.gitignore'));
    const markers = <String>['android/key.properties', '*.jks', '*.keystore'];
    if (!file.existsSync()) {
      await file.writeAsString('${markers.map((m) => '$m\n').join()}\n');
      return '.gitignore';
    }
    var text = await file.readAsString();
    final missing = markers.where((m) => !text.contains(m)).toList();
    if (missing.isEmpty) return null;
    if (!text.endsWith('\n')) text = '$text\n';
    text =
        '$text\n# DevKit release signing (never commit secrets)\n'
        '${missing.map((m) => '$m\n').join()}';
    await file.writeAsString(text);
    return '.gitignore';
  }

  static Future<String?> _patchAndroidSigning(String root) async {
    final kts = File(p.join(root, 'android', 'app', 'build.gradle.kts'));
    final groovy = File(p.join(root, 'android', 'app', 'build.gradle'));
    final file = kts.existsSync()
        ? kts
        : groovy.existsSync()
        ? groovy
        : null;
    if (file == null) return null;

    var source = await file.readAsString();
    if (source.contains('devkit:signing') ||
        (source.contains('signingConfigs') &&
            source.contains('key.properties'))) {
      return null;
    }

    final isKts = file.path.endsWith('.kts');
    if (isKts) {
      source = _patchKtsSigning(source);
    } else {
      source = _patchGroovySigning(source);
    }
    await file.writeAsString(source);
    return p.relative(file.path, from: root).replaceAll(r'\', '/');
  }

  static String _patchKtsSigning(String source) {
    const loader = '''
// <devkit:signing>
val keystoreProperties = java.util.Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(java.io.FileInputStream(keystorePropertiesFile))
}
// </devkit:signing>

''';

    const configs = '''
    // <devkit:signingConfigs>
    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }
    // </devkit:signingConfigs>
''';

    var out = source;
    if (!out.contains('plugins {')) {
      out = '$loader$out';
    } else {
      final pluginsEnd = _endOfBraceBlock(out, out.indexOf('plugins {'));
      if (pluginsEnd > 0) {
        out =
            '${out.substring(0, pluginsEnd)}\n\n$loader${out.substring(pluginsEnd)}';
      } else {
        out = '$loader$out';
      }
    }

    if (out.contains('defaultConfig {')) {
      final idx = out.indexOf('defaultConfig {');
      final insertAt = _endOfBraceBlock(out, idx);
      if (insertAt > 0) {
        out =
            '${out.substring(0, insertAt)}\n$configs${out.substring(insertAt)}';
      }
    }

    out = _wireReleaseSigningConfigKts(out);
    return out;
  }

  static String _patchGroovySigning(String source) {
    const loader = '''
// <devkit:signing>
def keystoreProperties = new Properties()
def keystorePropertiesFile = rootProject.file('key.properties')
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(new FileInputStream(keystorePropertiesFile))
}
// </devkit:signing>

''';

    const configs = '''
    // <devkit:signingConfigs>
    signingConfigs {
        release {
            if (keystorePropertiesFile.exists()) {
                keyAlias keystoreProperties['keyAlias']
                keyPassword keystoreProperties['keyPassword']
                storeFile file(keystoreProperties['storeFile'])
                storePassword keystoreProperties['storePassword']
            }
        }
    }
    // </devkit:signingConfigs>
''';

    var out = '$loader$source';
    if (out.contains('defaultConfig {')) {
      final idx = out.indexOf('defaultConfig {');
      final insertAt = _endOfBraceBlock(out, idx);
      if (insertAt > 0) {
        out =
            '${out.substring(0, insertAt)}\n$configs${out.substring(insertAt)}';
      }
    }
    out = _wireReleaseSigningConfigGroovy(out);
    return out;
  }

  static String _wireReleaseSigningConfigKts(String source) {
    if (source.contains(
      'signingConfig = signingConfigs.getByName("release")',
    )) {
      return source;
    }
    final releaseIdx = source.indexOf('release {');
    if (releaseIdx < 0) return source;
    // Prefer buildTypes.release over productFlavors — find inside buildTypes.
    final buildTypes = source.indexOf('buildTypes {');
    if (buildTypes < 0) return source;
    final rel = source.indexOf('release {', buildTypes);
    if (rel < 0) return source;
    final open = source.indexOf('{', rel);
    if (open < 0) return source;
    return '${source.substring(0, open + 1)}\n'
        '            // <devkit:signingConfigs>\n'
        '            if (keystorePropertiesFile.exists()) {\n'
        '                signingConfig = signingConfigs.getByName("release")\n'
        '            }\n'
        '            // </devkit:signingConfigs>'
        '${source.substring(open + 1)}';
  }

  static String _wireReleaseSigningConfigGroovy(String source) {
    if (source.contains("signingConfig signingConfigs.release")) {
      return source;
    }
    final buildTypes = source.indexOf('buildTypes {');
    if (buildTypes < 0) return source;
    final rel = source.indexOf('release {', buildTypes);
    if (rel < 0) return source;
    final open = source.indexOf('{', rel);
    if (open < 0) return source;
    return '${source.substring(0, open + 1)}\n'
        '            // <devkit:signingConfigs>\n'
        '            if (keystorePropertiesFile.exists()) {\n'
        '                signingConfig signingConfigs.release\n'
        '            }\n'
        '            // </devkit:signingConfigs>'
        '${source.substring(open + 1)}';
  }

  static int _endOfBraceBlock(String source, int openKeywordIndex) {
    final open = source.indexOf('{', openKeywordIndex);
    if (open < 0) return -1;
    var depth = 0;
    for (var i = open; i < source.length; i++) {
      final c = source[i];
      if (c == '{') depth++;
      if (c == '}') {
        depth--;
        if (depth == 0) return i + 1;
      }
    }
    return -1;
  }

  static const _keyPropertiesExample = '''
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=upload
storeFile=upload-keystore.jks
''';

  static const _signingGuide = '''
# DevKit Android signing

Wire release signing without committing secrets.

## 1. Create a keystore (once)

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Place `upload-keystore.jks` under `android/` (or update `storeFile`).

## 2. Configure properties

```bash
cp android/key.properties.example android/key.properties
# edit passwords + paths — never commit key.properties
```

## 3. Build a signed AAB

```bash
devkit release build
# or:
flutter build appbundle --release --flavor prod --dart-define=ENV=prod
```

`build.gradle(.kts)` loads `android/key.properties` when present and applies
`signingConfigs.release`. Without that file, debug/local builds still work.
''';

  static const _appCiWorkflow = r'''
# Generated by Chico Flutter DevKit — consumer app CI (no Play upload).
name: DevKit App CI

on:
  push:
    branches: [main, master]
    tags: ['v*']
  pull_request:

jobs:
  quality:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          flutter-version: '3.50.0'
          cache: false
      - run: flutter pub get
      - run: flutter analyze --fatal-infos
      - run: flutter test

  release_aab:
    if: startsWith(github.ref, 'refs/tags/v')
    needs: quality
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          flutter-version: '3.50.0'
          cache: false
      - name: Decode keystore
        env:
          KEYSTORE_BASE64: ${{ secrets.KEYSTORE_BASE64 }}
          KEY_PROPERTIES: ${{ secrets.KEY_PROPERTIES }}
        run: |
          echo "$KEYSTORE_BASE64" | base64 --decode > android/upload-keystore.jks
          printf '%s\n' "$KEY_PROPERTIES" > android/key.properties
      - run: flutter pub get
      - run: flutter build appbundle --release --flavor prod --dart-define=ENV=prod
      - uses: actions/upload-artifact@v4
        with:
          name: app-prod-release-aab
          path: build/app/outputs/bundle/prodRelease/*.aab
''';

  static const _androidAppfile = '''
# DevKit Fastlane stub — fill in before real store upload.
json_key_file("") # path to Play service account JSON (local only)
package_name("com.example.app")
''';

  static const _androidFastfile = '''
# Generated by Chico Flutter DevKit — stubs only (no upload by default).
default_platform(:android)

platform :android do
  desc "Build release appbundle via Flutter (prod flavor)"
  lane :build do
    sh("cd ../.. && flutter build appbundle --release --flavor prod --dart-define=ENV=prod")
  end

  desc "Checklist: upload to Play internal track (manual / supply)"
  lane :beta do
    # UI.user_error!("Configure supply + json_key, then uncomment:")
    # build
    # upload_to_play_store(track: 'internal', aab: '../../build/app/outputs/bundle/prodRelease/app-prod-release.aab')
    UI.message("Stub: configure supply, then enable upload_to_play_store.")
  end

  desc "Checklist: production Play release (manual)"
  lane :release do
    UI.message("Stub: promote via Play Console or enable supply for production.")
  end
end
''';

  static const _androidFastlaneReadme = '''
# Android Fastlane (DevKit stub)

- `fastlane build` — Flutter prod appbundle
- `fastlane beta` / `release` — **checklists only** until you wire `supply`

Secrets and service-account JSON stay local. See `STORE_CHECKLIST.md`.
''';

  static const _iosFastlaneReadme = '''
# iOS Fastlane (DevKit notes)

DevKit does not generate a full iOS signing pipeline (Apple account required).

Suggested next steps:

1. Configure Xcode signing / App Store Connect API key locally
2. Add your own `Fastfile` with `build_app` + `upload_to_testflight`
3. Follow `STORE_CHECKLIST.md` for TestFlight / App Store metadata
''';

  static const _storeChecklist = '''
# Store checklist (DevKit)

DevKit wires build/signing stubs — **you** own Play / App Store accounts.

## Google Play

- [ ] Create app in Play Console
- [ ] Upload signed AAB (`devkit release build` or CI tag artifact)
- [ ] Complete store listing, content rating, privacy policy
- [ ] Privacy nutrition / Data safety form
- [ ] Screenshots under `store/screenshots/`
- [ ] Internal → closed → production tracks

## Apple App Store / TestFlight

- [ ] Apple Developer membership + App ID
- [ ] Archive / IPA via Xcode or your Fastlane `build_app`
- [ ] TestFlight groups
- [ ] Privacy nutrition labels + App Privacy details
- [ ] Screenshots / preview video

## Secrets (never commit)

- `android/key.properties`, `*.jks`, `*.keystore`
- Play service-account JSON / App Store Connect API key
- CI secrets: `KEYSTORE_BASE64`, `KEY_PROPERTIES`
''';
}
