import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onStart});

  final void Function(BuildContext) onStart;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  static const _accent = Color(0xFFFF655F);
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.stop();
    } else {
      _animation.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [Color(0xFF25202B), Color(0xFF10151E), Color(0xFF101C24)],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final emblemSize = (constraints.maxHeight * 0.31).clamp(
                  160.0,
                  260.0,
                );
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.shield_outlined,
                                color: _accent,
                                size: 25,
                              ),
                              SizedBox(width: 10),
                              Text(
                                '无烟守护',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 2,
                                ),
                              ),
                              Spacer(),
                              Text(
                                'SMOKE FREE',
                                style: TextStyle(
                                  fontSize: 10,
                                  letterSpacing: 2,
                                  color: Color(0xFF8E99AA),
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 32),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '为无烟空间，多一份守护',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFFB5BFCE),
                                    letterSpacing: 1,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                const Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(text: '让每一次'),
                                      TextSpan(
                                        text: '呼吸',
                                        style: TextStyle(color: _accent),
                                      ),
                                      TextSpan(text: '\n都更安心。'),
                                    ],
                                  ),
                                  style: TextStyle(
                                    fontSize: 38,
                                    height: 1.35,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  '实时识别吸烟目标，守护你我共享的空间。',
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.8,
                                    color: Color(0xFF98A5B7),
                                  ),
                                ),
                                const SizedBox(height: 24),
                                Center(
                                  child: SizedBox.square(
                                    dimension: emblemSize,
                                    child: AnimatedBuilder(
                                      animation: _animation,
                                      builder: (context, child) {
                                        final pulse = Curves.easeInOut
                                            .transform(_animation.value);
                                        return Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            Transform.scale(
                                              scale: 0.9 + pulse * 0.1,
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient: RadialGradient(
                                                    colors: [
                                                      _accent.withValues(
                                                        alpha:
                                                            0.13 + pulse * 0.05,
                                                      ),
                                                      _accent.withValues(
                                                        alpha: 0,
                                                      ),
                                                    ],
                                                  ),
                                                  border: Border.all(
                                                    color: _accent.withValues(
                                                      alpha: 0.14,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            Container(
                                              width: emblemSize * 0.73,
                                              height: emblemSize * 0.73,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: const Color(0xFF201E28),
                                                border: Border.all(
                                                  color: _accent.withValues(
                                                    alpha: 0.38,
                                                  ),
                                                ),
                                              ),
                                              child: Icon(
                                                Icons.smoke_free_rounded,
                                                size: emblemSize * 0.39,
                                                color: _accent,
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              FilledButton(
                                onPressed: () => widget.onStart(context),
                                style: FilledButton.styleFrom(
                                  backgroundColor: _accent,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size.fromHeight(58),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.center_focus_strong, size: 21),
                                    SizedBox(width: 12),
                                    Text(
                                      '开始检测',
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 2,
                                      ),
                                    ),
                                    SizedBox(width: 16),
                                    Icon(Icons.arrow_forward_rounded, size: 20),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 18),
                              const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.verified_user_outlined,
                                    size: 14,
                                    color: Color(0xFF8FADAA),
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    '手机本地识别 · 画面无需上传',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFF98A5B7),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              const Text(
                                '请遵守公共场所禁烟规定',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 10,
                                  letterSpacing: 1,
                                  color: Color(0xFF697589),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
