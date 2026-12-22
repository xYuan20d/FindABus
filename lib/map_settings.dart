import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Credentials are supplied at build time, never requested from passengers.
class MapSettings extends ChangeNotifier {
  MapSettings(this.prefs, {TargetPlatform? platform})
    : platform = platform ?? defaultTargetPlatform;
  final SharedPreferences prefs;
  final TargetPlatform platform;
  static const _flag = 'amap.consent.v1';
  String get bundledKey => switch (platform) {
    TargetPlatform.android => const String.fromEnvironment('AMAP_ANDROID_KEY'),
    TargetPlatform.iOS => const String.fromEnvironment('AMAP_IOS_KEY'),
    TargetPlatform.macOS => const String.fromEnvironment('AMAP_WEB_KEY'),
    _ => '',
  };
  bool get desktop => platform == TargetPlatform.macOS;
  bool get configured => bundledKey.isNotEmpty;
  bool get active => configured && prefs.getBool(_flag) == true;
  String? get credential => active ? bundledKey : null;

  Future<void> requestConsent(
    BuildContext context, {
    bool retry = false,
  }) async {
    if (!configured || active || (!retry && prefs.containsKey(_flag))) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('使用高德地图'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                desktop
                    ? '高德静态地图服务需要地图中心和显示范围，用于加载线路底图。'
                    : '高德地图 SDK 用于显示线路、站点和车辆，可能处理设备、网络和地图交互信息。无需开启定位，也可选择只看线路示意图。',
              ),
              TextButton(
                onPressed: () => launchUrl(
                  Uri.parse('https://lbs.amap.com/pages/privacy/'),
                  mode: LaunchMode.externalApplication,
                ),
                child: const Text('高德开放平台隐私权政策'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('使用示意图'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('同意并继续'),
          ),
        ],
      ),
    );
    if (accepted == null) return;
    await prefs.setBool(_flag, accepted);
    notifyListeners();
  }
}
