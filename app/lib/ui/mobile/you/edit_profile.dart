// ignore_for_file: use_build_context_synchronously
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// The longest display name.
const maxDisplayName = 40;

/// Picks a picture from the gallery and returns the path of a centred square copy,
/// or null when nothing was chosen. Tests replace this with one that returns a test image.
final avatarPickerProvider = Provider<Future<String?> Function()>((ref) => () async {
  final shot = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 90);
  if (shot == null) return null;
  return cropSquareToFile(shot.path);
});

/// Crops the image at [path] to a square centred on it (at most [maxSide] wide) and saves it as a
/// temporary file. The output is a PNG: Flutter's own image encoder has no JPEG and the project has
/// no image package.
Future<String> cropSquareToFile(String path, {int maxSide = 1024}) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  final img = (await codec.getNextFrame()).image;
  final side = math.min(img.width, img.height);
  final src = Rect.fromLTWH((img.width - side) / 2, (img.height - side) / 2, side.toDouble(), side.toDouble());
  final out = math.min(side, maxSide);
  final rec = ui.PictureRecorder();
  Canvas(rec).drawImageRect(img, src, Rect.fromLTWH(0, 0, out.toDouble(), out.toDouble()), Paint()..filterQuality = FilterQuality.high);
  final cropped = await rec.endRecording().toImage(out, out);
  final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  cropped.dispose();
  final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}serene-avatar-${DateTime.now().microsecondsSinceEpoch}.png');
  await file.writeAsBytes(data!.buffer.asUint8List());
  return file.path;
}

/// The Profile picture in the red-to-amber ring, or the initial when there is none.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.initial, this.path, this.size = 200 / 2.7});
  final String initial;
  final String? path;
  final double size;
  @override
  Widget build(BuildContext context) {
    final p = path;
    if (p == null) return AvatarRing(initial: initial, size: size);
    return Container(
      key: const Key('profilePicture'),
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.04),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(colors: [SereneColors.bloom, SereneColors.amber, SereneColors.bloom], transform: GradientRotation(-math.pi / 2)),
      ),
      child: ClipOval(
        child: Image.file(File(p), fit: BoxFit.cover, errorBuilder: (_, _, _) => AvatarRing(initial: initial, size: size)),
      ),
    );
  }
}

/// The first letter of [name] in capitals, or S.
String profileInitial(String? name) => (name == null || name.isEmpty) ? 'S' : name.substring(0, 1).toUpperCase();

/// Opens Edit profile.
Future<void> showEditProfile(BuildContext context) =>
    showSereneSheet<void>(context, builder: (_) => const EditProfileDialog());

/// Edit profile: tap the picture to choose one, a display name field, Save and Cancel.
class EditProfileDialog extends ConsumerStatefulWidget {
  const EditProfileDialog({super.key});
  @override
  ConsumerState<EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends ConsumerState<EditProfileDialog> {
  final _name = TextEditingController();
  String? _picked;
  bool _removed = false;
  bool _busy = false;
  bool _loaded = false;
  String? _currentPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await ref.read(profileProvider.future);
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _currentPath = p.avatarPath;
      if (_name.text.isEmpty) _name.text = p.displayName ?? '';
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? get _shown => _removed ? null : (_picked ?? _currentPath);

  Future<void> _pick() async {
    try {
      final path = await ref.read(avatarPickerProvider)();
      if (path != null && mounted) {
        setState(() {
          _picked = path;
          _removed = false;
        });
      }
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't use that picture.");
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    final all = providersOf(context);
    final b = ref.read(youBackendProvider);
    final name = _name.text.trim();
    var avatarFailed = false;
    final ok = await guarded(context, () async {
      await b.setDisplayName(name: name.isEmpty ? null : name);
      if (_removed) {
        await b.clearAvatar();
      } else if (_picked != null) {
        try {
          await b.setAvatar(imagePath: _picked);
        } catch (_) {
          avatarFailed = true; // the old picture stays; guarded shows the core's friendly message
          rethrow;
        }
      }
    });
    all.invalidate(profileProvider);
    if (!mounted) return;
    if (ok) {
      nav.pop();
    } else {
      setState(() {
        _busy = false;
        if (avatarFailed) _picked = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SereneDialogScaffold(
        title: 'Edit profile',
        scrollable: true,
        actions: [
          SereneDialogAction('Save', _loaded && !_busy ? _save : null),
          SereneDialogAction('Cancel', () => Navigator.of(context).maybePop(), kind: SereneDialogActionKind.secondary),
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: GestureDetector(
              key: const Key('pickPicture'),
              behavior: HitTestBehavior.opaque,
              onTap: _pick,
              child: ProfileAvatar(initial: profileInitial(_name.text.trim()), path: _shown, size: dp(360)),
            ),
          ),
          SizedBox(height: dp(16)),
          Center(
            child: _shown == null
                ? Text('$tapWordFirst the circle to choose a picture', style: SereneType.meta)
                : SereneTextButton(
                    'Remove picture',
                    key: const Key('removePicture'),
                    strong: false,
                    onPressed: () => setState(() {
                      _picked = null;
                      _removed = true;
                    }),
                  ),
          ),
          SizedBox(height: dp(24)),
          Container(
            padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.gutter)),
            height: SereneFit.realDp(context, SereneSizes.searchField),
            decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
            alignment: Alignment.centerLeft,
            child: TextField(
              key: const Key('displayNameField'),
              controller: _name,
              onChanged: (_) => setState(() {}),
              inputFormatters: [LengthLimitingTextInputFormatter(maxDisplayName)],
              textCapitalization: TextCapitalization.words,
              style: SereneType.field,
              cursorColor: SereneColors.amber,
              decoration: InputDecoration(border: InputBorder.none, isCollapsed: true, hintText: 'Display name', hintStyle: SereneType.field.copyWith(color: SereneColors.ink3)),
            ),
          ),
        ]),
      ),
    );
  }
}
