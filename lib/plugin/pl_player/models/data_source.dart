import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:path/path.dart' as path;

sealed class DataSource {
  final String videoSource;
  final String? audioSource;

  DataSource({
    required this.videoSource,
    required this.audioSource,
  });
}

class NetworkSource extends DataSource {
  final List<String>? videoCandidates;
  final List<String>? audioCandidates;
  final String? videoIndexRange;
  final String? audioIndexRange;
  NetworkSource({
    this.videoCandidates,
    this.audioCandidates,
    this.videoIndexRange,
    this.audioIndexRange,
    required super.videoSource,
    required super.audioSource,
  });
}

class FileSource extends DataSource {
  final String dir;
  final bool isMp4;
  final bool audioOnly;

  static FileSource fromEntry(BiliDownloadEntryInfo entry) {
    return FileSource(
      dir: entry.entryDirPath,
      isMp4: entry.mediaType == 1,
      hasDashAudio: entry.hasDashAudio,
      audioOnly: entry.audioOnly,
      typeTag: entry.typeTag!,
    );
  }

  FileSource({
    required this.dir,
    required this.isMp4,
    required bool hasDashAudio,
    this.audioOnly = false,
    required String typeTag,
  }) : super(
         videoSource: audioOnly
             ? path.join(dir, typeTag, PathUtils.audioNameType2)
             : path.join(
                 dir,
                 typeTag,
                 isMp4 ? PathUtils.videoNameType1 : PathUtils.videoNameType2,
               ),
         audioSource: audioOnly || isMp4 || !hasDashAudio
             ? null
             : path.join(dir, typeTag, PathUtils.audioNameType2),
       );
}
