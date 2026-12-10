import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/design.dart';
import 'smart_downloads_data.dart';

/// The size picker: a scroll wheel and a typed field, both for the same size in GB (one decimal allowed).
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
  late final List<int> _steps;

  /// The size now chosen, in MB; null while the typed text is not a usable size.
  /// It starts as the exact current limit, so Save without a change keeps it as it was.
  int? _mb;
  bool _syncing = false;
  bool _animating = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    _mb = widget.currentMb;
    _steps = wheelStepsMb([widget.currentMb, widget.recommendedMb]);
    _text = TextEditingController(text: gbText(widget.currentMb));
    _wheel = FixedExtentScrollController(initialItem: nearestStepIndex(_steps, widget.currentMb));
  }

  @override
  void dispose() {
    _text.dispose();
    _wheel.dispose();
    super.dispose();
  }

  Future<void> _moveWheelTo(int mb) async {
    if (!_wheel.hasClients) return;
    final i = nearestStepIndex(_steps, mb);
    if (_wheel.selectedItem == i) return;
    _animating = true;
    try {
      await _wheel.animateToItem(i, duration: SereneMotion.short, curve: SereneMotion.enter);
    } finally {
      _animating = false;
    }
  }

  void _setMb(int mb) {
    _syncing = true;
    _text.text = gbText(mb);
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
    _syncing = false;
    setState(() {
      _mb = mb;
      _hint = null;
    });
  }

  void _typed(String s) {
    if (_syncing) return;
    final mb = parseSizeMb(s);
    setState(() {
      _mb = mb;
      _hint = mb == null && s.trim().isNotEmpty ? sizeHint(s) : null;
    });
    if (mb != null) _moveWheelTo(mb);
  }

  void _save() {
    final mb = _mb;
    if (mb == null) {
      setState(() => _hint = sizeHint(_text.text));
      return;
    }
    Navigator.of(context).pop(mb);
  }

  void _useRecommended() {
    final mb = widget.recommendedMb;
    if (mb == null) return;
    _setMb(mb);
    _moveWheelTo(mb);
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
          // Five wheel items of 48 real dp each (a thumb-sized step, readable text).
          height: SereneFit.realDp(context, SereneSizes.iconButton) * 5,
          child: Stack(alignment: Alignment.center, children: [
            Container(
              height: SereneFit.realDp(context, SereneSizes.iconButton),
              decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
            ),
            Semantics(
              label: 'Size in GB',
              child: ListWheelScrollView.useDelegate(
                key: const Key('sizeWheel'),
                controller: _wheel,
                itemExtent: SereneFit.realDp(context, SereneSizes.iconButton),
                diameterRatio: 2.2,
                perspective: 0.003,
                physics: const FixedExtentScrollPhysics(),
                onSelectedItemChanged: (i) {
                  // Only a hand scroll sets the size. A typed size between two steps stays as typed.
                  if (_animating || !_wheel.hasClients) return;
                  final now = _mb;
                  if (now != null && nearestStepIndex(_steps, now) == i) return;
                  _setMb(_steps[i]);
                },
                childDelegate: ListWheelChildListDelegate(children: [
                  for (final m in _steps) Center(child: Text('${gbText(m)} GB', style: SereneType.title)),
                ]),
              ),
            ),
          ]),
        ),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        Container(
          padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.gutter)),
          height: SereneFit.realDp(context, SereneSizes.searchField),
          decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const Key('sizeField'),
                controller: _text,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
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
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        Text(_hint ?? 'From $minSizeGb to $maxSizeGb GB. One decimal is fine, such as 3.2.', key: const Key('sizeHint'), textAlign: TextAlign.center, style: SereneType.meta),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside / 2)),
        if (recMb != null) Center(child: SereneTextButton('Use recommended (${sizeText(recMb)})', onPressed: _useRecommended)),
      ]),
    );
  }
}
