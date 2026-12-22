import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:findabus/app_update.dart';
import 'package:findabus/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widget_test.dart' show FakeApi, cities;

const sample = [65, 66, 67, 68];
String manifest({int code = 18, bool force = false}) => jsonEncode({
  'versionName': '1.11.1',
  'versionCode': code,
  'forceUpdate': force,
  'title': '发现新版本',
  'changelog': ['优化到站时间', '支持自动更新'],
  'size': sample.length,
  'sha256': sha256.convert(sample).toString(),
  'signature': 'signed',
});

class _Fake implements AppUpdater {
  _Fake(this.version);
  AppRelease version;
  int checks = 0, attempts = 0;
  bool cancelCalled = false;
  Completer<void>? waiting;
  @override
  Future<AppRelease?> check() async {
    checks++;
    return version;
  }

  @override
  Future<void> install(AppRelease r, ValueChanged<int> received) async {
    attempts++;
    received(1);
    if (waiting != null) await waiting!.future;
    if (attempts == 1) throw PlatformException(code: 'permission');
  }

  @override
  void cancel() {
    cancelCalled = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cn.findabus/update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory folder;
  late List<String> calls;
  late bool authentic;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('findabus-test-');
    calls = [];
    authentic = true;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (m) async {
      calls.add(m.method);
      switch (m.method) {
        case 'current':
          return 17;
        case 'folder':
          return folder.path;
        case 'verify':
          return authentic;
        case 'install':
          expect(m.arguments['code'], 18);
          expect(
            File('${folder.path}/update-18.apk').readAsBytesSync(),
            sample,
          );
          return null;
        default:
          throw MissingPluginException();
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    folder.deleteSync(recursive: true);
  });
  test('配置版本与本地 Flutter 版本一致', () {
    final cfg = jsonDecode(File('update.json').readAsStringSync());
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains("version: ${cfg['versionName']}+${cfg['versionCode']}"),
    );
  });
  test('公告签名字段顺序固定，不接受越界安装包与换行注入', () {
    final r = AppRelease.parse(manifest());
    expect(
      utf8.decode(r.signedData),
      'FindABus-Android-v1\n18\n1.11.1\nfalse\n4\n${sha256.convert(sample)}\n发现新版本\n优化到站时间\n支持自动更新',
    );
    for (final invalid in [
      {'title': 'abc\ndef'},
      {'size': 0},
      {'size': 9999999999},
      {'versionName': '../bad'},
      {'sha256': 'bad'},
    ]) {
      expect(
        () => AppRelease.parse(
          jsonEncode({...jsonDecode(manifest()) as Map, ...invalid}),
        ),
        throwsFormatException,
      );
    }
  });
  test('相同版本、降级、无效签名均不弹窗', () async {
    for (final code in [17, 16, 18]) {
      authentic = code != 18;
      final service = AndroidUpdater(
        client: () => MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(manifest(code: code, force: true)),
            200,
          ),
        ),
      );
      expect(await service.check(), isNull);
    }
    expect(calls, isNot(contains('install')));
  });
  test('公告走第一镜像，APK 走第二镜像，失败直连，复用已校验缓存', () async {
    final urls = <String>[];
    final service = AndroidUpdater(
      client: () => MockClient((r) async {
        urls.add(r.url.toString());
        switch (r.url.host) {
          case 'gh-proxy.org':
            return http.Response('<html>error</html>', 200);
          case 'raw.githubusercontent.com':
            return http.Response.bytes(utf8.encode(manifest()), 200);
          case 'v4.gh-proxy.org':
            return http.Response.bytes([0, 1, 2, 3], 200);
          default:
            return http.Response.bytes(sample, 200);
        }
      }),
    );
    final r = (await service.check())!;
    await service.install(r, (_) {});
    await service.install(r, (_) {});
    expect(urls, [
      'https://gh-proxy.org/https://raw.githubusercontent.com/xYuan20d/FindABus/updates/update.json',
      'https://raw.githubusercontent.com/xYuan20d/FindABus/updates/update.json',
      'https://v4.gh-proxy.org/https://github.com/xYuan20d/FindABus/releases/download/v1.11.1-18/FindABus-1.11.1-18-arm64.apk',
      'https://github.com/xYuan20d/FindABus/releases/download/v1.11.1-18/FindABus-1.11.1-18-arm64.apk',
    ]);
    expect(calls.where((c) => c == 'install'), hasLength(2));
  });
  test('损坏的文件不会交给安装器，临时文件清理', () async {
    final service = AndroidUpdater(
      client: () =>
          MockClient((_) async => http.Response.bytes([7, 7, 7, 7], 200)),
    );
    await expectLater(
      service.install(AppRelease.parse(manifest()), (_) {}),
      throwsA(isA<HttpException>()),
    );
    expect(calls, isNot(contains('install')));
    expect(folder.listSync(), isEmpty);
  });

  Future<void> launch(WidgetTester t, _Fake fake) async {
    await t.pumpWidget(const SizedBox());
    final model = TransitModel(
      FakeApi(),
      await SharedPreferences.getInstance(),
      cities,
      updater: fake,
    );
    await t.pumpWidget(TransitApp(model: model));
    await t.pumpAndSettle();
  }

  testWidgets('关闭本版提醒，重启仅显示下载按钮，点击恢复，下一版自动弹出', (t) async {
    final fake = _Fake(AppRelease.parse(manifest()));
    await launch(t, fake);
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('优化到站时间'), findsOneWidget);
    await t.tap(find.text('不再显示'));
    await t.pumpAndSettle();
    await launch(t, fake);
    expect(find.byType(UpdateDialog), findsNothing);
    await t.tap(find.byTooltip('查看更新'));
    await t.pumpAndSettle();
    expect(fake.checks, 2);
    await t.tap(find.text('稍后'));
    await t.pumpAndSettle();
    fake.version = AppRelease.parse(manifest(code: 19));
    await launch(t, fake);
    expect(find.byType(UpdateDialog), findsOneWidget);
  });
  testWidgets('强制更新覆盖已忽略的版本并禁止返回，拒绝安装权限允许重试', (t) async {
    SharedPreferences.setMockInitialValues({'ignoredUpdateCode': 18});
    final fake = _Fake(AppRelease.parse(manifest(force: true)));
    await launch(t, fake);
    expect(find.text('稍后'), findsNothing);
    expect(find.text('不再显示'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(UpdateDialog), findsOneWidget);
    await t.tap(find.text('立即更新'));
    await t.pumpAndSettle();
    expect(find.textContaining('请允许'), findsOneWidget);
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(find.text('重新安装'), findsOneWidget);
  });
  testWidgets('下载显示进度，可取消且忽略迟到回调', (t) async {
    final fake = _Fake(AppRelease.parse(manifest()))
      ..waiting = Completer<void>();
    await launch(t, fake);
    await t.tap(find.text('立即更新'));
    await t.pump();
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .25,
    );
    await t.tap(find.text('取消下载'));
    fake.waiting!.complete();
    await t.pumpAndSettle();
    expect(fake.cancelCalled, isTrue);
    expect(find.text('立即更新'), findsOneWidget);
  });
}
