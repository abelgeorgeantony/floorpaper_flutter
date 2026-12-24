import '../models/tile.dart';
import 'downloaded_tile_store.dart';

class TileRepository {
  TileRepository({DownloadedTileStore? downloadedStore})
      : _downloadedStore = downloadedStore ?? DownloadedTileStore();

  final DownloadedTileStore _downloadedStore;

  Future<List<Tile>> loadDownloadedTiles() => _downloadedStore.loadTiles();

  /// Returns all local (downloaded and custom imported) tiles.
  Future<List<Tile>> loadAllLocalTiles() => loadDownloadedTiles();
}
