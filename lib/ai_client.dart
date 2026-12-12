import 'dart:convert';
import 'dart:io';

import 'ai_config.dart';

/// Calls an OpenAI-compatible `/chat/completions` endpoint with the user's own
/// key. Used when [AiConfig.usable] is true; otherwise the built-in proxy
/// backend stays in charge.
class AiClient {
  static const _parsePrompt = '''
你是高校课表识别助手。用户会给出一段网页/文本，请从中抽取所有课程。
只输出 JSON，形如：
{"courses":[{"name":"高数","teacher":"张老师","room":"A203","day":1,"startPeriod":1,"endPeriod":2,"start":"08:00","end":"09:40","weeks":"1-16"}]}
规则：
- day 用 1..7 表示周一..周日；startPeriod/endPeriod 是从 1 开始的节次。
- 识别不出时间就按每天第 1..2 节推断，不要编造不存在的课程。
- 字段缺省用空字符串，数字缺省用 0；不要输出解释、不要加 markdown 代码块。''';

  static const _navPrompt = '''
你在帮用户在一个网页表单里定位要点的控件。
输入是控件列表（含 index 与文本）。只输出 JSON：{"index": 12}，数字必须来自列表；找不到合适的返回 {"index": -1}。
不要输出解释。''';

  static Future<List<dynamic>> parseCourses({
    required String text,
    required AiConfig config,
    bool strong = false,
  }) async {
    final content = await _chat(
      config: config,
      messages: [
        {'role': 'system', 'content': _parsePrompt},
        {'role': 'user', 'content': text},
      ],
      jsonMode: true,
      timeout: const Duration(seconds: 120),
      extra: strong ? {'temperature': 0} : null,
    );
    final map = _decodeJsonObject(content);
    final courses = map['courses'];
    if (courses is! List || courses.isEmpty) {
      throw StateError('你的 AI 没有识别到课程，请确认页面显示了完整课表');
    }
    return courses;
  }

  static Future<int> pickControl({
    required String text,
    required List<Map<String, dynamic>> controls,
    required AiConfig config,
  }) async {
    if (controls.isEmpty) return -1;
    final payload = jsonEncode({
      'goal': text,
      'controls': controls.take(80).map((c) => {'index': c['index'] ?? c['i'], 'text': c['text'] ?? c['label']}).toList(),
    });
    final content = await _chat(
      config: config,
      messages: [
        {'role': 'system', 'content': _navPrompt},
        {'role': 'user', 'content': payload},
      ],
      jsonMode: true,
      timeout: const Duration(seconds: 25),
    );
    final map = _decodeJsonObject(content);
    final n = int.tryParse('${map['index']}') ?? -1;
    return (n >= 0 && n < controls.length) ? n : -1;
  }

  /// Round-trip a one-token prompt so the settings page can prove the key works.
  static Future<String> test(AiConfig config) async {
    if (!config.usable) throw StateError('请先填写接口地址、模型和 API Key');
    final content = await _chat(
      config: config,
      messages: [
        {'role': 'system', 'content': 'You are a connectivity probe. Reply with the single word: ok'},
        {'role': 'user', 'content': 'ping'},
      ],
      timeout: const Duration(seconds: 30),
      maxTokens: 8,
    );
    return content.trim();
  }

  static Future<String> _chat({
    required AiConfig config,
    required List<Map<String, String>> messages,
    required Duration timeout,
    bool jsonMode = false,
    int? maxTokens,
    Map<String, dynamic>? extra,
  }) async {
    if (!config.usable) throw StateError('尚未启用“我的 AI”，请先在设置里填写接口与 Key');
    final body = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      ...?extra,
      if (maxTokens != null) 'max_tokens': maxTokens,
      if (jsonMode) 'response_format': {'type': 'json_object'},
    };
    Object? lastError;
    // Some gateways reject response_format; retry once without it.
    for (final attempt in [body, if (jsonMode) {...body}..remove('response_format')]) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        final request = await client.postUrl(Uri.parse(config.chatUrl));
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${config.apiKey.trim()}');
        request.write(jsonEncode(attempt));
        final response = await request.close().timeout(timeout);
        final raw = await response.transform(utf8.decoder).join();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          lastError = StateError(_friendlyError(response.statusCode, raw, config));
          // 400/422 usually means an unsupported field: try the plain body once.
          if (response.statusCode == 400 || response.statusCode == 422) continue;
          throw lastError;
        }
        final data = jsonDecode(raw);
        final choices = data is Map ? data['choices'] : null;
        if (choices is! List || choices.isEmpty) {
          throw StateError('接口返回里没有 choices，可能不是 OpenAI 兼容的 /chat/completions');
        }
        final message = (choices.first as Map)['message'];
        final content = message is Map ? (message['content']?.toString() ?? '') : '';
        if (content.trim().isEmpty) throw StateError('模型返回了空内容');
        return content;
      } on SocketException catch (e) {
        throw StateError('连不上 ${config.chatUrl}：${e.message}');
      } on HttpException catch (e) {
        throw StateError('请求失败：${e.message}');
      } finally {
        client.close(force: true);
      }
    }
    throw lastError ?? StateError('AI 请求失败');
  }

  static String _friendlyError(int status, String raw, AiConfig config) {
    var detail = raw.length > 240 ? raw.substring(0, 240) : raw;
    try {
      final data = jsonDecode(raw);
      if (data is Map) {
        final err = data['error'];
        if (err is Map) detail = (err['message'] ?? detail).toString();
        if (err is String) detail = err;
      }
    } catch (_) {}
    switch (status) {
      case 401:
        return 'API Key 无效或已过期（401）：$detail';
      case 403:
        return '没有权限访问该模型（403）：$detail';
      case 404:
        return '接口地址不对（404），确认填的是 …/v1 这种 base 地址：$detail';
      case 429:
        return '触发限流或额度不足（429）：$detail';
      default:
        return 'HTTP $status（${config.model}）：$detail';
    }
  }

  static Map<String, dynamic> _decodeJsonObject(String content) {
    var text = content.trim();
    final fence = RegExp(r'^```(?:json)?\s*|\s*```$', multiLine: true);
    text = text.replaceAll(fence, '').trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    try {
      final data = jsonDecode(text);
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return data.cast<String, dynamic>();
      throw const FormatException('not an object');
    } on FormatException {
      throw StateError('模型没有按 JSON 返回，无法解析：${content.length > 160 ? content.substring(0, 160) : content}');
    }
  }
}
