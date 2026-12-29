import 'dart:io' show Platform;

import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/rendering.dart' show Rect;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

abstract final class ShareUtils {
  static const _openBilibiliChannel = MethodChannel(
    'com.example.piliplus/open_bilibili',
  );

  static bool? _isIpad;
  static Future<bool> get isIpad async {
    if (!Platform.isIOS) return false;
    return _isIpad ??= (await DeviceInfoPlugin().iosInfo).model
        .toLowerCase()
        .contains('ipad');
  }

  static Future<Rect?> get sharePositionOrigin async {
    if (await isIpad) {
      final screenSize = DeviceUtils.size;
      return Rect.fromLTRB(0, 0, screenSize.width, screenSize.height / 2);
    }
    return null;
  }

  static Future<void> shareText(String text) async {
    if (PlatformUtils.isDesktop) {
      Utils.copyText(text);
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, sharePositionOrigin: await sharePositionOrigin),
      );
    } catch (e) {
      SmartDialog.showToast(e.toString());
    }
  }

  static Future<void> openInBilibili(String url, {String? schemeUrl}) async {
    if (Platform.isAndroid) {
      try {
        final opened = await _openBilibiliChannel.invokeMethod<bool>(
          'openInBilibili',
          {'url': url, 'schemeUrl': schemeUrl},
        );
        if (opened != true) {
          SmartDialog.showToast('未检测到哔哩哔哩官方客户端');
        }
      } catch (e) {
        SmartDialog.showToast(e.toString());
      }
      return;
    }
    if (Platform.isIOS) {
      try {
        var opened = await launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalNonBrowserApplication,
        );
        if (!opened && schemeUrl != null && schemeUrl.isNotEmpty) {
          opened = await launchUrl(
            Uri.parse(schemeUrl),
            mode: LaunchMode.externalApplication,
          );
        }
        if (!opened) {
          SmartDialog.showToast('未检测到哔哩哔哩官方客户端');
        }
      } catch (e) {
        SmartDialog.showToast(e.toString());
      }
    }
  }
}
