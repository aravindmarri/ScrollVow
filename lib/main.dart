import 'package:material_ui/material_ui.dart';

import 'app/bootstrap.dart';

// ScrollVow's Flutter layer is the user interface and nothing more.
//
// Blocking is done by iOS, driven by native Swift code and app extensions that
// run whether or not this Dart program is alive. Nothing here schedules a
// timer, starts a background task or keeps the engine running in order to
// enforce anything - and nothing here could lift a shield if it tried, because
// the bridge to the native engine offers no call that does so.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BootstrapApp());
}
