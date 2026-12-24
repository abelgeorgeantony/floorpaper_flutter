import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Opens the unified Figma-style vertical color picker bottom sheet over a
/// light translucent scrim so the wallpaper canvas updates live behind it.
///
/// Tapping **Cancel** or dismissing the sheet reverts the preview to
/// [initialColor]. Tapping **Done** commits the active color via [onCommitted].
Future<void> showColorPickerSheet({
  required BuildContext context,
  required String title,
  required Color? initialColor,
  required ValueChanged<Color?> onPreviewChanged,
  required ValueChanged<Color?> onCommitted,
  List<Color> suggestedColors = const [],
  List<Color> recentColors = const [],
  bool allowNone = false,
}) async {
  Color? latestColor = initialColor;

  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: false,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.22),
    builder: (ctx) => _UnifiedColorPickerSheet(
      title: title,
      initialColor: initialColor,
      suggestedColors: suggestedColors,
      recentColors: recentColors,
      allowNone: allowNone,
      onLiveChanged: (next) {
        latestColor = next;
        onPreviewChanged(next);
      },
    ),
  );

  if (confirmed == true) {
    onCommitted(latestColor);
  } else {
    onPreviewChanged(initialColor);
  }
}

enum _ColorInputFormat { hex, rgb }

class _UnifiedColorPickerSheet extends StatefulWidget {
  final String title;
  final Color? initialColor;
  final List<Color> suggestedColors;
  final List<Color> recentColors;
  final bool allowNone;
  final ValueChanged<Color?> onLiveChanged;

  const _UnifiedColorPickerSheet({
    required this.title,
    required this.initialColor,
    required this.suggestedColors,
    required this.recentColors,
    required this.allowNone,
    required this.onLiveChanged,
  });

  @override
  State<_UnifiedColorPickerSheet> createState() =>
      _UnifiedColorPickerSheetState();
}

