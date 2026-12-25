import 'package:flutter/material.dart';

import '../you/alarm_page.dart';
import '../you/you_common.dart' show pushYou;

/// Opens the alarm page. Now Playing's menu and Settings open the same page.
Future<void> openAlarm(BuildContext context) => pushYou<void>(context, const AlarmPage());
