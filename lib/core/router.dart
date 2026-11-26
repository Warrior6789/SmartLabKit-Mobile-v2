import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/login_screen.dart';
import '../features/auth/password_reset_screens.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/profile/profile_screens.dart';
import '../features/shell/area_shell.dart';
import 'auth/session.dart';
import 'routes.dart';

const _publicPaths = {'/login', '/forgot-password', '/reset-password'};

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final path = state.matchedLocation;
      if (session.restoring) return path == '/splash' ? null : '/splash';
      if (!session.isLoggedIn) return _publicPaths.contains(path) ? null : '/login';
      // A temporary password from Admin must be replaced first.
      if (session.user?.mustChangePassword == true) return path == '/profile/password' ? null : '/profile/password';
      if (path == '/splash' || path == '/login') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(
        path: '/reset-password',
        builder: (_, state) => ResetPasswordScreen(email: state.extra as String? ?? ''),
      ),
      GoRoute(path: '/', builder: (_, _) => const AreaShell()),
      GoRoute(path: '/profile/edit', builder: (_, _) => const EditProfileScreen()),
      GoRoute(path: '/profile/password', builder: (_, _) => const ChangePasswordScreen()),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
      ...featureRoutes,
    ],
  );
});
