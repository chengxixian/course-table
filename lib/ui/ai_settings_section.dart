import 'package:flutter/material.dart';

import '../ai_client.dart';
import '../ai_config.dart';
import 'components.dart';

/// 「我的 AI」配置卡片：让用户把课表识别接到自己的 OpenAI 兼容端点上。
///
/// 设计要点：
/// * 开关 + base 地址 + 模型 + Key 四件套，保存后立即生效（AiConfig.load 每次读缓存）。
/// * Key 用 AES-GCM 存在应用私有目录，UI 只显示 `sk-…a1b2` 这种掩码。
/// * 「测试连接」打一发真实请求，把 401/404/429 的原文摊开给用户看。
class AiSettingsSection extends StatefulWidget {
  const AiSettingsSection({super.key});

  @override
  State<AiSettingsSection> createState() => _AiSettingsSectionState();
}

class _AiSettingsSectionState extends State<AiSettingsSection> {
  final _base = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _enabled = false;
  bool _obscure = true;
  bool _loaded = false;
  bool _saving = false;
  bool _testing = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cfg = await AiConfig.load();
    if (!mounted) return;
    setState(() {
      _enabled = cfg.enabled;
      _base.text = cfg.baseUrl;
      _model.text = cfg.model;
      _key.text = cfg.apiKey;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  AiConfig get _draft => AiConfig(
        enabled: _enabled,
        baseUrl: _base.text,
        model: _model.text,
        apiKey: _key.text,
      );

  Future<void> _save({bool quiet = false}) async {
    setState(() => _saving = true);
    final cfg = _draft;
    await cfg.save();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _status = cfg.enabled
          ? (cfg.usable ? '已启用：识别将走 ${cfg.baseUrl.trim()}' : '已启用，但接口/模型/Key 还不完整')
          : '已关闭：改回内置识别通道';
    });
    if (!quiet) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(cfg.enabled && cfg.usable ? '已保存，识别请求会用你自己的 AI' : '已保存设置')),
      );
    }
  }

  Future<void> _test() async {
    final cfg = _draft;
    if (!cfg.usable) {
      setState(() => _status = '先把接口地址、模型和 API Key 填完再测试');
      return;
    }
    setState(() {
      _testing = true;
      _status = '正在请求 ${cfg.chatUrl} …';
    });
    try {
      final reply = await AiClient.test(cfg);
      if (!mounted) return;
      setState(() => _status = '连接成功，模型回复：${reply.length > 40 ? reply.substring(0, 40) : reply}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      kicker: 'MY AI',
      title: '用我自己的 AI 识别',
      subtitle: '填一个 OpenAI 兼容接口（OpenAI / DeepSeek / Kimi / 硅基流动 / 自建网关都行），'
          '识别课表时直接用你的 Key 请求，文本不再经过内置中转。',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Switch(
            value: _enabled,
            onChanged: _loaded
                ? (v) async {
                    setState(() => _enabled = v);
                    await _save(quiet: true);
                  }
                : null,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _enabled ? '已启用（识别优先用你的 AI）' : '未启用（使用内置识别）',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurface),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        TextField(
          controller: _base,
          enabled: _enabled,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: '接口地址（base URL）',
            hintText: 'https://api.deepseek.com/v1',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _model,
          enabled: _enabled,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: '模型名',
            hintText: 'deepseek-chat / gpt-4o-mini / qwen-plus',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _key,
          enabled: _enabled,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'API Key',
            hintText: 'sk-…',
            isDense: true,
            suffixIcon: IconButton(
              tooltip: _obscure ? '显示' : '隐藏',
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Key 只存在本机，AES-256-GCM 加密后写入应用私有存储；请求直接从手机发往你填的地址，不经过本项目的服务器。',
          style: TextStyle(fontSize: 9, height: 1.5, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Row(children: [
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(),
            icon: _saving
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined, size: 17),
            label: const Text('保存'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bolt_outlined, size: 17),
            label: Text(_testing ? '测试中' : '测试连接'),
          ),
        ]),
        if (_status != null) ...[
          const SizedBox(height: 9),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Text(_status!, style: TextStyle(fontSize: 9.5, height: 1.5, color: scheme.onSurfaceVariant)),
          ),
        ],
      ]),
    );
  }
}
