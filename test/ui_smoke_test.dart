import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_vault/features/onboarding/onboarding_page.dart';
import 'package:private_vault/ui/widgets/vault_glass_controls.dart';

void main() {
  testWidgets('三页引导可滑动到最后并开始使用', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var started = false;
    await tester.pumpWidget(MaterialApp(home: OnboardingPage(onStart: () => started = true)));
    await tester.pumpAndSettle();
    expect(find.text('相匣'), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1400);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1400);
    await tester.pumpAndSettle();

    expect(find.text('开始使用'), findsOneWidget);
    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();
    expect(started, isTrue);
  });

  testWidgets('原生玻璃开关轨道被点击后切换值', (tester) async {
    var value = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: StatefulBuilder(
            builder: (context, setState) => VaultGlassSwitch(
              label: '测试开关',
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    ));
    expect(value, isFalse);
    await tester.tap(find.byType(VaultGlassSwitch));
    await tester.pumpAndSettle();
    expect(value, isTrue);
  });
}
