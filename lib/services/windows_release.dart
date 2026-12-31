import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';

import '../version.dart';

const _repository = 'ratuser1/hopper';
const windowsInstaller = 'Hopper-Windows-x64-Setup.exe';
const _maxSetupBytes = 128 * 1024 * 1024;
const _maxMetadataBytes = 4 * 1024 * 1024;
const _timeout = Duration(seconds: 20);

class WindowsRelease {
  WindowsRelease._(this.version, this.preview, this.sha, this.size);
  final Version version;
  final bool preview;
  final String? sha;
  final int size;
  bool get installable => sha != null;
  Uri get page =>
      Uri.https('github.com', '/$_repository/releases/tag/v$version');
  Uri get download => Uri.https(
    'github.com',
    '/$_repository/releases/download/v$version/$windowsInstaller',
  );

  // Past official Hopper builds are marked as prereleases, so do not use
  // /latest. Compare versions numerically even if a backport was posted later.
  static WindowsRelease? newest(
    Object? json, {
    String current = hopperVersion,
  }) {
    if (json is! List) throw const FormatException('Expected releases');
    var newest = Version.parse(current);
    WindowsRelease? result;
    for (final r in json) {
      if (r is! Map || r['draft'] != false || r['assets'] is! List) continue;
      final tag = r['tag_name'];
      if (tag is! String ||
          !RegExp(r'^v[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$').hasMatch(tag)) {
        continue;
      }
      final version = Version.parse(tag.substring(1));
      if (version <= newest || 'v$version' != tag) continue;
      final candidate = WindowsRelease._(
        version,
        r['prerelease'] == true,
        null,
        0,
      );
      final assets = (r['assets'] as List).whereType<Map>().where(
        (a) => a['state'] == 'uploaded',
      );
      // Ignore releases published exclusively for another platform.
      if (!assets.any(
        (a) =>
            a['name'] == windowsInstaller ||
            a['name'] == 'Hopper-Windows-x64.zip',
      )) {
        continue;
      }
      newest = version;
      result = candidate;
      final installers = assets.where((a) => a['name'] == windowsInstaller);
      if (installers.length != 1) continue;
      final asset = installers.single;
      final digest = asset['digest'];
      final size = asset['size'];
      if (asset['browser_download_url'] != candidate.download.toString() ||
          digest is! String ||
          !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest) ||
          size is! int ||
          size <= 0 ||
          size > _maxSetupBytes) {
        continue;
      }
      result = WindowsRelease._(
        version,
        candidate.preview,
        digest.substring(7),
        size,
      );
    }
    return result;
  }

  /// Verify the actual saved file before handing it to Windows.
  Future<bool> matches(File file) async {
    if (!installable || await file.length() != size) return false;
    return (await sha256.bind(file.openRead()).first).toString() == sha;
  }
}

class GitHubUpdates {
  HttpClient? _active;
  void cancel() {
    _active?.close(force: true);
    _active = null;
  }

  Future<T> _using<T>(Future<T> Function(HttpClient) action) async {
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..userAgent = 'Hopper/$hopperVersion (Windows)';
    _active = client;
    try {
      return await action(client);
    } finally {
      if (identical(_active, client)) _active = null;
      client.close(force: true);
    }
  }

  Future<WindowsRelease?> check() => _using((client) async {
    final request = await client
        .getUrl(
          Uri.https('api.github.com', '/repos/$_repository/releases', {
            'per_page': '30',
          }),
        )
        .timeout(_timeout);
    request.followRedirects = false;
    request.headers.set('Accept', 'application/vnd.github+json');
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException('GitHub HTTP ${response.statusCode}');
    }
    final data = <int>[];
    await for (final chunk in response.timeout(_timeout)) {
      if (data.length + chunk.length > _maxMetadataBytes) {
        throw const FormatException('Metadata too large');
      }
      data.addAll(chunk);
    }
    return WindowsRelease.newest(jsonDecode(utf8.decode(data)));
  });

  static bool trustedRedirect(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      const {
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
      }.contains(uri.host);

  Future<HttpClientResponse> _asset(
    HttpClient client,
    WindowsRelease release,
  ) async {
    var url = release.download;
    for (var i = 0; i < 4; i++) {
      final request = await client.getUrl(url).timeout(_timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(_timeout);
      if (response.statusCode == 200) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) break;
      final next = url.resolve(location);
      if (!trustedRedirect(next)) break;
      await response.drain<void>().timeout(_timeout);
      url = next;
    }
    throw const HttpException('Unexpected download response');
  }

  Future<File> download(
    WindowsRelease release,
    void Function(double) progress,
  ) => _using((client) async {
    if (!release.installable) throw const FormatException('Missing checksum');
    final response = await _asset(client, release);
    if (response.contentLength >= 0 && response.contentLength != release.size) {
      throw const FormatException('Unexpected size');
    }
    return saveInstaller(release, response, progress);
  });

  static Future<File> saveInstaller(
    WindowsRelease release,
    Stream<List<int>> content,
    void Function(double) progress,
  ) async {
    if (!release.installable) throw const FormatException('Missing checksum');
    final dir = await Directory.systemTemp.createTemp('Hopper-update-');
    final file = File('${dir.path}${Platform.pathSeparator}$windowsInstaller');
    try {
      var received = 0;
      final output = await file.open(mode: FileMode.writeOnly);
      try {
        await for (final bytes in content.timeout(_timeout)) {
          received += bytes.length;
          if (received > release.size) {
            throw const FormatException('Unexpected size');
          }
          await output.writeFrom(bytes);
          progress(received / release.size);
        }
      } finally {
        await output.close();
      }
      if (!await release.matches(file)) {
        throw const FormatException('Checksum mismatch');
      }
      // Keep the Internet zone so Windows can apply its usual download checks.
      if (Platform.isWindows) {
        await File('${file.path}:Zone.Identifier').writeAsString(
          '[ZoneTransfer]\r\nZoneId=3\r\nHostUrl=${release.download}\r\n',
        );
      }
      return file;
    } catch (_) {
      await discard(file);
      rethrow;
    }
  }

  static Future<void> discard(File setup) async {
    try {
      if (await setup.exists()) await setup.delete();
      await setup.parent.delete();
    } on FileSystemException {
      // Another process may still be scanning the download.
    }
  }
}
