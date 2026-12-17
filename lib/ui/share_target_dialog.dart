import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../models.dart';
import 'chat_list.dart' show DeviceAvatar;

/// 资源管理器右键「通过雨传发送」→ 居中选择联系人。
///
/// 为什么是居中对话框而不是底部弹层：桌面端底部弹层离鼠标太远、
/// 还容易被任务栏/窗口边缘裁掉；这个流程是「一次性投递」，居中面板
/// 让「选谁 → 发送」这条路径最短。
///
/// 交互契约：
/// - 在线设备排在前面（离线也能选，发送时会走离线补发队列）；
/// - 单击选中、双击直接发送；
/// - 键盘：↑/↓ 移动选中，Enter 发送，Esc 取消；
/// - 搜索框过滤显示名与设备原名。
///
/// 返回选中的 peerId；取消返回 null。
/// [summaryFiles] / [summaryText] 用于覆盖摘要来源：文件 TAB 的「转发」
/// 走的是它自己选中的文件，跟 AppState 的待分享清单无关。
Future<String?> showShareTargetDialog(
  BuildContext context, {
  List<String>? summaryFiles,
  String? summaryText,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (_) => ShareTargetDialog(
      summaryFiles: summaryFiles,
      summaryText: summaryText,
    ),
  );
}

class ShareTargetDialog extends StatefulWidget {
  const ShareTargetDialog({super.key, this.summaryFiles, this.summaryText});

  /// 摘要用的文件清单；null = 读 AppState 的待分享清单。
  final List<String>? summaryFiles;

  /// 摘要用的文本；null = 读 AppState 的待分享文本。
  final String? summaryText;

  @override
  State<ShareTargetDialog> createState() => _ShareTargetDialogState();
}

