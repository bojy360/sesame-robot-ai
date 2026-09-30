import 'package:flutter/material.dart';

/// Asks for the DeepSeek API key. Returns the entered value (empty means
/// delete), or null when cancelled.
Future<String?> showDeepSeekKeyDialog(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _KeyDialog());

/// Enter, replace or (by saving empty) delete the API key.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('DeepSeek API Key'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      obscureText: _obscure,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        hintText: 'sk-…',
        helperText: '留空即删除',
        suffixIcon: IconButton(
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('保存'),
      ),
    ],
  );
}
