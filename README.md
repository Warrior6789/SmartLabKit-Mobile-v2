# SmartLabKit Mobile

Flutter app for Student, Lecturer, Lab Staff and Inventory Manager, built from the Stitch design and calling the SmartLab API (`D:\CapstoneProject-v1`).

## Run

```bash
# Flutter SDK is at D:\android-dev\flutter (not on PATH)
D:\android-dev\flutter\bin\flutter pub get

# 1. Start the API:  dotnet run --project SmartLab.API   (http://localhost:5297)
# 2. Android emulator: 10.0.2.2 = your PC, so the default base URL works
D:\android-dev\flutter\bin\flutter run

# Real phone on the same Wi-Fi: point to the PC's LAN IP and make the API listen on it
#   dotnet run --project SmartLab.API --urls http://0.0.0.0:5297
D:\android-dev\flutter\bin\flutter run --dart-define=API_BASE_URL=http://192.168.1.10:5297
```

## Areas (chosen from the user's roles)

| Role | Tabs |
|---|---|
| Student | Home · Components · Borrow · Project · Profile |
| Lecturer | Home · Classes · Projects · Components · Profile |
| LabStaff | Queue · Transfers · Lookup · Issues · Profile |
| InventoryManager | Home · Components · Receipts · Audits · Profile |

Admin-only accounts are told to use the web app.

## Structure

```
lib/
  core/        api client (ApiResponse unwrap, paging), session (JWT in secure storage), models, theme, router
  features/
    auth/          login, forgot / reset password
    profile/       profile, edit profile + avatar upload, change password
    notifications/ list, filters, unread badge
    student/       student home
    components/    catalog + detail (stock per lab, specs, datasheet, tutorials)
    borrow/        my borrow requests, detail, extension request
    issues/        report issue, my reports, staff list + confirm / reject
    teams/         classes, team, invitations
    projects/      project detail, create / edit with AI suggestion, deliverables, final submission, lecturer review
    lecturer/      home, approvals (projects + extensions), classes, final submissions
    staff/         queue, handover (student card AI check), return, replace damaged, transfers, unit lookup
    inventory/     home, stock receipts + invoice, cabinet audits, stock and warranty reports
    reports/       borrowing reports (lecturer)
    realtime/      SignalR notifications and auto refresh
```
