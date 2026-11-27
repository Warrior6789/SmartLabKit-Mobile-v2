import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import 'components_screens.dart';

/// Same limits as the backend validator (UploadComponentImageRequestValidator).
const _maxBytes = 5 * 1024 * 1024;
const _allowedExtensions = {'jpg', 'jpeg', 'png', 'webp'};

/// All components, including inactive ones, so managers can photograph everything.
/// First page; [PagedList] loads the rest on scroll.
final manageComponentsProvider = FutureProvider.autoDispose.family<Paged<ComponentSummary>, ComponentQuery>((ref, q) {
  return _loadManaged(ref.watch(apiProvider), q, 1);
});

Future<Paged<ComponentSummary>> _loadManaged(ApiClient api, ComponentQuery q, int page) => api.getPaged(
      '/api/components',
      ComponentSummary.new,
      query: {'search': q.search, 'categoryId': q.categoryId},
      page: page,
      size: kPageSize,
    );

/// Inventory "Components" tab (or a page opened from Profile): every component with its main photo, filtered by
/// category on the server. Rows without a photo show a camera placeholder. Opens the component page, which links to its photos.
class ManageComponentsScreen extends ConsumerStatefulWidget {
  const ManageComponentsScreen({super.key});

  @override
  ConsumerState<ManageComponentsScreen> createState() => _ManageComponentsScreenState();
}

class _ManageComponentsScreenState extends ConsumerState<ManageComponentsScreen> {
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

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = (search: _query, categoryId: _categoryId, keptByLab: false, classId: null);
    final value = ref.watch(manageComponentsProvider(q));
    final categories = ref.watch(categoriesProvider).value ?? [];
    // Same grid / list choice as the catalog of the other roles.
    final asList = ref.watch(catalogListViewProvider);
    // Tab: no title, search + bell on one row. Opened from Profile: a page with a back button.
    final pushed = context.canPop();
    return Scaffold(
      appBar: pushed ? AppBar(title: const Text('Linh kiện')) : null,
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, pushed ? 4 : MediaQuery.paddingOf(context).top + 8, pushed ? 16 : 4, 0),
            child: Row(children: [
              Expanded(
                child: CupertinoSearchTextField(
                  controller: _search,
                  placeholder: 'Tìm theo tên hoặc mã',
                  style: AppText.body(),
                  onChanged: _onSearchChanged,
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
              if (!pushed) const NotificationBell(),
            ]),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              children: [
                CategoryPill('Tất cả', selected: _categoryId == null, onTap: () => setState(() => _categoryId = null)),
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
              onRefresh: () async => ref.invalidate(manageComponentsProvider(q)),
              builder: (page) => PagedList<ComponentSummary>(
                firstPage: page,
                loadPage: (p) => _loadManaged(ref.read(apiProvider), q, p),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                header: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text('${page.totalCount} linh kiện, kể cả ngừng dùng',
                        style: AppText.footnote()),
                  ),
                ],
                build: (items) {
                  if (items.isEmpty) {
                    return [
                      const SizedBox(height: 60),
                      EmptyView(
                        _query.isEmpty ? 'Danh mục này chưa có linh kiện.' : 'Không có kết quả cho “$_query”.',
                        icon: CupertinoIcons.search,
                      ),
                    ];
                  }
                  Future<void> open(ComponentSummary c) async {
                    await context.push('/components/${c.id}');
                    ref.invalidate(manageComponentsProvider(q));
                  }

                  if (!asList) {
                    return [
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
                        itemBuilder: (context, i) => ComponentTile(
                          items[i],
                          markInactive: true,
                          missingPhotoIcon: CupertinoIcons.camera,
                          onTap: () => open(items[i]),
                        ),
                      ),
                    ];
                  }
                  return [
                    GroupedSection(
                      dividerIndent: 72,
                      children: [
                        for (final c in items)
                          GroupedRow(
                            leading: _Thumb(c.imageUrl),
                            title: c.name,
                            // Inactive ones are listed too (the home tile counts only active), so mark them.
                            // A missing photo already shows as the camera placeholder thumbnail.
                            trailing: c.isActive ? null : const StatusBadge('Inactive'),
                            onTap: () => open(c),
                          ),
                      ],
                    ),
                  ];
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb(this.url);

  final String? url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 44,
        height: 44,
        child: url == null
            ? const ColoredBox(
                color: Color(0xFFE5E5EA),
                child: Icon(CupertinoIcons.camera, color: Color(0xFFAEAEB2), size: 20),
              )
            : Image.network(url!, fit: BoxFit.cover),
      ),
    );
  }
}

