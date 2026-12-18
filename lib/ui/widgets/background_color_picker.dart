import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class BackgroundColorPicker extends StatelessWidget {
  final Color? value;
  final ValueChanged<Color?> onChanged;

  /// Optional palette colors auto-extracted from the tile image.
  final List<Color> suggestedColors;

  /// When true, prepends a "None" swatch (used for optional foreground tint).
  final bool allowNone;

  /// Title displayed in the custom color picker dialog.
  final String dialogTitle;

  const BackgroundColorPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.suggestedColors = const [],
    this.allowNone = false,
    this.dialogTitle = 'Background color',
  });

  /// Neutral presets that cover most pattern tiles.
  static const List<Color> _presets = <Color>[
    Color(0xFFFFFFFF),
    Color(0xFFF2F2F2),
    Color(0xFFCDCDCD),
    Color(0xFF4A4A4A),
    Color(0xFF222222),
    Color(0xFF000000),
  ];

  @override
  Widget build(BuildContext context) {
    final activeArgb = value?.toARGB32();
    final allQuick = <Color>[
      ..._presets,
      for (final c in suggestedColors)
        if (!_presets.any((p) => p.toARGB32() == c.toARGB32())) c,
    ];
    final matchesQuick =
        activeArgb == null || allQuick.any((c) => c.toARGB32() == activeArgb);

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (allowNone)
          _NoneSwatch(
            selected: value == null,
            onTap: () => onChanged(null),
          ),
        for (final color in allQuick)
          _Swatch(
            color: color,
            selected: activeArgb != null && color.toARGB32() == activeArgb,
            onTap: () => onChanged(color),
          ),
        _Swatch(
          color: matchesQuick ? const Color(0xFF7A7A7A) : value!,
          selected: !matchesQuick,
          onTap: () async {
            final picked = await showDialog<Color>(
              context: context,
              builder: (_) => _HsvPickerDialog(
                initial: value ?? const Color(0xFFFFFFFF),
                title: dialogTitle,
              ),
            );
            if (picked != null) onChanged(picked);
          },
          isCustom: true,
        ),
      ],
    );
  }
}

class _NoneSwatch extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;

  const _NoneSwatch({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkResponse(
      onTap: onTap,
      radius: 22,
      child: Tooltip(
        message: 'Original colors',
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2.5 : 1,
            ),
          ),
          child: Icon(
            Icons.block,
            size: 16,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  final bool isCustom;

  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
    this.isCustom = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderColor = selected ? scheme.primary : scheme.outlineVariant;
    final iconColor =
        color.computeLuminance() > 0.5 ? Colors.black : Colors.white;

    return InkResponse(
      onTap: onTap,
      radius: 22,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: borderColor,
            width: selected ? 2.5 : 1,
          ),
        ),
        child: isCustom
            ? Icon(Icons.palette_outlined, size: 15, color: iconColor)
            : (selected ? Icon(Icons.check, size: 16, color: iconColor) : null),
      ),
    );
  }
}

class _HsvPickerDialog extends StatefulWidget {
  final Color initial;
  final String title;

  const _HsvPickerDialog({
    required this.initial,
    required this.title,
  });

  @override
  State<_HsvPickerDialog> createState() => _HsvPickerDialogState();
}

class _HsvPickerDialogState extends State<_HsvPickerDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final TextEditingController _hexController =
      TextEditingController(text: _toHex(widget.initial));

  static String _toHex(Color c) {
    final rgb = c.toARGB32() & 0xFFFFFF;
    return rgb.toRadixString(16).toUpperCase().padLeft(6, '0');
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _updateFromHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      final hex = _toHex(next.toColor());
      if (_hexController.text.toUpperCase() != hex) {
        _hexController.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
    });
  }

  void _onHexChanged(String raw) {
    final clean = raw.replaceAll('#', '').trim();
    if (clean.length != 6) return;
    final parsed = int.tryParse(clean, radix: 16);
    if (parsed == null) return;
    setState(() {
      _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
    });
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsv.toColor();
    final textStyle = Theme.of(context).textTheme.labelSmall;

    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hexController,
              decoration: const InputDecoration(
                prefixText: '#',
                labelText: 'Hex color',
                hintText: 'RRGGBB',
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F]')),
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: _onHexChanged,
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Hue', style: textStyle),
            ),
            Slider(
              value: _hsv.hue,
              max: 360,
              onChanged: (v) => _updateFromHsv(_hsv.withHue(v)),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Saturation', style: textStyle),
            ),
            Slider(
              value: _hsv.saturation,
              onChanged: (v) => _updateFromHsv(_hsv.withSaturation(v)),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Brightness', style: textStyle),
            ),
            Slider(
              value: _hsv.value,
              onChanged: (v) => _updateFromHsv(_hsv.withValue(v)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, color),
          child: const Text('Use color'),
        ),
      ],
    );
  }
}
