// Copyright 2022 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:file/memory.dart';
import 'package:flutter_tizen/tizen_cache.dart';
import 'package:flutter_tools/src/base/file_system.dart';
import 'package:flutter_tools/src/base/logger.dart';
import 'package:flutter_tools/src/base/platform.dart';
import 'package:flutter_tools/src/cache.dart';
import 'package:test/fake.dart';

import '../src/common.dart';
import '../src/fake_process_manager.dart';
import '../src/fakes.dart';

void main() {
  late FileSystem fileSystem;
  late Cache cache;

  setUpAll(() {
    Cache.flutterRoot = 'flutter';
  });

  setUp(() {
    fileSystem = MemoryFileSystem.test();
    cache = Cache.test(
      fileSystem: fileSystem,
      processManager: FakeProcessManager.any(),
    );

    fileSystem.file('bin/internal/engine.version').createSync(recursive: true);
  });

  testWithoutContext('Caches Slimpeller only for release alongside the default engines', () {
    final artifacts = TizenEngineArtifacts(
      cache: cache,
      logger: BufferLogger.test(),
      fileSystem: fileSystem,
      platform: FakePlatform(operatingSystem: 'windows'),
      osUtils: FakeOperatingSystemUtils(),
      processManager: FakeProcessManager.any(),
    );

    expect(
      artifacts.getBinaryDirs().where((List<String> entry) => entry.last.contains('slimpeller')),
      <List<String>>[
        <String>['tizen-arm-release/slimpeller', 'tizen-arm-release_slimpeller.zip'],
        <String>['tizen-arm64-release/slimpeller', 'tizen-arm64-release_slimpeller.zip'],
        <String>['tizen-x64-release/slimpeller', 'tizen-x64-release_slimpeller.zip'],
      ],
    );
    expect(
      artifacts.getBinaryDirs(),
      containsAll(<List<String>>[
        <String>['tizen-arm-release', 'tizen-arm-release.zip'],
        <String>['tizen-arm-profile/windows-x64', 'tizen-arm-profile_windows-x64.zip'],
        <String>['tizen-arm-release/windows-x64', 'tizen-arm-release_windows-x64.zip'],
        <String>['tizen-arm64-profile/windows-x64', 'tizen-arm64-profile_windows-x64.zip'],
        <String>['tizen-arm64-release/windows-x64', 'tizen-arm64-release_windows-x64.zip'],
      ]),
    );
  });

  testWithoutContext('The previous engine release has no Slimpeller archives', () {
    fileSystem
        .file('bin/internal/engine.version')
        .writeAsStringSync('6551f6d2a74215f606c38553c2737efd18bf842c');
    final environment = <String, String>{};
    final artifacts = TizenEngineArtifacts(
      cache: cache,
      logger: BufferLogger.test(),
      fileSystem: fileSystem,
      platform: FakePlatform(environment: environment),
      osUtils: FakeOperatingSystemUtils(),
      processManager: FakeProcessManager.any(),
    );

    Iterable<List<String>> slimpellerDirs() => artifacts
        .getBinaryDirs()
        .where((List<String> entry) => entry.last.endsWith('_slimpeller.zip'));
    expect(slimpellerDirs(), isEmpty);
    environment['GITHUB_ENGINE_RUN_ID'] = '1234';
    expect(slimpellerDirs(), hasLength(3));
  });

  testWithoutContext('Makes gen_snapshot binaries executable', () async {
    final artifacts = TizenEngineArtifacts(
      cache: cache,
      logger: BufferLogger.test(),
      fileSystem: fileSystem,
      platform: FakePlatform(),
      osUtils: FakeOperatingSystemUtils(),
      processManager: FakeProcessManager.any(),
    );
    final artifactUpdater = _FakeArtifactUpdater();
    final osUtils = FakeOperatingSystemUtils();

    artifacts.artifactUpdater = artifactUpdater;
    artifactUpdater.onDownload = (String message, Uri url, Directory location) {
      location.childFile('gen_snapshot').createSync(recursive: true);
    };
    await artifacts.updateInner(artifactUpdater, fileSystem, osUtils);

    final Iterable<File> genSnapshots = cache
        .getCacheArtifacts()
        .listSync(recursive: true)
        .whereType<File>()
        .where((File file) => file.basename == 'gen_snapshot');
    expect(genSnapshots, isNotEmpty);
    expect(
      osUtils.chmods,
      containsAll(genSnapshots.map<List<String>>((File file) => <String>[file.path, 'a+r,a+x'])),
    );
    expect(artifactUpdater.downloadTotal, artifacts.getBinaryDirs().length);
  });

  testWithoutContext('Fails if GitHub CLI is not installed', () async {
    final artifacts = TizenEngineArtifacts(
      cache: cache,
      logger: BufferLogger.test(),
      fileSystem: fileSystem,
      platform: FakePlatform(
        environment: <String, String>{'GITHUB_ENGINE_RUN_ID': '1234'},
      ),
      osUtils: FakeOperatingSystemUtils(),
      processManager: FakeProcessManager.any(),
    );

    await expectToolExitLater(
      artifacts.updateInner(
        _FakeArtifactUpdater(),
        fileSystem,
        FakeOperatingSystemUtils(),
      ),
      contains('GitHub CLI not found.'),
    );
  });
  testWithoutContext('Clears each cache directory only once per GitHub run', () async {
    final osUtils = _FakeOperatingSystemUtilsWithGh(fileSystem);
    final processManager = FakeProcessManager.empty();
    final artifacts = TizenEmbedderArtifacts(
      cache: cache,
      logger: BufferLogger.test(),
      fileSystem: fileSystem,
      platform: FakePlatform(
        environment: <String, String>{'GITHUB_EMBEDDER_RUN_ID': '1234'},
      ),
      osUtils: osUtils,
      processManager: processManager,
    );
    for (final List<String> toolsDir in artifacts.getBinaryDirs()) {
      final String artifactName = toolsDir[1].replaceAll('.zip', '');
      processManager.addCommand(FakeCommand(
        command: <String>[
          'gh',
          'run',
          'download',
          '-R',
          'flutter-tizen/embedder',
          '-n',
          artifactName,
          '-D',
          artifacts.location.childDirectory(toolsDir[0]).path,
          '1234',
        ],
        onRun: (List<String> command) {
          fileSystem.directory(command[8]).childFile('$artifactName.so').createSync();
        },
      ));
    }
    final Directory armDir = artifacts.location.childDirectory('tizen-arm/6.0');
    armDir.childFile('stale.so').createSync(recursive: true);

    await artifacts.updateInner(_FakeArtifactUpdater(), fileSystem, osUtils);

    expect(armDir.childFile('tizen-6.0-arm.so').existsSync(), isTrue);
    expect(armDir.childFile('tizen-6.0-arm_experimental.so').existsSync(), isTrue);
    expect(armDir.childFile('stale.so').existsSync(), isFalse);
    expect(processManager, hasNoRemainingExpectations);
  });
}

class _FakeOperatingSystemUtilsWithGh extends FakeOperatingSystemUtils {
  _FakeOperatingSystemUtilsWithGh(this._fileSystem);

  final FileSystem _fileSystem;

  @override
  File? which(String execName) => _fileSystem.file(execName);
}

class _FakeArtifactUpdater extends Fake implements ArtifactUpdater {
  void Function(String, Uri, Directory)? onDownload;
  int? downloadTotal;

  @override
  Future<void> downloadZipArchive(
    String message,
    Uri url,
    Directory location,
  ) async {
    onDownload?.call(message, url, location);
  }

  @override
  void setProgressContext({
    required int artifactIndex,
    required int artifactTotal,
    required int downloadTotal,
    int downloadIndex = 0,
  }) {
    this.downloadTotal = downloadTotal;
  }

  @override
  void removeDownloadedFiles() {}
}
