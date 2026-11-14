import 'package:flutter/cupertino.dart';

import '../../core/auth/current_user.dart';
import '../borrow/borrow_screens.dart';
import '../components/component_photos_screens.dart';
import '../components/components_screens.dart';
import '../inventory/audit_screens.dart';
import '../inventory/inventory_home_screen.dart';
import '../inventory/receipt_screens.dart';
import '../issues/issue_screens.dart';
import '../lecturer/lecturer_screens.dart';
import '../staff/staff_screens.dart';
import '../student/student_home_screen.dart';
import '../teams/team_screens.dart';
import 'area_shell.dart';

/// Bottom tabs per area, as designed in Stitch. Icons are SF Symbols (outline / filled when selected).
List<AreaTab> areaTabs(AppArea area, ValueChanged<int> openTab) {
  switch (area) {
    case AppArea.student:
      return [
        AreaTab('Trang chủ', CupertinoIcons.house, StudentHomeScreen(onOpenTab: openTab),
            selectedIcon: CupertinoIcons.house_fill),
        const AreaTab('Linh kiện', CupertinoIcons.square_grid_2x2, ComponentCatalogScreen(),
            selectedIcon: CupertinoIcons.square_grid_2x2_fill),
        const AreaTab('Mượn đồ', CupertinoIcons.arrow_right_arrow_left, MyBorrowsScreen()),
        const AreaTab('Đề tài', CupertinoIcons.folder, StudentClassesScreen(),
            selectedIcon: CupertinoIcons.folder_fill),
        ...profileTab(),
      ];
    case AppArea.lecturer:
      return [
        AreaTab('Trang chủ', CupertinoIcons.house, LecturerHomeScreen(onOpenTab: openTab),
            selectedIcon: CupertinoIcons.house_fill),
        const AreaTab('Lớp', CupertinoIcons.book, LecturerClassesScreen(),
            selectedIcon: CupertinoIcons.book_fill),
        const AreaTab('Đề tài', CupertinoIcons.folder, LecturerProjectsScreen(),
            selectedIcon: CupertinoIcons.folder_fill),
        const AreaTab('Linh kiện', CupertinoIcons.square_grid_2x2, ComponentCatalogScreen(),
            selectedIcon: CupertinoIcons.square_grid_2x2_fill),
        ...profileTab(),
      ];
    case AppArea.labStaff:
      return [
        const AreaTab('Hàng chờ', CupertinoIcons.tray_full, StaffQueueScreen(),
            selectedIcon: CupertinoIcons.tray_full_fill),
        const AreaTab('Chuyển hàng', CupertinoIcons.arrow_2_squarepath, TransfersScreen()),
        const AreaTab('Tra cứu', CupertinoIcons.search, StaffLookupScreen()),
        const AreaTab('Sự cố', CupertinoIcons.exclamationmark_triangle, IssueListScreen(mine: false),
            selectedIcon: CupertinoIcons.exclamationmark_triangle_fill),
        ...profileTab(),
      ];
    case AppArea.inventory:
      return [
        AreaTab('Trang chủ', CupertinoIcons.house, InventoryHomeScreen(onOpenTab: openTab),
            selectedIcon: CupertinoIcons.house_fill),
        const AreaTab('Linh kiện', CupertinoIcons.square_grid_2x2, ManageComponentsScreen(),
            selectedIcon: CupertinoIcons.square_grid_2x2_fill),
        const AreaTab('Phiếu nhập', CupertinoIcons.tray_arrow_down, ReceiptsScreen(),
            selectedIcon: CupertinoIcons.tray_arrow_down_fill),
        const AreaTab('Kiểm kê', CupertinoIcons.checkmark_rectangle, AuditsScreen(),
            selectedIcon: CupertinoIcons.checkmark_rectangle_fill),
        ...profileTab(),
      ];
    case AppArea.unsupported:
      return const [];
  }
}
