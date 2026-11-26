import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/borrow/borrow_screens.dart';
import '../features/borrow/return_slip_screens.dart';
import '../features/components/component_photos_screens.dart';
import '../features/components/components_screens.dart';
import '../features/inventory/audit_screens.dart';
import '../features/inventory/receipt_screens.dart';
import '../features/inventory/stock_report_screens.dart';
import '../features/issues/issue_screens.dart';
import '../features/issues/record_issue_screen.dart';
import '../features/lecturer/lecturer_screens.dart';
import '../features/projects/project_screens.dart';
import '../features/reports/issue_report_screen.dart';
import '../features/reports/reports_screens.dart';
import '../features/staff/staff_screens.dart';
import '../features/teams/team_screens.dart';
import 'models.dart';

/// Detail screens of the Student / Lecturer / Lab Staff / Inventory features.
final List<RouteBase> featureRoutes = [
  GoRoute(
    path: '/components/:id',
    builder: (_, s) => ComponentDetailScreen(id: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/components/:id/photos',
    builder: (_, s) => ComponentPhotosScreen(componentId: s.pathParameters['id']!),
  ),
  GoRoute(path: '/manage/components', builder: (_, _) => const ManageComponentsScreen()),
  GoRoute(path: '/lecturer/reports', builder: (_, _) => const ReportsScreen()),
  GoRoute(path: '/lecturer/overdue', builder: (_, _) => const OverdueLoansScreen()),
  GoRoute(path: '/lecturer/borrows', builder: (_, _) => const TeachingBorrowsScreen()),
  GoRoute(
    path: '/components/:id/tutorials/edit',
    pageBuilder: (_, s) => MaterialPage(
      fullscreenDialog: true,
      child: TutorialFormScreen(componentId: s.pathParameters['id']!, initial: s.extra as Json?),
    ),
  ),
  GoRoute(path: '/reports/damages', builder: (_, s) => DamageReportScreen(range: s.extra! as ReportRange)),
  GoRoute(path: '/reports/warranty', builder: (_, _) => const WarrantyReportScreen()),
  GoRoute(path: '/reports/issues', builder: (_, _) => const IssueReportScreen()),
  GoRoute(path: '/reports/stock', builder: (_, _) => const StockSummaryScreen()),
  GoRoute(path: '/reports/low-stock', builder: (_, _) => const StockSummaryScreen(lowOnly: true)),
  GoRoute(
    path: '/reports/stock/:id',
    builder: (_, s) => StockMovementScreen(componentId: s.pathParameters['id']!, name: s.extra as String?),
  ),
  GoRoute(path: '/inventory/reports', builder: (_, _) => const InventoryReportsScreen()),
  GoRoute(path: '/inventory/units', builder: (_, _) => const UnitLookupScreen()),
  GoRoute(
    path: '/inventory/receipts/new',
    pageBuilder: (_, _) => const MaterialPage(fullscreenDialog: true, child: ReceiptFormScreen()),
  ),
  GoRoute(path: '/inventory/receipts/:id', builder: (_, s) => ReceiptDetailScreen(id: s.pathParameters['id']!)),
  GoRoute(
    path: '/inventory/receipts/:id/edit',
    pageBuilder: (_, s) => MaterialPage(fullscreenDialog: true, child: ReceiptFormScreen(initial: s.extra as Json?)),
  ),
  GoRoute(path: '/inventory/audits/:id', builder: (_, s) => AuditDetailScreen(id: s.pathParameters['id']!)),
  GoRoute(
    path: '/borrow/:id',
    builder: (_, s) => BorrowDetailScreen(id: s.pathParameters['id']!),
  ),
  GoRoute(path: '/return-slips', builder: (_, _) => const LabReturnSlipsScreen()),
  GoRoute(path: '/return-slips/:id', builder: (_, s) => ReturnSlipScreen(id: s.pathParameters['id']!)),
  GoRoute(path: '/issues/mine', builder: (_, _) => const IssueListScreen(mine: true)),
  GoRoute(path: '/issues/all', builder: (_, _) => const IssueListScreen(readOnly: true)),
  GoRoute(
    path: '/issues/new',
    builder: (_, s) => NewIssueReportScreen(code: s.extra as String?),
  ),
  GoRoute(
    path: '/issues/:id',
    builder: (_, s) => IssueDetailScreen(id: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/classes/:id',
    builder: (_, s) => StudentClassDetailScreen(classId: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/classes/:id/team/new',
    pageBuilder: (_, s) =>
        MaterialPage(fullscreenDialog: true, child: CreateTeamScreen(classId: s.pathParameters['id']!)),
  ),
  GoRoute(
    path: '/teams/:id',
    builder: (_, s) => TeamDetailScreen(teamId: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/teams/:id/project/new',
    pageBuilder: (_, s) =>
        MaterialPage(fullscreenDialog: true, child: ProjectFormScreen(teamId: s.pathParameters['id']!)),
  ),
  GoRoute(path: '/team-invitations', builder: (_, _) => const TeamInvitationsScreen()),
  GoRoute(
    path: '/projects/:id',
    builder: (_, s) => ProjectDetailScreen(id: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/projects/:id/edit',
    pageBuilder: (_, s) =>
        MaterialPage(fullscreenDialog: true, child: ProjectFormScreen(projectId: s.pathParameters['id']!)),
  ),
  GoRoute(
    path: '/projects/:id/borrow-more',
    builder: (_, s) => SupplementaryBorrowScreen(projectId: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/lecturer/classes/:id/projects',
    builder: (_, s) => LecturerProjectsScreen(classId: s.pathParameters['id']!, classCode: s.extra as String?),
  ),
  GoRoute(
    path: '/lecturer/classes/:id',
    builder: (_, s) => LecturerClassDetailScreen(classId: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/staff/borrow/:id',
    builder: (_, s) => StaffBorrowDetailScreen(id: s.pathParameters['id']!),
  ),
  GoRoute(
    path: '/staff/units/:id',
    builder: (_, s) => UnitDetailScreen(id: s.pathParameters['id']!),
  ),
];
