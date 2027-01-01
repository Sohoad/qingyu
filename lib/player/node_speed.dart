import 'dart:async';
import 'dart:io';

/// 一次节点测速结果。
class NodeSpeedResult {
  NodeSpeedResult({required this.host, required this.ok, required this.ms, required this.kbps});

  final String host;
  final bool ok;
  final int ms;
  final int kbps;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'host': host,
        'ok': ok,
        'ms': ms,
        'kbps': kbps,
      };

  factory NodeSpeedResult.fromJson(Map<String, dynamic> m) => NodeSpeedResult(
        host: '${m['host'] ?? ''}',
        ok: m['ok'] == true,
        ms: (m['ms'] as num?)?.toInt() ?? 0,
        kbps: (m['kbps'] as num?)?.toInt() ?? 0,
      );
}

/// 抖音 CDN 节点测速与优选：用同一段视频 URL 替换 host 各节点测首包/吞吐，选出最快节点。
class NodeSpeedTester {
  NodeSpeedTester._();

  static const String _webUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36';

  /// 常见抖音 CDN 节点候选（另加当前 URL 自带 host）。
  static const List<String> knownHosts = <String>[
    'v99-coldx.douyinvod.com',
    'v13-cold.douyinvod.com',
    'v95-zjbjx-mc-cold.douyinvod.com',
    'v5-gz-colda.douyinvod.com',
    'v3-web.douyinvod.com',
    'v26-web.douyinvod.com',
    'v6-web.douyinvod.com',
    'v3-dy.douyinvod.com',
    'v26-dy.douyinvod.com',
    'v9-dy.douyinvod.com',
    'api-play.amemv.com',
  ];

  static String hostOf(String url) {
    final u = Uri.tryParse(url);
    return u?.host ?? '';
  }

  static String replaceHost(String url, String host) {
    final u = Uri.tryParse(url);
    if (u == null || host.isEmpty) return url;
    return u.replace(host: host).toString();
  }

  /// 并行测试全部候选节点（真实 url_list 里出现的节点优先用原始地址，其它节点替换 host 试）。
  /// 返回按「可用优先、耗时升序」排序的结果。
  static Future<List<NodeSpeedResult>> test(List<String> sampleUrls, {int timeoutMs = 2600}) async {
    final byHost = <String, String>{};
    for (final u in sampleUrls) {
      if (!u.startsWith('http')) continue;
      final h = hostOf(u);
      if (h.isNotEmpty) byHost.putIfAbsent(h, () => u);
    }
    final first = sampleUrls.firstWhere((u) => u.startsWith('http'), orElse: () => '');
    if (first.isEmpty) return const <NodeSpeedResult>[];
    for (final h in knownHosts) {
      byHost.putIfAbsent(h, () => replaceHost(first, h));
    }
    final entries = byHost.entries.take(16).toList();
    final results = await Future.wait(
      entries.map((e) => _testOne(e.value, e.key, timeoutMs)),
    );
    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.ms.compareTo(b.ms);
    });
    return results;
  }

  static Future<NodeSpeedResult> _testOne(String url, String host, int timeoutMs) async {
    final sw = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = Duration(milliseconds: timeoutMs);
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(Duration(milliseconds: timeoutMs));
      req.headers.set('Range', 'bytes=0-131071');
      req.headers.set('Referer', 'https://www.douyin.com/');
      req.headers.set('User-Agent', _webUa);
      final resp = await req.close().timeout(Duration(milliseconds: timeoutMs));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>();
        return NodeSpeedResult(host: host, ok: false, ms: sw.elapsedMilliseconds, kbps: 0);
      }
      var bytes = 0;
      await for (final chunk in resp.timeout(Duration(milliseconds: timeoutMs))) {
        bytes += chunk.length;
        if (bytes >= 131072) break;
      }
      sw.stop();
      final ms = sw.elapsedMilliseconds;
      final ok = bytes > 4096 && ms < timeoutMs;
      final kbps = ms > 0 ? (bytes * 1000 ~/ ms) : 0;
      return NodeSpeedResult(host: host, ok: ok, ms: ms, kbps: kbps);
    } catch (_) {
      return NodeSpeedResult(host: host, ok: false, ms: sw.elapsedMilliseconds, kbps: 0);
    } finally {
      client.close(force: true);
    }
  }
}
