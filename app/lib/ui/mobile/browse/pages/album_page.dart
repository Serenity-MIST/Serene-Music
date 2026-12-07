/// Album page (concept video album.html): back chevron, 560 cover, title, meta,
/// heart / Play / Shuffle / download, then numbered songs. Builds in on the
/// video's timeline: title words fade in unblurred, meta, actions scale up,
/// rows fade with a 60 ms stagger.
library;

import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/edit/edit_sheet.dart';
import '../actions.dart';
import '../helpers.dart';
import '../providers.dart';
import '../nav.dart';
import '../widgets.dart';
import 'album/album_parts.dart';
import 'artist/artist_parts.dart' show MenuPill;

class AlbumPageView extends ConsumerStatefulWidget {
  const AlbumPageView(this.id, {super.key});
  final String id;
  @override
  ConsumerState<AlbumPageView> createState() => _AlbumPageViewState();
}

class _AlbumPageViewState extends ConsumerState<AlbumPageView> {
  /// Optimistic save state, until the page reloads.
  bool? _saved;

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(albumPageProvider(widget.id));
    return page.ui(
      loading: () => const PageFrame(full: true, child: LoadingSkeleton()),
      error: (_, _) => PageFrame(
        full: true,
        child: ErrorState(
          title: "Couldn't load this album",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: () => ref.invalidate(albumPageProvider(widget.id)),
        ),
      ),
      data: (p) {
        if (p == null) {
          return const PageFrame(
            full: true,
            child: EmptyState(
              title: 'Album not found',
              message: 'It may no longer be available.',
            ),
          );
        }
        final a = p.album;
        final saved = _saved ?? p.saved;
        return PageFrame(
          full: true,
          child: _AlbumBody(
            album: a,
            tracks: p.tracks,
            saved: saved,
            onToggleSaved: () async {
              setState(() => _saved = !saved);
              try {
                await ref.read(browseDataProvider).setAlbumSaved(a.id, !saved);
                ref.invalidate(libraryProvider);
              } catch (_) {
                setState(() => _saved = saved);
                if (context.mounted) showToast(context, "Couldn't update your library.");
              }
            },
          ),
        );
      },
    );
  }
}

/// Timeline seconds from album.html.
const _total = 1.0;

class _AlbumBody extends ConsumerStatefulWidget {
  const _AlbumBody({
    required this.album,
    required this.tracks,
    required this.saved,
    required this.onToggleSaved,
  });
  final Album album;
  final List<Track> tracks;
  final bool saved;
  final VoidCallback onToggleSaved;
  @override
  ConsumerState<_AlbumBody> createState() => _AlbumBodyState();
}

