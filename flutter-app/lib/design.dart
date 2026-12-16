import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'guide.dart';
import 'model.dart';
import 'network.dart';

const brandAsset = 'assets/yunguo.png';

class InkSet {
  final bool dark;
  const InkSet(this.dark);
  Color get bg => Color(dark ? 0xff0d1831 : 0xfff5f3eb);
  Color get paper => Color(dark ? 0xff192846 : 0xfffffef9);
  Color get low => Color(dark ? 0xff223655 : 0xffeaece6);
  Color get line => Color(dark ? 0xff30415f : 0xffe1e4df);
  Color get text => Color(dark ? 0xfffbf6e9 : 0xff142f43);
  Color get second => Color(dark ? 0xffadc0dc : 0xff587080);
  Color get accent => Color(dark ? 0xffffd272 : 0xff126d8c);
  Color get onAccent => Color(dark ? 0xff2a250f : 0xffffffff);
  Color get tint => Color(dark ? 0xff3a3941 : 0xffdceff1);
  Color get ocean => Color(dark ? 0xff86cfff : 0xff227c9e);
  Color get mint => Color(dark ? 0xff7bddc2 : 0xff18765a);
  Color get gold => Color(dark ? 0xffffd276 : 0xff9c640e);
  Color get warning => Color(dark ? 0xffffac8e : 0xffab462b);
  Color quality(String q) => switch (q) {
    'gold' => gold,
    'purple' => Color(dark ? 0xffc7b0ff : 0xff7654b5),
    'radiant' => Color(dark ? 0xffffaac6 : 0xffac4268),
    _ => ocean,
  };
  Color get shadow => Color(dark ? 0x31030918 : 0x100e4163);
}

extension UI on BuildContext {
  InkSet get c => InkSet(Theme.of(this).brightness == Brightness.dark);
  bool get narrow => MediaQuery.sizeOf(this).width < 640;
  bool get reduce => MediaQuery.disableAnimationsOf(this);
}

ThemeData design(bool dark) {
  final c = InkSet(dark);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: c.ocean,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        surface: c.paper,
        onSurface: c.text,
        primary: c.accent,
        onPrimary: c.onAccent,
        primaryContainer: c.tint,
        onPrimaryContainer: c.accent,
        outline: c.line,
        error: c.warning,
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    splashFactory: InkSparkle.splashFactory,
    fontFamily: Platform.isWindows ? 'Microsoft YaHei UI' : null,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'PingFang SC',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    dividerColor: c.line,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.bg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: c.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: c.accent, width: 1.6),
      ),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.text,
      contentTextStyle: TextStyle(color: c.paper, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        textStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          fontFamily: Platform.isWindows ? 'Microsoft YaHei UI' : null,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        side: BorderSide(color: c.line),
        foregroundColor: c.text,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: c.text, iconSize: 21),
    ),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 350),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.low,
    ),
  );
}

TextStyle type(
  double size, {
  Color? color,
  FontWeight weight = FontWeight.w500,
  double spacing = 0,
  double height = 1.34,
}) => TextStyle(
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: height,
  letterSpacing: spacing,
  fontFeatures: const [ui.FontFeature.tabularFigures()],
);
Widget col(
  List<Widget> children, {
  double gap = 0,
  CrossAxisAlignment align = CrossAxisAlignment.stretch,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: align,
  spacing: gap,
  children: children,
);
Widget h(double v) => SizedBox(height: v);
Widget w(double v) => SizedBox(width: v);
void toast(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
}

Future<void> guard(BuildContext context, Future<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    if (context.mounted) {
      toast(
        context,
        e is PlatformException
            ? e.message ?? '操作未完成'
            : e is AppError
            ? e.message
            : '暂时无法完成，请稍后再试',
      );
    }
  }
}

Future<bool> ask(
  BuildContext context,
  String title,
  String body, {
  String ok = '确认',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(ok),
          ),
        ],
      ),
    ) ??
    false;
Future<T?> sheet<T>(BuildContext context, Widget child, {double width = 520}) {
  if (context.narrow) {
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.c.paper,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: child,
          ),
        ),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (c) => Dialog(
      backgroundColor: c.c.paper,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(26),
          child: child,
        ),
      ),
    ),
  );
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, this.size = 42});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .32),
    child: Image.asset(
      brandAsset,
      width: size,
      height: size,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
      filterQuality: FilterQuality.medium,
      semanticLabel: appName,
    ),
  );
}

/// Mirrors the Android notification's fish badge in the settings preview.
/// Sample a small copy of the local guide once, not on every status refresh.
class NoticeFishIcon extends StatelessWidget {
  const NoticeFishIcon(
    this.name,
    this.quality, {
    required this.size,
    super.key,
  });
  final String name, quality;
  final double size;
  static const _dark = Color(0xff122743), _paper = Color(0xfffffaeb);
  static final _palette = _classify().catchError((Object _) => <int>{});
  static Set<int>? _darkTiles;

  /// Resolve the palette before the sheet opens, avoiding a dark first frame
  /// for charcoal-colored species.
  static Future<void> prepare() async {
    _darkTiles ??= await _palette;
  }

