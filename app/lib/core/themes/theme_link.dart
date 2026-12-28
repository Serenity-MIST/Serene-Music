/// Where on GitHub a theme is, from whatever link the user pastes.
library;

import 'theme_package.dart';

class ThemeLink {
  const ThemeLink(this.owner, this.repo, {this.ref = 'HEAD', this.folder = ''});
  final String owner, repo, ref;

  /// Inside the repository, without slashes at its ends.
  final String folder;

  static final _name = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$'), _part = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_. -]*$');

  factory ThemeLink.read(String text) {
    const no = ThemeProblem('That is not a GitHub link. It looks like github.com/name/themes.');
    var t = text.trim();
    if (t.isEmpty) throw no;
    if (!t.contains('://')) t = RegExp(r'^(www\.)?(raw\.)?github').hasMatch(t) ? 'https://$t' : 'https://github.com/$t';
    final u = Uri.tryParse(t);
    if (u == null || u.scheme != 'https' && u.scheme != 'http') throw no;
    final p = [for (final s in u.pathSegments) if (s.isNotEmpty) s];
    if (p.length < 2) throw no;
    var repo = p[1];
    if (repo.endsWith('.git')) repo = repo.substring(0, repo.length - 4);
    var ref = 'HEAD', rest = <String>[];
    switch (u.host) {
      case 'github.com' || 'www.github.com':
        if (p.length > 3 && (p[2] == 'tree' || p[2] == 'blob')) (ref, rest) = (p[3], p.sublist(4));
      case 'raw.githubusercontent.com':
        if (p.length < 3) throw no;
        rest = p.sublist(2);
        if (rest.length > 2 && rest[0] == 'refs' && rest[1] == 'heads') rest = rest.sublist(2);
        (ref, rest) = (rest.first, rest.sublist(1));
      default:
        throw no;
    }
    if (rest.isNotEmpty && rest.last.endsWith('.json')) rest.removeLast();
    if (!_name.hasMatch(p[0]) || !_name.hasMatch(repo) || !_name.hasMatch(ref) || rest.any((s) => !_part.hasMatch(s))) throw no;
    return ThemeLink(p[0], repo, ref: ref, folder: rest.join('/'));
  }

  ThemeLink inside(String name) => ThemeLink(owner, repo, ref: ref, folder: folder.isEmpty ? name : '$folder/$name');

  Uri file(String path) => Uri(scheme: 'https', host: 'raw.githubusercontent.com', pathSegments: [owner, repo, ref, if (folder.isNotEmpty) ...folder.split('/'), ...path.split('/')]);

  /// For people to read, and to open in a browser.
  String get page => 'github.com/$owner/$repo${folder.isEmpty && ref == 'HEAD' ? '' : '/tree/$ref${folder.isEmpty ? '' : '/$folder'}'}';

  Map<String, String> toJson() => {'owner': owner, 'repo': repo, 'ref': ref, 'folder': folder};
  static ThemeLink? fromJson(Object? v) {
    if (v case {'owner': final String o, 'repo': final String r, 'ref': final String ref, 'folder': final String f}) {
      if ([o, r, ref].every(_name.hasMatch) && (f.isEmpty || f.split('/').every(_part.hasMatch))) return ThemeLink(o, r, ref: ref, folder: f);
    }
    return null;
  }
}
