part of '../tile_preview_screen.dart';

extension _PreviewStyleTab on _TilePreviewScreenState {
  // ---------------------------------------------------------------------------
  // Tab 3: Style
  // ---------------------------------------------------------------------------

  Widget _buildStyleTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCrispPixelsCard(),
        const SizedBox(height: 12),
        _buildColorsCard(),
      ],
    );
  }

  Widget _buildCrispPixelsCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Crisp pixels', style: AppTheme.cardTitleStyle(scheme)),
                const SizedBox(height: 2),
                Text(
                  'Nearest-neighbor sampling for pixel art',
                  style: AppTheme.cardSubtitleStyle(scheme),
                ),
              ],
            ),
          ),
          Switch(
            value: _crispPixels,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              _updateState(() {
                _clearStatus();
                _crispPixels = v;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildColorsCard() {
    final scheme = Theme.of(context).colorScheme;
    final enabled = _hasTransparency;

    if (!enabled) {
      return CustomPaint(
        painter: _DashedRRectPainter(
          radius: AppTheme.cardRadius,
          color: scheme.outline.withValues(alpha: 0.65),
        ),
        child: Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              _setStatus(
                'This tile is opaque — background and tint colors only apply to tiles with transparency.',
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                        AppTheme.controlRadius,
                      ),
                    ),
                    child: Icon(
                      Icons.palette_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Colors unavailable',
                          style: AppTheme.cardTitleStyle(scheme).copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Tile has no transparent areas · tap for details',
                          style: AppTheme.cardSubtitleStyle(scheme),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Colors', style: AppTheme.cardTitleStyle(scheme)),
              Text(
                'Tap swatch to edit',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Background',
                  subtitle: _formatHex(_backgroundColor),
                  color: _backgroundColor,
                  onTap: () => _openColorPickerSheet(isTint: false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildColorSwatchItem(
                  title: 'Tile tint',
                  subtitle: _tintColor == null
                      ? 'Original'
                      : _formatHex(_tintColor!),
                  color: _tintColor,
                  onTap: () => _openColorPickerSheet(isTint: true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildColorSwatchItem({
    required String title,
    required String subtitle,
    required Color? color,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.pillRadius),
                  color: color ?? scheme.surfaceContainerHighest,
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: color == null
                    ? Icon(
                        Icons.block,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      )
                    : null,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

}
