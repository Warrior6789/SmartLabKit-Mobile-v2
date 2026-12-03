import 'dart:async';

import 'package:dio/dio.dart' show DioMediaType, FormData, MultipartFile;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';

class CategoryInfo {
  CategoryInfo(this.id, this.name);

  final String id;
  final String name;
}

final categoriesProvider = FutureProvider.autoDispose<List<CategoryInfo>>((ref) {
  return ref
      .watch(apiProvider)
      .getList('/api/categories', (j) => CategoryInfo(j['categoryId'] as String, j['categoryName'] as String));
});

typedef ComponentQuery = ({String search, String? categoryId, bool keptByLab, String? classId});

/// First page of the catalog; [PagedList] loads the rest on scroll.
final componentsProvider = FutureProvider.autoDispose.family<Paged<ComponentSummary>, ComponentQuery>((ref, query) {
  return _loadComponents(ref.watch(apiProvider), query, 1);
});

Future<Paged<ComponentSummary>> _loadComponents(ApiClient api, ComponentQuery query, int page) => api.getPaged(
  '/api/components',
  ComponentSummary.new,
  query: {'search': query.search, 'categoryId': query.categoryId, 'keptByLab': query.keptByLab && query.classId == null ? true : null, 'classId': query.classId, 'isActive': true},
  page: page,
  size: kPageSize,
);

final componentDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.watch(apiProvider).get('/api/components/$id') as Json;
});

final tutorialsProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, id) {
  return ref.watch(apiProvider).getList('/api/components/$id/tutorials', (j) => j);
});

Future<void> openUrl(BuildContext context, String? url) async {
  if (url == null || url.isEmpty) return;
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showMessage(context, 'Không mở được liên kết', error: true);
}

/// Whether the catalog shows a photo grid (default) or a compact list. Kept for the session, so the
/// choice survives switching tabs and opening the picker.
class CatalogListViewNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final catalogListViewProvider = NotifierProvider<CatalogListViewNotifier, bool>(CatalogListViewNotifier.new);

/// Catalog in the App Store style: live search, category capsules and a photo grid, or a compact list.
class ComponentCatalogScreen extends ConsumerStatefulWidget {
  const ComponentCatalogScreen({super.key, this.pickMode = false, this.keptByLab = false, this.classId});

  /// When true, tapping a component returns it to the caller instead of opening the detail.
  final bool pickMode;

  /// Picking for a project: only components some lab keeps, so they can be borrowed.
  final bool keptByLab;

  /// Picking for a project of this class: only the components on the list of the course's lab.
  final String? classId;

  @override
  ConsumerState<ComponentCatalogScreen> createState() => _ComponentCatalogScreenState();
}

