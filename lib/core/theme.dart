import 'dart:io';
import 'package:flutter/material.dart';

class ZenTheme {
  // --- 色彩系统 (iOS 17+ Style) ---

  // Light Theme Colors
  static const Color lightBackground = Color(0xFFF2F2F7); // 系统浅灰背景
  static const Color lightSurface = Color(0xFFFFFFFF);    // 纯白容器
  static const Color lightSurfaceElevated = Color(0xFFFFFFFF); 
  static const Color lightTextPrimary = Color(0xFF000000);   // 纯黑文字
  static const Color lightTextSecondary = Color(0xFF636366); // 深灰次要文字
  static const Color lightTextTertiary = Color(0xFF8E8E93);  // 浅灰三级文字
  static const Color lightAccent = Color(0xFF000000);        // 亮色主题下主色调使用黑色，体现 Zen 风格

  // Dark Theme Colors
  static const Color darkBackground = Color(0xFF12141A);     // 深灰蓝背景（Jason：太暗要鲜亮一点）
  static const Color darkSurface = Color(0xFF22252E);        // 深灰容器
  static const Color darkSurfaceElevated = Color(0xFF2E323E); 
  static const Color darkTextPrimary = Color(0xFFFFFFFF);    // 纯白文字
  static const Color darkTextSecondary = Color(0xFFC7CBD4);  // 浅灰次要文字
  static const Color darkTextTertiary = Color(0xFF9AA0AC);   // 三级文字（提亮保对比度）
  static const Color darkAccent = Color(0xFFFFFFFF);         // 暗色主题下主色调使用白色

  static const Color accentBlue = Color(0xFF0A84FF);         // iOS 标准蓝色，用于链接或特定点缀

