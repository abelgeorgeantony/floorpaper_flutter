part of '../tile_preview_screen.dart';

extension _PreviewMotionTab on _TilePreviewScreenState {
  // ---------------------------------------------------------------------------
  // Tab 2: Motion
  // ---------------------------------------------------------------------------

  Widget _buildMotionTab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildOutputModeSwitch(),
        const SizedBox(height: 10),
        if (_outputLive) ...[
          _buildUnifiedMovementCard(),
          const SizedBox(height: 10),
          _buildSharedSwipeShiftCard(),
          if (_isAnimated) ...[
            const SizedBox(height: 10),
            _buildTileAnimationCard(),
          ],
        ] else ...[
          if (_isAnimated) ...[
            _buildStaticFrozenFrameCard(),
            const SizedBox(height: 10),
          ],
          _buildStaticModeInfoBanner(),
        ],
      ],
    );
  }

  Widget _buildOutputModeSwitch() {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildOutputModeSegment(
              selected: !_outputLive,
              isLiveStyle: false,
              icon: Icons.image_outlined,
              label: 'Static image',
              onTap: () => _setOutputLive(false),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _buildOutputModeSegment(
              selected: _outputLive,
              isLiveStyle: true,
              icon: Icons.motion_photos_on_outlined,
              label: 'Live wallpaper',
              onTap: () => _setOutputLive(true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutputModeSegment({
    required bool selected,
    required bool isLiveStyle,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final Color bg;
    final BorderSide border;
    final Color fg;

    if (selected && isLiveStyle) {
      bg = AppTheme.activeFill(scheme);
      border = AppTheme.activeBorder(scheme);
      fg = AppTheme.activeForeground(scheme);
    } else if (selected && !isLiveStyle) {
      bg = scheme.surfaceContainerHigh;
      border = BorderSide(color: scheme.outline, width: 1.5);
      fg = scheme.onSurface;
    } else {
      bg = Colors.transparent;
      border = BorderSide.none;
      fg = scheme.onSurfaceVariant;
    }

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: border,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 42,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Unified tabbed movement card: flush 4-column top tab strip
  /// (`None | Tilt | Drift | Gravity`) seamlessly joined to the active mode's
  /// control body below.
  Widget _buildUnifiedMovementCard() {
    final scheme = Theme.of(context).colorScheme;
    const modes = MovementMode.values;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Flush top tab strip
          Container(
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.45),
              border: Border(
                bottom: BorderSide(color: scheme.outlineVariant, width: 1),
              ),
            ),
            child: Row(
              children: [
                for (var i = 0; i < modes.length; i++)
                  Expanded(
                    child: _buildMovementTabButton(
                      mode: modes[i],
                      isFirst: i == 0,
                    ),
                  ),
              ],
            ),
          ),

          // Connected detail body (no redundant repeated title)
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
            child: _buildMovementDetailBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildMovementTabButton({
    required MovementMode mode,
    required bool isFirst,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _movementMode == mode;
    final fg = selected
        ? AppTheme.activeForeground(scheme)
        : scheme.onSurfaceVariant;

    return Material(
      color: selected ? AppTheme.activeFill(scheme) : Colors.transparent,
      child: InkWell(
        onTap: () => _setMovementMode(mode),
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            border: Border(
              left: isFirst
                  ? BorderSide.none
                  : BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.45),
                      width: 0.5,
                    ),
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CustomPaint(
                      painter: _MovementModeIconPainter(
                        mode: mode,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    mode.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
              if (selected)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 0,
                  child: Container(
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMovementDetailBody() {
    switch (_movementMode) {
      case MovementMode.none:
        return _buildNoneDetailBody();
      case MovementMode.tilt:
        return _buildTiltDetailBody();
      case MovementMode.drift:
        return _buildDriftDetailBody();
      case MovementMode.gravity:
        return _buildGravityDetailBody();
    }
  }

  Widget _buildNoneDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(
          Icons.pause_circle_outline_rounded,
          size: 16,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'No spatial movement · gyroscope sensors stay off',
            style: AppTheme.cardSubtitleStyle(scheme),
          ),
        ),
      ],
    );
  }

  Widget _buildTiltDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    final pct = (_tiltDepth * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Bounded depth shift as you angle your phone',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasTiltDepthChanged ? _resetTiltDepth : null,
              resetTooltip: 'Reset tilt depth',
              child: Text(
                '$pct% shift',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.activeForeground(scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Depth',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: _tiltDepth.clamp(_minTiltDepth, _maxTiltDepth),
                  min: _minTiltDepth,
                  max: _maxTiltDepth,
                  divisions: 10,
                  semanticFormatterCallback: (v) =>
                      '${(v * 100).round()} percent shift',
                  onChanged: (v) => _updateState(() {
                    _clearStatus();
                    _tiltDepth = ((v * 100).round() / 100.0)
                        .clamp(_minTiltDepth, _maxTiltDepth);
                  }),
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDriftDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    final topRow = _driftDirections.sublist(0, 4);
    final bottomRow = _driftDirections.sublist(4, 8);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Steady linear pan in a fixed direction',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasDriftSpeedChanged ? _resetDriftSpeed : null,
              resetTooltip: 'Reset drift speed',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${_driftFlowSpeed.toStringAsFixed(2)} t/s',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.activeForeground(scheme),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  _buildDirectionArrowIcon(
                    _driftAngle,
                    size: 13,
                    color: AppTheme.activeForeground(scheme),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Speed',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value: _driftFlowSpeed.clamp(_minDriftSpeed, _maxFlowSpeed),
                  min: _minDriftSpeed,
                  max: _maxFlowSpeed,
                  divisions: 19,
                  semanticFormatterCallback: (v) =>
                      '${v.toStringAsFixed(2)} tiles per second',
                  onChanged: (v) {
                    _updateState(() {
                      _clearStatus();
                      _driftFlowSpeed = ((v / 0.05).round() * 0.05)
                          .clamp(_minDriftSpeed, _maxFlowSpeed);
                    });
                    _bumpMotionHudVisibility();
                  },
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // 2x4 comfortable touch-target compass grid (40dp tall × ~75dp wide)
        Row(
          children: [
            for (var i = 0; i < topRow.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: _buildCompassButton(topRow[i])),
            ],
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < bottomRow.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: _buildCompassButton(bottomRow[i])),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildGravityDetailBody() {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Phone tilt steers drift direction & speed',
                style: AppTheme.cardSubtitleStyle(scheme),
              ),
            ),
            const SizedBox(width: 8),
            _buildValuePill(
              onReset: _hasGravitySpeedChanged ? _resetGravitySpeed : null,
              resetTooltip: 'Reset max flow speed',
              child: Text(
                '${_gravityFlowSpeed.toStringAsFixed(2)} t/s max',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.activeForeground(scheme),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                'Flow',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: _compactSliderTheme(context),
                child: Slider(
                  value:
                      _gravityFlowSpeed.clamp(_minGravitySpeed, _maxFlowSpeed),
                  min: _minGravitySpeed,
                  max: _maxFlowSpeed,
                  divisions: 18,
                  semanticFormatterCallback: (v) =>
                      '${v.toStringAsFixed(2)} tiles per second maximum',
                  onChanged: (v) => _updateState(() {
                    _clearStatus();
                    _gravityFlowSpeed = ((v / 0.05).round() * 0.05)
                        .clamp(_minGravitySpeed, _maxFlowSpeed);
                  }),
                  onChangeEnd: (_) => HapticFeedback.selectionClick(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Single shared Home-screen swipe shift card decoupled from movement modes.
  Widget _buildSharedSwipeShiftCard() {
    final scheme = Theme.of(context).colorScheme;
    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Home-screen swipe shift',
                  style: AppTheme.cardTitleStyle(scheme),
                ),
                const SizedBox(height: 2),
                Text(
                  'Pan horizontally as you swipe launcher pages',
                  style: AppTheme.cardSubtitleStyle(scheme),
                ),
              ],
            ),
          ),
          Switch(
            value: _swipeShiftEnabled,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              _updateState(() {
                _clearStatus();
                _userTouchedSwipeShift = true;
                _swipeShiftEnabled = v;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTileAnimationCard() {
    final scheme = Theme.of(context).colorScheme;
    final totalFrames = _sourceFrames.length;
    final frameIdx = _clampedFrozenFrameIndex;

    return _buildSettingCard(
      padding: const EdgeInsets.fromLTRB(13, 8, 13, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tile animation',
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'GIF playback · turn off to freeze on a frame',
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _tileAnimationEnabled,
                onChanged: _setTileAnimationEnabled,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_tileAnimationEnabled)
            Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text(
                    'Speed',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: _compactSliderTheme(context, showTicks: true),
                    child: Slider(
                      value: _speed.clamp(_minSpeed, _maxSpeed),
                      min: _minSpeed,
                      max: _maxSpeed,
                      divisions: _speedDivisions,
                      semanticFormatterCallback: (v) =>
                          '${_formatSpeed(v)} speed',
                      onChanged: _onSpeedChanged,
                      onChangeEnd: (_) => HapticFeedback.selectionClick(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildValuePill(
                  onReset: _hasSpeedChanged ? _resetSpeed : null,
                  resetTooltip: 'Reset playback speed',
                  child: Text(
                    _formatSpeed(_speed),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.activeForeground(scheme),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Frozen frame',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    _buildValuePill(
                      child: Text(
                        'Frame ${frameIdx + 1} / $totalFrames',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.activeForeground(scheme),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                _buildFrameScrubberRow(),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildStaticFrozenFrameCard() {
    final scheme = Theme.of(context).colorScheme;
    final totalFrames = _sourceFrames.length;
    final frameIdx = _clampedFrozenFrameIndex;

    return _buildSettingCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Frozen frame',
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pick the exact GIF frame to render as PNG',
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildValuePill(
                child: Text(
                  'Frame ${frameIdx + 1} / $totalFrames',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.activeForeground(scheme),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _buildFrameScrubberRow(),
        ],
      ),
    );
  }

  Widget _buildFrameScrubberRow() {
    final maxIdx = math.max(1, _sourceFrames.length - 1);
    final frameIdx = _clampedFrozenFrameIndex;
    return Row(
      children: [
        _buildFrameStepperButton(
          icon: Icons.chevron_left_rounded,
          tooltip: 'Previous frame',
          onTap: frameIdx > 0 ? () => _stepFrozenFrame(-1) : null,
        ),
        Expanded(
          child: SliderTheme(
            data: _compactSliderTheme(context),
            child: Slider(
              value: frameIdx.toDouble().clamp(0.0, maxIdx.toDouble()),
              min: 0.0,
              max: maxIdx.toDouble(),
              divisions: maxIdx,
              semanticFormatterCallback: (v) =>
                  'Frame ${v.round() + 1} of ${_sourceFrames.length}',
              onChanged: (v) => _setFrozenFrameIndex(v.round()),
              onChangeEnd: (_) => HapticFeedback.selectionClick(),
            ),
          ),
        ),
        _buildFrameStepperButton(
          icon: Icons.chevron_right_rounded,
          tooltip: 'Next frame',
          onTap: frameIdx < _sourceFrames.length - 1
              ? () => _stepFrozenFrame(1)
              : null,
        ),
      ],
    );
  }

  Widget _buildFrameStepperButton({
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
                borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(
                icon,
                size: 20,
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

  Widget _buildStaticModeInfoBanner() {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.tertiary;
    final bodyCopy = _liveWallpaperActive
        ? 'Live motion and sensors are off. Applying replaces your current live wallpaper with a zero-battery PNG.'
        : 'Live motion and sensors are off. Renders a zero-battery static PNG.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: accent),
          const SizedBox(width: 9),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
                children: [
                  TextSpan(
                    text: 'Static mode active. ',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                  TextSpan(text: bodyCopy),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompassButton(
    ({int angle, String shortLabel, String label}) direction,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final active = _driftAngle == direction.angle;

    return Tooltip(
      message: '${direction.label} (${direction.shortLabel})',
      child: Material(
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
            if (_driftAngle == direction.angle) return;
            HapticFeedback.selectionClick();
            _updateState(() {
              _clearStatus();
              _driftAngle = direction.angle;
            });
            _bumpMotionHudVisibility();
          },
          child: SizedBox(
            height: 40,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildDirectionArrowIcon(
                  direction.angle,
                  size: 18,
                  color: active
                      ? AppTheme.activeForeground(scheme)
                      : scheme.onSurface,
                ),
                const SizedBox(width: 4),
                Text(
                  direction.shortLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active
                        ? AppTheme.activeForeground(scheme)
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

}
