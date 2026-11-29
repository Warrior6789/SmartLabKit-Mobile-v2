import 'dart:convert';

import 'widgets/common.dart';

typedef Json = Map<String, dynamic>;

List<T> parseList<T>(dynamic raw, T Function(Json) parse) =>
    raw == null ? <T>[] : (raw as List).map((e) => parse(e as Json)).toList();

class ClassInfo {
  ClassInfo(this.json);

  final Json json;

  String get id => json['classId'] as String;
  String get classCode => json['classCode'] as String;
  String get courseCode => json['courseCode'] as String;
  String get courseName => json['courseName'] as String;
  String get semesterCode => json['semesterCode'] as String;
  String? get instructorName => json['instructorName'] as String?;
  int get currentStudents => json['currentStudents'] as int;
  int get maxStudents => json['maxStudents'] as int;
}

class TeamMember {
  TeamMember(this.json);

  final Json json;

  String get studentProfileId => json['studentProfileId'] as String;
  String get studentCode => json['studentCode'] as String;
  String get fullName => json['fullName'] as String;
  bool get isLeader => json['isLeader'] as bool;
  String get status => json['status'] as String;
}

class Team {
  Team(this.json);

  final Json json;

  String get id => json['teamId'] as String;
  String get classId => json['classId'] as String;
  String get classCode => json['classCode'] as String;
  String get teamName => json['teamName'] as String;
  String get leaderId => json['leaderId'] as String;

  /// Member asked to become the leader; the leader changes only once they accept.
  String? get pendingLeaderId => json['pendingLeaderId'] as String?;
  String? get pendingLeaderFullName => json['pendingLeaderFullName'] as String?;
  bool get isReadyForProject => json['isReadyForProject'] as bool;

  /// Accepted members plus pending invitations reached the class team size: the leader cannot invite anyone else.
  bool get isFull => json['isFull'] as bool? ?? false;
  int? get maxTeamSize => json['maxTeamSize'] as int?;
  List<TeamMember> get members => parseList(json['members'], TeamMember.new);

  TeamMember? memberByCode(String? studentCode) {
    for (final m in members) {
      if (m.studentCode == studentCode) return m;
    }
    return null;
  }
}

class TeamInvitation {
  TeamInvitation(this.json);

  final Json json;

  String get teamId => json['teamId'] as String;
  String get teamName => json['teamName'] as String;
  String get classCode => json['classCode'] as String;
  String get leaderFullName => json['leaderFullName'] as String;
  String get status => json['status'] as String;
  DateTime get invitedAt => parseDate(json['invitedAt'])!;
}

class ComponentSummary {
  ComponentSummary(this.json);

  final Json json;

  String get id => json['componentId'] as String;

  /// Code shown to users; the system code only when there is no short one.
  String get code => json['shortCode'] as String? ?? json['componentCode'] as String;
  String get name => json['componentName'] as String;
  String get categoryName => json['categoryName'] as String? ?? '';
  String? get imageUrl => json['primaryImageUrl'] as String?;
  String get trackingType => json['trackingType'] as String;
  String get unit => json['unit'] as String;
  int get availableQuantity => json['availableQuantity'] as int;
  int get totalQuantity => json['totalQuantity'] as int;
  bool get isActive => json['isActive'] as bool? ?? true;

  /// What can still be borrowed, after the stock held for approved requests.
  int get borrowableQuantity => json['borrowableQuantity'] as int? ?? availableQuantity;

  /// Labs that take in this component; a stock receipt only goes to one of them.
  List<String> get roomCodes => [for (final c in json['roomCodes'] as List? ?? const []) c as String];
}

/// Lab + cabinet. A standard cabinet code already holds the lab code (LAB-01-T02), so only the cabinet shows;
/// a cabinet named otherwise reads "LAB-01 · TU-A".
String locationLabel(String? roomCode, String? cabinetCode) {
  if (roomCode != null && cabinetCode != null && cabinetCode.startsWith(roomCode)) return cabinetCode;
  return [roomCode, cabinetCode].whereType<String>().join(' · ');
}

String trackingLabel(String type) {
  switch (type) {
    case 'CONSUMABLE':
      return 'Tiêu hao';
    case 'REUSABLE':
      return 'Tái sử dụng';
    case 'HIGH_VALUE':
      return 'Giá trị cao';
    default:
      return type;
  }
}

