import 'package:flutter/material.dart';

import 'package:system_theme/system_theme.dart';

import 'platform_version.dart';
import 'prefs.dart';
import 'runtime_platform.dart';
import 'theme_manager.dart';

bool getIsTransparentBG() {
  bool isTransparentBG = false;
  if (RuntimePlatform.isWindows) {
    final windowsVersionNumber = getPlatformVersionNumber();
    isTransparentBG =
        windowsVersionNumber != null && windowsVersionNumber >= 22000;
  } else if (RuntimePlatform.isMacOS) {
    /// macos window theme can not be controlled by app
    isTransparentBG =
        ThemeManager().platformBrightnessIsDark == ThemeManager().isDark;
  }
  return isTransparentBG;
}

Color getColorSchemeSeed() {
  if (RuntimePlatform.isWeb) {
    return const Color.fromARGB(82, 0, 140, 255);
  }
  return SystemTheme.accentColor.accent;
}

/// Fades the old page out, then fades the new page in with a small slide.
///
/// Page backgrounds can be transparent to show the window effect (e.g. mica),
/// so the two pages must never be visible at the same time.
class FadeThroughPageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeThroughPageTransitionsBuilder();

  /// Fraction of the transition at which the old page is gone and the new page
  /// starts to appear.
  static const _switchPoint = 0.3;

  static final _parentOpacity = Tween<double>(begin: 1, end: 0)
      .chain(CurveTween(curve: const Interval(0, _switchPoint)));
  static final _enterCurve = CurveTween(
    curve: const Interval(_switchPoint, 1, curve: Curves.easeOutCubic),
  );
  static final _childOpacity =
      Tween<double>(begin: 0, end: 1).chain(_enterCurve);
  static final _childOffset =
      Tween<Offset>(begin: const Offset(0.05, 0), end: Offset.zero)
          .chain(_enterCurve);

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: secondaryAnimation.drive(_parentOpacity),
      child: FadeTransition(
        opacity: animation.drive(_childOpacity),
        child: SlideTransition(
          position: animation.drive(_childOffset),
          textDirection: Directionality.of(context),
          child: child,
        ),
      ),
    );
  }
}

ThemeData getPlatformThemeData() {
  bool isTransparentBG = getIsTransparentBG();

  if (RuntimePlatform.isWindows || RuntimePlatform.isMacOS) {
    return ThemeData(
      // colorSchemeSeed: SystemTheme.accentColor.accent,
      colorSchemeSeed: getColorSchemeSeed(),
      useMaterial3: true,
      scaffoldBackgroundColor: isTransparentBG ? Colors.transparent : null,
      cardTheme: const CardThemeData(
        color: Color.fromARGB(240, 255, 255, 255),
        shadowColor: Color.fromARGB(172, 0, 0, 0),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: isTransparentBG ? Colors.transparent : null,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isTransparentBG ? Colors.transparent : null,
        indicatorColor: const Color.fromARGB(240, 255, 255, 255),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: FadeThroughPageTransitionsBuilder(),
          TargetPlatform.linux: FadeThroughPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeThroughPageTransitionsBuilder(),
        },
      ),
    );
  } else {
    return ThemeData(
      // colorSchemeSeed: SystemTheme.accentColor.accent,
      colorSchemeSeed: getColorSchemeSeed(),
      useMaterial3: true,
    );
  }
}

ThemeData getPlatformDarkThemeData() {
  final isBlackDark = prefs.getBool("app.brightness.dark.black")!;
  bool isTransparentBG = getIsTransparentBG();

  if (RuntimePlatform.isWindows || RuntimePlatform.isMacOS) {
    return ThemeData(
      brightness: Brightness.dark,
      // colorSchemeSeed: SystemTheme.accentColor.accent,
      colorSchemeSeed: getColorSchemeSeed(),
      useMaterial3: true,
      scaffoldBackgroundColor: isBlackDark
          ? Colors.black
          : isTransparentBG
          ? Colors.transparent
          : null,
      cardTheme: const CardThemeData(
        color: Color.fromARGB(16, 255, 255, 255),
        shadowColor: Color.fromARGB(64, 0, 0, 0),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: isBlackDark
            ? Colors.black
            : isTransparentBG
            ? Colors.transparent
            : null,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isBlackDark
            ? Colors.black
            : isTransparentBG
            ? Colors.transparent
            : null,
        indicatorColor: const Color.fromARGB(16, 255, 255, 255),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.windows: FadeThroughPageTransitionsBuilder(),
          TargetPlatform.linux: FadeThroughPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeThroughPageTransitionsBuilder(),
        },
      ),
    );
  } else {
    return ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: getColorSchemeSeed(),
      useMaterial3: true,
      scaffoldBackgroundColor: isBlackDark ? Colors.black : null,
      appBarTheme: AppBarTheme(
        backgroundColor: isBlackDark ? Colors.black : null,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isBlackDark
            ? const Color.fromARGB(16, 255, 255, 255)
            : null,
      ),
    );
  }
}
