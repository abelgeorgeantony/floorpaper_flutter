part of '../tile_preview_screen.dart';

extension _PreviewApplySheet on _TilePreviewScreenState {
  Future<void> _onApplyPressed() async {
    if (!_canAct) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTheme.sheetRadius),
            ),
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Apply & export',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      _buildCloseCircleButton(
                        ctx,
                        onTap: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Live wallpaper section -----------------------------------
                  _buildSheetSectionLabel(ctx, 'Live wallpaper'),
                  const SizedBox(height: 8),
                  if (_liveWallpaperActive)
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.tune,
                      iconColor: scheme.primary,
                      title: 'Open Android live wallpaper picker',
                      subtitle: 'Switch between Home and Home & Lock',
                      showChevron: true,
                      onTap: () => Navigator.pop(ctx, 'live_picker'),
                    )
                  else
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.motion_photos_on_outlined,
                      iconColor: scheme.primary,
                      title: 'Set as live wallpaper',
                      subtitle:
                          'Choose Home or Home & Lock in Android’s picker',
                      showChevron: true,
                      onTap: () => Navigator.pop(ctx, 'live'),
                    ),

                  const SizedBox(height: 16),

                  // Static wallpaper section ---------------------------------
                  _buildSheetSectionLabel(ctx, 'Set as static wallpaper'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.home_outlined,
                          label: 'Home screen',
                          onTap: () => Navigator.pop(ctx, 'static_home'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.lock_outline,
                          label: 'Lock screen',
                          onTap: () => Navigator.pop(ctx, 'static_lock'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStaticTargetCard(
                          ctx,
                          icon: Icons.smartphone_outlined,
                          label: 'Both screens',
                          onTap: () => Navigator.pop(ctx, 'static_both'),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Export section -------------------------------------------
                  _buildSheetSectionLabel(ctx, 'Export'),
                  const SizedBox(height: 8),
                  _buildSheetActionRow(
                    ctx,
                    icon: Icons.save_alt,
                    iconColor: scheme.onSurface,
                    title: 'Save rendered image to Gallery',
                    subtitle: 'Exports PNG to Pictures/Floorpaper',
                    onTap: () => Navigator.pop(ctx, 'gallery'),
                  ),
                  const SizedBox(height: 8),
                  _buildSheetActionRow(
                    ctx,
                    icon: Icons.share_outlined,
                    iconColor: scheme.onSurface,
                    title: 'Share rendered wallpaper',
                    subtitle: 'Send rendered PNG via another app',
                    onTap: () => Navigator.pop(ctx, 'share'),
                  ),

                  if (_resolvedTile?.isCustom == true) ...[
                    const SizedBox(height: 16),
                    _buildSheetSectionLabel(ctx, 'Custom tile'),
                    const SizedBox(height: 8),
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.drive_file_rename_outline,
                      iconColor: scheme.onSurface,
                      title: 'Rename tile',
                      subtitle: _tileName,
                      onTap: () => Navigator.pop(ctx, 'rename'),
                    ),
                  ],

                  if (_hasUnsavedChanges) ...[
                    const SizedBox(height: 16),
                    _buildSheetSectionLabel(ctx, 'Editor'),
                    const SizedBox(height: 8),
                    _buildSheetActionRow(
                      ctx,
                      icon: Icons.restart_alt_rounded,
                      iconColor: scheme.error,
                      title: 'Reset all changes',
                      subtitle: 'Revert every setting back to when opened',
                      onTap: () => Navigator.pop(ctx, 'reset_all'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );

    if (choice == null || !mounted) return;
    switch (choice) {
      case 'live':
        await _applyLiveWallpaper();
      case 'live_picker':
        await _applyLiveWallpaper(forcePicker: true);
      case 'static_home':
        await _applyWallpaper(WallpaperTarget.home);
      case 'static_lock':
        await _applyWallpaper(WallpaperTarget.lock);
      case 'static_both':
        await _applyWallpaper(WallpaperTarget.both);
      case 'gallery':
        await _saveToGallery();
      case 'share':
        await _shareWallpaper();
      case 'rename':
        await _renameCurrentCustomTile();
      case 'reset_all':
        _resetAllChanges();
    }
  }

  Future<void> _renameCurrentCustomTile() async {
    final tile = _resolvedTile;
    if (tile == null || !tile.isCustom) return;
    final controller = TextEditingController(text: tile.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename custom tile'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(hintText: 'Tile name'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.isEmpty || newName == tile.name || !mounted) {
      return;
    }
    final ok = await _downloadManager.renameTile(tile.id, newName);
    if (ok && mounted) {
      _updateState(() => _resolvedTile = tile.copyWith(name: newName));
      _setStatus('Renamed to "$newName".');
    }
  }

  Widget _buildCloseCircleButton(
    BuildContext context, {
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Close',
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
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(Icons.close, size: 18, color: scheme.onSurface),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetSectionLabel(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.7,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildSheetActionRow(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool showChevron = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                ),
                child: Icon(icon, size: 19, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.cardTitleStyle(scheme),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: AppTheme.cardSubtitleStyle(scheme),
                    ),
                  ],
                ),
              ),
              if (showChevron) ...[
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 18, color: scheme.outline),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStaticTargetCard(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: AppTheme.inactiveBorder(scheme),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 13, 6, 11),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: scheme.onSurface),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

}