class _AlbumBodyState extends ConsumerState<_AlbumBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_total * 1000).round()),
  );
  bool _started = false;
  bool _menu = false;
  TapGestureRecognizer? _artistTap;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _artistTap?.dispose();
    _c.dispose();
    super.dispose();
  }

  /// Progress 0..1 of a tween that starts at [start] s and lasts [dur] s.
  double _t(double start, double dur, [Curve curve = Curves.linear]) {
    final v = ((_c.value * _total - start) / dur).clamp(0.0, 1.0);
    return curve.transform(v);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.album;
    final tracks = widget.tracks;
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final ctx = PlayContext(
      contextType: ContextType.album,
      contextId: a.id,
      title: a.title,
    );
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    final year = a.releaseDate != null && a.releaseDate!.length >= 4
        ? a.releaseDate!.substring(0, 4)
        : null;
    final count = a.trackCount ?? tracks.length;
    final rest = [_kind(a.albumType), ?year, songsLabel(count)].join(' · ');
    final artistId = a.artists.isEmpty ? null : a.artists.first.artistId;
    _artistTap ??= artistId == null || artistId.isEmpty
        ? null
        : (TapGestureRecognizer()..onTap = () => openArtist(context, artistId));
    final words = a.title.split(' ').where((w) => w.isNotEmpty).toList();

    final list = AnimatedBuilder(
      animation: _c,
      builder: (context, _) => ListView(
        padding: EdgeInsets.only(bottom: dp(40)),
        children: [
          SizedBox(
            height: dp(130),
            child: Stack(
              children: [
                Positioned(
                  right: dp(56 - 20),
                  top: dp(32 - 20),
                  child: Opacity(
                    opacity: _t(0, 0.3),
                    child: Semantics(
                      button: true,
                      label: 'More',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _menu = !_menu),
                        child: Padding(
                          padding: EdgeInsets.all(dp(26)),
                          child: SereneIcon(SereneIcons.moreHorizontal, size: dp(44), color: SereneColors.ink3),
                        ),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: dp(56 - 18),
                      top: dp(32 - 18),
                    ),
                    child: Opacity(
                      opacity: _t(0, 0.3),
                      child: Semantics(
                        button: true,
                        label: 'Back',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.maybePop(context),
                          child: Padding(
                            padding: EdgeInsets.all(dp(18)),
                            child: SereneIcon(
                              SereneIcons.back,
                              size: dp(56),
                              color: SereneColors.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Center(
            child: CoverHero(
              id: a.id,
              child: CoverArt(
                image: imageFor(a.artworkUrl),
                gradient: coverForNamed(a.artworkUrl, a.title, a.id),
                size: dp(560),
                shadow: true,
              ),
            ),
          ),
          SizedBox(height: dp(50)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: dp(20),
              children: [
                for (var i = 0; i < words.length; i++) _word(words[i], i),
              ],
            ),
          ),
          SizedBox(height: dp(4)),
          Opacity(
            opacity: _t(0.2, 0.3),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: a.artistDisplay, recognizer: _artistTap),
                  TextSpan(text: ' · $rest'),
                ],
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: SereneType.meta,
            ),
          ),
          SizedBox(height: dp(31)),
          _actions(ctx, canPlay),
          SizedBox(height: dp(30)),
          if (tracks.isEmpty)
            const EmptyState(
              title: 'No songs yet',
              message: 'This album has no songs we can show.',
            )
          else
            for (var i = 0; i < tracks.length; i++)
              Opacity(
                opacity: _t(
                  0.35 + 0.06 * (i < 14 ? i : 14),
                  0.3,
                  Curves.easeOut,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: SereneSpace.gutter,
                  ),
                  child: AlbumTrackRow(
                    track: tracks[i],
                    number: i + 1,
                    onPlay: () => playCollection(
                      context,
                      ref,
                      tracks: tracks,
                      ctx: ctx,
                      start: tracks[i],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
    return Stack(
      children: [
        NotificationListener<ScrollStartNotification>(
          onNotification: (_) {
            if (_menu) setState(() => _menu = false);
            return false;
          },
          child: list,
        ),
        if (_menu)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(() => _menu = false),
              child: Stack(
                children: [
                  Positioned(
                    right: SereneSpace.gutter,
                    top: dp(132),
                    child: MenuPill(
                      label: 'Edit album info',
                      icon: SereneIcons.edit,
                      onTap: () {
                        setState(() => _menu = false);
                        showEditAlbum(context, ref, a);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// A title word fading in and unblurring (power2.out, 0.16 s, 70 ms apart).
  Widget _word(String w, int i) {
    final t = _t(0.05 + 0.07 * i, 0.16, Curves.easeOutQuad);
    Widget text = Text(
      w,
      style: SereneType.hero.copyWith(fontSize: dp(80), height: 1.21),
    );
    if (t < 1) {
      final s = dp(6) / 2 * (1 - t);
      text = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: s,
          sigmaY: s,
          tileMode: TileMode.decal,
        ),
        child: text,
      );
    }
    return Opacity(opacity: t, child: text);
  }

  Widget _actions(PlayContext ctx, bool canPlay) {
    final a = widget.album;
    final tracks = widget.tracks;
    final t = _t(0.25, 0.6, SereneMotion.expoOut);
    return Opacity(
      opacity: _t(0.25, 0.1).clamp(0.0, 1.0),
      child: Transform.scale(
        scale: 0.85 + 0.15 * t,
        child: SizedBox(
          height: SereneSpace.pillH,
          child: Stack(
            children: [
              Positioned(
                left: dp(105),
                top: dp(7),
                child: AlbumRoundButton(
                  icon: widget.saved
                      ? SereneIcons.heartFilled
                      : SereneIcons.heart,
                  label: widget.saved ? 'Remove from library' : 'Save album',
                  amber: widget.saved,
                  onTap: widget.onToggleSaved,
                ),
              ),
              Positioned(
                left: dp(225),
                child: AlbumPill(
                  label: 'Play',
                  icon: SereneIcons.play,
                  iconSize: 44,
                  width: 290,
                  primary: true,
                  onTap: canPlay
                      ? () => playCollection(
                          context,
                          ref,
                          tracks: tracks,
                          ctx: ctx,
                        )
                      : null,
                ),
              ),
              Positioned(
                left: dp(539),
                child: AlbumPill(
                  label: 'Shuffle',
                  icon: SereneIcons.shuffle,
                  width: 320,
                  onTap: canPlay
                      ? () => playCollection(
                          context,
                          ref,
                          tracks: tracks,
                          ctx: ctx,
                          shuffle: true,
                        )
                      : null,
                ),
              ),
              Positioned(
                left: dp(883),
                top: dp(7),
                child: AlbumRoundButton(
                  icon: SereneIcons.download,
                  label: 'Download album',
                  onTap: () => runDownload(
                    context,
                    ref,
                    (m) => ref.read(browseDataProvider).downloadAlbum(a.id, m),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _kind(AlbumType? t) => switch (t) {
    AlbumType.single => 'Single',
    AlbumType.ep => 'EP',
    AlbumType.compilation => 'Compilation',
    _ => 'Album',
  };
}
