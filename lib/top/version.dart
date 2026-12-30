// the app's version, for the settings and the connection page: which build a phone has, told apart by the commit
// (scripts/version_defines.sh gives them to flutter build; pubspec.yaml's version alone is the same between releases)

import 'package:opview/top/l10n.dart';

const _version = String.fromEnvironment('TOPVIEW_VERSION');
const _commit = String.fromEnvironment('TOPVIEW_COMMIT');
const _date = String.fromEnvironment('TOPVIEW_DATE');
const _repo = String.fromEnvironment('TOPVIEW_REPO');

/// where topview is released for everyone
const officialRepo = 'CT921/opview';

/// the repository this build comes from, whose releases are its newer ones: a test build's are its own repository's. Said by the
/// build and by nothing else: not by the device, which could be anyone's
final appRepo = repoOf(_repo);

/// "tto1979/opview", the official one for a build that doesn't say
String repoOf(String repo) => RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$').hasMatch(repo) ? repo : officialRepo;

String get appVersion => describeVersion(_version, _commit, _date);

/// "0.2.1", '' for a build without the script: to tell whether the device's TOP wants a newer one
const appVersionNumber = _version;

/// "0.2.1 (1a2b3c4, 2026-12-24)"
String describeVersion(String version, String commit, String date) {
  if (version.isEmpty) return T.localBuild; // flutter run, or flutter build without the script
  final build = [commit, date].where((s) => s.isNotEmpty).join(', ');
  return build.isEmpty ? version : '$version ($build)';
}