/// Photos of one component: grid with Primary / Pinout labels, add (camera or several from the library), view, delete.
class ComponentPhotosScreen extends ConsumerStatefulWidget {
  const ComponentPhotosScreen({super.key, required this.componentId});

  final String componentId;

  @override
  ConsumerState<ComponentPhotosScreen> createState() => _ComponentPhotosScreenState();
}

class _ComponentPhotosScreenState extends ConsumerState<ComponentPhotosScreen> {
  /// "2 / 5" while uploading, null otherwise.
  String? _progress;

  String get _id => widget.componentId;

  void _reload() {
    ref.invalidate(componentDetailProvider(_id));
    ref.invalidate(componentsProvider);
  }

  Future<void> _add() async {
    final source = await pickOption<ImageSource>(
      context,
      title: 'Thêm ảnh',
      options: const [
        SheetOption('Chụp ảnh', ImageSource.camera),
        SheetOption('Chọn từ thư viện', ImageSource.gallery),
      ],
    );
    if (source == null || !mounted) return;

    final picker = ImagePicker();
    final List<XFile> files;
    if (source == ImageSource.camera) {
      final f = await picker.pickImage(source: source, maxWidth: 2000, imageQuality: 85);
      files = [?f];
    } else {
      files = await picker.pickMultiImage(maxWidth: 2000, imageQuality: 85);
    }
    if (files.isEmpty || !mounted) return;

    final type = await pickOption<String>(
      context,
      title: files.length == 1 ? 'Ảnh này là gì?' : '${files.length} ảnh này là gì?',
      options: const [
        SheetOption('Ảnh sản phẩm', 'Product'),
        SheetOption('Sơ đồ chân', 'Pinout'),
      ],
    );
    if (type == null || !mounted) return;
    await _upload(files, type);
  }

  Future<void> _upload(List<XFile> files, String type) async {
    final api = ref.read(apiProvider);
    var done = 0;
    final failed = <String>[];
    for (var i = 0; i < files.length; i++) {
      if (!mounted) return;
      setState(() => _progress = '${i + 1} / ${files.length}');
      final f = files[i];
      try {
        final bytes = await f.readAsBytes();
        if (bytes.length > _maxBytes) {
          failed.add('${f.name}: lớn hơn 5 MB');
          continue;
        }
        final (name, mime) = _fileInfo(f);
        await api.post(
          '/api/components/$_id/images',
          body: FormData.fromMap({
            'file': MultipartFile.fromBytes(bytes, filename: name, contentType: DioMediaType.parse(mime)),
            'imageType': type,
          }),
        );
        done++;
      } on ApiException catch (e) {
        failed.add('${f.name}: ${e.message}');
      }
    }
    if (!mounted) return;
    setState(() => _progress = null);
    _reload();
    if (failed.isEmpty) {
      showMessage(context, done == 1 ? 'Đã tải lên 1 ảnh' : 'Đã tải lên $done ảnh');
    } else {
      showMessage(context, 'Tải lên $done/${files.length} ảnh. Lỗi: ${failed.join('; ')}', error: true);
    }
  }

