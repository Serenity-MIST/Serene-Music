/// Loading and failure for a page section, the Serene way (plan #160, #162, #163):
/// nothing for the first 300 ms, then a skeleton that stays at least 300 ms, then the
/// content fades in. A failed section stays in its place as a calm "Couldn't load ·
/// Try again" pill instead of a full error page.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/design.dart';
import '../../../diagnostics/slow_watch.dart';

/// The data of [value] once it is there, with the 300 / 300 loading rule while it is not.
class SereneAsyncView<T> extends StatefulWidget {
  const SereneAsyncView({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.failedLabel = 'Couldn’t load · Try again',
    this.skeleton,
  });
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final String failedLabel;

  /// Defaults to rows in the shape of a [MediaRow].
  final Widget? skeleton;

  @override
  State<SereneAsyncView<T>> createState() => _SereneAsyncViewState<T>();
}

class _SereneAsyncViewState<T> extends State<SereneAsyncView<T>> {
  T? _last;
  bool _has = false;
  VoidCallback? _arrived; // for the log, while there is nothing to show yet

  @override
  void dispose() {
    _arrived?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    if (v.hasValue) {
      _last = v.requireValue;
      _has = true;
    }
    if (v.hasValue || v.hasError) {
      _arrived?.call();
      _arrived = null;
    } else {
      _arrived ??= SlowWatch.instance.list();
    }
    if (!v.hasValue && v.hasError) {
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(top: dp(28)),
          child: FailedSectionPill(
            label: widget.failedLabel,
            onRetry: widget.onRetry,
          ),
        ),
      );
    }
    return SereneLoading<T>.flag(
      loading: !v.hasValue,
      skeleton: widget.skeleton ?? const _ListSkeleton(),
      builder: (_) =>
          _has ? widget.builder(_last as T) : const SizedBox.shrink(),
    );
  }
}

/// The whole-page skeleton while a page's data loads; a long wait goes in the log.
class PageLoading extends StatefulWidget {
  const PageLoading({super.key});
  @override
  State<PageLoading> createState() => _PageLoadingState();
}

class _PageLoadingState extends State<PageLoading> {
  final _arrived = SlowWatch.instance.list();

  @override
  void dispose() {
    _arrived();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const LoadingSkeleton();
}

/// A section that failed: stays where it was as a quiet pill; tapping tries again.
class FailedSectionPill extends StatelessWidget {
  const FailedSectionPill({
    super.key,
    this.label = 'Couldn’t load · Try again',
    this.onRetry,
  });
  final String label;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final h = SereneFit.realDp(context, SereneSizes.pillButtonSmall);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          button: true,
          label: label.replaceAll('’', "'").replaceAll(' · ', '. '),
          excludeSemantics: true,
          child: PressableSurface(
            onTap: onRetry,
            color: SereneColors.surface,
            height: h,
            padding: EdgeInsets.symmetric(horizontal: dp(36)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SereneIcon(
                  SereneIcons.refresh,
                  size: dp(40),
                  color: SereneColors.ink2,
                ),
                SizedBox(width: dp(16)),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.meta.copyWith(color: SereneColors.ink2),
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

class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();
  @override
  Widget build(BuildContext context) => const SereneSkeleton(
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(
        children: [
          SereneSkeletonRow(),
          SereneSkeletonRow(),
          SereneSkeletonRow(),
          SereneSkeletonRow(),
          SereneSkeletonRow(),
          SereneSkeletonRow(),
        ],
      ),
    ),
  );
}
