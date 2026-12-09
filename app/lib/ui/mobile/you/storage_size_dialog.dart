import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/design.dart';
import 'smart_downloads_data.dart';

/// The size picker: a scroll wheel and a typed field, both for the same number of GB.
/// Returns the chosen size in MB, or null when cancelled.
Future<int?> showStorageSizeDialog(BuildContext context, {required int currentMb, int? recommendedMb}) =>
    showSereneDialog<int>(
      context,
      semanticLabel: 'Storage size',
      builder: (_) => StorageSizeDialog(currentMb: currentMb, recommendedMb: recommendedMb),
    );

class StorageSizeDialog extends StatefulWidget {
  const StorageSizeDialog({super.key, required this.currentMb, this.recommendedMb});
  final int currentMb;

  /// Null hides "Use recommended".
  final int? recommendedMb;
  @override
  State<StorageSizeDialog> createState() => _StorageSizeDialogState();
}

class _StorageSizeDialogState extends State<StorageSizeDialog> {
  late final TextEditingController _text;
  late final FixedExtentScrollController _wheel;
  bool _syncing = false;
  String? _hint;

  static int _gbOf(int mb) => (mb / 1000).round().clamp(minSizeGb, maxSizeGb);

  @override
  void initState() {
    super.initState();
    final gb = _gbOf(widget.currentMb);
    _text = TextEditingController(text: '$gb');
    _wheel = FixedExtentScrollController(initialItem: nearestWheelIndex(gb));
  }

  @override
  void dispose() {
    _text.dispose();
    _wheel.dispose();
    super.dispose();
  }

  void _setGb(int gb) {
    _syncing = true;
    _text.text = '$gb';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    _syncing = false;
    setState(() => _hint = null);
  }

  void _typed(String s) {
    if (_syncing) return;
    final gb = parseSizeGb(s);
    setState(() => _hint = gb == null && s.trim().isNotEmpty ? sizeHint(s) : null);
    if (gb != null) {
      final i = nearestWheelIndex(gb);
      if (_wheel.hasClients && _wheel.selectedItem != i) _wheel.animateToItem(i, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
  }

  void _save() {
    final gb = parseSizeGb(_text.text);
    if (gb == null) {
      setState(() => _hint = sizeHint(_text.text));
      return;
    }
    Navigator.of(context).pop(gb * 1000);
  }

  void _useRecommended() {
    final mb = widget.recommendedMb;
    if (mb == null) return;
    final gb = _gbOf(mb);
    _setGb(gb);
    if (_wheel.hasClients) _wheel.animateToItem(nearestWheelIndex(gb), duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final recMb = widget.recommendedMb;
    return SereneDialogScaffold(
      title: 'Storage',
      subtitle: 'How much space smart downloads and recently played songs may use.',
      scrollable: true,
      actions: [
        SereneDialogAction('Save', _save),
        SereneDialogAction('Cancel', () => Navigator.of(context).maybePop(), kind: SereneDialogActionKind.secondary),
      ],
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: dp(330),
          child: Stack(alignment: Alignment.center, children: [
            Container(
              height: dp(110),
              decoration: BoxDecoration(color: SereneColors.fill, borderRadius: BorderRadius.circular(dp(36))),
            ),
            Semantics(
              label: 'Size in GB',
              child: ListWheelScrollView.useDelegate(
                key: const Key('sizeWheel'),
                controller: _wheel,
                itemExtent: dp(110),
                diameterRatio: 2.2,
                perspective: 0.003,
                physics: const FixedExtentScrollPhysics(),
                onSelectedItemChanged: (i) {
                  if (_wheel.hasClients && _text.text != '${wheelStepsGb[i]}') {
                    // A typed size between two steps stays as typed until the wheel is moved by hand.
                    if (parseSizeGb(_text.text) != null && nearestWheelIndex(parseSizeGb(_text.text)!) == i) return;
                    _setGb(wheelStepsGb[i]);
                  }
                },
                childDelegate: ListWheelChildListDelegate(children: [
                  for (final g in wheelStepsGb) Center(child: Text('$g GB', style: SereneType.title)),
                ]),
              ),
            ),
          ]),
        ),
        SizedBox(height: dp(24)),
        Container(
          padding: EdgeInsets.symmetric(horizontal: dp(44)),
          height: SereneFit.realDp(context, SereneSizes.searchField),
          decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const Key('sizeField'),
                controller: _text,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: _typed,
                onSubmitted: (_) => _save(),
                style: SereneType.field,
                cursorColor: SereneColors.amber,
                decoration: InputDecoration(border: InputBorder.none, isCollapsed: true, hintText: 'Type a size', hintStyle: SereneType.field.copyWith(color: SereneColors.ink3)),
              ),
            ),
            Text('GB', style: SereneType.field.copyWith(color: SereneColors.ink2)),
          ]),
        ),
        SizedBox(height: dp(14)),
        Text(_hint ?? 'Whole GB, from $minSizeGb to $maxSizeGb.', key: const Key('sizeHint'), textAlign: TextAlign.center, style: SereneType.meta),
        SizedBox(height: dp(8)),
        if (recMb != null) Center(child: SereneTextButton('Use recommended (${sizeText(recMb)})', onPressed: _useRecommended)),
      ]),
    );
  }
}
