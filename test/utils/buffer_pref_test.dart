import 'dart:io';

import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('piliplus-buffer-pref-test-');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox('setting');
  });

  setUp(() async {
    await GStorage.setting.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('initBuffer uses independent default back buffer size', () {
    final expectedBackMb = PlatformUtils.isMobile ? 32.0 : 64.0;
    final opts = Pref.initBuffer();

    expect(Pref.bufferSize, 4.0);
    expect(Pref.backBufferSize, expectedBackMb);
    expect(opts['cache'], 'yes');
    expect(opts['demuxer-max-bytes'], '${4 * 0x100000}');
    expect(
      opts['demuxer-max-back-bytes'],
      '${expectedBackMb.toInt() * 0x100000}',
    );
  });

  test('bufferSize changes do not affect demuxer-max-back-bytes', () async {
    await GStorage.setting.put(SettingBoxKey.bufferSize, 2.0);
    await GStorage.setting.put(SettingBoxKey.backBufferSize, 48.0);

    final opts = Pref.initBuffer(1.5);
    expect(opts['demuxer-max-bytes'], '${2 * 0x100000}');
    expect(opts['demuxer-max-back-bytes'], '${48 * 0x100000}');
    expect(opts['cache-secs'], '24.000');
    expect(opts['demuxer-hysteresis-secs'], '16.000');
  });

  test('backBufferSize <= 0 clamps demuxer-max-back-bytes to 0', () async {
    await GStorage.setting.put(SettingBoxKey.backBufferSize, 0.0);
    expect(Pref.initBuffer()['demuxer-max-back-bytes'], '0');

    await GStorage.setting.put(SettingBoxKey.backBufferSize, -12.0);
    expect(Pref.initBuffer()['demuxer-max-back-bytes'], '0');
  });

  test('initLiveBuffer keeps demuxer-max-back-bytes disabled', () async {
    await GStorage.setting.put(SettingBoxKey.backBufferSize, 64.0);
    expect(Pref.initLiveBuffer()['demuxer-max-back-bytes'], '0');
  });
}
