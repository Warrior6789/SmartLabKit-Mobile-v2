import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Opens the screen a notification points to (`refType` / `refId` from the API).
void openReference(BuildContext context, String? refType, String? refId, {bool staff = false, String title = ''}) {
  if (refId == null) return;
  switch (refType) {
    case 'BorrowRequest':
    case 'BorrowApproval':
    case 'BorrowExtension':
      context.push(staff ? '/staff/borrow/$refId' : '/borrow/$refId');
      break;
    case 'Project':
    // A final submission opens the project: the lecturer confirms or returns it there, the team sees the result.
    case 'FinalSubmission':
      context.push('/projects/$refId');
      break;
    case 'Team':
      // Only an invitation goes to someone outside the team; leader hand-over and member changes open the team.
      if (title.contains('mời bạn vào')) {
        context.push('/team-invitations');
      } else {
        context.push('/teams/$refId');
      }
      break;
    case 'ReturnSlip':
      context.push('/return-slips/$refId');
      break;
    case 'InventoryAudit':
      context.push('/inventory/audits/$refId');
      break;
  }
}
