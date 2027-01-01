import 'package:material_ui/material_ui.dart';

import '../douyin/douyin_api.dart';
import '../widgets/top_toast.dart';

/// 抖音网页版登录页：扫码/验证码登录或手动粘贴 Cookie。
class CredentialsPage extends StatefulWidget {
  const CredentialsPage({super.key});

  @override
  State<CredentialsPage> createState() => _CredentialsPageState();
}

class _CredentialsPageState extends State<CredentialsPage> {
  final TextEditingController _cookieController = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String cookie = '';
    try {
      cookie = await DouyinApi.getCookie();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cookieController.text = cookie;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _loginWeb() async {
    setState(() => _saving = true);
    final cookie = await DouyinApi.loginWeb();
    if (!mounted) return;
    if (cookie == null || cookie.isEmpty) {
      setState(() => _saving = false);
      showTopToast(context, '未完成登录');
      return;
    }
    _cookieController.text = cookie;
    try {
      await DouyinApi.setCookie(cookie);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _saving = false);
    showTopToast(context, '登录成功，Cookie 已保存');
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await DouyinApi.setCookie(_cookieController.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTopToast(context, '保存失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        title: const Text('抖音登录凭据'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  '在手机浏览器打开 www.douyin.com 并登录，复制浏览器里该站点的 Cookie（需包含 sessionid 或 sessionid_ss），粘贴到下面。',
                  style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cookieController,
                  maxLines: 6,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: '在此粘贴 Cookie…',
                    hintStyle: TextStyle(color: Colors.white24),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _loginWeb,
                  child: const Text('抖音网页登录（扫码 / 验证码）'),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2C3040)),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? '保存中…' : '保存并继续使用填写的 Cookie'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () async {
                    _cookieController.clear();
                    await DouyinApi.setCookie('');
                  },
                  child: const Text('清空 Cookie'),
                ),
                const SizedBox(height: 8),
                const Text(
                  '说明：请求由原生层直连抖音网页版接口（a_bogus 由内置脚本计算）。点赞/评论等互动接口还需要抖音的互动安全凭据（bd-ticket-guard），缺失时会被服务端拒绝；登录态只保存在本机，可随时清空。',
                  style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.5),
                ),
              ],
            ),
    );
  }
}