class _ComponentCatalogScreenState extends ConsumerState<ComponentCatalogScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _categoryId;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Searches while typing, after a short pause, like Spotlight.
  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _open(ComponentSummary c) {
    if (widget.pickMode) {
      Navigator.pop(context, c);
    } else {
      context.push('/components/${c.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = (search: _query, categoryId: _categoryId, keptByLab: widget.keptByLab, classId: widget.classId);
    final value = ref.watch(componentsProvider(query));
    final categories = ref.watch(categoriesProvider).value ?? [];
    final asList = ref.watch(catalogListViewProvider);

    return Scaffold(
      appBar: widget.pickMode ? AppBar(title: const Text('Thêm linh kiện')) : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, widget.pickMode ? 16 : 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      controller: _search,
                      placeholder: 'Tìm theo tên hoặc mã',
                      style: AppText.body(),
                      onChanged: _onSearchChanged,
                      onSubmitted: (v) => setState(() => _query = v.trim()),
                      onSuffixTap: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: asList ? 'Xem dạng lưới' : 'Xem dạng danh sách',
                    onPressed: () => ref.read(catalogListViewProvider.notifier).toggle(),
                    icon: Icon(asList ? CupertinoIcons.square_grid_2x2 : CupertinoIcons.list_bullet),
                  ),
                  if (!widget.pickMode) const NotificationBell(),
                ],
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                children: [
                  CategoryPill(
                    'Tất cả',
                    selected: _categoryId == null,
                    onTap: () => setState(() => _categoryId = null),
                  ),
                  for (final c in categories)
                    CategoryPill(
                      c.name,
                      selected: _categoryId == c.id,
                      onTap: () => setState(() => _categoryId = c.id),
                    ),
                ],
              ),
            ),
            Expanded(
              child: AsyncBody<Paged<ComponentSummary>>(
                value: value,
                onRefresh: () async => ref.invalidate(componentsProvider(query)),
                builder: (page) {
                  if (page.items.isEmpty) {
                    return ListView(
                      children: [
                        const SizedBox(height: 60),
                        EmptyView(
                          _query.isEmpty ? 'Danh mục này chưa có linh kiện.' : 'Không có kết quả cho “$_query”.',
                          icon: CupertinoIcons.search,
                        ),
                      ],
                    );
                  }
                  return PagedList<ComponentSummary>(
                    firstPage: page,
                    loadPage: (p) => _loadComponents(ref.read(apiProvider), query, p),
                    build: (items) => [
                      if (asList)
                        GroupedSection(
                          dividerIndent: 72,
                          children: [for (final c in items) _ComponentListRow(c, onTap: () => _open(c))],
                        )
                      else
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: EdgeInsets.zero,
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 220,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.74,
                          ),
                          itemCount: items.length,
                          itemBuilder: (context, i) => ComponentTile(items[i], onTap: () => _open(items[i])),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CategoryPill extends StatelessWidget {
  const CategoryPill(this.label, {super.key, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 32),
        borderRadius: BorderRadius.circular(16),
        color: selected ? AppColors.primary : Colors.white,
        onPressed: onTap,
        child: Text(
          label,
          style: AppText.subhead(color: selected ? Colors.white : AppColors.label)
              .copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
        ),
      ),
    );
  }
}

/// Square photo on top, name and availability underneath. Also the grid form of the inventory Components tab,
/// which marks inactive components and shows a camera where the photo is missing.
class ComponentTile extends ConsumerWidget {
  const ComponentTile(this.c, {super.key, required this.onTap, this.markInactive = false, this.missingPhotoIcon});

  final ComponentSummary c;
  final VoidCallback onTap;

  /// Puts an "Inactive" badge on the photo of a component no longer in use.
  final bool markInactive;

  /// Icon shown when there is no photo; the default box when null.
  final IconData? missingPhotoIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inStock = c.borrowableQuantity > 0;
    // Stock is for the people who run the labs; students and lecturers are told nothing about it.
    final area = ref.watch(sessionProvider).user?.area;
    final showsAvailability = area == AppArea.labStaff || area == AppArea.inventory;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.lg)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _Photo(c.imageUrl, placeholderIcon: missingPhotoIcon),
                  if (markInactive && !c.isActive)
                    const Positioned(top: 8, left: 8, child: StatusBadge('Inactive')),
                ],
              ),
            ),
            // The name takes whatever height is left, so a two-line name plus the stock line never overflows the tile.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                child: Text(
                  c.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.subhead(color: AppColors.label).copyWith(fontWeight: FontWeight.w600, height: 1.25),
                ),
              ),
            ),
            if (showsAvailability)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: inStock ? AppColors.success : AppColors.danger,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        inStock ? 'Còn ${c.borrowableQuantity} ${c.unit}' : 'Hết hàng',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.footnote(color: inStock ? AppColors.textMuted : AppColors.danger),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small page-shaped thumbnail of a PDF's first page, sized like the other row icons.
class _PdfThumb extends StatelessWidget {
  const _PdfThumb(this.url);

  final String url;

  @override
  Widget build(BuildContext context) {
    const fallback = SettingsIcon(CupertinoIcons.doc_text_fill, AppColors.primary);
    return Container(
      width: 30,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFFD1D1D6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.network(url, fit: BoxFit.cover, alignment: Alignment.topCenter, errorBuilder: (_, _, _) => fallback),
    );
  }
}

