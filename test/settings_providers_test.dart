import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaultly/features/settings/settings_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SettingsNotifier 读取并持久化 iOS 自动填充开关', () async {
    SharedPreferences.setMockInitialValues({
      'settings.iosAutofillEnabled': true,
    });
    final notifier = SettingsNotifier();
    await Future<void>.delayed(Duration.zero);

    expect(notifier.state.isLoaded, isTrue);
    expect(notifier.state.iosAutofillEnabled, isTrue);

    await notifier.setIosAutofillEnabled(false);
    expect(notifier.state.iosAutofillEnabled, isFalse);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('settings.iosAutofillEnabled'), isFalse);
    notifier.dispose();
  });

  test('SettingsNotifier 默认关闭 iOS 自动填充', () async {
    SharedPreferences.setMockInitialValues({});
    final notifier = SettingsNotifier();
    await Future<void>.delayed(Duration.zero);

    expect(notifier.state.isLoaded, isTrue);
    expect(notifier.state.iosAutofillEnabled, isFalse);
    notifier.dispose();
  });
}