  /// TV focus is a blue outline only (Jason: a filled card hides the
  /// poster). Material widgets that paint focus as a fill get a
  /// transparent focusColor below; chips/buttons additionally get this
  /// focused border so focus stays visible without any fill. [resting]
  /// keeps the unfocused outline the widget already had.
  static WidgetStateProperty<BorderSide?> _tvFocusedSide(Color resting) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? const BorderSide(color: accentBlue, width: 2.5)
            : BorderSide(color: resting),
      );

  // ChipThemeData.side is not state-aware in this Flutter version, so
  // chips get their TV focus outline from TvFocusBorder at the call
  // site instead of the theme.

  static ButtonStyle? _tvButtonStyle(bool tvFocus, Color resting) =>
      tvFocus ? ButtonStyle(side: _tvFocusedSide(resting)) : null;

  /// TV only: a selected chip is a quiet neutral fill. The bright
  /// blue ring is reserved for remote focus alone, so selected and
  /// focused never look alike from across the room (Jason).
  static ChipThemeData? _tvChipTheme(bool tvFocus, Brightness brightness) =>
      tvFocus
      ? ChipThemeData(
          selectedColor: brightness == Brightness.dark
              ? const Color(0xFF3A3A3C)
              : const Color(0xFFD1D1D6),
          checkmarkColor: brightness == Brightness.dark
              ? Colors.white
              : Colors.black,
        )
      : null;

  // --- 字体设置 ---

  static TextTheme _buildTextTheme(Color primaryColor, Color secondaryColor) {
    final isMacOS = Platform.isMacOS;
    final isIOS = Platform.isIOS;
    final useSystemFont = isMacOS || isIOS;
    
    if (useSystemFont) {
      // macOS/iOS 使用系统默认字体
      return TextTheme(
        displayLarge: TextStyle(
          fontWeight: FontWeight.w800,
          color: primaryColor,
          letterSpacing: -1.0,
          fontSize: 32,
        ),
        displayMedium: TextStyle(
          fontWeight: FontWeight.w800,
          color: primaryColor,
          letterSpacing: -0.8,
          fontSize: 24,
        ),
        titleLarge: TextStyle(
          fontWeight: FontWeight.bold,
          color: primaryColor,
          fontSize: 20,
        ),
        titleMedium: TextStyle(
          fontWeight: FontWeight.w600,
          color: primaryColor,
          fontSize: 16,
        ),
        bodyLarge: TextStyle(
          color: primaryColor,
          fontSize: 15,
        ),
        bodyMedium: TextStyle(
          color: primaryColor.withValues(alpha: 0.8),
          fontSize: 14,
        ),
        labelMedium: TextStyle(
          color: secondaryColor,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
          fontSize: 12,
        ),
      );
    } else {
      // Windows/Linux/Android 使用 MiSans
      return TextTheme(
        displayLarge: TextStyle(
          fontFamily: 'MiSans',
          fontWeight: FontWeight.w800,
          color: primaryColor,
          letterSpacing: -1.0,
          fontSize: 32,
        ),
        displayMedium: TextStyle(
          fontFamily: 'MiSans',
          fontWeight: FontWeight.w800,
          color: primaryColor,
          letterSpacing: -0.8,
          fontSize: 24,
        ),
        titleLarge: TextStyle(
          fontFamily: 'MiSans',
          fontWeight: FontWeight.bold,
          color: primaryColor,
          fontSize: 20,
        ),
        titleMedium: TextStyle(
          fontFamily: 'MiSans',
          fontWeight: FontWeight.w600,
          color: primaryColor,
          fontSize: 16,
        ),
        bodyLarge: TextStyle(
          fontFamily: 'MiSans',
          color: primaryColor,
          fontSize: 15,
        ),
        bodyMedium: TextStyle(
          fontFamily: 'MiSans',
          color: primaryColor.withValues(alpha: 0.8),
          fontSize: 14,
        ),
        labelMedium: TextStyle(
          fontFamily: 'MiSans',
          color: secondaryColor,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
          fontSize: 12,
        ),
      );
    }
  }

  static ThemeData lightTheme({bool tvFocus = false}) {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: lightBackground,
      primaryColor: lightAccent,
      // TV only: remote focus is a blue outline with a transparent
      // interior (RemoteAction / TvFocusBorder / chip+button borders
      // below), never a fill over the content. Windows/iOS/phone keep
      // the default focus/hover colors.
      focusColor: tvFocus ? Colors.transparent : null,
      hoverColor: tvFocus ? Colors.transparent : null,
      cardColor: lightSurface,
      dividerColor: lightTextTertiary.withValues(alpha: 0.1),
      textButtonTheme: TextButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: _tvButtonStyle(tvFocus, const Color(0xFFD1D1D6))),
      iconButtonTheme: IconButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      chipTheme: _tvChipTheme(tvFocus, Brightness.light),
      colorScheme: const ColorScheme.light(
        primary: lightAccent,
        onPrimary: Colors.white,
        secondary: lightTextSecondary,
        surface: lightSurface,
        onSurface: lightTextPrimary,
        surfaceContainerHighest: lightSurfaceElevated,
        outline: Color(0xFFD1D1D6),
      ),
      textTheme: _buildTextTheme(lightTextPrimary, lightTextSecondary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: lightTextPrimary),
        titleTextStyle: TextStyle(
          color: lightTextPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return lightAccent;
          return null;
        }),
      ),
    );
  }

  static ThemeData darkTheme({bool tvFocus = false}) {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: darkBackground,
      primaryColor: darkAccent,
      focusColor: tvFocus ? Colors.transparent : null,
      hoverColor: tvFocus ? Colors.transparent : null,
      cardColor: darkSurface,
      dividerColor: darkTextTertiary.withValues(alpha: 0.22),
      textButtonTheme: TextButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      elevatedButtonTheme: ElevatedButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: _tvButtonStyle(tvFocus, const Color(0xFF38383A))),
      iconButtonTheme: IconButtonThemeData(
          style: _tvButtonStyle(tvFocus, Colors.transparent)),
      chipTheme: _tvChipTheme(tvFocus, Brightness.dark),
      colorScheme: const ColorScheme.dark(
        primary: darkAccent,
        onPrimary: Colors.black,
        secondary: darkTextSecondary,
        surface: darkSurface,
        onSurface: darkTextPrimary,
        surfaceContainerHighest: darkSurfaceElevated,
        outline: Color(0xFF454A57),
      ),
      textTheme: _buildTextTheme(darkTextPrimary, darkTextSecondary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: darkTextPrimary),
        titleTextStyle: TextStyle(
          color: darkTextPrimary,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accentBlue;
          return null;
        }),
      ),
    );
  }
}
