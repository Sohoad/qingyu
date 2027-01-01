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
  Map<String, dynamic> _status = const <String, dynamic>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String cookie = '';
    Map<String, dynamic> st = const <String, dynamic>{};
    try {
      cookie = await DouyinApi.getCookie();
      st = await DouyinApi.cookieStatus();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cookieController.text = cookie;
      _status = st;
      _loading = false;
    });
  }

  String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _refreshCookie() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final st = await DouyinApi.refreshCookie();
      final cookie = await DouyinApi.getCookie();
      if (!mounted) return;
      setState(() {
        _status = st;
        _cookieController.text = cookie;
        _saving = false;
      });
      final msg = st['hasLogin'] == true
          ? '登录有效，已从 WebView 同步最新 Cookie'
          : (st['expired'] == true ? '登录已过期，请重新登录' : '当前未登录');
      showTopToast(context, msg);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showTopToast(context, '刷新失败: $e');
    }
  }

  Widget _statusCard() {
    final hasSession = _status['hasSessionCookie'] == true;
    final loggedIn = _status['hasLogin'] == true;
    final expired = _status['expired'] == true;
    final expAt = _status['expiresAt'] is num ? (_status['expiresAt'] as num).toInt() : 0;
    final nowMs = _status['now'] is num
        ? (_status['now'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    String title;
    String desc;
    Color color;
    if (expired) {
      title = '登录已过期';
      desc = expAt > 0 ? 'Cookie 已于 ${_fmtTime(expAt)} 到期，请重新登录或粘贴新的 Cookie。' : 'Cookie 已过期，请重新登录。';
      color = const Color(0xFFFF6B6B);
    } else if (loggedIn) {
      final days = expAt > 0 ? ((expAt - nowMs) / 86400000).ceil() : 0;
      title = '已登录';
      desc = expAt > 0
          ? '登录有效期至 ${_fmtTime(expAt)}（约剩 $days 天；抖音登录 Cookie 有效期 60 天）。'
          : 'Cookie 没有 sid_guard，无法判断到期时间；若互动失败请重新登录。';
      color = const Color(0xFF6BE39A);
    } else if (hasSession) {
      title = '登录态未知';
      desc = 'Cookie 带 sessionid，但缺少 sid_guard 到期信息。';
      color = Colors.orangeAccent;
    } else {
      title = '未登录';
      desc = 'Cookie 里没有 sessionid / sessionid_ss / sid_tt。';
      color = Colors.orangeAccent;
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D26),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(desc, style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.4)),
        ],
      ),
    );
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
    Map<String, dynamic> st = const <String, dynamic>{};
    try {
      st = await DouyinApi.cookieStatus();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _status = st;
      _saving = false;
    });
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
                _statusCard(),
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
                OutlinedButton(
                  onPressed: _saving ? null : _refreshCookie,
                  child: const Text('刷新登录状态（从 WebView 同步最新 Cookie）'),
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
