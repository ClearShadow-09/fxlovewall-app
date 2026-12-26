import 'package:flutter/material.dart';

import 'widgets/fx_widgets.dart';

/// 「其他」页：站点的两个独立板块入口，外加可选的 AI 工具箱入口。
class OtherPage extends StatelessWidget {
  const OtherPage({
    super.key,
    required this.onOpen,
    this.desktop = false,
    this.onOpenAi,
  });

  final ValueChanged<String> onOpen;
  final bool desktop;

  /// 宿主没接 AI 工具箱时这一行就不显示，避免点了没反应。
  final VoidCallback? onOpenAi;

  @override
  Widget build(BuildContext context) {
    return FxContentFrame(
      desktop: desktop,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: <Widget>[
        const FxStaggerIn(index: 0, child: FxPageTitle('其他')),
        FxStaggerIn(
          index: 1,
          child: FxRow(
            // 副标题原来显示的是 `/daily` 这种内部路由，对用户没有意义。
            title: '每日小签',
            subtitle: '每天一句，随手抽一句',
            icon: Icons.calendar_today_outlined,
            onTap: () => onOpen('/daily'),
          ),
        ),
        FxStaggerIn(
          index: 2,
          child: FxRow(
            title: '你知道吗',
            subtitle: '一些没什么用但挺有意思的冷知识',
            icon: Icons.lightbulb_outline,
            onTap: () => onOpen('/did-you-know'),
          ),
        ),
        if (onOpenAi != null)
          FxStaggerIn(
            index: 3,
            child: FxRow(
              title: 'AI 工具箱',
              subtitle: '总结帖子、辅助创作（内测）',
              icon: Icons.auto_awesome_outlined,
              // beta 只是个状态标签，不值得为它单开一个 FxRow 字段。
              trailingText: 'beta',
              onTap: onOpenAi!,
            ),
          ),
      ],
    );
  }
}
