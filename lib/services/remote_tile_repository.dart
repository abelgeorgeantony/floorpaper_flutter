import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart' show InputFileStream, ZipDecoder;
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../models/remote_catalog.dart';
import 'downloaded_tile_store.dart';

class RemoteTileException implements Exception {
  final String message;
  const RemoteTileException(this.message);
  @override
  String toString() => message;
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();
  @override
  String toString() => 'Download cancelled.';
}

class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

// Background-isolate catalog JSON helpers so the 1.3+ MB catalogue never
// blocks the main UI thread.
RemoteCatalog _decodeCatalogIsolate(String rawJson) {
  final decoded = jsonDecode(rawJson);
  return RemoteCatalog.fromJson(decoded as Map<String, dynamic>);
}

String _encodeCatalogIsolate(Map<String, dynamic> map) => jsonEncode(map);

/// Descriptor passed to the background unzip isolate (pure primitives/lists).
typedef _ExtractSpec = ({
  String zipPath,
  String destDirPath,
  // Map of zip entry basename -> (destFileName, expectedSha256, tileName)
  Map<String, (String, String, String)> expectedByZipName,
  bool verifyPerTileSha,
});

/// Streaming disk-to-disk unzip executed inside a background isolate.
///
/// Peak RAM stays proportional to a single tile rather than the entire 46 MB
/// pack zip, and all SHA-256 checks happen off the UI thread.
({List<String> savedZipNames, List<String> failedNames}) _extractZipToDisk(
  _ExtractSpec spec,
) {
  final input = InputFileStream(spec.zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final savedZipNames = <String>[];
    final failedNames = <String>[];
    final seenZipNames = <String>{};

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final zipBase = entry.name.split('/').last;
      final target = spec.expectedByZipName[zipBase];
      if (target == null) continue;
      seenZipNames.add(zipBase);

      final (destFileName, expectedSha, tileName) = target;
      final bytes = entry.readBytes();
      if (bytes == null) {
        failedNames.add(tileName);
        continue;
      }

      if (spec.verifyPerTileSha &&
          expectedSha.isNotEmpty &&
          sha256.convert(bytes).toString() != expectedSha.toLowerCase()) {
        failedNames.add(tileName);
        continue;
      }

      File('${spec.destDirPath}/$destFileName')
          .writeAsBytesSync(bytes, flush: false);
      savedZipNames.add(zipBase);
    }

    for (final entry in spec.expectedByZipName.entries) {
      if (!seenZipNames.contains(entry.key)) {
        failedNames.add(entry.value.$3);
      }
    }

    return (savedZipNames: savedZipNames, failedNames: failedNames);
  } finally {
    input.closeSync();
  }
}

/// Outcome of a pack download. [failed] holds human-readable tile names that
/// could not be verified; they are safe to retry.
typedef PackDownloadResult = ({int saved, List<String> failed});

class RemoteTileRepository {
  RemoteTileRepository({
    DownloadedTileStore? store,
    http.Client? client,
  })  : store = store ?? DownloadedTileStore(),
        _client = client ?? http.Client();

  final DownloadedTileStore store;
  final http.Client _client;

  /// Releases the underlying HTTP connection pool. Call when the owning
  /// screen is disposed.
  void dispose() => _client.close();

  // ---------------------------------------------------------------------------
  // Catalogue (with on-disk cache, decoded in background isolate)
  // ---------------------------------------------------------------------------

  Future<RemoteCatalog> fetchCatalog({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = await _readCatalogCache();
      if (cached != null) return cached;
    }

    final catalog = await _fetchCatalogNetwork();
    await _writeCatalogCache(catalog);
    return catalog;
  }