/// List form of [ComponentTile]: small photo and name; staff also see what is left.
class _ComponentListRow extends ConsumerWidget {
  const _ComponentListRow(this.c, {required this.onTap});

  final ComponentSummary c;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final area = ref.watch(sessionProvider).user?.area;
    final showsAvailability = area == AppArea.labStaff || area == AppArea.inventory;
    final inStock = c.borrowableQuantity > 0;
    return GroupedRow(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(width: 44, height: 44, child: _Photo(c.imageUrl, iconSize: 22)),
      ),
      title: c.name,
      subtitle: showsAvailability ? (inStock ? 'Còn ${c.borrowableQuantity} ${c.unit}' : 'Hết hàng') : null,
      onTap: onTap,
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo(this.url, {this.iconSize = 40, this.placeholderIcon});

  final String? url;
  final double iconSize;
  final IconData? placeholderIcon;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: const Color(0xFFF2F2F7),
      child: Center(
        child: Icon(placeholderIcon ?? CupertinoIcons.cube_box, size: iconSize, color: const Color(0xFFC7C7CC)),
      ),
    );
    if (url == null) return placeholder;
    return ColoredBox(
      color: const Color(0xFFF2F2F7),
      child: Image.network(url!, fit: BoxFit.cover, errorBuilder: (_, _, _) => placeholder),
    );
  }
}

/// Product page: photo carousel, name, availability, then grouped sections like iOS Settings > About.
class ComponentDetailScreen extends ConsumerWidget {
  const ComponentDetailScreen({super.key, required this.id});

  final String id;

  /// Same limit as the backend validator (UploadDatasheetRequestValidator).
  static const _maxDatasheetBytes = 10 * 1024 * 1024;

