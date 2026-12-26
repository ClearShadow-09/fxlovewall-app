import 'package:flutter/material.dart';

/// 1.3.0：网站关闭公告。
///
/// 冷启动时在启动页之后、新手引导 / 主界面之前展示；用户点击「我知道了」
/// 才继续原启动流程。文案保持站主公告原文，一字不改。
class ClosureNoticePage extends StatelessWidget {
  const ClosureNoticePage({super.key, required this.onDone});

  /// 用户确认阅读后的回调，由 main.dart 用来继续启动流程。
  final VoidCallback onDone;

  /// 站主公告原文。
  static const String noticeText =
      '为营造清朗绿色的网络环境，表白墙即将在2个月后关闭，并删除所有数据。'
      '之前给墙赞助的可以向站主退款';

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final TextTheme tt = Theme.of(context).textTheme;

    return PopScope(
      // 公告包含停止服务与数据删除说明，不能靠系统返回键误跳过。
      canPop: false,
      child: Scaffold(
        backgroundColor: cs.surface,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.campaign_outlined,
                          size: 36,
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      '网站关闭公告',
                      textAlign: TextAlign.center,
                      style: tt.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '复兴表白墙',
                      textAlign: TextAlign.center,
                      style: tt.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 20,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        noticeText,
                        style: tt.bodyLarge?.copyWith(
                          height: 1.8,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    FilledButton(
                      onPressed: onDone,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('我知道了'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
