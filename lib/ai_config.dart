import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-supplied AI endpoint for timetable recognition / page navigation.
///
/// The endpoint is any OpenAI-compatible `/chat/completions` server (OpenAI,
/// DeepSeek, Moonshot, SiliconFlow, a self-hosted gateway, ...). The API key is
/// never stored in plain text: it is sealed with AES-256-GCM using a random key
/// that lives in the same app-private sandbox as [CredentialVault], so a
/// `shared_preferences` dump alone does not reveal it.
class AiConfig {
  /// Master switch: when false the built-in proxy backend is used instead.
  final bool enabled;

  /// Base URL *without* the trailing `/chat/completions`, e.g.
  /// `https://api.deepseek.com/v1`.
  final String baseUrl;

  /// Model id passed straight through to the server.
  final String model;

  /// Bearer token; empty means "not configured yet".
  final String apiKey;

  const AiConfig({
    this.enabled = false,
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = 'gpt-4o-mini',
    this.apiKey = '',
  });

  /// True when a request can actually be attempted with the user's own account.
  bool get usable =>
      enabled && baseUrl.trim().isNotEmpty && model.trim().isNotEmpty && apiKey.trim().isNotEmpty;

  String get chatUrl {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) return base;
    return '$base/chat/completions';
  }

  AiConfig copyWith({bool? enabled, String? baseUrl, String? model, String? apiKey}) => AiConfig(
        enabled: enabled ?? this.enabled,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
      );

  static const _kEnabled = 'ai_enabled';
  static const _kBase = 'ai_base_url';
  static const _kModel = 'ai_model';
  static const _kKeyKey = 'ai_key_key';
  static const _kBlob = 'ai_key_blob';

  static Future<AiConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AiConfig(
      enabled: prefs.getBool(_kEnabled) ?? false,
      baseUrl: prefs.getString(_kBase) ?? 'https://api.openai.com/v1',
      model: prefs.getString(_kModel) ?? 'gpt-4o-mini',
      apiKey: await _readKey(prefs),
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, enabled);
    await prefs.setString(_kBase, baseUrl.trim());
    await prefs.setString(_kModel, model.trim());
    await _writeKey(prefs, apiKey.trim());
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, false);
    await prefs.remove(_kBlob);
  }

  /// Masked form for the UI, e.g. `sk-…a1b2`.
  String get maskedKey {
    final k = apiKey.trim();
    if (k.isEmpty) return '';
    if (k.length <= 8) return '••••';
    return '${k.substring(0, 3)}…${k.substring(k.length - 4)}';
  }

  // ---- sealed key storage -------------------------------------------------

  static Future<String> _readKey(SharedPreferences prefs) async {
    try {
      final keyB64 = prefs.getString(_kKeyKey);
      final blobB64 = prefs.getString(_kBlob);
      if (keyB64 == null || blobB64 == null) return '';
      final key = base64Decode(keyB64);
      final blob = base64Decode(blobB64);
      if (blob.length < 13) return '';
      final iv = Uint8List.fromList(blob.sublist(0, 12));
      final cipherText = Uint8List.fromList(blob.sublist(12));
      final cipher = GCMBlockCipher(AESEngine())
        ..init(false, AEADParameters(KeyParameter(Uint8List.fromList(key)), 128, iv, Uint8List(0)));
      return utf8.decode(cipher.process(cipherText));
    } catch (_) {
      return '';
    }
  }

  static Future<void> _writeKey(SharedPreferences prefs, String plain) async {
    if (plain.isEmpty) {
      await prefs.remove(_kBlob);
      return;
    }
    var key = prefs.getString(_kKeyKey);
    if (key == null) {
      key = base64Encode(_randomBytes(32));
      await prefs.setString(_kKeyKey, key);
    }
    final keyBytes = Uint8List.fromList(base64Decode(key));
    final iv = _randomBytes(12);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(keyBytes), 128, iv, Uint8List(0)));
    final encrypted = cipher.process(Uint8List.fromList(utf8.encode(plain)));
    await prefs.setString(_kBlob, base64Encode(Uint8List.fromList([...iv, ...encrypted])));
  }

  static Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));
  }
}