  /// Picks a PDF and uploads it as the datasheet, replacing the current one (`PUT /api/components/{id}/datasheet`).
  Future<void> _uploadDatasheet(BuildContext context, WidgetRef ref) async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    final file = files.isEmpty ? null : files.first;
    if (file == null || !context.mounted) return;
    final bytes = await file.readAsBytes();
    if (!context.mounted) return;
    if (bytes.length > _maxDatasheetBytes) {
      showMessage(context, 'Datasheet tối đa 10 MB', error: true);
      return;
    }
    final name = file.name.toLowerCase().endsWith('.pdf') ? file.name : '${file.name}.pdf';
    showMessage(context, 'Đang tải datasheet lên…');
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).put(
        '/api/components/$id/datasheet',
        body: FormData.fromMap({
          // The API checks both the .pdf extension and the application/pdf content type.
          'file': MultipartFile.fromBytes(bytes, filename: name, contentType: DioMediaType('application', 'pdf')),
        }),
      );
    }, success: 'Đã tải datasheet lên');
    if (ok) ref.invalidate(componentDetailProvider(id));
  }

  /// Managers: open, replace or remove the datasheet. Everyone else just opens it.
  Future<void> _datasheetActions(BuildContext context, WidgetRef ref, String url, bool canManage) async {
    if (!canManage) return openUrl(context, url);
    final action = await pickOption<String>(
      context,
      title: 'Datasheet',
      options: const [
        SheetOption('Mở datasheet', 'open'),
        SheetOption('Thay file PDF khác', 'replace'),
        SheetOption('Xóa datasheet', 'delete', danger: true),
      ],
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'open':
        await openUrl(context, url);
      case 'replace':
        await _uploadDatasheet(context, ref);
      case 'delete':
        final sure = await confirmAction(context, 'Xóa datasheet của linh kiện này?', confirm: 'Xóa');
        if (!sure || !context.mounted) return;
        final ok = await runAction(context, () async {
          await ref.read(apiProvider).delete('/api/components/$id/datasheet');
        }, success: 'Đã xóa datasheet');
        if (ok) ref.invalidate(componentDetailProvider(id));
    }
  }

  /// Read / watch a tutorial; its author (or an admin) can also edit or delete it.
  Future<void> _tutorialActions(BuildContext context, WidgetRef ref, Json t) async {
    final user = ref.read(sessionProvider).user!;
    final mine = t['authorId'] == user.userId || user.hasRole(Roles.admin);
    final canWrite = user.can(Permissions.tutorialManage);
    final action = await pickOption<String>(
      context,
      title: t['title'] as String,
      message: (t['content'] as String?)?.trim(),
      options: [
        if (t['videoUrl'] != null) const SheetOption('Xem video', 'video'),
        if (canWrite && mine) const SheetOption('Sửa', 'edit'),
        if (canWrite && mine) const SheetOption('Xóa', 'delete', danger: true),
      ],
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'video':
        await openUrl(context, t['videoUrl'] as String);
      case 'edit':
        await context.push('/components/$id/tutorials/edit', extra: t);
        ref.invalidate(tutorialsProvider(id));
      case 'delete':
        final sure = await confirmAction(context, 'Xóa "${t['title']}"?', confirm: 'Xóa');
        if (!sure || !context.mounted) return;
        final ok = await runAction(context, () async {
          await ref.read(apiProvider).delete('/api/components/$id/tutorials/${t['tutorialId']}');
        }, success: 'Đã xoá bài hướng dẫn');
        if (ok) ref.invalidate(tutorialsProvider(id));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(componentDetailProvider(id));
    final area = ref.watch(sessionProvider).user?.area;
    final canManage = ref.watch(sessionProvider).user?.can(Permissions.componentManage) ?? false;
    // Students and lecturers do not choose a lab: the system does.
    final showsLabs = area == AppArea.labStaff || area == AppArea.inventory;
    final canWriteTutorials = ref.watch(sessionProvider).user?.can(Permissions.tutorialManage) ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Linh kiện')),
      body: AsyncBody<Json>(
        value: value,
        onRefresh: () async => ref.invalidate(componentDetailProvider(id)),
        builder: (c) {
          final images = parseList(c['images'], (j) => j['imageUrl'] as String);
          final specs = parseList(c['specs'], (j) => j);
          final stocks = parseList(c['stocks'], (j) => j);
          final tutorialsValue = ref.watch(tutorialsProvider(id));
          final tutorials = tutorialsValue.value ?? [];
          // The API lists stock per cabinet; people think in labs.
          final perLab = <String, int>{};
          for (final s in stocks) {
            final lab = '${s['roomCode']} · ${s['roomName']}';
            perLab[lab] = (perLab[lab] ?? 0) + (s['availableQuantity'] as int);
          }
          final inCabinets = perLab.values.fold<int>(0, (sum, n) => sum + n);
          final borrowable = c['borrowableQuantity'] as int? ?? inCabinets;
          // Units still in the cabinets but held for approved requests, so "Còn" is lower than the lab total.
          final reserved = inCabinets - borrowable;
          final description = (c['description'] as String?)?.trim() ?? '';
          final datasheetUrl = c['datasheetUrl'] as String?;
          final datasheetPreview = c['datasheetPreviewUrl'] as String?;
          final inStock = borrowable > 0;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: AspectRatio(aspectRatio: 4 / 3, child: _Carousel(images)),
              ),
              const SizedBox(height: 16),
              Text(c['componentName'] as String, style: AppText.title().copyWith(fontSize: 24)),
              const SizedBox(height: 2),
              Text('${c['shortCode'] ?? c['componentCode']} · ${c['categoryName']}', style: AppText.subhead()),
              if (showsLabs) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _Badge(
                      inStock ? 'Còn $borrowable' : 'Hết hàng',
                      inStock ? AppColors.success : AppColors.danger,
                    ),
                    if (reserved > 0) _Badge('Đang giữ chỗ: $reserved (trong tủ: $inCabinets)', AppColors.warning),
                  ],
                ),
              ],
              if (description.isNotEmpty) ...[const SizedBox(height: 14), Text(description, style: AppText.body())],
              if (canManage) ...[
                const SectionCaption('Quản lý'),
                GroupedSection(
                  children: [
                    GroupedRow(
                      leading: const SettingsIcon(CupertinoIcons.photo_fill_on_rectangle_fill, AppColors.success),
                      title: 'Ảnh',
                      subtitle: images.isEmpty
                          ? 'Chưa có ảnh. Sinh viên sẽ thấy ảnh mặc định trong danh mục.'
                          : '${images.length} ảnh · thêm, xem hoặc xóa',
                      onTap: () async {
                        await context.push('/components/$id/photos');
                        ref.invalidate(componentDetailProvider(id));
                      },
                    ),
                  ],
                ),
              ],
              if (showsLabs && perLab.isNotEmpty) ...[
                const SectionCaption('Tồn theo lab'),
                GroupedSection(
                  children: [
                    for (final lab in perLab.entries)
                      GroupedRow(
                        title: lab.key,
                        trailing: Text(
                          lab.value > 0 ? '${lab.value}' : 'Không có',
                          style: AppText.body(color: lab.value > 0 ? AppColors.textMuted : AppColors.danger),
                        ),
                      ),
                  ],
                ),
              ],
              if (specs.isNotEmpty) ...[
                const SectionCaption('Thông số'),
                GroupedSection(
                  children: [
                    for (final s in specs)
                      ValueRow(s['specKey'] as String, '${s['specValue']} ${(s['unit'] as String?) ?? ''}'.trim()),
                  ],
                ),
              ],
              // Datasheet and tutorials in one section, always shown, so students can tell "nothing yet"
              // from a section that failed to load.
              ...[
                const SectionCaption('Tài liệu & hướng dẫn'),
                GroupedSection(
                  dividerIndent: 58,
                  children: [
                    if (datasheetUrl != null)
                      GroupedRow(
                        // First page of an uploaded PDF as a small thumbnail; a pasted link has no preview.
                        leading: datasheetPreview == null
                            ? const SettingsIcon(CupertinoIcons.doc_text_fill, AppColors.primary)
                            : _PdfThumb(datasheetPreview),
                        title: 'Datasheet',
                        subtitle: canManage ? 'PDF · mở, thay tệp hoặc xóa' : 'PDF · bấm để mở',
                        onTap: () => _datasheetActions(context, ref, datasheetUrl, canManage),
                      )
                    else if (canManage)
                      GroupedRow(
                        leading: const SettingsIcon(CupertinoIcons.doc_text_fill, AppColors.primary),
                        title: 'Tải datasheet lên',
                        subtitle: 'File PDF, tối đa 10 MB',
                        titleColor: AppColors.primary,
                        onTap: () => _uploadDatasheet(context, ref),
                      ),
                    if (tutorialsValue.isLoading && !tutorialsValue.hasValue)
                      const Padding(padding: EdgeInsets.all(16), child: CupertinoActivityIndicator())
                    else if (tutorialsValue.hasError && !tutorialsValue.hasValue)
                      GroupedRow(
                        title: 'Không tải được hướng dẫn',
                        subtitle: 'Bấm để thử lại',
                        titleColor: AppColors.danger,
                        onTap: () => ref.invalidate(tutorialsProvider(id)),
                      )
                    else if (tutorials.isEmpty && !canWriteTutorials)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          datasheetUrl == null
                              ? 'Chưa có tài liệu hay hướng dẫn cho linh kiện này.'
                              : 'Chưa có bài hướng dẫn cho linh kiện này.',
                          style: AppText.subhead(),
                        ),
                      ),
                    for (final t in tutorials)
                      GroupedRow(
                        leading: SettingsIcon(
                          t['videoUrl'] == null ? CupertinoIcons.book_fill : CupertinoIcons.play_fill,
                          t['videoUrl'] == null ? AppColors.warning : AppColors.danger,
                        ),
                        title: t['title'] as String,
                        // No author: who wrote a guide doesn't matter to the reader.
                        subtitle: (t['content'] as String?)?.trim().isNotEmpty == true
                            ? (t['content'] as String).trim()
                            : (t['videoUrl'] == null ? null : 'Video hướng dẫn'),
                        onTap: () => _tutorialActions(context, ref, t),
                      ),
                    if (canWriteTutorials)
                      GroupedRow(
                        leading: const SettingsIcon(CupertinoIcons.plus, AppColors.primary),
                        title: 'Thêm hướng dẫn',
                        titleColor: AppColors.primary,
                        onTap: () async {
                          await context.push('/components/$id/tutorials/edit');
                          ref.invalidate(tutorialsProvider(id));
                        },
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Swipeable photos with page dots; a placeholder when there are none.
class _Carousel extends StatefulWidget {
  const _Carousel(this.images);

  final List<String> images;

  @override
  State<_Carousel> createState() => _CarouselState();
}

class _CarouselState extends State<_Carousel> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) return const _Photo(null);
    return Stack(
      children: [
        PageView(
          onPageChanged: (i) => setState(() => _page = i),
          children: [for (final url in widget.images) _Photo(url)],
        ),
        if (widget.images.length > 1)
          Positioned(
            bottom: 10,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < widget.images.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _page ? Colors.white : Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Write or edit a tutorial of a component (lecturers and admins with TUTORIAL_MANAGE).
class TutorialFormScreen extends ConsumerStatefulWidget {
  const TutorialFormScreen({super.key, required this.componentId, this.initial});

  final String componentId;
  final Json? initial;

  @override
  ConsumerState<TutorialFormScreen> createState() => _TutorialFormScreenState();
}

class _TutorialFormScreenState extends ConsumerState<TutorialFormScreen> {
  late final _title = TextEditingController(text: widget.initial?['title'] as String?);
  late final _content = TextEditingController(text: widget.initial?['content'] as String?);
  late final _video = TextEditingController(text: widget.initial?['videoUrl'] as String?);
  bool _saving = false;
  ApiException? _error;

  bool get _editing => widget.initial != null;

  @override
  void dispose() {
    for (final c in [_title, _content, _video]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final video = _video.text.trim();
    final problem = _title.text.trim().isEmpty
        ? 'Nhập tiêu đề'
        : _content.text.trim().isEmpty
        ? 'Nhập nội dung hướng dẫn'
        : video.isNotEmpty && !(Uri.tryParse(video)?.hasScheme ?? false)
        ? 'Link video phải bắt đầu bằng https://'
        : null;
    if (problem != null) return setState(() => _error = ApiException(problem));
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'title': _title.text.trim(),
      'content': _content.text.trim(),
      'videoUrl': video.isEmpty ? null : video,
    };
    try {
      final api = ref.read(apiProvider);
      final base = '/api/components/${widget.componentId}/tutorials';
      if (_editing) {
        await api.put('$base/${widget.initial!['tutorialId']}', body: body);
      } else {
        await api.post(base, body: body);
      }
      if (!mounted) return;
      ref.invalidate(tutorialsProvider(widget.componentId));
      showMessage(context, _editing ? 'Đã lưu bài hướng dẫn' : 'Đã thêm bài hướng dẫn');
      closePage(context);
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Sửa hướng dẫn' : 'Hướng dẫn mới'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(right: 16, left: 8),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const CupertinoActivityIndicator()
                : Text('Lưu', style: AppText.headline(color: AppColors.primary)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!.errors.isEmpty ? _error!.message : _error!.errors.values.expand((m) => m).join('\n'),
                style: AppText.subhead(color: AppColors.danger),
              ),
            ),
          const SectionCaption('Tiêu đề'),
          TextField(
            controller: _title,
            decoration: const InputDecoration(hintText: 'Ví dụ: Đọc DHT22 bằng ESP32'),
          ),
          const SectionCaption('Nội dung'),
          TextField(
            controller: _content,
            minLines: 6,
            maxLines: 14,
            decoration: const InputDecoration(hintText: 'Cách đấu dây, code mẫu, lỗi thường gặp…'),
          ),
          const SectionCaption('Link video (không bắt buộc)'),
          TextField(
            controller: _video,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'https://youtube.com/…'),
          ),
          const SectionFooter('Sinh viên xem hướng dẫn ở trang linh kiện trong danh mục.'),
        ],
      ),
    );
  }
}

/// Small rounded label under the component name.
class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text, style: AppText.footnote(color: color, weight: FontWeight.w600)),
    );
  }
}
