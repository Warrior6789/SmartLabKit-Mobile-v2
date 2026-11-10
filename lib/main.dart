import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';
import 'features/realtime/realtime.dart';

void main() {
  runApp(const ProviderScope(child: SmartLabKitApp()));
}

class SmartLabKitApp extends ConsumerWidget {
  const SmartLabKitApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(realtimeProvider);
    return MaterialApp.router(
      title: 'SmartLabKit',
      scaffoldMessengerKey: messengerKey,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routerConfig: ref.watch(routerProvider),
      // Phones with a large system font / display size would otherwise stretch every screen
      // and clip the fixed-height bottom bar, so keep text scaling in a sane range.
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(textScaler: media.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.1)),
          child: child!,
        );
      },
    );
  }
}