class ProjectComponent {
  ProjectComponent(this.json);

  final Json json;

  String get componentId => json['componentId'] as String;
  String get componentCode => json['componentCode'] as String;
  String get componentName => json['componentName'] as String;
  String get trackingType => json['trackingType'] as String;
  String get unit => json['unit'] as String;
  int get quantity => json['quantity'] as int;
  String? get note => json['note'] as String?;
}

class SelfSuppliedItem {
  SelfSuppliedItem(this.json);

  final Json json;

  String get itemName => json['itemName'] as String;
  int get quantity => json['quantity'] as int;
  String? get note => json['note'] as String?;
}

class BorrowApproval {
  BorrowApproval(this.json);

  final Json json;

  int get stepNo => json['stepNo'] as int;
  String get approverRole => json['approverRole'] as String;
  String get approverName => json['approverName'] as String;
  String get status => json['status'] as String;
  String? get comment => json['comment'] as String?;
  DateTime? get decidedAt => parseDate(json['decidedAt']);
}

/// Pending waits for the lecturer, Approved for the lab to check the goods.
String _borrowStatusLabelKey(String status) => switch (status) {
      'Pending' => 'Awaiting lecturer',
      'Approved' => 'Awaiting lab',
      _ => status,
    };

class BorrowSummary {
  BorrowSummary(this.json);

  final Json json;

  String get id => json['borrowRequestId'] as String;
  String get requestCode => json['requestCode'] as String;
  String get status => json['status'] as String;
  String get displayStatus => _borrowStatusLabelKey(status);
  String get roomCode => json['roomCode'] as String;
  DateTime get dueDate => parseDate(json['dueDate'])!;
  String? get purpose => json['purpose'] as String?;

  /// A "Mượn thêm" request: the server writes its purpose as "Mượn bổ sung cho project: ...".
  bool get isSupplementary => (purpose ?? '').trim().toLowerCase().startsWith('mượn bổ sung');
}

class Project {
  Project(this.json);

  final Json json;

  String get id => json['projectId'] as String;
  String get title => json['title'] as String;
  String get status => json['status'] as String;
  String? get description => json['description'] as String?;
  String? get teamId => json['teamId'] as String?;
  String? get teamName => json['teamName'] as String?;
  String? get classCode => json['classCode'] as String?;
  String? get classId => json['classId'] as String?;
  String get ownerName => json['ownerName'] as String;
  int get componentCount => (json['componentCount'] as int?) ?? components.length;
  DateTime? get submittedAt => parseDate(json['submittedAt']);
  String? get reviewComment => json['reviewComment'] as String?;
  String? get reviewedByName => json['reviewedByName'] as String?;
  String? get finalStatus => json['finalStatus'] as String?;
  DateTime? get finalSubmittedAt => parseDate(json['finalSubmittedAt']);
  String? get finalComment => json['finalComment'] as String?;
  String? get finalReviewedByName => json['finalReviewedByName'] as String?;
  String? get githubUrl => json['githubUrl'] as String?;
  String? get slideUrl => json['slideUrl'] as String?;
  String? get demoVideoUrl => json['demoVideoUrl'] as String?;
  String? get reportUrl => json['reportUrl'] as String?;
  String? get sourceCodeUrl => json['sourceCodeUrl'] as String?;
  List<ProjectComponent> get components => parseList(json['components'], ProjectComponent.new);
  List<SelfSuppliedItem> get selfSuppliedItems => parseList(json['selfSuppliedItems'], SelfSuppliedItem.new);
  List<BorrowSummary> get borrowRequests => parseList(json['borrowRequests'], BorrowSummary.new);

  bool get isEditable => status == 'Draft' || status == 'Rejected';
  bool get finalLocked => finalStatus == 'Pending' || finalStatus == 'Accepted';

  /// How many of the 5 final deliverables (report, source, GitHub, slides, demo) are in place.
  int get deliverablesDone =>
      [reportUrl, sourceCodeUrl, githubUrl, slideUrl, demoVideoUrl].where((u) => u != null && u.isNotEmpty).length;
}

