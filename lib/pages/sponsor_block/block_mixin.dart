import 'dart:async' show StreamSubscription, Timer;
import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/progress_bar/segment_progress_bar.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/utils/danmaku_ad_detector.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

mixin BlockConfigMixin {
  late final pgcSkipType = Pref.pgcSkipType;
  late final enablePgcSkip = pgcSkipType != SkipType.disable;
  late final enableSponsorBlock = Pref.enableSponsorBlock;
  late final blockDanmakuDetect = Pref.blockDanmakuDetect;
  late final enableBlock = enableSponsorBlock || enablePgcSkip;
  late final blockColor = Pref.blockColor;
  late final blockLimit = Pref.blockLimit * 1000;
  late final blockSettings = Pref.blockSettings;
  late final enableList = blockSettings
      .where((item) => item.second != SkipType.disable)
      .map((item) => item.first.name)
      .toSet();

  Color _getColor(SegmentType segment) => blockColor[segment.index];
}

mixin BlockMixin on GetxController {
  static const _prebufferLeadMs = 10000;
  static const _prebufferChainGapMs = 1000;
  static const _danmakuPopupLeadMs = 5000;

  int? _lastBlockPos;
  BlockConfigMixin get blockConfig;
  StreamSubscription<Duration>? _blockListener;
  StreamSubscription<Duration>? get blockListener => _blockListener;
  late final List<SegmentModel> _segmentList = <SegmentModel>[];
  late final RxList<Segment> segmentProgressList = <Segment>[].obs;
  final Set<String> _prebufferedUuids = <String>{};
  final Set<String> _dismissedDanmakuUuids = <String>{};
  bool _hasCommunitySegments = false;
  bool _sponsorBlockQueryResolved = false;
  int _initSkipEpoch = 0;

  bool get hasCommunitySegments => _hasCommunitySegments;
  bool get shouldRunDanmakuDetect =>
      _sponsorBlockQueryResolved && !_hasCommunitySegments;

  void onDismissDanmakuItem(SegmentModel item) {
    _dismissedDanmakuUuids.add(item.uuid);
  }

  void markSponsorBlockResolved() {
    _sponsorBlockQueryResolved = true;
    onSponsorBlockQueryResolved();
  }

  Timer? _skipTimer;
  late final listKey = GlobalKey<AnimatedListState>();
  late final List<Object> listData = [];

  RxString? get videoLabel => null;
  Player? get player;
  bool get autoPlay;
  int? get timeLength;
  bool get preInitPlayer;
  int get currPosInMilliseconds;
  bool get isFullScreen => false;

  bool get isUgc;
  bool get isFileSource => false;
  late final isBlock = isUgc || !blockConfig.enablePgcSkip;

  Future<void> querySponsorBlock({
    required String bvid,
    required int cid,
  }) async {
    resetBlock();

    final result = await SponsorBlock.getSkipSegments(bvid: bvid, cid: cid);
    switch (result) {
      case Success<List<SegmentItemModel>>(:final response):
        handleSBData(response);
      case Error(:final code) when code != 404:
        if (kDebugMode) {
          result.toast();
        }
      default:
    }
    markSponsorBlockResolved();
  }

  Future<void> initSkip() async {
    if (isClosed || _segmentList.isEmpty) return;
    final currentPlayer = player;
    if (currentPlayer == null) return;

    final epoch = ++_initSkipEpoch;
    _blockListener?.cancel();
    _blockListener = null;

    if (currentPlayer.state.buffer == Duration.zero) {
      await currentPlayer.stream.buffer.first;
      if (isClosed || epoch != _initSkipEpoch || player != currentPlayer) {
        return;
      }
    }

    _blockListener = currentPlayer.stream.position.listen(_onPosChanged);
    _lastBlockPos = null;
    _onPosChanged(currentPlayer.state.position);
  }

  void _onPosChanged(Duration position) {
    final currentPos = position.inSeconds;
    if (currentPos != _lastBlockPos) {
      _lastBlockPos = currentPos;
      final msPos = position.inMilliseconds;
      for (final SegmentModel item in _segmentList) {
        final shouldPrebuffer =
            item.isDanmakuDetected ||
            item.skipType == SkipType.alwaysSkip ||
            (item.skipType == SkipType.skipOnce && !item.hasSkipped);
        if (shouldPrebuffer &&
            msPos >= item.segment.$1 - _prebufferLeadMs &&
            msPos < item.segment.$1) {
          _maybePrebuffer(item);
        }
      }
      for (SegmentModel item in _segmentList) {
        if (item.isDanmakuDetected) {
          if (msPos >= item.segment.$1 - _danmakuPopupLeadMs &&
              msPos < item.segment.$2) {
            if (!_dismissedDanmakuUuids.contains(item.uuid) &&
                !item.hasSkipped) {
              item.hasSkipped = true;
              _maybePrebuffer(item);
              onAddItem(item);
            }
          } else {
            item.hasSkipped = false;
            removeItemImmediately(item);
          }
          continue;
        }
        // if (kDebugMode) {
        //   debugPrint(
        //       '${position.inSeconds},,${item.segment.first},,${item.segment.second},,${item.skipType.name},,${item.hasSkipped}');
        // }
        if (msPos >= item.segment.$1 && msPos < item.segment.$2) {
          switch (item.skipType) {
            case SkipType.alwaysSkip:
              onSkip(item);
              break;
            case SkipType.skipOnce:
              if (!item.hasSkipped) {
                item.hasSkipped = true;
                onSkip(item);
              }
              break;
            case SkipType.skipManually:
              if (!item.hasSkipped) {
                item.hasSkipped = true;
                _maybePrebuffer(item);
                onAddItem(item);
              }
              break;
            default:
              break;
          }
          break;
        } else {
          switch (item.skipType) {
            case .skipManually:
              item.hasSkipped = false;
            default:
          }
        }
      }
    }
  }

  void _rebuildSegmentProgressList(num? duration) {
    if (duration == null || duration <= 0) return;
    segmentProgressList.assignAll(
      _segmentList.map((e) {
        final start = (e.segment.$1 / duration).clamp(0.0, 1.0);
        final end = (e.segment.$2 / duration).clamp(0.0, 1.0);
        final baseColor = blockConfig._getColor(e.segmentType);
        return Segment(
          start: start,
          end: end,
          color: e.isDanmakuDetected
              ? baseColor.withValues(alpha: 0.45)
              : baseColor,
        );
      }),
    );
  }

  void handleSBData(List<SegmentItemModel> list) {
    if (isClosed) return;

    if (list.isNotEmpty) {
      _hasCommunitySegments = true;
      _segmentList.removeWhere((e) => e.isDanmakuDetected);
      _removeAllDanmakuItems();
      onResetBlock();
      try {
        final duration = list.first.videoDuration ?? timeLength;
        final addedCommunity = list
            .where(
              (item) =>
                  blockConfig.enableList.contains(item.category) &&
                  item.segment[1] >= item.segment[0],
            )
            .map(
              (item) {
                final segmentModel = SegmentModel.fromItemModel(
                  item,
                  isBlock ? blockConfig : null,
                );
                if (segmentModel.segment == const (0, 0)) {
                  videoLabel?.value +=
                      '${videoLabel!.value.isNotEmpty ? '/' : ''}${segmentModel.segmentType.title}';
                }

                return segmentModel;
              },
            )
            .toList(growable: false);

        // segmentList
        _segmentList.addAll(addedCommunity);

        // segmentProgressList
        _rebuildSegmentProgressList(duration);

        if (_blockListener == null && (autoPlay || preInitPlayer)) {
          initSkip();
        }
      } catch (e) {
        if (kDebugMode) debugPrint('failed to parse sponsorblock: $e');
      }
    }
  }

  /// Syncs locally detected danmaku ad candidates into [_segmentList] only
  /// after SponsorBlock confirms the video has no community reports.
  void syncDanmakuSegments(
    List<DanmakuAdSegment> detected, {
    int? videoDurationMs,
  }) {
    if (isClosed || !shouldRunDanmakuDetect) return;

    final existingDanmaku = _segmentList
        .where((e) => e.isDanmakuDetected)
        .toList(growable: false);

    final nextDanmaku = <SegmentModel>[];
    final lockedExisting = <SegmentModel>{};

    // Keep candidates the user has already prebuffered, seen, or skipped.
    for (final existing in existingDanmaku) {
      if (existing.hasSkipped ||
          listData.contains(existing) ||
          _prebufferedUuids.contains(existing.uuid)) {
        nextDanmaku.add(existing);
        lockedExisting.add(existing);
      }
    }

    for (final seg in detected) {
      final overlapsLocked = lockedExisting.any(
        (e) => seg.overlaps(e.segment.$1, e.segment.$2),
      );
      if (overlapsLocked) continue;

      nextDanmaku.add(
        SegmentModel(
          uuid: seg.uuid,
          segmentType: SegmentType.sponsor,
          segment: (seg.startMs, seg.endMs),
          skipType: SkipType.skipManually,
          isDanmakuDetected: true,
        ),
      );
    }

    var changed = existingDanmaku.length != nextDanmaku.length;
    if (!changed) {
      for (var i = 0; i < existingDanmaku.length; i++) {
        if (existingDanmaku[i].uuid != nextDanmaku[i].uuid) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;

    _segmentList
      ..removeWhere((e) => e.isDanmakuDetected)
      ..addAll(nextDanmaku);
    _lastBlockPos = null;
    _rebuildSegmentProgressList(videoDurationMs ?? timeLength);

    if (_blockListener == null &&
        _segmentList.isNotEmpty &&
        (autoPlay || preInitPlayer)) {
      initSkip();
    } else if (_blockListener != null && player != null) {
      _onPosChanged(player!.state.position);
    }
  }

  static bool _isDanmakuItem(Object item) =>
      item is SegmentModel && item.isDanmakuDetected;

  bool isAutoDismissItem(Object item) => !_isDanmakuItem(item);

  bool _hasAutoDismissItems() => listData.any(isAutoDismissItem);

  void removeItemImmediately(Object item) {
    final index = listData.indexOf(item);
    if (index == -1) return;
    try {
      listData.removeAt(index);
      if (!_hasAutoDismissItems()) {
        _stopSkipTimer();
      }
      listKey.currentState?.removeItem(
        index,
        (context, animation) => buildItem(item, animation),
      );
    } catch (_) {}
  }

  void _removeAllDanmakuItems() {
    for (var i = listData.length - 1; i >= 0; i--) {
      final item = listData[i];
      if (!_isDanmakuItem(item)) continue;
      removeItemImmediately(item);
    }
  }

  void onAddItem(Object item) {
    if (listData.contains(item)) return;
    listData.insert(0, item);
    listKey.currentState?.insertItem(0);
    if (isAutoDismissItem(item)) {
      _skipTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
        for (var i = listData.length - 1; i >= 0; i--) {
          final target = listData[i];
          if (isAutoDismissItem(target)) {
            onRemoveItem(i, target);
            return;
          }
        }
        _stopSkipTimer();
      });
    }
  }

  void onRemoveItem(int index, Object item) {
    if (index < 0 || index >= listData.length) return;
    EasyThrottle.throttle(
      'onRemoveItem',
      const Duration(milliseconds: 500),
      () {
        try {
          final currentIndex = listData.indexOf(item);
          if (currentIndex == -1) return;
          listData.removeAt(currentIndex);
          if (!_hasAutoDismissItems()) {
            _stopSkipTimer();
          }
          listKey.currentState?.removeItem(
            currentIndex,
            (context, animation) => buildItem(item, animation),
          );
        } catch (_) {}
      },
    );
  }

  Widget buildItem(Object item, Animation<double> animation) =>
      throw UnimplementedError();

  void _stopSkipTimer() {
    if (_skipTimer != null) {
      _skipTimer!.cancel();
      _skipTimer = null;
    }
  }

  Future<void>? onSeek(Duration duration);

  /// Override to perform SponsorBlock skip seeks without recording undo state.
  Future<void>? onSkipSeek(Duration duration) => onSeek(duration);

  /// Override to prebuffer media starting at [target] before skipping.
  void onPrebuffer(Duration target) {}

  int _resolveSkipTargetMs(SegmentModel item) {
    var targetEnd = item.segment.$2;
    final sorted = _segmentList.toList()..sort();
    for (final next in sorted) {
      if (next.segment.$2 <= targetEnd) continue;
      final autoNext =
          next.skipType == SkipType.alwaysSkip ||
          (next.skipType == SkipType.skipOnce && !next.hasSkipped);
      if (!autoNext) continue;
      if (next.segment.$1 - targetEnd <= _prebufferChainGapMs) {
        targetEnd = next.segment.$2;
      } else {
        break;
      }
    }
    return targetEnd;
  }

  void _maybePrebuffer(SegmentModel item) {
    if (isFileSource || !Pref.blockPrebuffer) return;
    if (item.segment.$2 - item.segment.$1 <= 1000) return;
    if (!_prebufferedUuids.add(item.uuid)) return;
    final targetMs = _resolveSkipTargetMs(item);
    if (targetMs > 0) {
      onPrebuffer(Duration(milliseconds: targetMs));
    }
  }

  void _skipToast(SegmentModel item) {
    if (autoPlay && Pref.blockToast) {
      _showBlockToast('已跳过${item.segmentType.shortTitle}片段');
    }
    if (isBlock && Pref.blockTrack) {
      SponsorBlock.viewedVideoSponsorTime(item.uuid);
    }
  }

  /// Override to queue a skipped danmaku-detected segment for submission.
  void onDanmakuSegmentSkipped(SegmentModel item) {}

  /// Override to clear extra block state when [resetBlock] runs.
  void onResetBlock() {}

  /// Override to run deferred checks once SponsorBlock query finishes.
  void onSponsorBlockQueryResolved() {}

  Future<void> onSkip(SegmentModel item, {bool isSkip = true}) async {
    try {
      await onSkipSeek(Duration(milliseconds: item.segment.$2));
      if (isSkip) {
        if (item.isDanmakuDetected) {
          onDismissDanmakuItem(item);
          onDanmakuSegmentSkipped(item);
          _showBlockToast('已跳过弹幕识别片段，已加入待提交列表');
        } else {
          _skipToast(item);
        }
      } else {
        _showBlockToast('已跳至${item.segmentType.shortTitle}');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('failed to skip: $e');
      if (isSkip) {
        _showBlockToast('${item.segmentType.shortTitle}片段跳过失败');
      } else {
        _showBlockToast('跳转失败');
      }
    }
  }

  void _showBlockToast(String msg) {
    SmartDialog.showToast(
      msg,
      alignment: isFullScreen ? const Alignment(0, 0.7) : null,
    );
  }

  void _showVoteDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: [
          DialogOption(
            child: const Text('赞成票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment.uuid, 1);
            },
          ),
          DialogOption(
            child: const Text('反对票', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _doVote(segment.uuid, 0);
            },
          ),
          DialogOption(
            child: const Text('更改类别', style: TextStyle(fontSize: 14)),
            onPressed: () {
              Get.back();
              _showCategoryDialog(segment);
            },
          ),
        ],
      ),
    );
  }

  void _doVote(String uuid, int type) => SponsorBlock.voteOnSponsorTime(
    uuid: uuid,
    type: type,
  ).then((i) => SmartDialog.showToast(i.isSuccess ? '投票成功' : '投票失败: $i'));

  void _showCategoryDialog(SegmentModel segment) {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: SegmentType.values
            .map(
              (item) => ListTile(
                dense: true,
                onTap: () {
                  Get.back();
                  SponsorBlock.voteOnSponsorTime(
                    uuid: segment.uuid,
                    category: item,
                  ).then((i) {
                    SmartDialog.showToast(
                      '类别更改${i.isSuccess ? '成功' : '失败: $i'}',
                    );
                  });
                },
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void showSBDetail() {
    showDialog(
      context: Get.context!,
      builder: (context) => SimpleDialog(
        clipBehavior: .hardEdge,
        contentPadding: const .symmetric(vertical: 10),
        children: _segmentList
            .map(
              (item) => ListTile(
                onTap: () {
                  Get.back();
                  if (item.isDanmakuDetected) {
                    onDanmakuSegmentSkipped(item);
                    _showBlockToast('已加入待提交列表');
                  } else if (isBlock) {
                    _showVoteDialog(item);
                  }
                },
                dense: true,
                title: Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          height: 10,
                          width: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: blockConfig._getColor(item.segmentType),
                          ),
                        ),
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                      TextSpan(
                        text: ' ${item.segmentType.title}',
                        style: const TextStyle(fontSize: 14, height: 1),
                      ),
                    ],
                  ),
                ),
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                subtitle: Text(
                  '${DurationUtils.formatDuration(item.segment.$1 / 1000)} 至 ${DurationUtils.formatDuration(item.segment.$2 / 1000)}',
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.isDanmakuDetected ? '弹幕识别' : item.skipType.label,
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (item.segment.$2 != 0)
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          tooltip: item.skipType == SkipType.showOnly
                              ? '跳至此片段'
                              : '跳过此片段',
                          onPressed: () {
                            Get.back();
                            onSkip(
                              item,
                              isSkip: item.skipType != SkipType.showOnly,
                            );
                          },
                          style: IconButton.styleFrom(
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(
                            item.skipType == SkipType.showOnly
                                ? Icons.my_location
                                : MdiIcons.debugStepOver,
                            size: 18,
                            color: ColorScheme.of(
                              context,
                            ).onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 10),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void cancelBlockListener() {
    if (_blockListener != null) {
      _blockListener!.cancel();
      _blockListener = null;
    }
  }

  void resetBlock() {
    _initSkipEpoch++;
    cancelBlockListener();
    _lastBlockPos = null;
    _prebufferedUuids.clear();
    _dismissedDanmakuUuids.clear();
    _removeAllDanmakuItems();
    _hasCommunitySegments = false;
    _sponsorBlockQueryResolved = false;
    onResetBlock();
    videoLabel?.value = '';
    _segmentList.clear();
    segmentProgressList.clear();
  }

  Duration? getFirstSegment([int pos = 0]) {
    for (var i in _segmentList..sort()) {
      final (start, end) = i.segment;
      if (start == end) {
        continue;
      } else if (start - pos < 100) {
        if (switch (i.skipType) {
          .alwaysSkip => true,
          .skipOnce => !i.hasSkipped,
          _ => false,
        }) {
          _skipToast(i);
          i.hasSkipped = true;
          pos = math.max(pos, i.segment.$2);
        }
      } else {
        break;
      }
    }
    if (pos != 0) {
      return Duration(milliseconds: pos);
    }
    return null;
  }

  @override
  void onClose() {
    _stopSkipTimer();
    if (blockConfig.enableBlock) {
      resetBlock();
    }
    super.onClose();
  }
}
