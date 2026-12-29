import 'dart:collection';
import 'dart:io' show File;

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:path/path.dart' as path;

class PlDanmakuController {
  PlDanmakuController(
    this._cid,
    this._plPlayerController,
    this._isFileSource, {
    this.onRawDanmaku,
  }) : _mergeDanmaku = _plPlayerController.mergeDanmaku;

  final bool _mergeDanmaku;
  final bool _isFileSource;
  void Function(int cid, List<DanmakuElem> elems)? onRawDanmaku;
  late final _isLogin = Accounts.main.isLogin;
  final PlPlayerController _plPlayerController;

  late int _cid;
  late final Set<int> _requestedSeg = HashSet();
  late final Map<int, List<DanmakuElem>> _dmSegMap = HashMap();

  void dispose() {
    onRawDanmaku = null;
    _dmSegMap.clear();
    _requestedSeg.clear();
  }

  void reset(int cid) {
    _cid = cid;
    _fileDmLoaded = false;
    _dmSegMap.clear();
    _requestedSeg.clear();
  }

  Future<void> queryDanmaku(int segmentIndex) async {
    if (_isFileSource) {
      return;
    }
    if (_requestedSeg.contains(segmentIndex)) {
      return;
    }
    final reqCid = _cid;
    _requestedSeg.add(segmentIndex);
    final res = await DmGrpc.dmSegMobile(
      cid: reqCid,
      segmentIndex: segmentIndex + 1,
    );
    if (_cid != reqCid) {
      return;
    }

    if (res case Success(:final response)) {
      if (response.state == 1) {
        _plPlayerController.dmState.add(reqCid);
      }
      onRawDanmaku?.call(reqCid, response.elems);
      handleDanmaku(response.elems);
    } else {
      _requestedSeg.remove(segmentIndex);
    }
  }

  /// Ensures the danmaku segment for [progress] is fetched, plus the next
  /// segment when approaching a 6-minute boundary so cross-segment clusters
  /// are detected before the boundary arrives.
  void ensureDanmakuSegment(int progress) {
    if (_isFileSource) {
      initFileDmIfNeeded();
      return;
    }
    final segmentIndex = DmUtils.calcSegment(progress);
    if (!_requestedSeg.contains(segmentIndex)) {
      queryDanmaku(segmentIndex);
    }
    final durationMs = _plPlayerController.durationInMilliseconds;
    final nextSegIndex = segmentIndex + 1;
    final nearBoundary =
        progress % DmUtils.segLength >= DmUtils.segLength - 30000;
    if (nearBoundary &&
        !_requestedSeg.contains(nextSegIndex) &&
        (durationMs <= 0 || nextSegIndex * DmUtils.segLength < durationMs)) {
      queryDanmaku(nextSegIndex);
    }
  }

  void handleDanmaku(List<DanmakuElem> elems) {
    if (elems.isEmpty) return;
    final uniques = HashMap<String, DanmakuElem>();

    final filters = _plPlayerController.filters;
    final shouldFilter = filters.count != 0;
    for (final element in elems) {
      if (_isLogin) {
        element.isSelf = element.midHash == _plPlayerController.midHash;
      }

      if (!element.isSelf) {
        if (_mergeDanmaku) {
          final elem = uniques[element.content];
          if (elem == null) {
            uniques[element.content] = element..count = 1;
          } else {
            elem.count++;
            continue;
          }
        }

        if (shouldFilter && filters.remove(element)) {
          continue;
        }
      }

      final int pos = element.progress ~/ 100; //每0.1秒存储一次
      (_dmSegMap[pos] ??= []).add(element);
    }
  }

  List<DanmakuElem>? getCurrentDanmaku(int progress) {
    if (_isFileSource) {
      initFileDmIfNeeded();
    } else {
      final int segmentIndex = DmUtils.calcSegment(progress);
      if (!_requestedSeg.contains(segmentIndex)) {
        queryDanmaku(segmentIndex);
        return null;
      }
    }
    return _dmSegMap[progress ~/ 100];
  }

  bool _fileDmLoaded = false;

  void initFileDmIfNeeded() {
    if (_fileDmLoaded) return;
    _fileDmLoaded = true;
    _initFileDm();
  }

  @pragma('vm:notify-debugger-on-exception')
  Future<void> _initFileDm() async {
    try {
      final file = File(
        path.join(
          (_plPlayerController.dataSource as FileSource).dir,
          PathUtils.danmakuName,
        ),
      );
      if (!file.existsSync()) return;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return;
      final reqCid = _cid;
      final elem = DmSegMobileReply.fromBuffer(bytes).elems;
      if (_cid != reqCid) return;
      onRawDanmaku?.call(reqCid, elem);
      handleDanmaku(elem);
    } catch (e, s) {
      Utils.reportError(e, s);
    }
  }
}