class _UnifiedColorPickerSheetState extends State<_UnifiedColorPickerSheet> {
  static const List<Color> _neutralPresets = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFFE5E5E5),
    Color(0xFFAEAEAE),
    Color(0xFF5A5A5A),
    Color(0xFF242424),
    Color(0xFF000000),
  ];

  late bool _isNone;
  late HSVColor _hsv;
  _ColorInputFormat _format = _ColorInputFormat.hex;
  bool _hexIncomplete = false;

  late final TextEditingController _hexController;
  late final TextEditingController _rController;
  late final TextEditingController _gController;
  late final TextEditingController _bController;

  @override
  void initState() {
    super.initState();
    _isNone = widget.allowNone && widget.initialColor == null;
    final seed = widget.initialColor ?? const Color(0xFF5B6ABF);
    _hsv = HSVColor.fromColor(seed);

    _hexController = TextEditingController(text: _isNone ? '' : _toHex(seed));
    _rController = TextEditingController(text: _channel255(seed.r).toString());
    _gController = TextEditingController(text: _channel255(seed.g).toString());
    _bController = TextEditingController(text: _channel255(seed.b).toString());
  }

  @override
  void dispose() {
    _hexController.dispose();
    _rController.dispose();
    _gController.dispose();
    _bController.dispose();
    super.dispose();
  }

  static int _channel255(double normalized) =>
      (normalized * 255.0).round().clamp(0, 255);

  static String _toHex(Color c) {
    final rgb = c.toARGB32() & 0xFFFFFF;
    return rgb.toRadixString(16).toUpperCase().padLeft(6, '0');
  }

  Color? get _activeColor => _isNone ? null : _hsv.toColor();

  void _syncTextControllers(Color color, {bool skipHex = false, bool skipRgb = false}) {
    if (!skipHex) {
      final hex = _toHex(color);
      if (_hexController.text.toUpperCase() != hex) {
        _hexController.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
      _hexIncomplete = false;
    }
    if (!skipRgb) {
      final r = _channel255(color.r).toString();
      final g = _channel255(color.g).toString();
      final b = _channel255(color.b).toString();
      if (_rController.text != r) _rController.text = r;
      if (_gController.text != g) _gController.text = g;
      if (_bController.text != b) _bController.text = b;
    }
  }

  void _setHsv(HSVColor next, {bool skipHex = false, bool skipRgb = false}) {
    final color = next.toColor();
    setState(() {
      _isNone = false;
      _hsv = next;
      _syncTextControllers(color, skipHex: skipHex, skipRgb: skipRgb);
    });
    widget.onLiveChanged(color);
  }

  void _selectColor(Color? color) {
    HapticFeedback.selectionClick();
    if (color == null && widget.allowNone) {
      setState(() {
        _isNone = true;
        _hexController.clear();
        _hexIncomplete = false;
      });
      widget.onLiveChanged(null);
      return;
    }
    if (color == null) return;
    _setHsv(HSVColor.fromColor(color));
  }

  void _onHexChanged(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
    if (clean.isEmpty) {
      setState(() => _hexIncomplete = false);
      return;
    }
    if (clean.length < 6) {
      setState(() => _hexIncomplete = true);
      return;
    }
    final parsed = int.tryParse(clean.substring(0, 6), radix: 16);
    if (parsed == null) {
      setState(() => _hexIncomplete = true);
      return;
    }
    final color = Color(0xFF000000 | parsed);
    _setHsv(HSVColor.fromColor(color), skipHex: true);
  }

  void _onRgbChanged() {
    final r = int.tryParse(_rController.text.trim());
    final g = int.tryParse(_gController.text.trim());
    final b = int.tryParse(_bController.text.trim());
    if (r == null || g == null || b == null) return;
    final color = Color.fromARGB(
      255,
      r.clamp(0, 255),
      g.clamp(0, 255),
      b.clamp(0, 255),
    );
    _setHsv(HSVColor.fromColor(color), skipRgb: true);
  }

  void _handleSvPosition(Offset localPos, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final sat = (localPos.dx / size.width).clamp(0.0, 1.0);
    final val = (1.0 - localPos.dy / size.height).clamp(0.0, 1.0);
    _setHsv(_hsv.withSaturation(sat).withValue(val));
  }

  void _handleHuePosition(double dx, double width) {
    if (width <= 0) return;
    final hue = ((dx / width).clamp(0.0, 1.0) * 360.0).clamp(0.0, 359.99);
    if (_isNone) {
      _setHsv(HSVColor.fromAHSV(1.0, hue, 0.75, 0.90));
    } else {
      _setHsv(_hsv.withHue(hue));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final active = _activeColor;
    final isMonochrome =
        !_isNone && (_hsv.saturation < 0.02 || _hsv.value < 0.02);

    // Deduplicate suggested tile colors against neutral presets.
    final uniqueSuggested = <Color>[
      for (final c in widget.suggestedColors)
        if (!_neutralPresets.any((n) => n.toARGB32() == c.toARGB32())) c,
    ];
    final uniqueRecent = <Color>[
      for (final c in widget.recentColors) c,
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainer.withValues(alpha: 0.98),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppTheme.sheetRadius),
          ),
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Drag handle -------------------------------------------------
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),

                // Sheet header: Cancel | Title | Done -------------------------
                Row(
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(64, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    Expanded(
                      child: Text(
                        widget.title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(68, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.controlRadius),
                        ),
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Done'),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // 2D Saturation / Value Canvas --------------------------------
                LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(constraints.maxWidth, 192);
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanDown: (d) =>
                          _handleSvPosition(d.localPosition, size),
                      onPanUpdate: (d) =>
                          _handleSvPosition(d.localPosition, size),
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(AppTheme.controlRadius),
                        child: SizedBox(
                          width: size.width,
                          height: size.height,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: _SvCanvasPainter(hue: _hsv.hue),
                              ),
                              // Subtle border
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.controlRadius,
                                  ),
                                  border: Border.all(
                                    color: scheme.outlineVariant
                                        .withValues(alpha: 0.7),
                                  ),
                                ),
                              ),
                              // Draggable high-contrast circular reticle
                              if (!_isNone)
                                Positioned(
                                  left: (_hsv.saturation * size.width - 13)
                                      .clamp(0.0, size.width - 26),
                                  top: ((1.0 - _hsv.value) * size.height - 13)
                                      .clamp(0.0, size.height - 26),
                                  child: IgnorePointer(
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _hsv.toColor(),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2.5,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black54,
                                            blurRadius: 4,
                                            spreadRadius: 0.5,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),

                const SizedBox(height: 10),

                // Pill-shaped Rainbow Hue Slider ------------------------------
                LayoutBuilder(
                  builder: (context, constraints) {
                    final trackWidth = constraints.maxWidth;
                    const thumbSize = 26.0;
                    final frac = (_hsv.hue / 360.0).clamp(0.0, 1.0);
                    final thumbLeft = (frac * (trackWidth - thumbSize))
                        .clamp(0.0, math.max(0.0, trackWidth - thumbSize))
                        .toDouble();
                    final pureHue =
                        HSVColor.fromAHSV(1.0, _hsv.hue, 1.0, 1.0).toColor();

                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanDown: (d) =>
                          _handleHuePosition(d.localPosition.dx, trackWidth),
                      onPanUpdate: (d) =>
                          _handleHuePosition(d.localPosition.dx, trackWidth),
                      child: SizedBox(
                        height: 44,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(
                              height: 22,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF0000),
                                    Color(0xFFFFFF00),
                                    Color(0xFF00FF00),
                                    Color(0xFF00FFFF),
                                    Color(0xFF0000FF),
                                    Color(0xFFFF00FF),
                                    Color(0xFFFF0000),
                                  ],
                                ),
                                border: Border.all(
                                  color: scheme.outlineVariant
                                      .withValues(alpha: 0.65),
                                ),
                              ),
                            ),
                            Positioned(
                              left: thumbLeft,
                              child: IgnorePointer(
                                child: Container(
                                  width: thumbSize,
                                  height: thumbSize,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: pureHue,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 2.5,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Colors.black45,
                                        blurRadius: 4,
                                        spreadRadius: 0.5,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

                if (isMonochrome)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Pure monochrome — drag inside the square above to add color.',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 6),

                // Single-Row Color Input Bar ----------------------------------
                Row(
                  children: [
                    // Format selector (HEX / RGB)
                    SizedBox(
                      height: 44,
                      child: PopupMenuButton<_ColorInputFormat>(
                        initialValue: _format,
                        tooltip: 'Color format',
                        onSelected: (next) {
                          if (_format == next) return;
                          HapticFeedback.selectionClick();
                          setState(() {
                            _format = next;
                            if (active != null) {
                              _syncTextControllers(active);
                            }
                          });
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: _ColorInputFormat.hex,
                            child: Text('HEX'),
                          ),
                          PopupMenuItem(
                            value: _ColorInputFormat.rgb,
                            child: Text('RGB'),
                          ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(
                              AppTheme.controlRadius,
                            ),
                            border: Border.all(color: scheme.outlineVariant),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _format == _ColorInputFormat.hex
                                    ? 'HEX'
                                    : 'RGB',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.arrow_drop_down,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Active color preview dot
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: active ?? scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(
                          AppTheme.pillRadius,
                        ),
                        border: Border.all(
                          color: scheme.onSurface.withValues(alpha: 0.28),
                          width: 1.5,
                        ),
                      ),
                      child: active == null
                          ? Icon(
                              Icons.block,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            )
                          : null,
                    ),
                    const SizedBox(width: 8),
                    // Input field(s)
                    Expanded(
                      child: _format == _ColorInputFormat.hex
                          ? _buildHexInputField(scheme)
                          : _buildRgbInputRow(scheme),
                    ),
                  ],
                ),

                if (_format == _ColorInputFormat.hex && _hexIncomplete)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, left: 4),
                    child: Text(
                      'Enter 6 hex characters (e.g. FF5500)',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.error,
                      ),
                    ),
                  ),

                const SizedBox(height: 14),
                Divider(color: scheme.outlineVariant.withValues(alpha: 0.6)),
                const SizedBox(height: 10),

                // Swatch Grid Section -----------------------------------------
                if (widget.allowNone || uniqueSuggested.isNotEmpty) ...[
                  _buildSwatchSectionLabel(
                    scheme,
                    uniqueSuggested.isNotEmpty ? 'Tile palette' : 'Mode',
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.allowNone)
                        _SquareNoneSwatch(
                          selected: _isNone,
                          onTap: () => _selectColor(null),
                        ),
                      for (final c in uniqueSuggested)
                        _SquareColorSwatch(
                          color: c,
                          selected:
                              active != null && active.toARGB32() == c.toARGB32(),
                          onTap: () => _selectColor(c),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],

                _buildSwatchSectionLabel(scheme, 'Neutrals'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in _neutralPresets)
                      _SquareColorSwatch(
                        color: c,
                        selected:
                            active != null && active.toARGB32() == c.toARGB32(),
                        onTap: () => _selectColor(c),
                      ),
                  ],
                ),

                if (uniqueRecent.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildSwatchSectionLabel(scheme, 'Recent'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in uniqueRecent)
                        _SquareColorSwatch(
                          color: c,
                          selected: active != null &&
                              active.toARGB32() == c.toARGB32(),
                          onTap: () => _selectColor(c),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwatchSectionLabel(ColorScheme scheme, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.7,
        color: scheme.onSurfaceVariant,
      ),
    );
  }

  Widget _buildHexInputField(ColorScheme scheme) {
    return SizedBox(
      height: 44,
      child: TextField(
        controller: _hexController,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.done,
        onTapOutside: (_) => FocusScope.of(context).unfocus(),
        onSubmitted: (_) => FocusScope.of(context).unfocus(),
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          prefixText: '# ',
          prefixStyle: TextStyle(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
          hintText: _isNone ? 'Original' : 'RRGGBB',
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.controlRadius),
            borderSide: BorderSide(
              color: _hexIncomplete ? scheme.error : scheme.outlineVariant,
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.controlRadius),
            borderSide: BorderSide(
              color: _hexIncomplete ? scheme.error : scheme.primary,
              width: 1.5,
            ),
          ),
        ),
        inputFormatters: const [_HexColorInputFormatter()],
        onChanged: _onHexChanged,
      ),
    );
  }

  Widget _buildRgbInputRow(ColorScheme scheme) {
    Widget channelField(String label, TextEditingController controller) {
      return Expanded(
        child: SizedBox(
          height: 44,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            onSubmitted: (_) => FocusScope.of(context).unfocus(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            decoration: InputDecoration(
              prefixText: '$label ',
              prefixStyle: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.controlRadius),
                borderSide: BorderSide(color: scheme.primary, width: 1.5),
              ),
            ),
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            onChanged: (_) => _onRgbChanged(),
          ),
        ),
      );
    }

    return Row(
      children: [
        channelField('R', _rController),
        const SizedBox(width: 6),
        channelField('G', _gController),
        const SizedBox(width: 6),
        channelField('B', _bController),
      ],
    );
  }
}