class BorrowItem {
  BorrowItem(this.json);

  final Json json;

  String get id => json['borrowItemId'] as String;
  String get componentId => json['componentId'] as String;
  String get componentCode => json['componentCode'] as String;
  String get componentName => json['componentName'] as String;
  String get trackingType => json['trackingType'] as String;
  String get unit => json['unit'] as String;
  int get quantity => json['quantity'] as int;
  String get status => json['status'] as String;
  DateTime? get receivedAt => parseDate(json['receivedAt']);
  DateTime? get issuedAt => parseDate(json['issuedAt']);
  String? get componentItemId => json['componentItemId'] as String?;
  String? get itemCode => json['itemCode'] as String?;
  String? get serialNumber => json['serialNumber'] as String?;

  /// Cabinet the unit was taken from; it goes back there when returned in good shape. Null for consumables.
  String? get cabinetCode => json['cabinetCode'] as String?;
  int? get returnedQuantity => json['returnedQuantity'] as int?;
  String? get returnCondition => json['returnCondition'] as String?;

  /// The open return slip this line is on; null when there is none.
  String? get returnSlipId => json['returnSlipId'] as String?;

  bool get isConsumable => trackingType == 'CONSUMABLE';
}

class HandoverPhoto {
  HandoverPhoto(this.json);

  final Json json;

  String get id => json['photoId'] as String;
  String get photoType => json['photoType'] as String;
  String get photoUrl => json['photoUrl'] as String;
  String? get aiResult => json['aiResult'] as String?;

  /// What the AI read on the student card, in words; null when the photo was not checked.
  String? get aiSummary {
    final raw = json['aiDetail'] as String?;
    if (raw == null || raw.isEmpty) return null;
    final Object? detail;
    try {
      detail = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (detail is! Map<String, dynamic>) return null;
    if (detail['aiAvailable'] != true) return 'AI chưa đọc được ảnh, hãy tự đối chiếu thẻ';
    final read = [detail['fullName'], detail['studentCode']].whereType<String>().where((v) => v.isNotEmpty).join(' · ');
    final expected = detail['expectedStudentCode'] as String?;
    return [
      if (detail['isStudentCard'] != true) 'AI không thấy thẻ sinh viên trong ảnh'
      else ...[
        read.isEmpty ? 'AI không đọc được tên và MSSV' : 'AI đọc: $read',
        if (aiResult != 'Match' && expected != null && expected.isNotEmpty) 'MSSV của đơn: $expected',
      ],
      ..._componentLines(detail),
    ].join('\n');
  }

  /// Components the AI counted in the photo against the request. Only a hint: they never stop the hand-over.
  static List<String> _componentLines(Map<String, dynamic> detail) {
    final components = (detail['components'] as List? ?? []).whereType<Map<String, dynamic>>().toList();
    if (components.isEmpty) return const [];
    final others = (detail['otherComponents'] as List? ?? []).whereType<String>().toList();
    final wrong = components.where((c) => c['matches'] != true).toList();
    if (wrong.isEmpty && others.isEmpty) return const ['AI thấy đủ linh kiện trong ảnh'];
    return [
      for (final c in wrong)
        c['trackingType'] == 'CONSUMABLE'
            ? 'AI không thấy ${c['componentName']}'
            : '${c['componentName']}: cần ${c['expected']}, AI thấy ${c['seen']}',
      if (others.isNotEmpty) 'Không có trong đơn: ${others.join(', ')}',
    ];
  }

  String get takenByName => json['takenByName'] as String;
  DateTime get takenAt => parseDate(json['takenAt'])!;
}

class BorrowExtension {
  BorrowExtension(this.json);

  final Json json;

  String get id => json['extensionId'] as String;
  String get borrowRequestId => json['borrowRequestId'] as String;
  String get requestCode => json['requestCode'] as String;
  String get requesterName => json['requesterName'] as String;
  String? get classCode => json['classCode'] as String?;
  String? get projectTitle => json['projectTitle'] as String?;
  DateTime get oldDueDate => parseDate(json['oldDueDate'])!;
  DateTime get newDueDate => parseDate(json['newDueDate'])!;
  String get reason => json['reason'] as String;
  String get status => json['status'] as String;
  String? get reviewComment => json['reviewComment'] as String?;
  DateTime get createdAt => parseDate(json['createdAt'])!;
}

class BorrowRequest {
  BorrowRequest(this.json);

