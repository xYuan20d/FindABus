import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

const _repo = 'xYuan20d/FindABus';
const _raw = 'https://raw.githubusercontent.com/$_repo/updates/update.json';
const _bridge = MethodChannel('cn.findabus/update');

class AppRelease {
  final int code, bytes;
  final String name, title, hash, signature;
  final List<String> notes;
  final bool mandatory;
  const AppRelease._(
    this.code,
    this.name,
    this.bytes,
    this.hash,
    this.title,
    this.notes,
    this.mandatory,
    this.signature,
  );

  factory AppRelease.parse(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    final code = j['versionCode'] as int;
    final name = j['versionName'] as String;
    final size = j['size'] as int;
    final hash = j['sha256'] as String;
    final title = j['title'] as String;
    final notes = (j['changelog'] as List).cast<String>();
    final force = j['forceUpdate'] as bool;
    final signature = j['signature'] as String;
    if (code < 1 ||
        code > 2100000000 ||
        !RegExp(r'^\d{1,5}\.\d{1,5}\.\d{1,5}$').hasMatch(name) ||
        size <= 0 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        signature.isEmpty ||
        signature.length > 1024 ||
        notes.isEmpty ||
        notes.length > 30 ||
        title.length > 80 ||
        [title, ...notes].any(
          (s) =>
              s.trim().isEmpty ||
              s.length > 500 ||
              s.contains(RegExp(r'[\x00-\x1f]')),
        )) {
      throw const FormatException('更新数据无效');
    }
    return AppRelease._(
      code,
      name,
      size,
      hash,
      title,
      List.unmodifiable(notes),
      force,
      signature,
    );
  }

  // Exact LF-delimited format shared with tool/release.py. All text fields
  // are single-line. No URL or executable command comes from the mirror.
  Uint8List get signedData => utf8.encode(
    [
      'FindABus-Android-v1',
      code,
      name,
      mandatory,
      bytes,
      hash,
      title,
      ...notes,
    ].join('\n'),
  );

  List<Uri> get downloads {
    final direct =
        'https://github.com/$_repo/releases/download/v$name-$code/FindABus-$name-$code-arm64.apk';
    return [Uri.parse('https://v4.gh-proxy.org/$direct'), Uri.parse(direct)];
  }
}

abstract interface class AppUpdater {
  Future<AppRelease?> check();
  Future<void> install(AppRelease release, ValueChanged<int> received);
  void cancel();
}

class AndroidUpdater implements AppUpdater {
  AndroidUpdater({http.Client Function()? client})
    : _client = client ?? http.Client.new;
  final http.Client Function() _client;
  http.Client? _download;
  int _generation = 0;

  Future<http.StreamedResponse> _get(
    http.Client client,
    Uri uri,
    Duration limit,
  ) async {
    for (var i = 0; i < 6; i++) {
      final response = await client
          .send(http.Request('GET', uri)..followRedirects = false)
          .timeout(limit);
      if (response.statusCode == 200) return response;
      final location = response.headers['location'];
      if (!response.isRedirect || location == null) break;
      final next = uri.resolve(location);
      if (next.scheme != 'https' ||
          next.userInfo.isNotEmpty ||
          !['github.com', 'githubusercontent.com', 'gh-proxy.org'].any(
            (domain) => next.host == domain || next.host.endsWith('.$domain'),
          )) {
        break;
      }
      await response.stream.listen(null).cancel();
      uri = next;
    }
    throw const HttpException('无法获取更新');
  }

  Future<AppRelease> _manifest(http.Client client, Uri uri) async {
    final response = await _get(client, uri, const Duration(seconds: 5));
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (data.length + chunk.length > 65536) throw const FormatException();
      data.add(chunk);
    }
    final release = AppRelease.parse(utf8.decode(data.takeBytes()));
    final valid = await _bridge.invokeMethod<bool>('verify', {
      'data': release.signedData,
      'signature': release.signature,
    });
    if (valid != true) throw const FormatException('公告签名无效');
    return release;
  }

  @override
  Future<AppRelease?> check() async {
    final installed = await _bridge.invokeMethod<int>('current');
    if (installed == null) return null;
    for (final url in ['https://gh-proxy.org/$_raw', _raw]) {
      final client = _client();
      try {
        final release = await _manifest(
          client,
          Uri.parse(url),
        ).timeout(const Duration(seconds: 7));
        return release.code > installed ? release : null;
      } catch (_) {
        // Invalid mirror responses, GitHub 404s and offline launches are quiet.
      } finally {
        client.close();
      }
    }
    return null;
  }

  Future<bool> _matches(File file, AppRelease r) async =>
      await file.exists() &&
      await file.length() == r.bytes &&
      (await sha256.bind(file.openRead()).first).toString() == r.hash;

  @override
  void cancel() {
    _generation++;
    _download?.close();
    _download = null;
  }

  @override
  Future<void> install(AppRelease r, ValueChanged<int> received) async {
    final id = ++_generation;
    final folder = Directory((await _bridge.invokeMethod<String>('folder'))!);
    final file = File('${folder.path}/update-${r.code}.apk');
    final part = File('${file.path}.$id.part');
    if (id != _generation) return;
    if (!await _matches(file, r)) {
      // Only remove files belonging to this updater, not other app caches.
      await for (final old in folder.list(followLinks: false)) {
        if (id != _generation) return;
        if (old is File &&
            RegExp(
              r'^update-\d+\.apk(\.\d+\.part)?$',
            ).hasMatch(old.uri.pathSegments.last)) {
          try {
            await old.delete();
          } on FileSystemException {
            /* Already removed. */
          }
        }
      }
      var complete = false;
      for (final uri in r.downloads) {
        if (id != _generation) return;
        final client = _client();
        _download = client;
        try {
          received(0);
          final response = await _get(client, uri, const Duration(seconds: 20));
          if (response.contentLength != null &&
              response.contentLength != r.bytes) {
            throw const FormatException();
          }
          final sink = await part.open(mode: FileMode.write);
          try {
            var size = 0;
            await for (final chunk in response.stream.timeout(
              const Duration(seconds: 25),
            )) {
              if (id != _generation) return;
              size += chunk.length;
              if (size > r.bytes) throw const FormatException();
              await sink.writeFrom(chunk);
              received(size);
            }
          } finally {
            await sink.close();
          }
          if (!await _matches(part, r)) throw const FormatException();
          if (id != _generation) return;
          await part.rename(file.path);
          complete = true;
          break;
        } on Exception {
          if (id != _generation) return;
        } finally {
          client.close();
          if (identical(_download, client)) _download = null;
          if (await part.exists()) await part.delete();
        }
      }
      if (!complete) throw const HttpException('下载或校验失败');
    }
    if (id != _generation) return;
    received(r.bytes);
    await _bridge.invokeMethod<void>('install', {
      'code': r.code,
      'name': r.name,
    });
  }
}

