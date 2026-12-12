import 'package:flutter/material.dart';

import 'motion.dart';

/// 页面级转场：手势返回走系统「预测性返回」预览，其余情况用弹簧转场。
///
/// * 打开：从 0.94 放大到 1（欠阻尼，末段轻微过冲）+ 22px 上浮 + 淡入。
/// * 被覆盖：当前页缩到 0.97、略微变暗，返回时再弹回来。
/// * 手势返回：交给 [PredictiveBackPageTransitionsBuilder]，目标页跟着手指走。
class SpringPageTransitionsBuilder extends PageTransitionsBuilder {
  const SpringPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 系统发起的返回手势：用官方预测性返回（含目标页缩放预览）。
    if (route.popGestureInProgress) {
      return const PredictiveBackPageTransitionsBuilder()
          .buildTransitions(route, context, animation, secondaryAnimation, child);
    }
    return _SpringPageTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      child: child,
    );
  }
}

class _SpringPageTransition extends StatelessWidget {
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  const _SpringPageTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (Motion.reduceMotionOf(context)) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      );
    }
    final enterScale = Tween<double>(begin: 0.93, end: 1).animate(
      CurvedAnimation(parent: animation, curve: Motion.popScale),
    );
    final enterLift = Tween<double>(begin: 26, end: 0).animate(
      CurvedAnimation(parent: animation, curve: Motion.popMove),
    );
    // 透明度不能过冲，单独用短区间缓动，避免整页闪一下。
    final enterFade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.5, curve: Curves.easeOut),
    );
    final exitScale = Tween<double>(begin: 1, end: 0.965).animate(
      CurvedAnimation(parent: secondaryAnimation, curve: Motion.snap),
    );
    final exitFade = Tween<double>(begin: 1, end: 0.9).animate(
      CurvedAnimation(
        parent: secondaryAnimation,
        curve: const Interval(0, 0.8, curve: Curves.easeIn),
      ),
    );

    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: child,
      builder: (context, child) {
        final scale = (enterScale.value * exitScale.value).clamp(0.5, 1.2);
        final opacity = (enterFade.value * exitFade.value).clamp(0.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, enterLift.value),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}
