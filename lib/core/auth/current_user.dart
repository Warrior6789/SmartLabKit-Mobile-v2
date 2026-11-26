/// `CurrentUserDto` returned by login and `GET /api/auth/me`.
class CurrentUser {
  CurrentUser({
    required this.userId,
    required this.username,
    required this.email,
    required this.fullName,
    required this.phoneNumber,
    required this.avatarUrl,
    required this.studentCode,
    required this.roles,
    required this.permissions,
    this.mustChangePassword = false,
  });

  final String userId;
  final String username;
  final String email;
  final String fullName;
  final String? phoneNumber;
  final String? avatarUrl;
  final String? studentCode;
  final List<String> roles;
  final List<String> permissions;

  /// The password was set by Admin (manual activation or reset): the app asks for a new one before anything else.
  final bool mustChangePassword;

  factory CurrentUser.fromJson(Map<String, dynamic> json) => CurrentUser(
        userId: json['userId'] as String,
        username: json['username'] as String,
        email: json['email'] as String,
        fullName: json['fullName'] as String,
        phoneNumber: json['phoneNumber'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        studentCode: json['studentCode'] as String?,
        roles: List<String>.from(json['roles'] as List),
        permissions: List<String>.from(json['permissions'] as List),
        mustChangePassword: json['mustChangePassword'] as bool? ?? false,
      );

  bool hasRole(String role) => roles.contains(role);

  bool can(String permission) => permissions.contains(permission);

  /// Which mobile area this user gets: lab staff work first, then teaching, inventory, studying.
  /// Admin-only accounts use the web.
  AppArea get area {
    if (hasRole(Roles.labStaff)) return AppArea.labStaff;
    if (hasRole(Roles.lecturer)) return AppArea.lecturer;
    if (hasRole(Roles.inventoryManager)) return AppArea.inventory;
    if (hasRole(Roles.student)) return AppArea.student;
    return AppArea.unsupported;
  }

  String get roleLabel {
    switch (area) {
      case AppArea.labStaff:
        return 'Nhân viên lab';
      case AppArea.inventory:
        return 'Quản lý kho';
      case AppArea.lecturer:
        return 'Giảng viên';
      case AppArea.student:
        return 'Sinh viên';
      case AppArea.unsupported:
        return roles.isEmpty ? 'Người dùng' : roles.first;
    }
  }
}

enum AppArea { student, lecturer, labStaff, inventory, unsupported }

class Roles {
  static const admin = 'Admin';
  static const labStaff = 'LabStaff';
  static const inventoryManager = 'InventoryManager';
  static const lecturer = 'Lecturer';
  static const student = 'Student';
}

class Permissions {
  static const projectCreate = 'PROJECT_CREATE';
  static const componentView = 'COMPONENT_VIEW';
  static const componentManage = 'COMPONENT_MANAGE';
  static const tutorialManage = 'TUTORIAL_MANAGE';
  static const borrowCreate = 'BORROW_CREATE';
  static const borrowApprove = 'BORROW_APPROVE';
  static const borrowIssue = 'BORROW_ISSUE';
  static const issueResolve = 'ISSUE_RESOLVE';
  static const reportView = 'REPORT_VIEW';
  static const inventoryAuditApprove = 'INVENTORY_AUDIT_APPROVE';
}
