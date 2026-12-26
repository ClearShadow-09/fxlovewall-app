import 'package:flutter/material.dart';

import '../../theme/fx_motion.dart';
import 'fx_glass.dart';

/// 侧栏里的一项。只承载「图标 + 一行标签」——桌面端横向空间宝贵，
/// 每项再塞一行副标题会让五项目标变成十行，视觉上碎。
class FxRailItem {
  const FxRailItem({required this.icon, required this.label});

  final IconData icon;
  final String label;
}

/// 桌面端左侧导航栏。
///
/// 设计参照 Linear / Notion 这一类现代桌面应用：
/// * **单行**标签，靠图标与文字的稳定间距形成节奏，不靠分组标题；
/// * **不画分割线**，分组之间的区隔交给留白（顶部身份区一块、
///   底部设置一块，中间是主区）；
/// * 悬停只给极淡的一层底，选中才用主题色淡底 + 主题色文字；
/// * 收起态退化成纯图标条，靠 Tooltip 补名字。
class FxSideRail extends StatelessWidget {
  const FxSideRail({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    required this.collapsed,
    required this.onToggle,
    this.glass = true,
    this.versionName = '',
    this.settingsIndex = -1,
    this.borderless = false,
    this.showHeader = true,
  });

  final List<FxRailItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// 收起态只显示图标（64px → 现在 56px）。
  final bool collapsed;
  final VoidCallback onToggle;

  /// 是否使用毛玻璃底。桌面端默认开，设置里可关。
  final bool glass;
  final String versionName;

  /// 「设置」永远贴底，用下标指出来。
  final int settingsIndex;

  /// 无边框外壳（Windows 自绘标题栏）下用：去掉右侧那条竖分割线。
  ///
  /// 微信电脑版这类应用的侧栏与内容区之间**没有线** —— 两者的分界靠
  /// 内容区自己的圆角卡片与一层极淡的投影产生阴影层次。画了线就等于
  /// 把窗口切成两块，而我们在自绘标题栏里已经把「一整块浅色带」当
  /// 设计前提了，这里再画线会自相矛盾。
  final bool borderless;

  /// 是否显示顶部品牌区。自绘标题栏时品牌已画在标题栏里，
  /// 侧栏再画一遍就是两个 logo 叠在同一个角落。
  final bool showHeader;

  static const double expandedWidth = 208;
  static const double collapsedWidth = 56;

  double get width => collapsed ? collapsedWidth : expandedWidth;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;

    final List<int> top = <int>[];
    final List<int> bottom = <int>[];
    for (int i = 0; i < items.length; i++) {
      if (i == settingsIndex) {
        bottom.add(i);
      } else {
        top.add(i);
      }
    }

