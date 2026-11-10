import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../profile/profile_screens.dart';
import 'area_tabs.dart';

/// One tab of an area: bottom-bar icon + label + page.
class AreaTab {
  const AreaTab(this.label, this.icon, this.page, {this.selectedIcon});

  final String label;
  final IconData icon;
  final IconData? selectedIcon;
  final Widget page;
}

/// Home of a signed-in user: bottom tabs chosen by role (Student / Lecturer / Lab Staff).
class AreaShell extends ConsumerStatefulWidget {
  const AreaShell({super.key});

  @override
  ConsumerState<AreaShell> createState() => _AreaShellState();
}

class _AreaShellState extends ConsumerState<AreaShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    // On logout the session clears one frame before the router redirects to /login.
    final user = ref.watch(sessionProvider).user;
    if (user == null) return const Scaffold(body: SizedBox.shrink());
    final tabs = areaTabs(user.area, (i) => setState(() => _index = i));
    if (tabs.isEmpty) return const _UnsupportedRole();
    final index = _index < tabs.length ? _index : 0;

    return Scaffold(
      body: IndexedStack(index: index, children: tabs.map((t) => t.page).toList()),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border, width: 0.5))),
        child: NavigationBar(
          // Grow with the (clamped) text size instead of clipping icons and labels.
          height: 50 + 12 * MediaQuery.textScalerOf(context).scale(1),
          maintainBottomViewPadding: true,
          selectedIndex: index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: tabs
              .map((t) => NavigationDestination(
                    icon: Icon(t.icon),
                    selectedIcon: Icon(t.selectedIcon ?? t.icon),
                    label: t.label,
                  ))
              .toList(),
        ),
      ),
    );
  }
}

class _UnsupportedRole extends ConsumerWidget {
  const _UnsupportedRole();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const EmptyView('Ứng dụng mobile dành cho Student, Lecturer, Lab Staff và Inventory.\nVui lòng dùng bản web.',
                icon: CupertinoIcons.desktopcomputer),
            TextButton(
              onPressed: () => ref.read(sessionProvider.notifier).logout(),
              child: const Text('Đăng xuất'),
            ),
          ],
        ),
      ),
    );
  }
}

List<AreaTab> profileTab() => const [
      AreaTab('Hồ sơ', CupertinoIcons.person_crop_circle, ProfileScreen(),
          selectedIcon: CupertinoIcons.person_crop_circle_fill),
    ];
