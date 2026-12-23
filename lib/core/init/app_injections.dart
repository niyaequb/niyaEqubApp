import 'package:niya_equb/core/init/app_shared_prefs.dart';
import 'package:niya_equb/core/init/injections.dart';

/// Safe to call more than once.
///
/// Start-up can run twice in one process: after a crash the safe-mode screen's
/// "Continue to the app" runs _startApp() again, and get_it refuses a second
/// registration of the same type ("Type AppSharedPrefs is already registered
/// inside GetIt") — which crashed the app again on every Continue.
void initAppInjections() {
  sl.allowReassignment = true;
  if (sl.isRegistered<AppSharedPrefs>()) return;
  sl.registerFactory<AppSharedPrefs>(() => AppSharedPrefs(sl()));
}
