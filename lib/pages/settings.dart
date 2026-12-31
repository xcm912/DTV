import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../services/config_service.dart';
import '../services/crash_log.dart';
import '../services/player_kernel.dart';
import '../services/hls_ad_rules.dart';
import '../services/subscription_service.dart';
import '../services/update_service.dart';
import '../providers/settings_provider.dart';
import '../providers/android_tv_provider.dart';
import '../widgets/zen_ui.dart';
import '../widgets/remote_action.dart';
import '../widgets/edit_dialog.dart';
import 'source_manage.dart';
import 'category_manage.dart';
import 'live_manage.dart';
import 'subscription_manage.dart';
import 'tvbox.dart';
import 'tmdb_settings.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  String _doubanProxy = 'tencent-cmlius';
  String _doubanImageProxy = 'cmliussss-cdn-tencent';
  bool _isTeenageMode = false;
  String _version = 'v1.0.0';
  PlayerKernel _kernel = PlayerKernelStore.current;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadVersion();
    PlayerKernelStore.load().then((k) { if (mounted) setState(() => _kernel = k); });
  }

  void _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) setState(() => _version = 'v${info.version}');
  }

  void _loadSettings() async {
    final service = ref.read(configServiceProvider);
    final doubanProxy = await service.getDoubanProxyType();
    final doubanImageProxy = await service.getDoubanImageProxyType();
    final teenageMode = await service.getTeenageMode();

    if (mounted) {
      setState(() {
        _doubanProxy = doubanProxy;
        _doubanImageProxy = doubanImageProxy;
        _isTeenageMode = teenageMode;
      });
    }
  }

  void _pushPage(Widget page) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final horizontalPadding = isPC ? 48.0 : 24.0;

    return ZenScaffold(
      body: CustomScrollView(
        slivers: [
          const ZenSliverAppBar(
            title: '设置',
            subtitle: '偏好设置与系统同步',
          ),

          // 2. 设置主体内容
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 8),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildSectionTitle('外观与偏好'),
                _buildSettingGroup([
                  _buildSelectionItem(
                    icon: LucideIcons.palette,
                    title: '主题模式',
                    value: _getThemeModeLabel(ref.watch(themeModelProvider)),
                    onTap: () => _showThemePicker(),
                  ),
                  _buildSelectionItem(
                    icon: LucideIcons.globe,
                    title: '豆瓣 API 代理',
                    value: _getProxyLabel(_doubanProxy),
                    onTap: () => _showProxyPicker(),
                  ),
                  _buildSelectionItem(
                    icon: LucideIcons.image,
                    title: '豆瓣图片代理',
                    value: _getImageProxyLabel(_doubanImageProxy),
                    onTap: () => _showImageProxyPicker(),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.userCheck,
                    title: '青少年模式',
                    onTap: () => _pushPage(const TeenageModeSettingsPage()),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.shieldCheck,
                    title: '广告拦截',
                    onTap: () => _pushPage(const AdBlockSettingsPage()),
                  ),
                  _buildSelectionItem(
                    icon: LucideIcons.playCircle,
                    title: '播放器设置',
                    value: _kernel.label,
                    showDivider: false,
                    onTap: _showKernelPicker,
                  ),
                ]),

                _buildSectionTitle('数据源管理'),
                _buildSettingGroup([
                  _buildNavigationItem(
                    icon: LucideIcons.database,
                    title: '视频源管理',
                    onTap: () => _pushPage(const SourceManagePage()),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.layers,
                    title: '分类映射管理',
                    onTap: () => _pushPage(const CategoryManagePage()),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.tv,
                    title: '直播源管理',
                    onTap: () => _pushPage(const LiveManagePage()),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.layers,
                    title: '增强功能',
                    onTap: () => _pushPage(const EnhancedSourcesPage()),
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.image,
                    title: 'TMDB 设置',
                    showDivider: false,
                    onTap: () => _pushPage(const TmdbSettingsPage()),
                  ),
                ]),

                _buildSectionTitle('配置同步'),
                _buildSettingGroup([
                  _buildNavigationItem(
                    icon: LucideIcons.refreshCw,
                    title: '订阅管理',
                    onTap: () => _pushPage(const SubscriptionManagePage()),
                  ),
                  _buildActionItem(
                    icon: LucideIcons.fileJson,
                    title: '从 JSON 导入',
                    onTap: _showJsonImport,
                  ),
                  _buildActionItem(
                    icon: LucideIcons.share,
                    title: '导出完整配置',
                    showDivider: false,
                    onTap: _exportConfig,
                  ),
                ]),

                _buildSectionTitle('高级设置'),
                _buildSettingGroup([
                  _buildActionItem(
                    icon: LucideIcons.trash2,
                    title: '清除所有数据并重置',
                    onTap: _showClearDataConfirm,
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.shieldAlert,
                    title: '免责声明',
                    onTap: _showDisclaimer,
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.fileWarning,
                    title: '崩溃日志',
                    onTap: _showCrashLog,
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.heartHandshake,
                    title: '开源鸣谢',
                    onTap: _showAcknowledgements,
                  ),
                  _buildNavigationItem(
                    icon: LucideIcons.info,
                    title: '关于 DTV',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_version, style: TextStyle(color: Theme.of(context).colorScheme.secondary, fontSize: 13)),
                        const SizedBox(width: 8),
                        Icon(LucideIcons.chevronRight, size: 14, color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.5)),
                      ],
                    ),
                    showDivider: false,
                    onTap: () => UpdateService.checkUpdate(context, showNoUpdate: true),
                  ),
                ]),

                const SizedBox(height: 120),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  // --- 组件构建方法 ---

  void _showKernelPicker() async {
    final options = playerKernelsFor(defaultTargetPlatform);
    final selected = await showDialog<PlayerKernel>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('播放器设置'),
        children: [
          for (final kernel in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, kernel),
              child: Row(
                children: [
                  Icon(
                    kernel == _kernel
                        ? LucideIcons.checkCircle2
                        : LucideIcons.circle,
                    size: 18,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(kernel.label,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600)),
                        Text(kernel.description,
                            style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context)
                                    .colorScheme
                                    .secondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 4),
            child: Text('切换后下次播放生效，正在播放的不受影响。',
                style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
    if (selected != null && selected != _kernel) {
      await PlayerKernelStore.save(selected);
      if (mounted) setState(() => _kernel = selected);
    }
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 32, 0, 12),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.8),
        ),
      ),
    );
  }

  Widget _buildSettingGroup(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildBaseItem({
    Key? key,
    required IconData icon,
    required String title,
    Widget? trailing,
    VoidCallback? onTap,
    bool showDivider = true,
  }) {
    return TvFocusBorder(
      key: key,
      borderRadius: 0,
      child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        // TV focus is the blue outline from TvFocusBorder (transparent
        // interior); the theme focus fill is transparent on TV.
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (trailing != null) trailing,
                ],
              ),
            ),
            if (showDivider)
              Divider(
                height: 1,
                indent: 52,
                endIndent: 0,
                color: Theme.of(context).dividerColor,
              ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildSelectionItem({required IconData icon, required String title, required String value, required VoidCallback onTap, bool showDivider = true}) {
    return _buildBaseItem(
      icon: icon,
      title: title,
      onTap: onTap,
      showDivider: showDivider,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: TextStyle(color: Theme.of(context).colorScheme.secondary, fontSize: 13)),
          const SizedBox(width: 4),
          Icon(LucideIcons.chevronRight, size: 14, color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.5)),
        ],
      ),
    );
  }

  Widget _buildSwitchItem({required IconData icon, required String title, required bool value, required Function(bool) onChanged, bool showDivider = true}) {
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    return _buildBaseItem(
      icon: icon,
      title: title,
      showDivider: showDivider,
      // TV only: whole row is the single focus/tap target and the
      // switch is display-only so remote traversal doesn't stop on a
      // tiny thumb. Windows/iOS/phone keep the original switch-only
      // tap/focus target.
      onTap: isTv ? () => onChanged(!value) : null,
      trailing: IgnorePointer(
        ignoring: isTv,
        child: ExcludeFocus(
          excluding: isTv,
          child: ZenSwitch(
            value: value,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }

  Widget _buildNavigationItem({
    Key? key,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Widget? trailing,
    bool showDivider = true,
  }) {
    return _buildBaseItem(
      key: key,
      icon: icon,
      title: title,
      onTap: onTap,
      showDivider: showDivider,
      trailing: trailing ?? Icon(LucideIcons.chevronRight, size: 16, color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.5)),
    );
  }

  Widget _buildActionItem({required IconData icon, required String title, required VoidCallback onTap, bool showDivider = true}) {
    return _buildBaseItem(icon: icon, title: title, onTap: onTap, showDivider: showDivider);
  }

  Widget _buildInfoItem({required IconData icon, required String title, required String trailing, bool showDivider = true}) {
    return _buildBaseItem(
      icon: icon,
      title: title,
      showDivider: showDivider,
      trailing: Text(trailing, style: TextStyle(color: Theme.of(context).colorScheme.secondary, fontSize: 13)),
    );
  }

  // --- 数据转换与弹窗 ---

  String _getThemeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system: return '跟随系统';
      case ThemeMode.light: return '浅色';
      case ThemeMode.dark: return '深色';
    }
  }

  String _getProxyLabel(String val) {
    if (val == 'tencent-cmlius') return '腾讯云镜像';
    if (val == 'aliyun-cmlius') return '阿里云镜像';
    return '直连';
  }

  String _getImageProxyLabel(String val) {
    if (val == 'cmliussss-cdn-tencent') return '腾讯云 CDN';
    if (val == 'cmliussss-cdn-ali') return '阿里云 CDN';
    if (val == 'img3') return '豆瓣官方';
    return '直连';
  }

  void _showThemePicker() {
    _showSimplePicker('选择主题模式', {
      ThemeMode.system: '跟随系统',
      ThemeMode.light: '浅色',
      ThemeMode.dark: '深色',
    }, ref.read(themeModelProvider), (mode) {
      ref.read(themeModelProvider.notifier).setThemeMode(mode as ThemeMode);
    });
  }

  void _showProxyPicker() {
    _showSimplePicker('选择豆瓣 API 代理', {
      'tencent-cmlius': '腾讯云镜像',
      'aliyun-cmlius': '阿里云镜像',
      'none': '直连',
    }, _doubanProxy, (val) async {
      await ref.read(configServiceProvider).setDoubanProxyType(val as String);
      _loadSettings();
    });
  }

  void _showImageProxyPicker() {
    _showSimplePicker('选择图片代理', {
      'cmliussss-cdn-tencent': '腾讯云 CDN',
      'cmliussss-cdn-ali': '阿里云 CDN',
      'img3': '豆瓣官方',
      'direct': '直连',
    }, _doubanImageProxy, (val) async {
      await ref.read(configServiceProvider).setDoubanImageProxyType(val as String);
      _loadSettings();
    });
  }

  void _showKeywordsEditor() {
    final keywords = ref.read(filteredKeywordsProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('过滤关键字管理', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入关键字，用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：关键字之间使用中文或英文逗号分隔。开启青少年模式后，包含这些词的资源将被过滤。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(filteredKeywordsProvider.notifier).setKeywords(ConfigService.defaultKeywords);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(filteredKeywordsProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _showAdBlockMenu() {
    final theme = Theme.of(context);
    final isAdBlockEnabled = ref.watch(adBlockEnabledProvider);
    
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 24),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('广告拦截设置', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 24),
            _buildSwitchItem(
              icon: LucideIcons.shield,
              title: '开启广告拦截',
              value: isAdBlockEnabled,
              onChanged: (val) => ref.read(adBlockEnabledProvider.notifier).setEnabled(val),
            ),
            _buildNavigationItem(
              icon: LucideIcons.shieldAlert,
              title: '黑名单关键字',
              onTap: () {
                Navigator.pop(context);
                _showAdBlockKeywordsEditor();
              },
            ),
            _buildNavigationItem(
              icon: LucideIcons.shieldCheck,
              title: '白名单关键字',
              showDivider: false,
              onTap: () {
                Navigator.pop(context);
                _showAdBlockWhitelistEditor();
              },
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  void _showAdBlockKeywordsEditor() {
    final keywords = ref.read(adBlockKeywordsProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('广告拦截黑名单', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入广告特征关键字，用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：包含这些关键字的视频分片将被拦截。建议仅在正片中夹杂小广告时使用。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(adBlockKeywordsProvider.notifier).setKeywords(ConfigService.defaultAdKeywords);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(adBlockKeywordsProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _showAdBlockWhitelistEditor() {
    final keywords = ref.read(adBlockWhitelistProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('广告拦截白名单', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入正片特征关键字（如分辨率），用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：包含这些特征的 URL 将永远不会被作为广告拦截，用于修复误杀。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(adBlockWhitelistProvider.notifier).setKeywords(ConfigService.defaultAdWhitelist);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(adBlockWhitelistProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _showSimplePicker(String title, Map<dynamic, String> options, dynamic currentVal, Function(dynamic) onSelect) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 800 ||
        isTvMode(context, ref.read(androidTvProvider).value ?? false);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxWidth: isPC ? 500 : double.infinity,
        ),
        margin: isPC ? const EdgeInsets.only(bottom: 40) : EdgeInsets.zero,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: isPC ? BorderRadius.circular(28) : const BorderRadius.vertical(top: Radius.circular(32)),
          boxShadow: isPC ? [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 40)] : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isPC) 
              Container(
                margin: const EdgeInsets.only(top: 12),
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: theme.dividerColor, borderRadius: BorderRadius.circular(2)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
              child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: options.entries.map((e) {
                    final isSelected = e.key == currentVal;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: isSelected ? theme.colorScheme.primary : theme.colorScheme.onSurface.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            onSelect(e.key);
                            Navigator.pop(context);
                          },
                          splashColor: Colors.transparent,
                          highlightColor: Colors.transparent,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    e.value,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                      color: isSelected 
                                          ? (theme.brightness == Brightness.dark ? Colors.black : Colors.white) 
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                if (isSelected)
                                  Icon(
                                    LucideIcons.check, 
                                    size: 18, 
                                    color: theme.brightness == Brightness.dark ? Colors.black : Colors.white
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  // --- 逻辑操作 (保持原有) ---

  void _showJsonImport() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('导入 JSON 配置', style: TextStyle(fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          maxLines: 8,
          style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
          decoration: InputDecoration(
            hintText: '粘贴符合格式的 JSON...',
            filled: true,
            fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () async {
              try {
                final json = jsonDecode(controller.text);
                await ref.read(subscriptionServiceProvider).importFromJson(json);
                if (!mounted || !context.mounted) return;
                _loadSettings();
                Navigator.pop(context);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('解析失败: $e'), backgroundColor: Colors.redAccent, behavior: SnackBarBehavior.floating));
              }
            },
            child: const Text('导入'),
          ),
        ],
      ),
    );
  }

  void _exportConfig() async {
    final config = await ref.read(configServiceProvider).exportAll();
    await Clipboard.setData(ClipboardData(text: config));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('配置已复制到剪贴板'), behavior: SnackBarBehavior.floating));
    }
  }

  void _showCrashLog() async {
    final text = await CrashLog.read();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('崩溃日志'),
        width: 560,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: SelectableText(text, style: const TextStyle(fontSize: 11)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _showAcknowledgements() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('开源鸣谢'),
        content: const SingleChildScrollView(
          child: Text(
            'Bili音乐的页面形态与 Bilibili 公开 Web 接口用法参考了开源项目 '
            'AprDeci/bili-music（MIT License，Copyright (c) 2026 AprDec）。'
            'DTV 未使用其品牌素材。\n\n'
            'MIT License 全文见 https://github.com/AprDeci/bili-music',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _showDisclaimer() {
    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('免责声明'),
        width: 460,
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DTV 是一款纯粹的第三方聚合工具，致力于提升用户在不同平台上的视听体验。',
              style: TextStyle(fontSize: 14, height: 1.5),
            ),
            SizedBox(height: 16),
            Text('免责声明：', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text(
              '1. 本应用不提供任何内容源，所有内容均由用户自行配置。\n'
              '2. 应用对用户配置的内容不承担任何法律责任。\n'
              '3. 用户应当确保所使用的资源符合当地法律法规。',
              style: TextStyle(fontSize: 13, height: 1.6),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _showClearDataConfirm() {
    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('确认清除数据？'),
        content: const Text('此操作将抹除所有站点配置、直播订阅、历史记录及偏好设置。应用将恢复到初始状态并需要重新同意用户协议。'),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            backgroundColor: Colors.redAccent,
            onPressed: () async {
              await ref.read(configServiceProvider).clearAllData();
              exit(0); // 清除后退出，确保下次启动重新加载
            },
            child: const Text('确认清除并退出'),
          ),
        ],
      ),
    );
  }
}

class TeenageModeSettingsPage extends ConsumerWidget {
  const TeenageModeSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final horizontalPadding = isPC ? 48.0 : 24.0;
    final theme = Theme.of(context);
    final isTeenageMode = ref.watch(teenageModeProvider);

    return ZenScaffold(
      tvFirstFocus: true,
      body: CustomScrollView(
        slivers: [
          const ZenSliverAppBar(
            title: '青少年模式',
            subtitle: '为未成年人提供健康的观影环境',
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 16, horizontalPadding, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildSettingGroup(context, [
                  _buildSwitchItem(
                    context,
                    icon: LucideIcons.userCheck,
                    title: '开启青少年模式',
                    value: isTeenageMode,
                    onChanged: (val) => ref.read(teenageModeProvider.notifier).setEnabled(val),
                  ),
                  _buildNavigationItem(
                    context,
                    icon: LucideIcons.filter,
                    title: '内容过滤关键字',
                    showDivider: false,
                    onTap: () => _showKeywordsEditor(context, ref),
                  ),
                ]),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '模式说明：',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '1. 开启后，系统将根据设置的关键字自动过滤搜索结果和分类列表。\n'
                        '2. 建议家长根据实际情况调整过滤关键字。\n'
                        '3. 本功能通过本地算法实现，无法保证 100% 过滤，请配合监护使用。',
                        style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.secondary.withValues(alpha: 0.6),
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingGroup(BuildContext context, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildNavigationItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    bool showDivider = true,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                    ),
                  ),
                  Icon(LucideIcons.chevronRight, size: 16, color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.5)),
                ],
              ),
            ),
            if (showDivider)
              Divider(
                height: 1,
                indent: 52,
                endIndent: 0,
                color: Theme.of(context).dividerColor,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required Function(bool) onChanged,
    bool showDivider = true,
  }) {
    return Consumer(
      builder: (context, ref, _) {
        final isTv = isTvMode(
          context,
          ref.watch(androidTvProvider).value ?? false,
        );
        return Material(
      color: Colors.transparent,
      child: InkWell(
        // TV only: whole row is the single focus/tap target (see main
        // settings). Other platforms keep the switch-only target.
        onTap: isTv ? () => onChanged(!value) : null,
        splashColor: Colors.transparent,
        child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                ),
                IgnorePointer(
                  ignoring: isTv,
                  child: ExcludeFocus(
                    excluding: isTv,
                    child: ZenSwitch(
                      value: value,
                      onChanged: onChanged,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (showDivider)
            Divider(
              height: 1,
              indent: 52,
              endIndent: 0,
              color: Theme.of(context).dividerColor,
            ),
        ],
        ),
      ),
        );
      },
    );
  }

  void _showKeywordsEditor(BuildContext context, WidgetRef ref) {
    final keywords = ref.read(filteredKeywordsProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('过滤关键字管理', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入关键字，用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：关键字之间使用中文或英文逗号分隔。开启青少年模式后，包含这些词的资源将被过滤。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(filteredKeywordsProvider.notifier).setKeywords(ConfigService.defaultKeywords);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(filteredKeywordsProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

class AdBlockSettingsPage extends ConsumerWidget {
  const AdBlockSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final horizontalPadding = isPC ? 48.0 : 24.0;
    final theme = Theme.of(context);

    return ZenScaffold(
      tvFirstFocus: true,
      body: CustomScrollView(
        slivers: [
          const ZenSliverAppBar(
            title: '广告拦截设置',
            subtitle: '精细化管理视频流过滤规则',
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 16, horizontalPadding, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildSettingGroup(context, [
                  _buildSwitchItem(
                    context,
                    icon: LucideIcons.shield,
                    title: '开启广告拦截',
                    value: ref.watch(adBlockEnabledProvider),
                    onChanged: (val) => ref.read(adBlockEnabledProvider.notifier).setEnabled(val),
                  ),
                  _buildNavigationItem(
                    context,
                    icon: LucideIcons.shieldAlert,
                    title: '黑名单关键字管理',
                    onTap: () => _showAdBlockKeywordsEditor(context, ref),
                  ),
                  _buildNavigationItem(
                    context,
                    icon: LucideIcons.shieldCheck,
                    title: '白名单关键字管理',
                    onTap: () => _showAdBlockWhitelistEditor(context, ref),
                  ),
                  _buildNavigationItem(
                    context,
                    icon: LucideIcons.list,
                    title: '采集源广告规则',
                    showDivider: false,
                    onTap: () => _showHlsAdRulesEditor(context, ref),
                  ),
                ]),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    '提示：广告拦截主要针对 M3U8 格式的视频流。如果某些视频由于拦截逻辑无法播放，请尝试添加白名单或暂时关闭此功能。',
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.colorScheme.secondary.withValues(alpha: 0.6),
                      height: 1.5,
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingGroup(BuildContext context, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildNavigationItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    bool showDivider = true,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                    ),
                  ),
                  Icon(LucideIcons.chevronRight, size: 16, color: Theme.of(context).colorScheme.secondary.withValues(alpha: 0.5)),
                ],
              ),
            ),
            if (showDivider)
              Divider(
                height: 1,
                indent: 52,
                endIndent: 0,
                color: Theme.of(context).dividerColor,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required Function(bool) onChanged,
    bool showDivider = true,
  }) {
    return Material(
      color: Colors.transparent,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7)),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                ),
                ZenSwitch(
                  value: value,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
          if (showDivider)
            Divider(
              height: 1,
              indent: 52,
              endIndent: 0,
              color: Theme.of(context).dividerColor,
            ),
        ],
      ),
    );
  }

  Future<void> _showHlsAdRulesEditor(BuildContext context, WidgetRef ref) async {
    final rules = await ref.read(hlsAdRulesProvider.future);
    if (!context.mounted) return;
    final config = ref.read(configServiceProvider);
    var text = rules.toJsonText();
    String? error;
    var saving = false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => EditDialog(
          title: const Text('采集源广告规则'),
          content: TextFormField(
            initialValue: text,
            minLines: 4,
            maxLines: 8,
            enabled: !saving,
            onChanged: (value) => text = value,
            decoration: InputDecoration(
              helperText: '粘贴含 rules 或 ads 的采集源 JSON。清空内容可移除已导入的规则。',
              helperMaxLines: 2,
              errorText: error,
              errorMaxLines: 2,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            ZenButton(
              isSecondary: true,
              onPressed: () {
                if (!saving) Navigator.pop(dialogContext);
              },
              child: const Text('取消'),
            ),
            ZenButton(
              onPressed: () async {
                if (saving) return;
                setState(() {
                  saving = true;
                  error = null;
                });
                try {
                  await config.saveHlsAdRules(HlsAdRules.parse(text));
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (exception) {
                  if (dialogContext.mounted) {
                    setState(() {
                      saving = false;
                      error = exception is FormatException
                          ? exception.message
                          : '保存失败，请重试。';
                    });
                  }
                }
              },
              child: Text(saving ? '保存中' : '保存'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && context.mounted) ref.invalidate(hlsAdRulesProvider);
  }

  void _showAdBlockKeywordsEditor(BuildContext context, WidgetRef ref) {
    final keywords = ref.read(adBlockKeywordsProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('广告拦截黑名单', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入广告特征关键字，用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：包含这些关键字的视频分片将被拦截。建议仅在正片中夹杂小广告时使用。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(adBlockKeywordsProvider.notifier).setKeywords(ConfigService.defaultAdKeywords);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(adBlockKeywordsProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _showAdBlockWhitelistEditor(BuildContext context, WidgetRef ref) {
    final keywords = ref.read(adBlockWhitelistProvider);
    final controller = TextEditingController(text: keywords.join(', '));

    showDialog(
      context: context,
      builder: (context) => EditDialog(
        title: const Text('广告拦截白名单', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: '输入正片特征关键字（如分辨率），用逗号分隔...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '提示：包含这些特征的 URL 将永远不会被作为广告拦截，用于修复误杀。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
            ),
          ],
        ),
        actions: [
          ZenButton(
            isSecondary: true,
            onPressed: () {
              ref.read(adBlockWhitelistProvider.notifier).setKeywords(ConfigService.defaultAdWhitelist);
              Navigator.pop(context);
            },
            child: const Text('恢复默认'),
          ),
          ZenButton(
            isSecondary: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ZenButton(
            onPressed: () {
              final newKeywords = controller.text
                  .split(RegExp(r'[,，]'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              ref.read(adBlockWhitelistProvider.notifier).setKeywords(newKeywords);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}
