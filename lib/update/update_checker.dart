import 'dart:convert';
import 'dart:io';

/// 更新跳板：GitHub Releases（改这里的仓库即可）。
const String kGithubOwner = 'Sohoad';
const String kGithubRepo = 'qingyu';

/// 仓库页（没有 Release 资源时兜底跳这里）。
const String kGithubReleaseUrl =
    'https://github.com/Sohoad/qingyu/releases';

class UpdateInfo {
  const UpdateInfo({
    required this.tagName,
    required this.htmlUrl,
    required this.body,
    required this.downloadUrl,
    required this.publishedAt,
  });

  final String tagName;
  final String htmlUrl;
  final String body;
  final String downloadUrl;
  final String publishedAt;
}

/// 拉最新 Release：GET api.github.com/repos/<owner>/<repo>/releases/latest。
Future<UpdateInfo?> fetchLatestRelease() async {
  HttpClient? client;
  try {
    client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final req = await client.getUrl(Uri.parse(
        'https://api.github.com/repos/$kGithubOwner/$kGithubRepo/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    req.headers.set('User-Agent', 'qingyu-updater');
    final res = await req.close();
    if (res.statusCode != 200) return null;
    final text = await res.transform(utf8.decoder).join();
    final decoded = jsonDecode(text);
    if (decoded is! Map) return null;
    var downloadUrl = '';
    final assets = decoded['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is Map) {
          final u = '${a['browser_download_url'] ?? ''}';
          if (u.isNotEmpty && (u.endsWith('.apk') || downloadUrl.isEmpty)) {
            downloadUrl = u;
            if (u.endsWith('.apk')) break;
          }
        }
      }
    }
    return UpdateInfo(
      tagName: '${decoded['tag_name'] ?? decoded['name'] ?? ''}',
      htmlUrl: '${decoded['html_url'] ?? ''}',
      body: '${decoded['body'] ?? ''}',
      downloadUrl: downloadUrl,
      publishedAt: '${decoded['published_at'] ?? ''}',
    );
  } catch (_) {
    return null;
  } finally {
    client?.close(force: true);
  }
}

List<int> _versionParts(String v) {
  // 支持 Omini 同款 yy.MM.dd-HHmm（把 -HHmm 也当成一段参与比较），以及 1.2.3 语义版本。
  final cleaned = v.trim().replaceAll(RegExp(r'^[vV]'), '');
  return cleaned
      .split(RegExp(r'[.\-+]'))
      .where((s) => s.isNotEmpty)
      .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList();
}

/// remote 是否比 current 新（按语义化版本逐段比较）。
bool isNewerVersion(String remote, String current) {
  final a = _versionParts(remote);
  final b = _versionParts(current);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
