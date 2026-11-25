import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:signalr_netcore/iretry_policy.dart';
import 'package:signalr_netcore/signalr_client.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../borrow/borrow_screens.dart';
import '../borrow/return_slip_screens.dart';
import '../components/component_photos_screens.dart';
import '../components/components_screens.dart';
import '../inventory/audit_screens.dart';
import '../inventory/inventory_home_screen.dart';
import '../inventory/receipt_screens.dart';
import '../inventory/stock_report_screens.dart';
import '../issues/issue_screens.dart';
import '../lecturer/lecturer_screens.dart';
import '../notifications/notifications_screen.dart';
import '../projects/project_screens.dart';
import '../reports/reports_screens.dart';
import '../staff/staff_pickers.dart';
import '../staff/staff_screens.dart';
import '../student/student_home_screen.dart';
import '../teams/team_screens.dart';

/// Lets the realtime service show a snackbar without a BuildContext.
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// Keeps a SignalR connection to `/hubs/notifications` while a user is signed in.
/// `notificationReceived` shows the title and refreshes the bell; `entityChanged` { entity, id }
/// carries no data, so the screens showing that entity are simply re-fetched.
final realtimeProvider = Provider<RealtimeService>((ref) {
  final service = RealtimeService(ref);
  ref.listen<SessionState>(sessionProvider, (previous, next) {
    if (next.token != previous?.token) service.restart(next.token);
  }, fireImmediately: true);
  ref.onDispose(service.dispose);
  return service;
});

/// Retries forever: 0 s, 2 s, 5 s, 10 s, then every 15 s. The default policy gives up after ~42 s,
/// which is shorter than a server redeploy, and the app would then never hear from the hub again.
class _KeepTrying implements IRetryPolicy {
  static const _delays = [0, 2000, 5000, 10000];

  @override
  int? nextRetryDelayInMilliseconds(RetryContext retryContext) {
    final n = retryContext.previousRetryCount;
    return n < _delays.length ? _delays[n] : 15000;
  }
}

class RealtimeService with WidgetsBindingObserver {
  RealtimeService(this._ref) {
    WidgetsBinding.instance.addObserver(this);
  }

  final Ref _ref;
  HubConnection? _connection;
  String? _token;
  Timer? _retry;
  int _failures = 0;

  Future<void> restart(String? token) async {
    await stop();
    _token = token;
    if (token != null) await _connect();
  }

  Future<void> _connect() async {
    final token = _token;
    if (token == null) return;
    final connection = HubConnectionBuilder()
        .withUrl(
          '$apiBaseUrl/hubs/notifications',
          options: HttpConnectionOptions(accessTokenFactory: () async => token),
        )
        .withAutomaticReconnect(reconnectPolicy: _KeepTrying())
        .build();
    connection.on('notificationReceived', _onNotification);
    connection.on('entityChanged', _onEntityChanged);
    // Events sent while the link was down are lost, so reload what the screens show.
    connection.onreconnected(({connectionId}) => _refreshAll());
    connection.onclose(({error}) {
      if (identical(_connection, connection)) _scheduleRetry();
    });
    _connection = connection;

    try {
      await connection.start();
      if (_failures > 0) _refreshAll();
      _failures = 0;
    } catch (_) {
      if (identical(_connection, connection)) _scheduleRetry();
    }
  }

  /// The hub could not be reached or closed for good: build a fresh connection after a back-off.
  void _scheduleRetry() {
    if (_token == null) return;
    _connection = null;
    _retry?.cancel();
    final seconds = [2, 5, 10, 15][_failures.clamp(0, 3)];
    _failures++;
    _retry = Timer(Duration(seconds: seconds), _connect);
  }

