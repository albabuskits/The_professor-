import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'version.dart';

/// A downloadable release asset.
class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url});

  final String name;
  final String url;
}

/// A published release from the GitHub repository.
class AppReleaseInfo {
  const AppReleaseInfo({required this.version, required this.name, required this.assets});

  final String version;
  final String name;
  final List<ReleaseAsset> assets;
}

/// Compares dotted numeric versions. Returns a positive number when [a] is
/// newer than [b], a negative number when older, and 0 when equal.
int compareVersions(String a, String b) {
  final left = a.split('.').map(int.tryParse).whereType<int>().toList();
  final right = b.split('.').map(int.tryParse).whereType<int>().toList();
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}

/// Fetches the latest release of [repo] from the GitHub API.
Future<AppReleaseInfo?> fetchLatestRelease(String repo) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse('https://api.github.com/repos/$repo/releases/latest');
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = json['tag_name'];
    if (tag is! String || !tag.startsWith('v')) return null;
    final version = tag.substring(1);
    final assets = (json['assets'] as List? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .map((a) => ReleaseAsset(name: (a['name'] as String?) ?? '', url: (a['browser_download_url'] as String?) ?? ''))
        .where((a) => a.url.isNotEmpty)
        .toList();
    return AppReleaseInfo(version: version, name: tag, assets: assets);
  } finally {
    client.close();
  }
}

/// Picks the asset matching the current platform, if any.
ReleaseAsset? selectAssetForPlatform(List<ReleaseAsset> assets) {
  if (Platform.isLinux) {
    for (final asset in assets) {
      if (asset.name.toLowerCase().contains('linux')) return asset;
    }
  } else if (Platform.isWindows) {
    for (final asset in assets) {
      if (asset.name.toLowerCase().contains('windows')) return asset;
    }
  } else if (Platform.isMacOS) {
    for (final asset in assets) {
      if (asset.name.toLowerCase().contains('macos') || asset.name.toLowerCase().contains('mac')) return asset;
    }
  } else if (Platform.isAndroid) {
    for (final asset in assets) {
      if (asset.name.toLowerCase().contains('apk')) return asset;
    }
  }
  return null;
}

/// Downloads [asset] into the app documents directory and returns its path.
Future<String> downloadRelease(ReleaseAsset asset) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(asset.url));
    final response = await request.close();
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
    }
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/${asset.name}');
    await file.writeAsBytes(bytes);
    return file.path;
  } finally {
    client.close();
  }
}