  final Json json;

  String get id => json['borrowRequestId'] as String;
  String get requestCode => json['requestCode'] as String;
  String get status => json['status'] as String;
  bool get isOverdue => json['isOverdue'] as bool? ?? false;
  String get requesterName => json['requesterName'] as String;
  String? get studentCode => json['studentCode'] as String?;
  String? get classCode => json['classCode'] as String?;
  String? get projectId => json['projectId'] as String?;
  String? get projectTitle => json['projectTitle'] as String?;
  String get roomCode => json['roomCode'] as String;
  String get roomName => json['roomName'] as String;

  /// "LAB-01 · Lab IoT & Cảm biến".
  String get labLabel => '$roomCode · $roomName';
  DateTime get requestDate => parseDate(json['requestDate'])!;
  DateTime? get approvedAt => parseDate(json['approvedAt']);
  DateTime? get borrowDate => parseDate(json['borrowDate']);
  DateTime get dueDate => parseDate(json['dueDate'])!;
  DateTime? get returnedAt => parseDate(json['returnedAt']);
  int get itemCount => json['itemCount'] as int? ?? items.length;
  String? get purpose => json['purpose'] as String?;
  String? get rejectReason => json['rejectReason'] as String?;
  List<BorrowItem> get items => parseList(json['items'], BorrowItem.new);
  List<HandoverPhoto> get photos => parseList(json['photos'], HandoverPhoto.new);
  List<BorrowApproval> get approvals => parseList(json['approvals'], BorrowApproval.new);
  List<BorrowExtension> get extensions => parseList(json['extensions'], BorrowExtension.new);

  /// Status shown to users: an active loan past its due date reads as Overdue, and the waiting ones say who they wait for.
  String get displayStatus {
    if (isOverdue && status == 'Borrowing') return 'Overdue';
    return _borrowStatusLabelKey(status);
  }

  bool get canCancel => status == 'Approved' || status == 'Ready';
  bool get isActiveLoan => status == 'Borrowing' || status == 'Overdue';

  /// A "Mượn thêm" request: the server says so in lists and details (its purpose starts with "Mượn bổ sung").
  bool get isSupplementary =>
      json['isSupplementary'] as bool? ?? (purpose ?? '').trim().toLowerCase().startsWith('mượn bổ sung');

  /// Goods are handed over from the pickup day on, never before (the server refuses too).
  bool get beforePickupDay {
    final day = borrowDate;
    return status == 'Ready' && day != null && DateTime.now().isBefore(day);
  }

  /// Return slips of this request, newest first: returnSlipId, slipCode, status, appointmentDate, itemCount.
  List<Json> get returnSlips => parseList(json['returnSlips'], (j) => j);
  bool get canCreateReturnSlip => json['canCreateReturnSlip'] as bool? ?? false;

  /// Still out and on no open return slip.
  List<BorrowItem> get returnableItems => items.where((i) => i.status == 'Issued' && i.returnSlipId == null).toList();
}

class IssueReport {
  IssueReport(this.json);

  final Json json;

  String get id => json['issueReportId'] as String;
  String get issueType => json['issueType'] as String;
  String get description => json['description'] as String;
  String? get imageUrl => json['imageUrl'] as String?;
  String get status => json['status'] as String;
  DateTime get createdAt => parseDate(json['createdAt'])!;
  DateTime? get resolvedAt => parseDate(json['resolvedAt']);
  String? get itemCode => json['itemCode'] as String?;
  String? get componentName => json['componentName'] as String?;
  String? get componentCode => json['componentCode'] as String?;
  String? get roomCode => json['roomCode'] as String?;
  String? get borrowRequestCode => json['borrowRequestCode'] as String?;
  String? get requesterName => json['requesterFullName'] as String?;
  String? get reportedByName => (json['reportedBy'] as Json?)?['fullName'] as String?;
  String? get resolvedByName => (json['resolvedBy'] as Json?)?['fullName'] as String?;
  Json? get item => json['item'] as Json?;
  Json? get borrowContext => json['borrowContext'] as Json?;
}
