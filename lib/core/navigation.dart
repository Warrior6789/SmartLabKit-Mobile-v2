import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Opens the screen a notification points to (`refType` / `refId` from the API).
void openReference(BuildContext context, String? refType, String? refId, {bool staff = false}) {
  if (refId == null) return;
  switch (refType) {
    case 'BorrowRequest':
    case 'BorrowApproval':
    case 'BorrowExtension':
      context.push(staff ? '/staff/borrow/$refId' : '/borrow/$refId');
      break;
    case 'Project':
      context.push('/projects/$refId');
      break;
    case 'Team':
      context.push('/team-invitations');
      break;
  }
}
