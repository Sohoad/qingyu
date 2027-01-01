import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../about_info.dart';

/// 首次启动弹出免责声明：必须阅读满 10 秒才能点「我已知悉并同意」，之后不再弹出。
Future<bool?> showDisclaimerDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black87,
    builder: (_) => const DisclaimerDialog(),
  );
}

class DisclaimerDialog extends StatefulWidget {
  const DisclaimerDialog({super.key, this.seconds = 10});

  final int seconds;

  @override
  State<DisclaimerDialog> createState() => _DisclaimerDialogState();
}

class _DisclaimerDialogState extends State<DisclaimerDialog> {
  late int _left;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _left = widget.seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_left <= 1) {
        t.cancel();
        setState(() => _left = 0);
      } else {
        setState(() => _left -= 1);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _left <= 0;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: const Color(0xFF17191E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: const [
            Icon(Icons.gavel_rounded, color: Color(0xFFFF2C55), size: 20),
            SizedBox(width: 8),
            Text('免责声明',
                style: TextStyle(color: Colors.white, fontSize: 16)),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: SingleChildScrollView(
            child: Text(
              kDisclaimerText,
              style: const TextStyle(
                  color: Colors.white70, fontSize: 13, height: 1.6),
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF2C55),
                disabledBackgroundColor: Colors.white12,
                disabledForegroundColor: Colors.white38,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onPressed: ready
                  ? () => Navigator.of(context).pop(true)
                  : null,
              child: Text(ready ? '我已知悉并同意' : '请阅读 $_left 秒'),
            ),
          ),
        ],
      ),
    );
  }
}
