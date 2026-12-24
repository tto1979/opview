// the stop-and-go reminders as a test says, whatever the time

import 'package:opview/top/onroad/stop_go.dart';

class FixedStopGo extends StopGo {
  final Reminder? told;
  final double? seconds;

  FixedStopGo({this.told, this.seconds});

  @override
  Reminder? showing(double now) => told;

  @override
  double? standing(double now) => seconds;
}