  /// Coming back to the app (unlock, switch tab): reconnect at once if the link is gone.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _token == null) return;
    final connected = _connection?.state == HubConnectionState.Connected;
    if (!connected) {
      _retry?.cancel();
      _failures = 1; // refresh the screens once connected
      if (_connection == null) {
        _connect();
      }
    }
  }

  Future<void> stop() async {
    _retry?.cancel();
    _retry = null;
    _token = null;
    _failures = 0;
    final connection = _connection;
    _connection = null;
    if (connection == null) return;
    try {
      await connection.stop();
    } catch (_) {}
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stop();
  }

  /// After a reconnect: reload everything realtime normally keeps fresh.
  void _refreshAll() {
    _ref.invalidate(unreadCountProvider);
    _ref.invalidate(notificationsProvider);
    _invalidateTeams();
    _invalidateProjects();
    _invalidateBorrows();
    _invalidateInventory();
    _invalidateCatalog();
    _invalidateIssues();
    _invalidateAcademic();
  }

  /// Team membership changed (invitation answered, member removed, leader moved): reload team views.
  void _invalidateTeams() {
    _ref.invalidate(myTeamProvider);
    _ref.invalidate(teamProvider);
    _ref.invalidate(invitationsProvider);
    _ref.invalidate(teamCandidatesProvider);
    _ref.invalidate(classProjectsProvider);
    _ref.invalidate(classProvider);
    _ref.invalidate(classStudentsProvider);
    _ref.invalidate(lecturerClassesProvider);
  }

  void _invalidateProjects() {
    _ref.invalidate(projectDetailProvider);
    _ref.invalidate(pendingProjectsProvider);
    _ref.invalidate(finalSubmissionsProvider);
    _ref.invalidate(lecturerProjectsProvider);
    _ref.invalidate(classProjectsProvider);
    _ref.invalidate(myProjectsProvider);
  }

  void _invalidateBorrows() {
    _ref.invalidate(borrowDetailProvider);
    _ref.invalidate(myBorrowsProvider);
    _ref.invalidate(returnSlipProvider);
    _ref.invalidate(labReturnSlipsProvider);
    _ref.invalidate(activeBorrowsProvider);
    _ref.invalidate(staffQueueProvider);
    _ref.invalidate(lecturerOverdueProvider);
    _ref.invalidate(borrowSummaryProvider);
    _ref.invalidate(topComponentsProvider);
    _ref.invalidate(classUsageProvider);
    _ref.invalidate(damagesProvider);
    _ref.invalidate(damagePreviewProvider);
    _invalidateIssues();
  }

  /// Stock moved. Availability shows in the catalog too, so that reloads as well.
  void _invalidateInventory() {
    _ref.invalidate(inventoryDashboardProvider);
    _ref.invalidate(lowStockPreviewProvider);
    _ref.invalidate(receiptsProvider);
    _ref.invalidate(receiptDetailProvider);
    _ref.invalidate(auditsProvider);
    _ref.invalidate(openAuditCountProvider);
    _ref.invalidate(auditDetailProvider);
    _ref.invalidate(unitProvider);
    _ref.invalidate(availableUnitsProvider);
    _ref.invalidate(roomCabinetsProvider);
    _ref.invalidate(stockSummaryProvider);
    _ref.invalidate(stockMovementsProvider);
    _ref.invalidate(stockValueProvider);
    _ref.invalidate(receiptReportProvider);
    _ref.invalidate(lossReportProvider);
    _ref.invalidate(warrantyProvider);
    _ref.invalidate(warrantyPreviewProvider);
    _invalidateComponents();
  }

  void _invalidateCatalog() {
    _ref.invalidate(categoriesProvider);
    _ref.invalidate(tutorialsProvider);
    _ref.invalidate(lowStockPreviewProvider);
    _invalidateComponents();
  }

  void _invalidateComponents() {
    _ref.invalidate(componentsProvider);
    _ref.invalidate(componentDetailProvider);
    _ref.invalidate(manageComponentsProvider);
  }

  void _invalidateIssues() {
    _ref.invalidate(issuesProvider);
    _ref.invalidate(issueDetailProvider);
  }

  void _invalidateAcademic() {
    _ref.invalidate(myClassesProvider);
    _ref.invalidate(lecturerClassesProvider);
    _ref.invalidate(classProvider);
    _ref.invalidate(classStudentsProvider);
    _ref.invalidate(classProjectsProvider);
    _ref.invalidate(borrowDeadlineProvider);
  }

  void _onNotification(List<Object?>? args) {
    _ref.invalidate(unreadCountProvider);
    _ref.invalidate(notificationsProvider);
    // No in-app banner: the bell badge (and the badge on the related button) is enough, like iOS apps.
    final payload = (args == null || args.isEmpty) ? null : args.first;
    if (payload is Map && payload['refType']?.toString() == 'Team') _invalidateTeams();
  }

  /// `id` is not used: family providers are reloaded whole, and only the ones on screen really refetch.
  void _onEntityChanged(List<Object?>? args) {
    final payload = (args == null || args.isEmpty) ? null : args.first;
    if (payload is! Map) return;

    switch (payload['entity']?.toString()) {
      case 'BorrowRequest':
      case 'BorrowExtension':
        _invalidateBorrows();
        break;
      case 'Team':
        _invalidateTeams();
        break;
      case 'Project':
        _invalidateProjects();
        _ref.invalidate(myBorrowsProvider);
        _ref.invalidate(activeBorrowsProvider);
        break;
      case 'Inventory':
        _invalidateInventory();
        break;
      case 'Catalog':
        _invalidateCatalog();
        break;
      case 'IssueReport':
        _invalidateIssues();
        break;
      case 'Academic':
        _invalidateAcademic();
        break;
    }
  }
}