enum UpdateChoice { later, ignore, exit }

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.release, required this.updater});
  final AppRelease release;
  final AppUpdater updater;
  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  int? received;
  String? error;
  bool launched = false;
  int job = 0;
  AppRelease get r => widget.release;
  bool get busy => received != null;
  void stop() {
    job++;
    widget.updater.cancel();
    setState(() => received = null);
  }

  Future<void> start() async {
    final ticket = ++job;
    setState(() {
      received = 0;
      error = null;
      launched = false;
    });
    try {
      await widget.updater.install(r, (count) {
        if (!mounted || job != ticket) return;
        if (received == 0 ||
            count == 0 ||
            count == r.bytes ||
            count - received! >= 131072) {
          setState(() => received = count);
        }
      });
      if (mounted && job == ticket) setState(() => launched = true);
    } catch (e) {
      if (mounted && job == ticket) {
        setState(() {
          error = e is PlatformException
              ? switch (e.code) {
                  'permission' => '请允许随行公交安装应用，再点重试。',
                  'identity' => '安装包签名或版本不匹配，已停止安装。',
                  _ => '无法打开系统安装器，请重试。',
                }
              : e is FileSystemException
              ? '无法保存安装包，请检查存储空间。'
              : '下载或校验失败，请检查网络后重试。';
        });
      }
    } finally {
      if (mounted && job == ticket) setState(() => received = null);
    }
  }

  @override
  void dispose() {
    if (busy) widget.updater.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final size = (r.bytes / 1048576).toStringAsFixed(1);
    final verifying = received == r.bytes;
    return PopScope(
      canPop: !r.mandatory && !busy,
      child: AlertDialog(
        scrollable: true,
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(
                      Icons.system_update_rounded,
                      color: c.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'V${r.name} (${r.code})   $size MB',
                    style: theme.textTheme.labelLarge!.copyWith(
                      color: c.primary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              r.title,
              style: theme.textTheme.titleLarge!.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (r.mandatory)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('需更新后才能继续使用', style: TextStyle(color: c.primary)),
              ),
            for (final note in r.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 3, right: 9),
                      child: Icon(
                        Icons.check_rounded,
                        size: 17,
                        color: c.primary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        note,
                        style: theme.textTheme.bodyMedium!.copyWith(
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (busy) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: verifying ? null : received! / r.bytes,
                borderRadius: BorderRadius.circular(5),
              ),
              const SizedBox(height: 8),
              Text(
                verifying
                    ? '正在校验并准备安装'
                    : '已下载 ${(received! / 1048576).toStringAsFixed(1)} / $size MB',
              ),
            ],
            if (error != null) Text(error!, style: TextStyle(color: c.error)),
            if (launched) const Text('请在系统安装界面确认。若已取消，可重新安装。'),
          ],
        ),
        actions: [
          if (busy)
            TextButton(
              onPressed: verifying ? null : stop,
              child: const Text('取消下载'),
            )
          else ...[
            if (!r.mandatory) ...[
              TextButton(
                onPressed: () => Navigator.pop(context, UpdateChoice.ignore),
                child: const Text('不再显示'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, UpdateChoice.later),
                child: const Text('稍后'),
              ),
            ] else
              TextButton(
                onPressed: () => Navigator.pop(context, UpdateChoice.exit),
                child: const Text('退出应用'),
              ),
            FilledButton(
              onPressed: start,
              child: Text(
                launched
                    ? '重新安装'
                    : error == null
                    ? '立即更新'
                    : '重试',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
