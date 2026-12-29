import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/pages/audio/online_controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

class _FakeGrpcAdapter implements HttpClientAdapter {
  _FakeGrpcAdapter(this.handler, {this.playUrlResponse});

  final ResponseBody Function(RequestOptions options, PlaylistReq? req) handler;
  final PlayURLResp Function()? playUrlResponse;
  final List<PlaylistReq> playlistRequests = [];
  int playUrlRequestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == GrpcUrl.audioPlayList) {
      final raw = options.data as Uint8List;
      final req = PlaylistReq.fromBuffer(GrpcReq.decompressProtobuf(raw));
      playlistRequests.add(req);
      return handler(options, req);
    }
    if (options.uri.path == GrpcUrl.audioPlayUrl) {
      playUrlRequestCount++;
      return _grpcResponse(playUrlResponse?.call() ?? PlayURLResp());
    }
    return _grpcError(2, '-404');
  }

  static ResponseBody _grpcResponse(dynamic message) {
    final bytes = GrpcReq.compressProtobuf(message.writeToBuffer());
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/grpc'],
        'Grpc-Status': ['0'],
      },
    );
  }

  static ResponseBody _grpcError(int status, String message) {
    return ResponseBody.fromBytes(
      const [],
      200,
      headers: {
        Headers.contentTypeHeader: ['application/grpc'],
        'Grpc-Status': ['$status'],
        'Grpc-Message': [message],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TestOnlineAudioController extends OnlineAudioController {
  final List<(String, bool)> opened = [];

  @override
  Future<void> openMedia(
    String url, {
    bool grpc = true,
    required int token,
  }) async {
    opened.add((url, grpc));
  }
}

DetailItem _detailItem(int oid, int cid, String title) => DetailItem(
  item: PlayItem(itemType: 1, oid: Int64(oid), subId: [Int64(cid)]),
  arc: BKArchive(oid: Int64(oid), title: title),
  owner: Author(mid: Int64(1156013218), name: 'tester'),
);

PlayURLResp _playUrlResp(List<DashItem> audios) => PlayURLResp(
  playerInfo: [
    MapEntry(Int64(1), PlayInfo(playDash: PlayDASH(audio: audios))),
  ],
);

PlaylistResp _playlistResp(List<DetailItem> list) => PlaylistResp(
  total: list.length,
  reachStart: true,
  reachEnd: true,
  list: list,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const oid = 117842158551416;
  const cid = 44744639944;
  const seasonId = 9890100;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-audio-test-');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    await GStorage.setting.put(SettingBoxKey.retryCount, 0);
    await GStorage.setting.put(SettingBoxKey.enableSponsorBlock, false);
    Request();
  });

  setUp(() {
    Get.testMode = true;
    VideoUtils.cdnService = CDNService.backupUrl;
    VideoUtils.disableAudioCDN = false;
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<_TestOnlineAudioController> mountController({
    int? id = seasonId,
    PlaylistSource from = PlaylistSource.MEDIA_LIST,
    int? extraId = 8,
    String? audioUrl,
  }) async {
    Get.routing.args = {
      'oid': oid,
      'id': id,
      'subId': [cid],
      'itemType': 1,
      'from': from,
      'extraId': extraId,
      'audioUrl': audioUrl,
      'grpc': false,
      'offline': false,
    };
    final ctr = Get.put(_TestOnlineAudioController(), tag: 'test');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return ctr;
  }

  test('falls back to UP_ARCHIVE when MEDIA_LIST returns empty list', () async {
    final adapter = _FakeGrpcAdapter((options, req) {
      if (req!.from == PlaylistSource.MEDIA_LIST) {
        return _FakeGrpcAdapter._grpcResponse(
          PlaylistResp(reachStart: true, reachEnd: true),
        );
      }
      return _FakeGrpcAdapter._grpcResponse(
        PlaylistResp(
          total: 1,
          reachStart: true,
          reachEnd: true,
          list: [_detailItem(oid, cid, 'fallback-title')],
        ),
      );
    });
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController();

    expect(adapter.playlistRequests.length, 2);
    expect(adapter.playlistRequests[0].from, PlaylistSource.MEDIA_LIST);
    expect(adapter.playlistRequests[0].id.toInt(), seasonId);
    expect(adapter.playlistRequests[1].from, PlaylistSource.UP_ARCHIVE);
    expect(adapter.playlistRequests[1].id.toInt(), oid);
    expect(adapter.playlistRequests[1].hasExtraId(), isFalse);
    expect(ctr.from, PlaylistSource.UP_ARCHIVE);
    expect(ctr.id.toInt(), oid);
    expect(ctr.extraId, isNull);
    expect(ctr.audioItem.value?.arc.title, 'fallback-title');
    expect(ctr.index, 0);
  });

  test('falls back to UP_ARCHIVE when MEDIA_LIST omits anchor oid', () async {
    final adapter = _FakeGrpcAdapter((options, req) {
      if (req!.from == PlaylistSource.MEDIA_LIST) {
        return _FakeGrpcAdapter._grpcResponse(
          PlaylistResp(
            total: 1,
            reachStart: true,
            reachEnd: true,
            list: [_detailItem(12345, 67890, 'other-video')],
          ),
        );
      }
      return _FakeGrpcAdapter._grpcResponse(
        PlaylistResp(
          total: 1,
          reachStart: true,
          reachEnd: true,
          list: [_detailItem(oid, cid, 'anchor-video')],
        ),
      );
    });
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController();

    expect(adapter.playlistRequests.length, 2);
    expect(ctr.audioItem.value?.arc.title, 'anchor-video');
    expect(ctr.from, PlaylistSource.UP_ARCHIVE);
  });

  test('falls back to UP_ARCHIVE when MEDIA_LIST returns error', () async {
    final adapter = _FakeGrpcAdapter((options, req) {
      if (req!.from == PlaylistSource.MEDIA_LIST) {
        return _FakeGrpcAdapter._grpcError(2, '-400');
      }
      return _FakeGrpcAdapter._grpcResponse(
        PlaylistResp(
          total: 1,
          reachStart: true,
          reachEnd: true,
          list: [_detailItem(oid, cid, 'recovered-video')],
        ),
      );
    });
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController();

    expect(adapter.playlistRequests.length, 2);
    expect(ctr.audioItem.value?.arc.title, 'recovered-video');
    expect(ctr.from, PlaylistSource.UP_ARCHIVE);
  });

  test('queries PlayURL when args audioUrl is empty string', () async {
    final adapter = _FakeGrpcAdapter((options, req) {
      return _FakeGrpcAdapter._grpcResponse(
        PlaylistResp(
          total: 1,
          reachStart: true,
          reachEnd: true,
          list: [_detailItem(oid, cid, 'ok-video')],
        ),
      );
    });
    Request.dio.httpClientAdapter = adapter;

    await mountController(
      id: null,
      from: PlaylistSource.UP_ARCHIVE,
      extraId: null,
      audioUrl: '',
    );

    expect(adapter.playUrlRequestCount, 1);
  });

  const cosovUrl =
      'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/audio.m4s'
      '?os=cosovbv&upsig=cosov-signature';
  const akamaiUrl =
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/audio.m4s'
      '?os=akam&hdnts=exp%3D123~hmac%3Dabc';

  test(
    'gRPC audio playback keeps audio CDN bypass and sends Referer',
    () async {
      VideoUtils.cdnService = CDNService.ali;
      VideoUtils.disableAudioCDN = true;
      final adapter = _FakeGrpcAdapter(
        (options, req) => _FakeGrpcAdapter._grpcResponse(
          _playlistResp([_detailItem(oid, cid, 'audio')]),
        ),
        playUrlResponse: () => _playUrlResp([
          DashItem(id: 30280, baseUrl: cosovUrl, backupUrl: [akamaiUrl]),
        ]),
      );
      Request.dio.httpClientAdapter = adapter;

      final ctr = await mountController(
        id: null,
        from: PlaylistSource.UP_ARCHIVE,
        extraId: null,
      );

      expect(adapter.playUrlRequestCount, 1);
      expect(ctr.opened.length, 1);
      expect(ctr.opened.single.$1, cosovUrl);
      expect(ctr.opened.single.$2, isTrue);
      final (userAgent, referer) = playerHeaders(true);
      expect(userAgent, Constants.userAgentApp);
      expect(referer, HttpString.baseUrl);
    },
  );

  test('gRPC audio selection uses AudioQuality rank', () async {
    await GStorage.setting.put(SettingBoxKey.defaultAudioQaCellular, 30251);
    addTearDown(
      () => GStorage.setting.delete(SettingBoxKey.defaultAudioQaCellular),
    );
    final adapter = _FakeGrpcAdapter(
      (options, req) => _FakeGrpcAdapter._grpcResponse(
        _playlistResp([_detailItem(oid, cid, 'audio')]),
      ),
      playUrlResponse: () => _playUrlResp([
        DashItem(id: 30216, baseUrl: 'https://cdn.example/64k.m4s'),
        DashItem(id: 30232, baseUrl: 'https://cdn.example/132k.m4s'),
        DashItem(id: 30280, baseUrl: 'https://cdn.example/192k.m4s'),
      ]),
    );
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController(
      id: null,
      from: PlaylistSource.UP_ARCHIVE,
      extraId: null,
    );

    expect(ctr.opened.single.$1, 'https://cdn.example/192k.m4s');
  });

  test('falls back to PlayURL when initial audioUrl fails', () async {
    final adapter = _FakeGrpcAdapter(
      (options, req) => _FakeGrpcAdapter._grpcResponse(
        _playlistResp([_detailItem(oid, cid, 'audio')]),
      ),
      playUrlResponse: () => _playUrlResp([
        DashItem(id: 30280, baseUrl: cosovUrl, backupUrl: [akamaiUrl]),
      ]),
    );
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController(
      audioUrl: 'https://initial.example/audio.m4s',
    );
    expect(ctr.opened.length, 1);
    expect(ctr.opened.first.$1, 'https://initial.example/audio.m4s');
    expect(ctr.opened.first.$2, isFalse);
    expect(adapter.playUrlRequestCount, 0);

    await ctr.onMediaError('Failed to open https://initial.example/audio.m4s');
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(adapter.playUrlRequestCount, 1);
    expect(ctr.opened.length, 2);
    expect(ctr.opened[1].$1, cosovUrl);
    expect(ctr.opened[1].$2, isTrue);
  });

  test(
    'retries deduplicated candidates and resets state when all fail',
    () async {
      VideoUtils.cdnService = CDNService.ali;
      VideoUtils.disableAudioCDN = false;
      final adapter = _FakeGrpcAdapter(
        (options, req) => _FakeGrpcAdapter._grpcResponse(
          _playlistResp([_detailItem(oid, cid, 'audio')]),
        ),
        playUrlResponse: () => _playUrlResp([
          DashItem(
            id: 30280,
            baseUrl: cosovUrl,
            backupUrl: [akamaiUrl, cosovUrl],
          ),
        ]),
      );
      Request.dio.httpClientAdapter = adapter;

      final ctr = await mountController(
        id: null,
        from: PlaylistSource.UP_ARCHIVE,
        extraId: null,
      );
      final primary = Uri.parse(
        cosovUrl,
      ).replace(host: CDNService.ali.host, port: 443).toString();
      expect(ctr.opened.length, 1);
      expect(ctr.opened[0].$1, primary);

      await ctr.onMediaError('primary failed');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ctr.opened.length, 2);
      expect(ctr.opened[1].$1, cosovUrl);

      await ctr.onMediaError('mirror failed');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ctr.opened.length, 3);
      expect(ctr.opened[2].$1, akamaiUrl);

      ctr.position.value = 10;
      ctr.duration.value = 20;
      await ctr.onMediaError('akamai failed');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ctr.opened.length, 3);
      expect(adapter.playUrlRequestCount, 1);
      expect(ctr.position.value, 0);
      expect(ctr.duration.value, 0);
      expect(ctr.playerStatus, PlayerStatus.paused);

      await ctr.onMediaError('late error');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ctr.opened.length, 3);
    },
  );

  test(
    'stale errors after switching track do not trigger old fallback',
    () async {
      final adapter = _FakeGrpcAdapter(
        (options, req) => _FakeGrpcAdapter._grpcResponse(
          _playlistResp([
            _detailItem(oid, cid, 'first'),
            _detailItem(12345, 67890, 'second'),
          ]),
        ),
        playUrlResponse: () => _playUrlResp([
          DashItem(id: 30280, baseUrl: cosovUrl, backupUrl: [akamaiUrl]),
        ]),
      );
      Request.dio.httpClientAdapter = adapter;

      final ctr = await mountController(
        audioUrl: 'https://initial.example/audio.m4s',
      );
      expect(ctr.opened.length, 1);

      ctr
        ..onPlayerError('Failed to open old url')
        ..playIndex(1);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(adapter.playUrlRequestCount, 1);
      expect(ctr.opened.length, 2);
      expect(ctr.opened[1].$1, cosovUrl);
    },
  );

  test('ignores non-fatal player warnings during active playback', () async {
    final adapter = _FakeGrpcAdapter(
      (options, req) => _FakeGrpcAdapter._grpcResponse(
        _playlistResp([_detailItem(oid, cid, 'audio')]),
      ),
      playUrlResponse: () => _playUrlResp([
        DashItem(id: 30280, baseUrl: cosovUrl, backupUrl: [akamaiUrl]),
      ]),
    );
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController(
      audioUrl: 'https://initial.example/audio.m4s',
    );
    ctr.duration.value = 120;
    ctr.position.value = 15;

    ctr
      ..onPlayerError('ao/opensles: buffer underrun')
      ..onPlayerError('error running command');
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(adapter.playUrlRequestCount, 0);
    expect(ctr.opened.length, 1);
    expect(ctr.position.value, 15);
    expect(ctr.duration.value, 120);
  });

  test('stale errors after close do not trigger fallback', () async {
    final adapter = _FakeGrpcAdapter(
      (options, req) => _FakeGrpcAdapter._grpcResponse(
        _playlistResp([_detailItem(oid, cid, 'audio')]),
      ),
      playUrlResponse: () => _playUrlResp([
        DashItem(id: 30280, baseUrl: cosovUrl, backupUrl: [akamaiUrl]),
      ]),
    );
    Request.dio.httpClientAdapter = adapter;

    final ctr = await mountController(
      audioUrl: 'https://initial.example/audio.m4s',
    );
    expect(ctr.opened.length, 1);

    ctr.onPlayerError('Failed to open old url');
    ctr.onDelete();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(adapter.playUrlRequestCount, 0);
    expect(ctr.opened.length, 1);
  });
}
