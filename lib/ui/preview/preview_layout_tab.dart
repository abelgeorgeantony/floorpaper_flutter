part of '../tile_preview_screen.dart';

extension _PreviewLayoutTab on _TilePreviewScreenState {
  // ---------------------------------------------------------------------------
  // Tab 1: Layout
  // ---------------------------------------------------------------------------

  Widget _buildLayoutTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTileSizeControl(),
        const SizedBox(height: 12),
        _buildPatternCards(),
        const SizedBox(height: 12),
        _buildRotationCard(),
      ],
    );
  }

  Widget _buildTileSizeControl() {
    final scheme = Theme.of(context).colorScheme;
    final sliderValue = (_maxColumns + _minColumns - _columns).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Tile size', style: AppTheme.cardTitleStyle(scheme)),
            _buildValuePill(
              onReset: _hasColumnsChanged ? _resetColumns : null,
              resetTooltip: 'Reset tile size',
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _tileSizeLabel(_columns),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.activeForeground(scheme),
                      ),
                    ),
                    TextSpan(
                      text: ' · $_columns across',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w400,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            _buildStepperCircleButton(
              icon: Icons.remove,
              tooltip: 'Smaller tiles',
              onTap: _columns < _maxColumns
                  ? () {
                      HapticFeedback.selectionClick();
                      _onColumnsChanged(_columns + 1);
                    }
                  : null,
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: sliderValue.clamp(
                    _minColumns.toDouble(),
                    _maxColumns.toDouble(),
                  ),
                  min: _minColumns.toDouble(),
                  max: _maxColumns.toDouble(),
                  divisions: _maxColumns - _minColumns,
                  semanticFormatterCallback: (v) {
                    final cols = _maxColumns + _minColumns - v.round();
                    return '${_tileSizeLabel(cols)}, $cols across';
                  },
                  onChanged: (v) {
                    final nextCols = _maxColumns + _minColumns - v.round();
                    if (nextCols != _columns) _onColumnsChanged(nextCols);
                  },
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
            _buildStepperCircleButton(
              icon: Icons.add,
              tooltip: 'Larger tiles',
              onTap: _columns > _minColumns
                  ? () {
                      HapticFeedback.selectionClick();
                      _onColumnsChanged(_columns - 1);
                    }
                  : null,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 46),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Tiny ($_maxColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              ),
              Text(
                'Full ($_minColumns)',
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepperCircleButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withValues(
                  alpha: enabled ? 1.0 : 0.45,
                ),
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(
                icon,
                size: 18,
                color: enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.35),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPatternCards() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (var i = 0; i < TilePatternMode.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Builder(
              builder: (_) {
                final mode = TilePatternMode.values[i];
                final selected = _patternMode == mode;
                final fg = selected
                    ? AppTheme.activeForeground(scheme)
                    : scheme.onSurfaceVariant;
                return Material(
                  color: selected
                      ? AppTheme.activeFill(scheme)
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                    side: selected
                        ? AppTheme.activeBorder(scheme)
                        : AppTheme.inactiveBorder(scheme),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _onPatternModeChanged(mode),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 9),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: CustomPaint(
                              painter: _PatternDiagramPainter(
                                mode: mode,
                                color: fg,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            mode.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                              color: fg,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRotationCard() {
    final scheme = Theme.of(context).colorScheme;
    const quickAngles = [0, 45, 90, 180];

    return _buildSettingCard(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Rotation', style: AppTheme.cardTitleStyle(scheme)),
              _buildValuePill(
                onReset: _hasRotationChanged ? _resetRotation : null,
                resetTooltip: 'Reset rotation',
                child: Text(
                  '$_rotationDegrees°',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.activeForeground(scheme),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              _buildRotationIconButton(
                icon: Icons.rotate_left,
                tooltip: 'Rotate -45°',
                onTap: () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees - _rotationStep);
                },
              ),
              const SizedBox(width: 6),
              for (var i = 0; i < quickAngles.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _buildRotationSnapButton(quickAngles[i]),
                ),
              ],
              const SizedBox(width: 6),
              _buildRotationIconButton(
                icon: Icons.rotate_right,
                tooltip: 'Rotate +45°',
                onTap: () {
                  HapticFeedback.selectionClick();
                  _onRotationChanged(_rotationDegrees + _rotationStep);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRotationIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.controlRadius),
          side: AppTheme.inactiveBorder(scheme),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 18, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }

  Widget _buildRotationSnapButton(int angle) {
    final scheme = Theme.of(context).colorScheme;
    final active = _rotationDegrees == angle;
    return Material(
      color: active ? AppTheme.activeFill(scheme) : scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: active
            ? AppTheme.activeBorder(scheme)
            : AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _onRotationChanged(angle);
        },
        child: SizedBox(
          height: 40,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '$angle°',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? AppTheme.activeForeground(scheme)
                        : scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

}
