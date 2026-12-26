import 'package:flutter/material.dart';

import '../state/fx_settings.dart';
import '../theme/fx_theme.dart';
import 'widgets/fx_widgets.dart';

/// 「我的」页。
///
/// ## 为什么账号从这里进来
///
/// 旧版把登录 / 注册放在设置页，结果用户根本找不到 —— 设置页的语义是
/// 「调参数」，没人会去那里找自己的账号。放到这里之后，「我的」页第一眼
/// 就是身份状态：未登录时是本页最显眼的两个按钮，已登录时是头像 + 昵称。
///
/// 设置页里的「账号」区已整块删除，两边只剩这一处入口。
class MinePage extends StatelessWidget {
  const MinePage({
    super.key,
    required this.settings,
    required this.loggedIn,
    required this.onOpen,
    required this.onLogin,
    required this.onRegister,
    required this.onLogout,
    this.username,
    this.desktop = false,
  });

  final FxSettings settings;
  final bool loggedIn;
  final String? username;
  final ValueChanged<String> onOpen;
  final VoidCallback onLogin;
  final VoidCallback onRegister;
  final Future<void> Function() onLogout;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    return FxContentFrame(
      desktop: desktop,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: <Widget>[
        const FxStaggerIn(index: 0, child: FxPageTitle('我的')),
        FxStaggerIn(
          index: 1,
          child: _AccountBlock(
            cs: cs,
            dark: dark,
            loggedIn: loggedIn,
            username: username,
            onLogin: onLogin,
            onRegister: onRegister,
            onLogout: onLogout,
          ),
        ),
        const FxStaggerIn(index: 2, child: SizedBox(height: 18)),
        FxStaggerIn(
          index: 3,
          child: FxRow(
            title: '我的帖子',
            subtitle: '查看你发布过的全部内容',
            icon: Icons.article_outlined,
            onTap: () => onOpen('/my-posts'),
          ),
        ),
        const FxStaggerIn(index: 4, child: SizedBox(height: 10)),
        FxStaggerIn(
          index: 5,
          child: FxRow(
            title: '我的收藏',
            subtitle: '你收藏过的帖子都在这里',
            icon: Icons.star_outline,
            onTap: () => onOpen('/favorites'),
          ),
        ),
      ],
    );
  }
}

/// 身份区：未登录是「登录 / 注册」，已登录是头像 + 昵称 + 退出。
class _AccountBlock extends StatelessWidget {
  const _AccountBlock({
    required this.cs,
    required this.dark,
    required this.loggedIn,
    required this.username,
    required this.onLogin,
    required this.onRegister,
    required this.onLogout,
  });

  final ColorScheme cs;
  final bool dark;
  final bool loggedIn;
  final String? username;
  final VoidCallback onLogin;
  final VoidCallback onRegister;
  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(fxRadius(context)),
      ),
      child: loggedIn ? _signedIn(context) : _signedOut(context),
    );
  }

  Widget _signedOut(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '还没有登录',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '登录后可以发帖、点赞和收藏',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Expanded(
              child: SizedBox(
                height: 40,
                child: FilledButton(
                  onPressed: onLogin,
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(fxRadius(context) * 0.85),
                    ),
                    textStyle: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('登录'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 40,
                child: OutlinedButton(
                  onPressed: onRegister,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.primary,
                    side: BorderSide(
                      color: cs.primary.withValues(alpha: dark ? 0.55 : 0.38),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(fxRadius(context) * 0.85),
                    ),
                    textStyle: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('注册'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _signedIn(BuildContext context) {
    final String name = (username == null || username!.isEmpty)
        ? '已登录'
        : username!;
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: dark ? 0.26 : 0.13),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '已登录',
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                '匿名发布，其他人看不到你的账号名',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: onLogout,
          style: TextButton.styleFrom(
            foregroundColor: cs.error,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 34),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('退出', style: TextStyle(fontSize: 13)),
        ),
      ],
    );
  }
}
