import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

typedef Json = Map<String, dynamic>;

class BusException implements Exception {
  final String message;
  final String? status;
  const BusException(this.message, [this.status]);
  @override
  String toString() => status == null ? message : '$message ($status)';
}

class BusTransport {
  final http.Client _http;
  final Uint8List _signKey, _dataKey;
  final Duration timeout;
  BusTransport({
    required String signKey,
    required String dataKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _http = client ?? http.Client(),
       _signKey = utf8.encode(signKey),
       _dataKey = utf8.encode(dataKey) {
    if (_signKey.length != 24 || _dataKey.length != 32) {
      throw const BusException('请检查公交服务配置');
    }
  }

  String _signature(String timestamp) {
    final cipher =
        PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(DESedeEngine()))
          ..init(
            true,
            PaddedBlockCipherParameters<KeyParameter, Null>(
              KeyParameter(_signKey),
              null,
            ),
          );
    return base64.encode(cipher.process(utf8.encode(timestamp)));
  }

  Json _decode(String input) {
    final raw = base64.decode(input);
    if (raw.length < 28) throw const FormatException();
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(_dataKey),
          128,
          raw.sublist(0, 12),
          Uint8List(0),
        ),
      );
    return jsonDecode(utf8.decode(cipher.process(raw.sublist(12)))) as Json;
  }

  Future<Json> get(
    String path,
    String cityId, [
    Map<String, String> query = const {},
  ]) async {
    try {
      return await _read(path, cityId, query);
    } on FormatException {
      // A gateway can briefly return an empty or truncated response. Only
      // retry parsing failures in the outer envelope of this read-only GET.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      try {
        return await _read(path, cityId, query);
      } on FormatException {
        throw const BusException('公交数据格式异常');
      }
    }
  }

  Future<Json> _read(
    String path,
    String cityId,
    Map<String, String> query,
  ) async {
    final time = DateTime.now().millisecondsSinceEpoch.toString();
    final uri = Uri.https('api.chelaile.net.cn', path, {
      'cityId': cityId,
      's': 'android',
      'v': '7.7.1',
      'vc': '438',
      'userId': 'unknown',
      'ep': '1',
      'mobile_time': time,
      'sign': _signature(time),
      ...query,
    });
    try {
      final req = http.Request('GET', uri)..followRedirects = false;
      final response = await _http
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw BusException('服务暂时不可用', 'HTTP ${response.statusCode}');
      }
      var text = utf8.decode(response.bodyBytes).trim();
      if (text.startsWith('**YGKJ') && text.endsWith('YGKJ##')) {
        text = text.substring(6, text.length - 6);
      }
      final env = (jsonDecode(text) as Json)['jsonr'] as Json;
      if (env['status'] != '00') {
        throw BusException('公交服务未返回数据', '${env['status']}');
      }
      final data = env['data'] as Json;
      if (data['encryptResult'] case String encrypted) {
        try {
          return _decode(encrypted);
        } on FormatException {
          throw const BusException('加密响应格式异常');
        }
      }
      return data;
    } on FormatException {
      rethrow;
    } on TimeoutException {
      throw const BusException('查询超时，请稍后重试');
    } on http.ClientException {
      throw const BusException('连接失败，请检查网络');
    } on BusException {
      rethrow;
    } on InvalidCipherTextException {
      throw const BusException('响应校验失败');
    } catch (_) {
      throw const BusException('公交数据格式异常');
    }
  }

  void close() => _http.close();
}
