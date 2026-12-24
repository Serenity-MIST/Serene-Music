/// The ways into Ask Serene, for Home, Search and Now Playing.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import '../browse/nav.dart' show pushBrowse;
import 'ask_page.dart';

class AskSereneEntry extends StatelessWidget {
  const AskSereneEntry({super.key});
  @override
  Widget build(BuildContext context) =>
      SereneChip(key: const Key('askSerene'), label: 'Ask Serene', icon: SereneIcons.sparkles, onTap: () => pushBrowse(context, const AskPage()));
}