    final Widget body = Column(
      children: <Widget>[
        if (showHeader) _header(cs, dark) else SizedBox(height: borderless ? 10 : 0),
        const SizedBox(height: 6),
        for (final int i in top)
          _RailCell(
            item: items[i],
            selected: i == index,
            collapsed: collapsed,
            glass: glass,
            onTap: () => onChanged(i),
          ),
        const Spacer(),
        // 「设置」与主区之间只用留白分开，不画线。
        if (bottom.isNotEmpty) const SizedBox(height: 10),
        for (final int i in bottom)
          _RailCell(
            item: items[i],
            selected: i == index,
            collapsed: collapsed,
            glass: glass,
            onTap: () => onChanged(i),
          ),
        Padding(
          // 左边距 = 导航项的 8 + 项内 9，版本号的左边缘与「首页」的文字
          // 左边缘落在同一条竖线上，看起来是同一套网格。
          padding: EdgeInsets.fromLTRB(collapsed ? 0 : 17, 10, collapsed ? 0 : 14, 12),
          child: collapsed || versionName.isEmpty
              ? const SizedBox.shrink()
              : Row(
                  children: <Widget>[
                    Text(
                      versionName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );

    if (!glass) {
      return AnimatedContainer(
        duration: FxMotion.medium,
        curve: FxMotion.move,
        width: width,
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          border: borderless
              ? null
              : Border(
                  right: BorderSide(color: cs.outlineVariant, width: 1),
                ),
        ),
        child: body,
      );
    }

    // 玻璃版：宽度仍然要有动画，所以 AnimatedContainer 套在外面，
    // 玻璃本身放在里面撑满。
    return AnimatedContainer(
      duration: FxMotion.medium,
      curve: FxMotion.move,
      width: width,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            // 侧栏贴边，只用一条统一的细描边；不做整圈。
            // （不能给非均匀边框：BoxDecoration 在有圆角时会断言失败。）
            child: FxGlass(
              blurSigma: 22,
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.55),
                width: 1,
              ),
              child: body,
            ),
          ),
          // 顶部反光
          Positioned.fill(
            child: IgnorePointer(child: FxGlass.sheen(dark: dark)),
          ),
        ],
      ),
    );
  }

  /// 顶部身份区：品牌标记 + 产品名 + 收起按钮。
  ///
  /// 这一块决定侧栏「有没有主人」。没有它，整条栏就只是一堆按钮。
  Widget _header(ColorScheme cs, bool dark) {
    return Padding(
      padding: EdgeInsets.fromLTRB(collapsed ? 8 : 12, 12, collapsed ? 8 : 8, 4),
      child: collapsed
          ? Center(
              child: _IconBtn(
                icon: Icons.menu,
                tooltip: '展开侧边栏',
                onTap: onToggle,
              ),
            )
          : Row(
              children: <Widget>[
                _BrandMark(dark: dark, size: 26),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '复兴表白墙',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textHeightBehavior: const TextHeightBehavior(
                      applyHeightToFirstAscent: false,
                      applyHeightToLastDescent: false,
                    ),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.0,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.1,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                _IconBtn(
                  icon: Icons.menu_open,
                  tooltip: '收起侧边栏',
                  onTap: onToggle,
                ),
              ],
            ),
    );
  }
}

/// 圆角品牌标识。用主题色淡底 + 首字，避免这里再塞一张图片资源
/// （图标已有 96px 的 mipmap，缩到 26px 会糊；文字反而清楚）。
class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.dark, required this.size});

  final bool dark;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: dark ? 0.26 : 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(
        '复',
        style: TextStyle(
          fontSize: size * 0.54,
          height: 1.0,
          fontWeight: FontWeight.w700,
          color: cs.primary,
        ),
      ),
    );
  }
}

class _RailCell extends StatefulWidget {
  const _RailCell({
    required this.item,
    required this.selected,
    required this.collapsed,
    required this.onTap,
    this.glass = true,
  });

  final FxRailItem item;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;
  final bool glass;

  @override
  State<_RailCell> createState() => _RailCellState();
}

class _RailCellState extends State<_RailCell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    final bool on = widget.selected;

    // 选中：主题色淡底 + 主题色文字/图标；悬停：极淡的一层中性底。
    // 两者都不描边 —— Linear 那种观感全靠「底色的存在感」而不是框线。
    final Color bg = on
        ? cs.primary.withValues(alpha: dark ? 0.20 : 0.10)
        : (_hover
            ? cs.onSurface.withValues(alpha: dark ? 0.07 : 0.045)
            : Colors.transparent);
    final Color fg = on ? cs.primary : cs.onSurface;

    final Widget row = Row(
      mainAxisAlignment:
          widget.collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Icon(
          widget.item.icon,
          size: 18,
          color: on ? cs.primary : cs.onSurfaceVariant,
        ),
        if (!widget.collapsed) ...<Widget>[
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // 用 height:1.0 + textHeightBehavior 去掉字体自带的上方留白，
              // 否则中文的行盒会比字形高，居中也救不回来。
              textHeightBehavior: const TextHeightBehavior(
                applyHeightToFirstAscent: false,
                applyHeightToLastDescent: false,
              ),
              style: TextStyle(
                fontSize: 13,
                height: 1.0,
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ],
    );

    return Padding(
      // 纵向只留 1px：项与项之间靠视觉密度连成一组，而不是被空气切开。
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Tooltip(
        message: widget.item.label,
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(7),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (bool v) {
              if (v != _hover) setState(() => _hover = v);
            },
            child: SizedBox(
              height: 34,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.collapsed ? 0 : 9,
                ),
                child: row,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧栏顶部的小图标按钮（折叠开关）。
class _IconBtn extends StatelessWidget {
  const _IconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(icon, size: 17, color: cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
