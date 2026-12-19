import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:uikit_liquid_glass/uikit_liquid_glass.dart';
import 'core/vault_preferences_store.dart';
import 'core/vault_bridge.dart';
import 'domain/vault_models.dart';
import 'features/bootstrap/vault_lifecycle_guard.dart';
import 'features/bootstrap/vault_start_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await VaultPreferencesStore().load();
  await GlassSupport.probe();
  runApp(PrivateVaultApp(bridge: VaultBridge()));
}

class PrivateVaultApp extends StatelessWidget {
  const PrivateVaultApp({super.key, required this.bridge});
  final VaultBridge bridge;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VaultPreferences>(
      valueListenable: VaultPreferencesStore.changes,
      builder: (context, preferences, _) => MaterialApp(
        title: '相匣',
        debugShowCheckedModeBanner: false,
        themeMode: switch (preferences.appearance) {
          AppearanceMode.system => ThemeMode.system,
          AppearanceMode.light => ThemeMode.light,
          AppearanceMode.dark => ThemeMode.dark,
        },
        scrollBehavior: const CupertinoScrollBehavior(),
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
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

  ThemeData _theme(Brightness brightness) {
    final light = brightness == Brightness.light;
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF8E8E93), brightness: brightness).copyWith(
      primary: light ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
      onPrimary: light ? Colors.white : Colors.black,
      surface: light ? Colors.white : const Color(0xFF1C1C1E),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: light ? const Color(0xFFF2F2F7) : Colors.black,
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      }),
    );
  }
}
