import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../agent/mcp_server.dart';
import '../agent/skill_export.dart';
import '../ui/ui.dart';

/// 设置 › 对外 Skill: lets outside AIs (Codex) drive the app over the LAN
/// with the in-app agent's tools.
class SkillSection extends StatelessWidget {
  const SkillSection({super.key, required this.server});

  final SkillServer server;

  Future<void> _copy(BuildContext context) async {
    final url = server.url;
    final token = server.token;
    if (url == null || token == null) return;
    await Clipboard.setData(
      ClipboardData(
        text: codexInstallPrompt(url: url, token: token),
      ),
    );
    if (context.mounted) showToast(context, '已复制，含令牌');
  }

  Future<void> _resetToken(BuildContext context) async {
    final go = await confirmAction(
      context,
      title: '重置令牌？',
      message: '已配置的 AI 需要重新复制',
      confirm: '重置',
      destructive: true,
    );
    if (!go) return;
    await server.resetToken();
    if (context.mounted) showToast(context, '令牌已重置');
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionHeader(
        '对外 Skill',
        trailing: InfoButton(
          title: '对外 Skill',
          text:
              '让电脑上的 AI（如 Codex）通过 MCP 控制这个 App，能力和中间的「小蛛」对话一样：'
              '涂装、设置开关、摄像头和 VR。\n\n'
              '点「复制给 Codex」，粘贴给 Codex，它会自己安装 skill 和 MCP 配置。'
              '电脑和手机要在同一 Wi-Fi；只在 App 处于前台时可用。\n\n'
              '复制的内容含访问令牌，局域网内不加密。不再使用时关闭，或重置令牌让旧配置失效。',
        ),
      ),
      ListenableBuilder(
        listenable: server,
        builder: (context, _) => Column(
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.hub_outlined),
              title: const Text('对外 Skill'),
              subtitle: switch (server.state) {
                SkillServerState.off => null,
                SkillServerState.starting => const Text('启动中…'),
                SkillServerState.running => Text(
                  server.address == null
                      ? '未连接 Wi-Fi'
                      : '${server.address}:${server.boundPort}',
                ),
                SkillServerState.paused => const Text('后台暂停'),
                SkillServerState.failed => Text('失败：${server.error}'),
              },
              value: server.enabled,
              onChanged: server.setEnabled,
            ),
            if (server.enabled) ...[
              ListTile(
                leading: const Icon(Icons.content_copy_outlined),
                title: const Text('复制给 Codex'),
                enabled: server.url != null && server.token != null,
                onTap: () => _copy(context),
              ),
              ListTile(
                leading: const Icon(Icons.key_outlined),
                title: const Text('重置令牌'),
                onTap: () => _resetToken(context),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}
