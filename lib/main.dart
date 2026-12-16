import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/vault_preferences_store.dart';
import 'core/vault_bridge.dart';
import 'domain/vault_models.dart';
import 'features/bootstrap/vault_lifecycle_guard.dart';
import 'features/bootstrap/vault_start_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await VaultPreferencesStore().load();
  runApp(PrivateVaultApp(bridge: VaultBridge()));
}

class PrivateVaultApp extends StatelessWidget {
  const PrivateVaultApp({super.key, required this.bridge});
  final VaultBridge bridge;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF7C8CFF);
    return ValueListenableBuilder<VaultPreferences>(
      valueListenable: VaultPreferencesStore.changes,
      builder: (context, preferences, _) => MaterialApp(
        title: '暗匣·私密相册',
        debugShowCheckedModeBanner: false,
        themeMode: switch (preferences.appearance) {
          AppearanceMode.system => ThemeMode.system,
          AppearanceMode.dark => ThemeMode.dark,
        },
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.light),
        ),
        darkTheme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
        ),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: VaultLifecycleGuard(
          bridge: bridge,
          child: VaultStartGate(bridge: bridge),
        ),
      ),
    );
  }
}