/// Strips leading `#` and non-hex characters gracefully (including pasted
/// `#FF5500` strings), uppercases, and limits to 6 hex digits.
class _HexColorInputFormatter extends TextInputFormatter {
  const _HexColorInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cleaned = newValue.text
        .replaceAll(RegExp(r'[^0-9a-fA-F]'), '')
        .toUpperCase();
    final truncated = cleaned.length > 6 ? cleaned.substring(0, 6) : cleaned;
    return TextEditingValue(
      text: truncated,
      selection: TextSelection.collapsed(offset: truncated.length),
    );
  }
}

class _SvCanvasPainter extends CustomPainter {
  final double hue;

  const _SvCanvasPainter({required this.hue});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final pureHue = HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor();

    canvas.drawRect(rect, Paint()..color = pureHue);

    final whiteGrad = const LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [Colors.white, Color(0x00FFFFFF)],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = whiteGrad);

    final blackGrad = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0x00000000), Colors.black],
    ).createShader(rect);
    canvas.drawRect(rect, Paint()..shader = blackGrad);
  }

  @override
  bool shouldRepaint(_SvCanvasPainter old) => old.hue != hue;
}

class _SquareNoneSwatch extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;

  const _SquareNoneSwatch({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Original colors (no tint)',
      child: Material(
        color: selected
            ? AppTheme.activeFill(scheme)
            : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.controlRadius),
          side: selected
              ? AppTheme.activeBorder(scheme)
              : AppTheme.inactiveBorder(scheme),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: CustomPaint(
              painter: _DiagonalSlashPainter(
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DiagonalSlashPainter extends CustomPainter {
  final Color color;
  const _DiagonalSlashPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(11, size.height - 11),
      Offset(size.width - 11, 11),
      p,
    );
  }

  @override
  bool shouldRepaint(_DiagonalSlashPainter old) => old.color != color;
}

class _SquareColorSwatch extends StatelessWidget {
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _SquareColorSwatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final checkColor =
        color.computeLuminance() > 0.5 ? Colors.black : Colors.white;

    return Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.controlRadius),
        side: BorderSide(
          color: selected
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.22),
          width: selected ? 2.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: selected
              ? Icon(Icons.check, size: 20, color: checkColor)
              : null,
        ),
      ),
    );
  }
}