class _ShareTargetDialogState extends State<ShareTargetDialog> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _listScroll = ScrollController();

  /// 当前选中的 peerId（空 = 还没选）。
  String? _selected;

  /// 首次打开自动聚焦搜索框，但**不要**抢掉列表的键盘导航：
  /// 用户打字过滤、按 ↑↓ 移动、Enter 发送，全在同一个焦点链里完成。
  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_onQueryChanged);
    // 面板开着的时候，多选文件的兄弟进程还在陆续把文件交接进来。
    // 不监听的话摘要停在打开那一刻的数字，用户会以为只收到了一部分。
    AppState.instance.addListener(_onShareChanged);
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onShareChanged);
    _searchCtrl
      ..removeListener(_onQueryChanged)
      ..dispose();
    _searchFocus.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  /// 待发送清单变了（新文件交接进来）→ 刷新摘要里的「N 个文件 · 大小」。
  void _onShareChanged() {
    if (mounted) setState(() {});
  }

  void _onQueryChanged() {
    if (mounted) setState(() {});
  }

  /// 候选设备：在线优先，其次按显示名。
  List<LanDevice> _candidates() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final all = AppState.instance.conversations
        .map((c) => c.device)
        .where((d) =>
            q.isEmpty ||
            d.displayName.toLowerCase().contains(q) ||
            d.name.toLowerCase().contains(q))
        .toList();
    all.sort((a, b) {
      if (a.online != b.online) return a.online ? -1 : 1;
      return a.displayName.compareTo(b.displayName);
    });
    return all;
  }

  void _move(int delta) {
    final list = _candidates();
    if (list.isEmpty) return;
    final i = list.indexWhere((d) => d.id == _selected);
    final next = i < 0
        ? (delta > 0 ? 0 : list.length - 1)
        : (i + delta).clamp(0, list.length - 1);
    setState(() => _selected = list[next].id);
  }

  void _confirm() {
    final id = _selected;
    if (id == null) return;
    Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final list = _candidates();
    // 选中项被搜索过滤掉时不要让「发送」按钮指向一个看不见的设备。
    final hasSelection = list.any((d) => d.id == _selected);
    final size = MediaQuery.sizeOf(context);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.enter): _confirm,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _confirm,
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              // 高度跟随内容，但不超过窗口的 78%，避免小窗口里溢出。
              maxHeight: size.height * 0.78,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Header(onClose: () => Navigator.of(context).pop()),
                  _ShareSummary(
                    filesOverride: widget.summaryFiles,
                    textOverride: widget.summaryText,
                  ),
                  Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.4),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: TextField(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '搜索联系人',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        prefixIconConstraints:
                            const BoxConstraints(minWidth: 38, minHeight: 38),
                        suffixIcon: _searchCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close, size: 16),
                                splashRadius: 16,
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _searchFocus.requestFocus();
                                },
                              ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: list.isEmpty
                        ? _EmptyState(hasQuery: _searchCtrl.text.trim().isNotEmpty)
                        : ListView.builder(
                            controller: _listScroll,
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            itemCount: list.length,
                            itemBuilder: (context, i) {
                              final d = list[i];
                              return _ContactRow(
                                device: d,
                                selected: d.id == _selected,
                                onTap: () => setState(() => _selected = d.id),
                                onDoubleTap: () {
                                  setState(() => _selected = d.id);
                                  _confirm();
                                },
                              );
                            },
                          ),
                  ),
                  _Footer(
                    canSend: hasSelection,
                    onCancel: () => Navigator.of(context).pop(),
                    onSend: _confirm,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.send_rounded, size: 18, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '发送到设备',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '选择一台已配对的设备接收',
                  style: TextStyle(fontSize: 11.5, color: scheme.outline),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '取消 (Esc)',
            icon: const Icon(Icons.close, size: 18),
            color: scheme.outline,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

/// 待发送内容摘要：文件数 / 总大小 / 文本预览。
class _ShareSummary extends StatelessWidget {
  const _ShareSummary({this.filesOverride, this.textOverride});

  /// null = 读 AppState 的待分享清单（资源管理器那条路径）。
  final List<String>? filesOverride;
  final String? textOverride;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = AppState.instance;
    final files = filesOverride ?? state.pendingShareFiles;
    final text = textOverride ?? state.pendingShareText;

    // 只显示「多少个文件 + 总大小」：面板是选人用的，不是文件浏览器。
    // 之前会把第一个文件名摆出来（「xxx.mp4 等 3 项」），长文件名既挤又
    // 泄露内容，用户要确认发了什么，看文件 TAB 或发送后的气泡更合适。
    //
    // **文件夹单独算。** 待发送清单里放的是「用户选中的项」，可能是文件夹
    //（资源管理器右键目录发过来）。以前一律按 File(p).lengthSync() 求和，
    // 文件夹求不出大小、还一律写成「N 个文件」—— 用户看到「1 个文件」
    // 实际发的是一个文件夹，措辞和事实对不上。
    final parts = <String>[];
    if (files.isNotEmpty) {
      var fileCount = 0;
      var folderCount = 0;
      var bytes = 0;
      for (final p in files) {
        if (Directory(p).existsSync()) {
          folderCount++;
          // 文件夹按内部文件数累加大小，摘要才对得上「实际发出去多少」
          try {
            for (final e in Directory(p).listSync(recursive: true)) {
              if (e is File) bytes += e.lengthSync();
            }
          } catch (_) {
            // 没权限/被占用：大小算不出来，仍然计数
          }
          continue;
        }
        fileCount++;
        try {
          bytes += File(p).lengthSync();
        } catch (_) {
          // 文件在弹窗前被删/被移走：摘要里跳过，发送时另有报错
        }
      }
      final labels = <String>[];
      if (fileCount > 0) labels.add('$fileCount 个文件');
      if (folderCount > 0) labels.add('$folderCount 个文件夹');
      parts.add(labels.join('、'));
      if (bytes > 0) parts.add(formatBytes(bytes));
    }
    if (text.isNotEmpty) parts.add('文本 ${text.characters.length} 字');
    if (parts.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(Icons.attach_file, size: 15, color: scheme.outline),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                parts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContactRow extends StatefulWidget {
  const _ContactRow({
    required this.device,
    required this.selected,
    required this.onTap,
    required this.onDoubleTap,
  });

  final LanDevice device;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<_ContactRow> createState() => _ContactRowState();
}

class _ContactRowState extends State<_ContactRow> {
  bool _hovered = false;

  /// 上一次按下的时刻，用来自己判定双击。
  ///
  /// 不用 `GestureDetector.onDoubleTap`：它会让**单击**必须等双击判定超时
  /// （~300ms）才触发，选个联系人像卡了一下。这里单击立即选中，双击只是
  /// 在 300ms 内再来一次时额外发送 —— 不阻塞主路径。
  DateTime? _lastTapAt;

  void _handleTap() {
    final now = DateTime.now();
    final prev = _lastTapAt;
    _lastTapAt = now;
    widget.onTap();
    if (prev != null && now.difference(prev).inMilliseconds <= 300) {
      _lastTapAt = null;
      widget.onDoubleTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = widget.device;
    final bg = widget.selected
        ? scheme.primary.withValues(alpha: 0.10)
        : _hovered
            ? scheme.onSurface.withValues(alpha: 0.05)
            : Colors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.selected
                  ? scheme.primary.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              DeviceAvatar(device: d, radius: 17),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      d.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: d.online
                                ? const Color(0xFF10B981)
                                : scheme.outlineVariant,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '${d.online ? '在线' : '离线'} · ${d.platform == DevicePlatform.windows ? 'Windows' : 'Android'}'
                          '${d.online && d.rttMs > 0 ? ' · ${d.rttMs}ms' : ''}',
                          style:
                              TextStyle(fontSize: 11, color: scheme.outline),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: widget.selected ? 1 : 0,
                child: Icon(Icons.check_circle,
                    size: 18, color: scheme.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.hasQuery});

  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasQuery ? Icons.search_off : Icons.devices_other,
            size: 30,
            color: scheme.outline,
          ),
          const SizedBox(height: 10),
          Text(
            hasQuery ? '没有匹配的联系人' : '还没有可发送的设备',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hasQuery ? '换个关键词试试' : '先到「设备」页配对一台设备',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.canSend,
    required this.onCancel,
    required this.onSend,
  });

  final bool canSend;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            onPressed: onCancel,
            child: const Text('取消'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: canSend ? onSend : null,
            icon: const Icon(Icons.send, size: 16),
            label: const Text('发送'),
          ),
        ],
      ),
    );
  }
}
