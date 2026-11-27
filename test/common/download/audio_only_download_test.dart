import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

Map<String, dynamic> _sampleEntryJson({
  bool? audioOnly,
  int? preferedAudioQuality,
}) {
  return {
    'media_type': 2,
    'has_dash_audio': true,
    'audio_only': ?audioOnly,
    'is_completed': true,
    'total_bytes': 1024,
    'downloaded_bytes': 1024,
    'title': 'Sample Video',
    'type_tag': '80',
    'cover': 'https://example.com/cover.jpg',
    'video_quality': 80,
    'prefered_video_quality': 80,
    'prefered_audio_quality': ?preferedAudioQuality,
    'quality_pithy_description': '1080P',
    'guessed_total_bytes': 0,
    'total_time_milli': 60000,
    'danmaku_count': 0,
    'time_update_stamp': 1000,
    'time_create_stamp': 1000,
    'can_play_in_advance': true,
    'interrupt_transform_temp_file': false,
    'avid': 123456,
    'bvid': 'BV1xx411c7mD',
  };
}

void main() {
  test('BiliDownloadEntryInfo defaults audioOnly to false for legacy entries', () {
    final entry = BiliDownloadEntryInfo.fromJson(
      _sampleEntryJson(),
      '/tmp/entry',
    );
    expect(entry.audioOnly, isFalse);
    expect(entry.toJson()['audio_only'], isFalse);
    expect((entry.qaBadge as PBadge).text, '1080P');
  });

  test('BiliDownloadEntryInfo preserves audioOnly and audio quality badge', () {
    final entry = BiliDownloadEntryInfo.fromJson(
      _sampleEntryJson(
        audioOnly: true,
        preferedAudioQuality: AudioQuality.k192.code,
      ),
      '/tmp/entry',
    );
    expect(entry.audioOnly, isTrue);
    expect(entry.toJson()['audio_only'], isTrue);
    expect((entry.qaBadge as PBadge).text, AudioQuality.k192.desc);
  });

  test('FileSource routes audioOnly entries to audio stream only', () {
    final audioOnlySource = FileSource(
      dir: '/tmp/entry',
      isMp4: false,
      hasDashAudio: true,
      audioOnly: true,
      typeTag: '80',
    );
    expect(
      audioOnlySource.videoSource,
      path.join('/tmp/entry', '80', PathUtils.audioNameType2),
    );
    expect(audioOnlySource.audioSource, isNull);

    final dashVideoSource = FileSource(
      dir: '/tmp/entry',
      isMp4: false,
      hasDashAudio: true,
      audioOnly: false,
      typeTag: '80',
    );
    expect(
      dashVideoSource.videoSource,
      path.join('/tmp/entry', '80', PathUtils.videoNameType2),
    );
    expect(
      dashVideoSource.audioSource,
      path.join('/tmp/entry', '80', PathUtils.audioNameType2),
    );
  });
}