  /// A file name with an extension the backend accepts, and the matching image MIME type.
  (String, String) _fileInfo(XFile f) {
    var name = f.name.isEmpty ? 'photo.jpg' : f.name;
    var ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (!_allowedExtensions.contains(ext)) {
      // Camera / web picks can come without an extension (or as HEIC re-encoded to JPEG by image_picker).
      ext = switch (f.mimeType) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        _ => 'jpg',
      };
      name = '${name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name}.$ext';
    }
    final mime = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    return (name, mime);
  }

  Future<void> _actions(Json image) async {
    final action = await pickOption<String>(
      context,
      title: image['isPrimary'] == true ? 'Ảnh chính' : 'Ảnh ${image['imageType']}',
      options: const [
        SheetOption('Xem', 'view'),
        SheetOption('Xóa ảnh', 'delete', danger: true),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'view') {
      await Navigator.of(context).push(
        CupertinoPageRoute<void>(fullscreenDialog: true, builder: (_) => _PhotoViewer(image['imageUrl'] as String)),
      );
      return;
    }
    final sure = await confirmAction(
      context,
      image['isPrimary'] == true
          ? 'Xóa ảnh chính? Sinh viên đang thấy ảnh này trong danh mục.'
          : 'Xóa ảnh này?',
      confirm: 'Xóa',
    );
    if (!sure || !mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).delete('/api/components/$_id/images/${image['imageId']}');
    }, success: 'Đã xoá ảnh');
    if (ok) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(componentDetailProvider(_id));
    final busy = _progress != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ảnh'),
        actions: [
          IconButton(
            tooltip: 'Thêm ảnh',
            onPressed: busy ? null : _add,
            icon: const Icon(CupertinoIcons.plus),
          ),
        ],
      ),
      body: Stack(
        children: [
          AsyncBody<Json>(
            value: value,
            onRefresh: () async => _reload(),
            builder: (c) {
              final images = parseList(c['images'], (j) => j)
                ..sort((a, b) => (b['isPrimary'] == true ? 1 : 0) - (a['isPrimary'] == true ? 1 : 0));
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                children: [
                  Text(c['componentName'] as String, style: AppText.title().copyWith(fontSize: 24)),
                  Text('${c['shortCode'] ?? c['componentCode']} · ${c['categoryName']}', style: AppText.subhead()),
                  SectionCaption('${images.length} ảnh'),
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    children: [
                      for (final img in images) _PhotoTile(img, onTap: busy ? null : () => _actions(img)),
                      _AddTile(onTap: busy ? null : _add),
                    ],
                  ),
                  const SectionFooter(
                    'Ảnh JPG, PNG hoặc WEBP tối đa 5 MB. Ảnh đầu tiên là ảnh chính hiện trong danh mục.'
                    'Bấm vào ảnh để xem hoặc xóa.',
                  ),
                ],
              );
            },
          ),
          if (busy)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CupertinoActivityIndicator(radius: 14),
                        const SizedBox(height: 12),
                        Text('Đang tải lên $_progress', style: AppText.headline()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile(this.image, {required this.onTap});

  final Json image;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final primary = image['isPrimary'] == true;
    final pinout = image['imageType'] == 'Pinout';
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.white,
              child: Image.network(
                image['imageUrl'] as String,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(CupertinoIcons.exclamationmark_triangle, color: AppColors.textMuted),
              ),
            ),
            if (primary || pinout)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: primary ? AppColors.primary : Colors.black54,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    primary ? 'Ảnh chính' : 'Pinout',
                    style: AppText.footnote(color: Colors.white, weight: FontWeight.w600).copyWith(fontSize: 11),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.primary.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(CupertinoIcons.camera_fill, color: AppColors.primary, size: 26),
            const SizedBox(height: 6),
            Text('Thêm', style: AppText.subhead(color: AppColors.primary).copyWith(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

/// Full-screen photo with pinch to zoom, like Photos.
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer(this.url);

  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        leading: CupertinoButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Xong', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
        leadingWidth: 80,
      ),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(child: Image.network(url, fit: BoxFit.contain)),
      ),
    );
  }
}
