import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/audio/online_controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

class _FakeGrpcAdapter implements HttpClientAdapter {
  _FakeGrpcAdapter(this.handler);

  final ResponseBody Function(RequestOptions options, PlaylistReq? req) handler;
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
      return _grpcResponse(PlayURLResp());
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

DetailItem _detailItem(int oid, int cid, String title) => DetailItem(
  item: PlayItem(itemType: 1, oid: Int64(oid), subId: [Int64(cid)]),
  arc: BKArchive(oid: Int64(oid), title: title),
  owner: Author(mid: Int64(1156013218), name: 'tester'),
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
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  Future<OnlineAudioController> mountController({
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
    final ctr = Get.put(OnlineAudioController(), tag: 'test');
    await Future<void>.delayed(const Duration(milliseconds: 50));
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
}