  static Future<Set<int>> _classify() async {
    final bytes = await rootBundle.load('assets/field-guide.webp');
    const cell = 20, width = 12 * cell;
    final codec = await ui.instantiateImageCodec(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      targetWidth: width,
      targetHeight: width,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        final result = <int>{};
        if (pixels == null) return result;
        final backgrounds =
            (_dark.computeLuminance() + .05) *
            (_paper.computeLuminance() + .05);
        for (int i = 0; i < guideNames.length; i++) {
          double luminance = 0;
          int weight = 0;
          for (int y = 0; y < cell; y++) {
            final start = ((i ~/ 12 * cell + y) * width + i % 12 * cell) * 4;
            for (int p = start; p < start + 4 * cell; p += 4) {
              final a = pixels.getUint8(p + 3);
              if (a < 36) continue;
              luminance +=
                  a *
                  Color.fromARGB(
                    255,
                    pixels.getUint8(p),
                    pixels.getUint8(p + 1),
                    pixels.getUint8(p + 2),
                  ).computeLuminance();
              weight += a;
            }
          }
          if (weight > 0) {
            final mid = luminance / weight + .05;
            if (mid * mid < backgrounds) result.add(i);
          }
        }
        return result;
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = guideNames.indexOf(name);
    if (index < 0) return Avatar(size: size);
    final rim = switch (quality) {
      'radiant' => const Color(0xffff83b5),
      'gold' => const Color(0xffffbf42),
      'purple' => const Color(0xffb895ff),
      _ => const Color(0xff62c5f6),
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _darkTiles?.contains(index) == true ? _paper : _dark,
        border: Border.all(color: rim, width: size * .04),
      ),
      child: Center(child: FishIcon(name, size: size * .89)),
    );
  }
}

class FishIcon extends StatelessWidget {
  const FishIcon(this.name, {this.size = 44, super.key});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) {
    final i = guideNames.indexOf(name);
    if (i < 0) return Avatar(size: size * .92);
    return SizedBox.square(
      dimension: size,
      child: ClipRect(
        child: OverflowBox(
          maxWidth: size * 12,
          minWidth: size * 12,
          minHeight: size * 12,
          maxHeight: size * 12,
          alignment: Alignment(i % 12 * 2 / 11 - 1, (i ~/ 12) * 2 / 11 - 1),
          child: Image.asset(
            'assets/field-guide.webp',
            width: size * 12,
            height: size * 12,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
          ),
        ),
      ),
    );
  }
}

class Pane extends StatelessWidget {
  const Pane({
    required this.child,
    this.inset = 18,
    this.onTap,
    this.color,
    this.outline,
    this.radius = 22,
    super.key,
  });
  final Widget child;
  final double inset, radius;
  final Color? color, outline;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: c.shadow,
            blurRadius: 17,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: color ?? c.paper,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: c.dark ? .025 : .12),
                Colors.transparent,
              ],
            ),
            border: Border.all(
              color: outline ?? c.line.withValues(alpha: c.dark ? 0.65 : .84),
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: EdgeInsets.all(inset), child: child),
          ),
        ),
      ),
    );
  }
}

class Heading extends StatelessWidget {
  const Heading(this.title, {this.trailing, this.icon, this.sub, super.key});
  final String title;
  final Widget? trailing;
  final IconData? icon;
  final String? sub;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (icon != null) ...[
        Icon(icon, size: 20, color: context.c.accent),
        w(8),
      ],
      Expanded(
        child: col([
          Text(title, style: type(17, weight: FontWeight.w700)),
          if (sub != null) Text(sub!, style: type(12, color: context.c.second)),
        ], gap: 3),
      ),
      ?trailing,
    ],
  );
}

class Pill extends StatelessWidget {
  const Pill(
    this.text, {
    this.selected = false,
    this.icon,
    this.tap,
    this.color,
    this.dot = false,
    this.compact = false,
    super.key,
  });
  final String text;
  final bool selected, dot, compact;
  final IconData? icon;
  final Color? color;
  final VoidCallback? tap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fg = selected ? c.onAccent : color ?? c.second;
    return Material(
      color: selected ? c.accent : color?.withValues(alpha: .105) ?? c.low,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 9 : 13,
            vertical: compact ? 5 : 9,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              if (icon != null) Icon(icon, size: 16, color: fg),
              if (dot) Icon(Icons.circle, size: 7, color: fg),
              Flexible(
                child: Text(
                  text,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: type(
                    compact ? 12 : 13,
                    color: fg,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SmallIcon extends StatelessWidget {
  const SmallIcon(
    this.icon,
    this.hint,
    this.tap, {
    this.selected = false,
    super.key,
  });
  final IconData icon;
  final String hint;
  final VoidCallback? tap;
  final bool selected;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: hint,
    icon: Icon(icon),
    onPressed: tap,
    style: IconButton.styleFrom(
      backgroundColor: selected ? context.c.tint : null,
      foregroundColor: selected ? context.c.accent : context.c.second,
    ),
  );
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.data, {this.error, super.key});
  final Json data;
  final String? error;
  @override
  Widget build(BuildContext context) => Pill(
    error != null ? '连接异常' : runState(data),
    compact: true,
    dot: true,
    color: error != null
        ? context.c.warning
        : data['online'] == true
        ? context.c.mint
        : context.c.second,
  );
}
