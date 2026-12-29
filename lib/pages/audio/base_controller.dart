import 'dart:async' show Timer, StreamSubscription, unawaited;
import 'dart:io' show Platform;

import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/services/shutdown_timer_service.dart'
    show shutdownTimerService;
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart' show playerHeaders;
import 'package:flutter/widgets.dart'
    show AnimationController, TickerProvider, BuildContext;
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';

mixin BaseAudioController<T>
    on GetxController, TickerProvider, BlockConfigMixin, BlockMixin {
  bool hasInit = false;
  @override
  Player? player;
  List<StreamSubscription>? subscriptions;

  int? index;
  List<T>? playlist;
  final audioItem = Rxn<T>();

  Duration? start;
  VideoDetailController? videoDetailController;

  late bool isDragging = false;
  final RxInt position = RxInt(0);
  final RxInt duration = RxInt(0);
  final RxBool playerReady = false.obs;

  Timer? _statusTimer;
  Timer? _errorTimer;
  int _openToken = 0;
  Future<void>? _initPlayerFuture;
  double? _lastVolume;
  late double speed = 1.0;
  PlayerStatus playerStatus = .paused;
  late final RxDouble desktopVolume = RxDouble(Pref.desktopVolume);
  late final Rx<PlayRepeat> playMode = Pref.audioPlayMode.obs;
  late final AnimationController animController;

  void didChangeDependencies(BuildContext context) {}

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments;
    start = args['start'];
    if (args['heroTag'] case String heroTag) {
      try {
        videoDetailController = Get.find<VideoDetailController>(tag: heroTag);
      } catch (_) {}
    }

    videoPlayerServiceHandler
      ?..onPlay = onPlay
      ..onPause = onPause
      ..onSeek = onSeek
      ..onSeek = onSeek
      ..onSkipToNext = playNext
      ..onSkipToPrevious = playPrev
      ..isPlaying = (() => player?.state.playing ?? false)
      ..hasEpisodes = (() => playlist != null && playlist!.length > 1);

    animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    if (shutdownTimerService.isActive) {
      shutdownTimerService
        ..onPause = onPause
        ..isPlaying = isPlaying;
    }
  }

  void setSpeed(double value) {
    if (player case final player?) {
      speed = value;
      player.setRate(value);
      updatePlaybackState();
    }
  }

  void toggleVolume() {
    if (_lastVolume == null) {
      _lastVolume = desktopVolume.value;
      setVolume(0, clearLastVolme: false);
    } else {
      setVolume(_lastVolume!);
    }
  }

  void setVolume(double volume, {bool clearLastVolme = true}) {
    if (clearLastVolme) {
      _lastVolume = null;
    }
    desktopVolume.value = volume;
    player?.setVolume(volume * 100);
  }

  void syncVolume([_]) {
    final volume = desktopVolume.value;
    PlPlayerController.instance
      ?..volume.value = volume
      ..videoPlayerController?.setVolume(volume * 100);
    GStorage.setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
  }

  void startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer(
      const Duration(milliseconds: 500),
      updatePlaybackState,
    );
  }

  void stopStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  bool isPlaying() {
    return player?.state.playing ?? false;
  }

  Future<void> onPlay() async {
    if (player == null) return;
    await player!.play();
    await audioSessionHandler?.setActive(true);
  }

  Future<void> onPause() async {
    if (player == null) return;
    await player!.pause();
    await audioSessionHandler?.setActive(false);
  }

  Future<void>? playOrPause() {
    if (player == null) return null;
    if (player!.state.playing) {
      return onPause();
    } else {
      return onPlay();
    }
  }

  @override
  Future<void>? onSeek(Duration duration) {
    updatePlaybackState(position: duration);
    return player?.seek(duration);
  }

  void updateCurrItem(T item) {
    audioItem.value = item;
  }

  bool? _grpcHeader;

  void _setMediaHeaderIfNeeded(bool grpc) {
    if (isFileSource || _grpcHeader == grpc) return;
    _grpcHeader = grpc;
    final (String userAgent, String? referer) = playerHeaders(grpc);
    player!.setMediaHeader(
      userAgent: userAgent,
      referer: referer,
    );
    if (referer == null) {
      // media_kit skips null referer, so clear the sticky mpv property here.
      player!.setProperty('referrer', '');
    }
  }

  void cancelPendingMediaOpen() {
    _openToken++;
    _errorTimer?.cancel();
    _errorTimer = null;
  }

  Future<void> openMediaUrl(String url, {bool grpc = true}) async {
    final token = ++_openToken;
    _errorTimer?.cancel();
    _errorTimer = null;
    await openMedia(url, grpc: grpc, token: token);
  }

  Future<void> openMedia(
    String url, {
    bool grpc = true,
    required int token,
  }) async {
    await _initPlayerIfNeeded();
    if (player == null || isClosed || token != _openToken) return;
    _setMediaHeaderIfNeeded(grpc);
    await player!.open(Media(url, start: start), play: false);
    if (player == null || isClosed || token != _openToken) return;
    await onPlay();
  }

  Future<void> onOpenMedia(String url, {bool grpc = true}) async {
    await openMediaUrl(url, grpc: grpc);
  }

  bool _shouldIgnorePlayerError(String event) {
    if (event.startsWith('error running') ||
        event.startsWith('Failed to open .')) {
      return true;
    }
    if (duration.value > 0 && position.value > 0) {
      return !(event.startsWith('Failed to open ') ||
          event.startsWith('Can not open ') ||
          event.startsWith('Cannot open ') ||
          event.startsWith('tcp: ffurl_read returned ') ||
          event.startsWith('Could not open codec'));
    }
    return false;
  }

  void onPlayerError(String event) {
    if (isClosed || _shouldIgnorePlayerError(event)) return;
    final token = _openToken;
    _errorTimer?.cancel();
    _errorTimer = Timer(const Duration(milliseconds: 200), () {
      _errorTimer = null;
      if (isClosed || token != _openToken) return;
      unawaited(onMediaError(event));
    });
  }

  Future<void> onMediaError(String error) async {}

  void updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      false,
      false,
      position: position ?? player?.state.position ?? .zero,
      speed: speed,
      debugLabel: debugLabel,
    );
  }

  Future<void> _initPlayerIfNeeded() {
    final existing = _initPlayerFuture;
    if (existing != null) return existing;
    hasInit = true;
    return _initPlayerFuture = _createPlayer();
  }

  Future<void> _createPlayer() async {
    assert(player == null, subscriptions = null);
    final p = await Player.create(
      configuration: PlayerConfiguration(
        options: {
          'volume': PlatformUtils.isDesktop
              ? (desktopVolume.value * 100).toString()
              : Pref.playerVolume.toString(),
          if (Platform.isAndroid) 'ao': Pref.audioOutput,
          ...Pref.initBuffer(),
        },
      ),
    );
    if (isClosed) {
      p.dispose();
      return;
    }
    player = p;
    final stream = p.stream;
    subscriptions = [
      stream.position.listen((position) {
        if (isDragging) return;
        final seconds = position.inSeconds;
        if (seconds != this.position.value) {
          if (seconds == 0 && playerStatus.isPlaying) {
            updatePlaybackState(position: position);
          }
          this.position.value = seconds;
          videoDetailController?.playedTime = position;
        }
      }),
      stream.duration.listen((duration) {
        if (duration > Duration.zero) {
          start = null;
        }
        this.duration.value = duration.inSeconds;
      }),
      stream.playing.listen((playing) {
        if (playing) {
          animController.forward();
          playerStatus = .playing;
          stopStatusTimer();
          updatePlaybackState();
        } else {
          animController.reverse();
          playerStatus = .paused;
          startStatusTimer();
        }
      }),
      stream.buffering.listen((bool buffering) {
        if (!playerStatus.isCompleted) {
          stopStatusTimer();
          updatePlaybackState();
        }
      }),
      stream.completed.listen((completed) {
        if (!completed) return;
        final duration = p.state.duration;
        if (duration <= Duration.zero) return;
        videoDetailController?.playedTime = duration;
        playerStatus = .completed;
        startStatusTimer();
        if (shutdownTimerService.isWaiting) {
          shutdownTimerService.handleWaiting();
        } else {
          switch (playMode.value) {
            case .pause:
              break;
            case .listOrder:
              playNext();
              break;
            case .singleCycle:
              onPlay();
              break;
            case .listCycle:
              if (!playNext()) {
                if (index != null && index != 0 && playlist != null) {
                  playIndex(0);
                } else {
                  onPlay();
                }
              }
              break;
            case .autoPlayRelated:
          }
        }
      }),
      stream.error.listen(onPlayerError),
    ];
    playerReady.value = true;
  }

  bool playPrev();

  bool playNext();

  void playIndex(int index);

  @override
  BlockConfigMixin get blockConfig => this;

  @override
  int get currPosInMilliseconds => player?.state.position.inMilliseconds ?? 0;

  @override
  int? get timeLength => player?.state.duration.inMilliseconds ?? 0;

  @override
  bool get autoPlay => true;

  @override
  bool get preInitPlayer => true;

  @override
  void onClose() {
    stopStatusTimer();
    _errorTimer?.cancel();
    _errorTimer = null;
    _openToken++;
    _initPlayerFuture = null;
    hasInit = false;
    playerReady.value = false;
    shutdownTimerService
      ..onPause = null
      ..isPlaying = null
      ..reset();
    videoPlayerServiceHandler
      ?..onPlay = null
      ..onPause = null
      ..onSeek = null
      ..onSkipToNext = null
      ..onSkipToPrevious = null
      ..isPlaying = null
      ..hasEpisodes = null
      ..onVideoDetailDispose(hashCode.toString());
    subscriptions?.forEach((e) => e.cancel());
    subscriptions?.clear();
    subscriptions = null;
    player?.dispose();
    player = null;
    animController.dispose();
    videoDetailController = null;
    super.onClose();
  }
}