  Future<File> _cacheFile() async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/remote_catalog_cache.json');
  }

  Future<RemoteCatalog?> _readCatalogCache() async {
    try {
      final file = await _cacheFile();
      if (!await file.exists()) return null;

      final stat = await file.stat();
      final age = DateTime.now().difference(stat.modified);
      if (age > AppConfig.catalogCacheTtl) return null;

      final raw = await file.readAsString();
      return await Isolate.run(() => _decodeCatalogIsolate(raw));
    } catch (_) {
      return null; // corrupt cache is not fatal: just refetch
    }
  }

  Future<void> _writeCatalogCache(RemoteCatalog catalog) async {
    try {
      final file = await _cacheFile();
      await file.parent.create(recursive: true);
      final encoded =
          await Isolate.run(() => _encodeCatalogIsolate(catalog.toJson()));
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      // best-effort: a failed cache write must not break the fetch
    }
  }

  Future<RemoteCatalog> _fetchCatalogNetwork() async {
    const maxAttempts = 3;
    Object? lastError;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final response = await _client
            .get(Uri.parse(AppConfig.metadataUrl))
            .timeout(AppConfig.catalogTimeout);

        if (response.statusCode != 200) {
          throw RemoteTileException(
              'Could not fetch the tile catalogue (HTTP ${response.statusCode}).');
        }

        final raw = utf8.decode(response.bodyBytes);
        final catalog = await Isolate.run(() => _decodeCatalogIsolate(raw));

        if (catalog.schemaVersion > RemoteCatalog.supportedSchema) {
          throw const RemoteTileException(
              'This catalogue needs a newer version of the app.');
        }
        return catalog;
      } on RemoteTileException {
        rethrow;
      } on FormatException {
        throw const RemoteTileException('The tile catalogue is not valid JSON.');
      } on TypeError {
        throw const RemoteTileException(
            'The tile catalogue has an unexpected format.');
      } catch (e) {
        lastError = e;
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: 1 << (attempt - 1)));
        }
      }
    }

    throw RemoteTileException(
      'Could not reach the tile catalogue. Check your connection. ($lastError)',
    );
  }

  // ---------------------------------------------------------------------------
  // Download helpers (chunk idle timeout + retries + cancellation)
  // ---------------------------------------------------------------------------

  Future<Uint8List> downloadBytes(
    Uri url, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    const maxAttempts = 3;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw const DownloadCancelledException();
      }
      try {
        final request = http.Request('GET', url);
        final response =
            await _client.send(request).timeout(AppConfig.downloadTimeout);

        if (response.statusCode != 200) {
          throw RemoteTileException(
              'Download failed (HTTP ${response.statusCode}).');
        }

        final total = response.contentLength ?? 0;
        var received = 0;
        final builder = BytesBuilder(copy: false);

        await for (final chunk
            in response.stream.timeout(AppConfig.streamIdleTimeout)) {
          if (cancelToken?.isCancelled == true) {
            throw const DownloadCancelledException();
          }
          builder.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
        }
        return builder.takeBytes();
      } on DownloadCancelledException {
        rethrow;
      } on RemoteTileException {
        rethrow;
      } catch (_) {
        if (cancelToken?.isCancelled == true) {
          throw const DownloadCancelledException();
        }
        if (attempt < maxAttempts) {
          onProgress?.call(0);
          await Future<void>.delayed(Duration(seconds: 1 << (attempt - 1)));
          continue;
        }
        throw const RemoteTileException(
            'Network problem. Check your connection and try again.');
      }
    }
    throw const RemoteTileException('Network problem. Try again.');
  }

  /// Streams [url] directly to [outFile] while computing SHA-256 incrementally.
  /// Returns the lowercase hex digest of the downloaded file.
  Future<String> _downloadToFile(
    Uri url,
    File outFile, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    const maxAttempts = 3;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw const DownloadCancelledException();
      }
      IOSink? sink;
      try {
        final request = http.Request('GET', url);
        final response =
            await _client.send(request).timeout(AppConfig.downloadTimeout);

        if (response.statusCode != 200) {
          throw RemoteTileException(
              'Download failed (HTTP ${response.statusCode}).');
        }

        final total = response.contentLength ?? 0;
        var received = 0;
        final digestSink = _DigestSink();
        final hashInput = sha256.startChunkedConversion(digestSink);

        sink = outFile.openWrite();
        await for (final chunk
            in response.stream.timeout(AppConfig.streamIdleTimeout)) {
          if (cancelToken?.isCancelled == true) {
            throw const DownloadCancelledException();
          }
          sink.add(chunk);
          hashInput.add(chunk);
          received += chunk.length;
          if (total > 0) {
            // Reserve 0..0.9 for network download and 0.9..1.0 for unpacking.
            onProgress?.call((received / total).clamp(0.0, 1.0) * 0.9);
          }
        }
        await sink.flush();
        await sink.close();
        sink = null;
        hashInput.close();

        return digestSink.value?.toString() ?? '';
      } on DownloadCancelledException {
        await sink?.close();
        if (await outFile.exists()) await outFile.delete();
        rethrow;
      } on RemoteTileException {
        await sink?.close();
        if (await outFile.exists()) await outFile.delete();
        rethrow;
      } catch (_) {
        await sink?.close();
        if (await outFile.exists()) {
          try {
            await outFile.delete();
          } catch (_) {}
        }
        if (cancelToken?.isCancelled == true) {
          throw const DownloadCancelledException();
        }
        if (attempt < maxAttempts) {
          onProgress?.call(0);
          await Future<void>.delayed(Duration(seconds: 1 << (attempt - 1)));
          continue;
        }
        throw const RemoteTileException(
            'Network problem. Check your connection and try again.');
      }
    }
    throw const RemoteTileException('Network problem. Try again.');
  }

  /// Downloads one tile straight from the repo.
  Future<void> downloadTile(
    RemoteCatalog catalog,
    RemoteTile tile, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final bytes = await downloadBytes(
      catalog.fileUrl(tile),
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    if (tile.sha256.isNotEmpty) {
      final actual = await Isolate.run(() => sha256.convert(bytes).toString());
      if (actual != tile.sha256.toLowerCase()) {
        throw const RemoteTileException(
            'Downloaded file failed its checksum. Try again.');
      }
    }
    await store.saveTiles([(tile, bytes)]);
  }

  /// Streams a category zip to temp disk, verifies its checksum, unpacks files
  /// directly to disk in a background isolate, and updates the manifest once.
  Future<PackDownloadResult> downloadPack(
    RemoteCatalog catalog,
    RemoteCategory category, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final pack = category.pack;
    if (pack == null) {
      throw const RemoteTileException('This category has no pack.');
    }

    final tempDir = await getTemporaryDirectory();
    final zipFile = File(
      '${tempDir.path}/floorpaper_pack_${category.id}_${DateTime.now().millisecondsSinceEpoch}.zip',
    );

    try {
      final actualPackSha = await _downloadToFile(
        catalog.packUrl(pack),
        zipFile,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

      final packShaVerified = pack.sha256.isNotEmpty;
      if (packShaVerified && actualPackSha != pack.sha256.toLowerCase()) {
        throw const RemoteTileException(
            'The pack is out of date or damaged. Refresh and try again.');
      }

      if (cancelToken?.isCancelled == true) {
        throw const DownloadCancelledException();
      }

      onProgress?.call(0.92);

      final categoryTiles = catalog.tilesIn(category.id);
      final tilesByZipName = <String, RemoteTile>{};
      final expectedByZipName = <String, (String, String, String)>{};
      for (final tile in categoryTiles) {
        final zipBase = tile.file.split('/').last;
        tilesByZipName[zipBase] = tile;
        expectedByZipName[zipBase] = (
          store.fileNameFor(tile),
          tile.sha256,
          tile.name,
        );
      }

      final destDirPath = await store.filesDirPath();
      final ({List<String> savedZipNames, List<String> failedNames}) extracted;
      try {
        final spec = (
          zipPath: zipFile.path,
          destDirPath: destDirPath,
          expectedByZipName: expectedByZipName,
          // When the entire ZIP's SHA-256 already matched metadata.json, every
          // member byte inside it is cryptographically verified — skip redundant
          // per-tile hashing unless pack.sha256 was omitted.
          verifyPerTileSha: !packShaVerified,
        );
        extracted = await Isolate.run(() => _extractZipToDisk(spec));
      } catch (_) {
        throw const RemoteTileException('Could not open the pack.');
      }

      final savedTiles = <RemoteTile>[
        for (final zipBase in extracted.savedZipNames)
          if (tilesByZipName[zipBase] != null) tilesByZipName[zipBase]!,
      ];

      if (savedTiles.isEmpty) {
        throw RemoteTileException(
          extracted.failedNames.isEmpty
              ? 'The pack had no valid tiles in it.'
              : 'All ${extracted.failedNames.length} tiles failed verification. Refresh and try again.',
        );
      }

      onProgress?.call(0.98);
      await store.savePreExtractedTiles(savedTiles);
      onProgress?.call(1.0);
      return (saved: savedTiles.length, failed: extracted.failedNames);
    } finally {
      if (await zipFile.exists()) {
        try {
          await zipFile.delete();
        } catch (_) {}
      }
    }
  }
}
