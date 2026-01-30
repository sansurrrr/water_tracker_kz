import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dart:ui' as ui;
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:water_tracker_kz/auth.dart';
import 'package:water_tracker_kz/database.dart';
import 'firebase_options.dart'; 

// Centralized state shared across tabs
class AppData {
  static final ValueNotifier<int> todayTotal = ValueNotifier<int>(0);
  
  static Future<void> updateToday(int delta) async {
    todayTotal.value += delta;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('today_ml', todayTotal.value);
  }

  static Future<void> setToday(int value) async {
    todayTotal.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('today_ml', value);
  }
}

// UI constants for glass styling
const double _kGlassBlur = 14.0;
const double _kGlassBorderAlpha = 0.05; // 5%
const double _kGlassHighlightAlpha = 0.08;
const double _kGlassElevationAlpha = 0.03;

// Reusable glassmorphism container
class GlassContainer extends StatelessWidget {
  final Widget child;
  final double blur;
  final BorderRadius? borderRadius;
  final EdgeInsets? padding;
  final Gradient? gradient;
  final bool border;

  GlassContainer({
    required this.child, 
    this.blur = 10, 
    this.borderRadius, 
    this.padding, 
    this.gradient, 
    this.border = true,
    super.key
  });

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(20);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    // Light Mode: Milkor glass (white opaque), Dark Mode: Frosted glass
    final defaultGradient = isDark 
      ? LinearGradient(
          colors: [
            Theme.of(context).colorScheme.surface.withAlpha((0.10 * 255).toInt()), 
            Theme.of(context).colorScheme.surface.withAlpha((0.06 * 255).toInt())
          ], 
          begin: Alignment.topLeft, 
          end: Alignment.bottomRight
        )
      : LinearGradient(
          colors: [
            Colors.white.withOpacity(0.25), // More transparent
            Colors.white.withOpacity(0.15)
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight
        );

    final borderColor = isDark 
      ? Colors.white.withAlpha((0.12 * 255).toInt())
      : Colors.grey.withOpacity(0.2);

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding ?? const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: gradient ?? defaultGradient,
            borderRadius: radius,
            border: border ? Border.all(color: borderColor, width: 1.0) : null,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.08 : 0.05), 
                blurRadius: 8, 
                offset: const Offset(0, 6)
              )
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class _WaterBar extends StatelessWidget {
  final double progress; // 0..1
  final Color color;
  const _WaterBar({required this.progress, required this.color});
  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final fill = w * p;
        final bg = Theme.of(context).colorScheme.onSurface.withOpacity(0.08);
        return Container(
          height: 18,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: bg,
          ),
          child: Stack(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOut,
              width: fill,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  colors: [color.withOpacity(0.85), color],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
              ),
            ),
          ]),
        );
      },
    );
  }
}


enum DrinkType { water, coffee, tea, juice, milk }

extension DrinkTypeX on DrinkType {
  String get name => toString().split('.').last;
  double get factor {
    switch (this) {
      case DrinkType.water: return 1.0;
      case DrinkType.coffee: return 0.8;
      case DrinkType.tea: return 0.9;
      case DrinkType.juice: return 0.9;
      case DrinkType.milk: return 0.95;
    }
  }
  IconData get icon {
    switch (this) {
      case DrinkType.water: return Icons.water_drop;
      case DrinkType.coffee: return Icons.local_cafe;
      case DrinkType.tea: return Icons.emoji_food_beverage;
      case DrinkType.juice: return Icons.local_drink;
      case DrinkType.milk: return Icons.icecream;
    }
  }
}

IconData _iconForDrink(String type) {
  switch (type) {
    case 'coffee': return Icons.local_cafe;
    case 'tea': return Icons.emoji_food_beverage;
    case 'juice': return Icons.local_drink;
    case 'milk': return Icons.icecream;
    default: return Icons.water_drop;
  }
}

class _DrinkTypeChips extends StatelessWidget {
  final DrinkType value;
  final ValueChanged<DrinkType> onChanged;
  const _DrinkTypeChips({required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final types = DrinkType.values;
    return Wrap(
      spacing: 8,
      children: [
        for (final t in types)
          ChoiceChip(
            selected: value == t,
            label: Row(mainAxisSize: MainAxisSize.min, children: [Icon(t.icon, size: 16), const SizedBox(width: 6), Text(t.name)]),
            onSelected: (_) => onChanged(t),
          ),
      ],
    );
  }
}

// LiquidGlass: glass with animated sheen (light stripe) and stronger tint
class LiquidGlass extends StatefulWidget {
  final Widget child;
  final double blur;
  final BorderRadius? borderRadius;
  final EdgeInsets? padding;
  final Color? tint;
  final double sheenWidth;
  final bool showSheen;
  const LiquidGlass({required this.child, this.blur = _kGlassBlur, this.borderRadius, this.padding, this.tint, this.sheenWidth = 80, this.showSheen = false, super.key});

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    if (widget.showSheen) {
      _ctrl = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
    }
  }

  @override
  void dispose() {
    if (widget.showSheen) {
      _ctrl.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(20);
    final tint = widget.tint ?? Theme.of(context).colorScheme.surface;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hAlpha = isDark ? _kGlassHighlightAlpha : 0.04;
    final eAlpha = isDark ? _kGlassElevationAlpha : 0.02;

    // If sheen disabled, return static container without animation
    if (!widget.showSheen) {
      return ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
          child: Container(
            padding: widget.padding ?? const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [tint.withAlpha((hAlpha * 255).toInt()), tint.withAlpha((eAlpha * 255).toInt())],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: radius,
              border: Border.all(color: Colors.white.withAlpha((_kGlassBorderAlpha * 255).toInt()), width: 1.0),
            ),
            child: widget.child,
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        return ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
            child: CustomPaint(
              foregroundPainter: _SheenPainter(progress: _ctrl.value, color: tint, sheenWidth: widget.sheenWidth),
              child: Container(
                padding: widget.padding ?? const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [tint.withAlpha((hAlpha * 255).toInt()), tint.withAlpha((eAlpha * 255).toInt())],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: radius,
                  border: Border.all(color: Colors.white.withAlpha((_kGlassBorderAlpha * 255).toInt()), width: 1.0),
                ),
                child: widget.child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SheenPainter extends CustomPainter {
  final double progress;
  final Color color;
  final double sheenWidth;
  _SheenPainter({required this.progress, required this.color, required this.sheenWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    // ease the motion for more organic feel
    final eased = Curves.easeInOut.transform(progress);
    // primary narrow sheen (brighter)
    final dx1 = (size.width + sheenWidth) * eased - sheenWidth;
    final rect1 = Rect.fromLTWH(dx1 - sheenWidth * 0.6, -size.height * 0.4, sheenWidth * 0.6, size.height * 1.8);
    final grad1 = ui.Gradient.linear(rect1.topLeft, rect1.bottomRight, [Colors.white.withAlpha((0.55 * 255).toInt()), Colors.white.withAlpha(0)]);
    paint.shader = grad1 as Shader?;
    canvas.drawRect(rect1, paint);

    // secondary wide sheen (soft)
    final dx2 = (size.width + sheenWidth * 1.5) * (1.0 - (0.5 - (eased - 0.5)).abs()) - sheenWidth;
    final rect2 = Rect.fromLTWH(dx2 - sheenWidth, -size.height * 0.6, sheenWidth * 1.4, size.height * 2.2);
    final grad2 = ui.Gradient.linear(rect2.topLeft, rect2.bottomRight, [color.withAlpha((0.28 * 255).toInt()), color.withAlpha(0)]);
    paint.shader = grad2 as Shader?;
    canvas.drawRect(rect2, paint);

    // subtle vignette (inner shadow)
    final vignette = RadialGradient(colors: [Colors.transparent, Colors.black.withAlpha((0.06 * 255).toInt())], stops: const [0.6, 1.0]);
    final vp = Paint()..shader = vignette.createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), vp);
  }

  @override
  bool shouldRepaint(covariant _SheenPainter old) => old.progress != progress || old.color != color;
}

class _GlassButton extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  final String label;
  const _GlassButton({required this.onPressed, required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
  backgroundColor: Theme.of(context).colorScheme.primary.withAlpha((_kGlassHighlightAlpha * 255).toInt()),
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

class _GlassOutlineButton extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  final String label;
  const _GlassOutlineButton({required this.onPressed, required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark 
      ? Colors.white.withAlpha((_kGlassBorderAlpha * 255).toInt()) 
      : Colors.grey.withOpacity(0.3);

    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        side: BorderSide(color: borderColor),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}

class _GlassTextButton extends StatelessWidget {
  final VoidCallback onPressed;
  final String label;
  final Color? color;
  const _GlassTextButton({required this.onPressed, required this.label, this.color});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(foregroundColor: color ?? Theme.of(context).colorScheme.onSurface),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  const _GlassIconButton({required this.onPressed, required this.icon});

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onPressed,
      radius: 24,
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.all(6),
        child: Icon(icon, color: Theme.of(context).colorScheme.onSurface),
      ),
    );
  }
}

// GlassWaterCircle — upward fill with animated water waves
class GlassWaterCircle extends StatefulWidget {
  final double progress; // 0..1
  final int value;
  final Color color;
  const GlassWaterCircle({required this.progress, required this.value, required this.color, super.key});

  @override
  State<GlassWaterCircle> createState() => _GlassWaterCircleState();
}

// GlassDrop — droplet silhouette with upward filling waves


class _GlassWaterCircleState extends State<GlassWaterCircle> with TickerProviderStateMixin {
  late final AnimationController _waveCtrl;
  late final AnimationController _levelCtrl;
  late Animation<double> _levelAnim;
  double _currentLevel = 0.0;

  @override
  void initState() {
    super.initState();
    _waveCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();
    _levelCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _currentLevel = widget.progress;
    _levelAnim = AlwaysStoppedAnimation(_currentLevel);
  }

  @override
  void dispose() {
    _waveCtrl.dispose();
    _levelCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GlassWaterCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress != _currentLevel) {
      _levelCtrl.stop();
      _levelAnim = Tween<double>(begin: _currentLevel, end: widget.progress).animate(CurvedAnimation(parent: _levelCtrl, curve: Curves.easeInOut))
        ..addListener(() {
          setState(() {});
        })
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) {
            _currentLevel = widget.progress;
          }
        });
      _levelCtrl.value = 0.0;
      _levelCtrl.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    final level = _levelAnim.value;
    return SizedBox(
      height: 140,
      width: 140,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // glass circle background
          Container(
            height: 140,
            width: 140,
            decoration: const BoxDecoration(shape: BoxShape.circle),
          ),
          // water painter clipped to circle
          AnimatedBuilder(
            animation: _waveCtrl,
            builder: (context, _) {
              return CustomPaint(
                size: const Size(140, 140),
                painter: _UpwardWavePainter(level: level, phase: _waveCtrl.value, color: widget.color),
              );
            },
          ),
          // center label
          Center(child: Text('${widget.value} ${L.tr(context, 'ml')}', style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.bold))),
        ],
      ),
    );
  }
}

class _UpwardWavePainter extends CustomPainter {
  final double level; // 0..1
  final double phase; // 0..1
  final Color color;
  _UpwardWavePainter({required this.level, required this.phase, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = math.min(cx, cy);
    final center = Offset(cx, cy);

    // clip to circle
    final circle = Path()..addOval(Rect.fromCircle(center: center, radius: r));
    canvas.clipPath(circle);

    // background glass tint
    canvas.drawCircle(center, r, Paint()..color = color.withAlpha((0.04 * 255).toInt()));

    // compute water top y: fills upward
    final fillY = cy + r - (2 * r * level);

    // draw waves: two sine waves with different amplitude/frequency
    final path = Path();
    path.moveTo(0, size.height);
    for (double x = 0; x <= size.width; x++) {
      final dx = x / size.width;
      final w1 = math.sin((dx * 2 * math.pi) + (phase * 2 * math.pi)) * (r * 0.04);
      final w2 = math.sin((dx * 4 * math.pi) + (phase * 2 * math.pi)) * (r * 0.02);
      final y = fillY + w1 + w2;
      path.lineTo(x, y.clamp(cy - r, cy + r));
    }
    path.lineTo(size.width, size.height);
    path.close();

    // water paint with gradient (top lighter)
    final grad = ui.Gradient.linear(Offset(0, fillY - r * 0.3), Offset(0, size.height), [color.withAlpha((0.95 * 255).toInt()), color.withAlpha((0.6 * 255).toInt())]);
    final waterPaint = Paint()..shader = grad as Shader?;
    canvas.drawPath(path, waterPaint);

    // subtle foam highlight at top (overlay)
    final foam = Paint()..color = Colors.white.withAlpha((0.06 * 255).toInt());
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());
    canvas.drawPath(path, foam);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _UpwardWavePainter old) => old.level != level || old.phase != phase || old.color != color;
}

class AppSettings {
  static const _themeKey = 'app_theme_mode';
  static const _langKey = 'app_language';
  static const _unitWeightKey = 'unit_weight'; // 'kg' | 'lb'
  static const _unitVolumeKey = 'unit_volume'; // 'ml' | 'oz'
  static const _genderKey = 'gender'; // 'male' | 'female'
  static const _weightKgKey = 'weight_kg'; // stored normalized in kg
  static const _firstLaunchDoneKey = 'first_launch_done';
  static const _heightCmKey = 'height_cm'; // stored in centimeters

  static final ValueNotifier<ThemeMode> themeMode = ValueNotifier(ThemeMode.light);
  static final ValueNotifier<Locale> locale = ValueNotifier(const Locale('kk'));

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final t = prefs.getString(_themeKey) ?? 'light';
    themeMode.value = t == 'dark' ? ThemeMode.dark : (t == 'system' ? ThemeMode.system : ThemeMode.light);
    final l = prefs.getString(_langKey) ?? 'kk';
    locale.value = Locale(l);
  }

  static Future<void> setTheme(ThemeMode mode) async {
    themeMode.value = mode;
    final prefs = await SharedPreferences.getInstance();
    final s = mode == ThemeMode.dark ? 'dark' : (mode == ThemeMode.system ? 'system' : 'light');
    await prefs.setString(_themeKey, s);
  }

  static Future<void> setLocale(Locale l) async {
    locale.value = l;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, l.languageCode);
  }
  
  // Units and profile helpers
  static Future<void> setUnitWeight(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_unitWeightKey, v);
  }

  static Future<void> setUnitVolume(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_unitVolumeKey, v);
  }

  static Future<void> setGender(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_genderKey, v);
  }

  static Future<void> setWeightKg(double kg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_weightKgKey, kg);
  }

  static Future<void> setHeightCm(double cm) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_heightCmKey, cm);
  }

  static Future<void> setFirstLaunchDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_firstLaunchDoneKey, true);
  }

  static Future<Map<String, dynamic>> getProfile() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'unitWeight': prefs.getString(_unitWeightKey) ?? 'kg',
      'unitVolume': prefs.getString(_unitVolumeKey) ?? 'ml',
      'gender': prefs.getString(_genderKey) ?? 'male',
      'weightKg': prefs.getDouble(_weightKgKey) ?? 70.0,
      'heightCm': prefs.getDouble(_heightCmKey) ?? 170.0,
      'firstLaunchDone': prefs.getBool(_firstLaunchDoneKey) ?? false,
    };
  }
}

// Simple in-app localization (minimal, doesn't use intl)
class L {
  static const Map<String, Map<String, String>> _t = {
    'kk': {
      'appTitle': 'Су трекері',
      'home': 'Үй',
      'reminders': 'Ескертулер',
      'history': 'Тарих',
      'settings': 'Параметр',
      'daily_goal': 'Күндік мақсат',
      'ml': 'мл',
      'edit': 'Өзгерту',
      'today': 'Бүгін',
      'goal_reached': 'Мақсатқа жеттіңіз! 🎉',
      'remaining': ' қалды',
      'reset': 'Қалпына келтіру',
      'quick_notes': 'Жедел жазбалар',
      'no_entries': 'Әлі жазба жоқ',
      'add': 'Қосу',
  'no_reminders': 'Ескерту жоқ',
      'settings_title': 'Жалпы баптаулар',
      'goal_dialog': 'Күндік мақсат (мл)',
      'cancel': 'Болдырмау',
      'save': 'Сақтау',
      'change_goal': 'Күндік мақсат',
      'theme': 'Тақырып',
      'language': 'Тіл',
      'light': 'Жарық',
      'dark': 'Түнгі',
      'system': 'Жүйе',
      'add100': '+100',
      'add250': '+250',
      'add500': '+500',
      'units': 'Бірліктер',
      'weight': 'Салмақ',
      'gender': 'Жыныс',
      'male': 'Ер',
      'female': 'Әйел',
      'body_type': 'Дене түрі',
      'slim': 'Жіңішке',
      'regular': 'Қалыпты',
      'sporty': 'Спорттық',
      'overweight': 'Артық салмақ',
      'weight_unit': 'Салмақ бірлігі',
      'volume_unit': 'Көлем бірлігі',
      'kg': 'кг',
      'lb': 'фн',
      'ml_unit': 'мл',
      'oz': 'унц',
      'welcome': 'Қош келдіңіз! Қысқа баптау',
      'start': 'Бастау',
      'whats_new': 'Не жаңалық',
      'general_settings': 'Жалпы баптаулар',
      'how_much': 'Су ішу профилі',
      'height': 'Бой',
      'all': 'Барлығы',
      'fact1': 'Адам ағзасының шамамен 60% су.',
      'fact2': 'Жеңіл сусыздану да назарды төмендетеді.',
      'fact3': 'Су ішу метаболизмді сәл арттыра алады.',
      'fact4': 'Шөлдеу сезімі кейде аштықпен шатасады.',
      'fact5': 'Күн басталғанда су ішу ағзаны оятады.',
      'fact6': 'Кофеин жеңіл сусыздануды күшейтуі мүмкін.',
      'fact7': 'Жеткілікті су терінің күйін жақсартады.',
      'fact8': 'Спорт кезінде су балансы өте маңызды.',
      'fact9': 'Судың жеткіліксіздігі шаршауды арттырады.',
      'fact10': 'Жемістер де суға бай (қарбыз, қияр).',
      'welcome_back': 'Қош келдіңіз',
      'create_account': 'Тіркелу',
      'email': 'Электрондық пошта',
      'password': 'Құпиясөз',
      'login': 'Кіру',
      'signup': 'Тіркелу',
      'no_account': 'Тіркелмегенсіз бе? Тіркелу',
      'have_account': 'Тіркелгенсіз бе? Кіру',
      'sign_out': 'Шығу',
      'offline_mode': 'Офлайн режимде кіру',
      'water': 'Су',
      'coffee': 'Кофе',
      'tea': 'Шай',
      'juice': 'Шырын',
      'milk': 'Сүт',
    },
    'ru': {
      'appTitle': 'Трекер воды',
      'home': 'Главная',
      'reminders': 'Напоминания',
      'history': 'История',
      'settings': 'Настройки',
      'daily_goal': 'Цель на день',
      'ml': 'мл',
      'edit': 'Изменить',
      'today': 'Сегодня',
      'goal_reached': 'Цель достигнута! 🎉',
      'remaining': ' осталось',
      'reset': 'Сбросить',
      'quick_notes': 'Быстрые записи',
      'no_entries': 'Записей пока нет',
      'add': 'Добавить',
  'no_reminders': 'Нет напоминаний',
      'settings_title': 'Общие настройки',
      'goal_dialog': 'Цель на день (мл)',
      'cancel': 'Отмена',
      'save': 'Сохранить',
      'change_goal': 'Цель на день',
      'theme': 'Тема',
      'language': 'Язык',
      'light': 'Светлая',
      'dark': 'Тёмная',
      'system': 'Системная',
      'add100': '+100',
      'add250': '+250',
      'add500': '+500',
      'units': 'Единицы',
      'weight': 'Вес',
      'gender': 'Пол',
      'male': 'Мужской',
      'female': 'Женский',
      'body_type': 'Телосложение',
      'slim': 'Худощавый',
      'regular': 'Обычный',
      'sporty': 'Спортивный',
      'overweight': 'Избыточный',
      'weight_unit': 'Ед. веса',
      'volume_unit': 'Ед. объема',
      'kg': 'кг',
      'lb': 'фн',
      'ml_unit': 'мл',
      'oz': 'унц',
      'welcome': 'Добро пожаловать! Быстрая настройка',
      'start': 'Начать',
      'whats_new': 'Что нового',
      'general_settings': 'Общие настройки',
      'how_much': 'Профиль потребления воды',
      'height': 'Рост',
      'all': 'Все',
      'fact1': 'Около 60% вашего тела состоит из воды.',
      'fact2': 'Даже легкая дегидратация может снизить концентрацию.',
      'fact3': 'Употребление воды может слегка повысить метаболизм.',
      'fact4': 'Жажда может быть перепутана с голодом.',
      'fact5': 'Стакан воды утром помогает «запустить» организм.',
      'fact6': 'Кофеин может усиливать лёгкую дегидратацию.',
      'fact7': 'Достаток воды улучшает состояние кожи.',
      'fact8': 'Во время спорта важно поддерживать водный баланс.',
      'fact9': 'Недостаток воды повышает утомляемость.',
      'fact10': 'Фрукты богаты водой (арбуз, огурец).',
      'welcome_back': 'С возвращением',
      'create_account': 'Создать аккаунт',
      'email': 'Электронная почта',
      'password': 'Пароль',
      'login': 'Войти',
      'signup': 'Регистрация',
      'no_account': 'Нет аккаунта? Регистрация',
      'have_account': 'Есть аккаунт? Войти',
      'sign_out': 'Выйти',
      'offline_mode': 'Войти без интернета',
      'water': 'Вода',
      'coffee': 'Кофе',
      'tea': 'Чай',
      'juice': 'Сок',
      'milk': 'Молоко',
    },
    'en': {
      'appTitle': 'Water Tracker',
      'home': 'Home',
      'reminders': 'Reminders',
      'history': 'History',
      'settings': 'Settings',
      'daily_goal': 'Daily goal',
      'ml': 'ml',
      'today': 'Today',
      'goal_reached': "You've reached your goal! 🎉",
      'remaining': ' left',
      'reset': 'Reset',
      'quick_notes': 'Quick notes',
      'no_entries': 'No entries yet',
      'add': 'Add',
      'no_reminders': 'No reminders',
      'settings_title': 'General Settings',
      'goal_dialog': 'Daily goal (ml)',
      'cancel': 'Cancel',
      'save': 'Save',
      'change_goal': 'Daily goal',
      'theme': 'Theme',
      'language': 'Language',
      'light': 'Light',
      'dark': 'Dark',
      'system': 'System',
      'add100': '+100',
      'add250': '+250',
      'add500': '+500',
      'units': 'Units',
      'weight': 'Weight',
      'gender': 'Gender',
      'male': 'Male',
      'female': 'Female',
      'body_type': 'Body type',
      'slim': 'Slim',
      'regular': 'Regular',
      'sporty': 'Sporty',
      'overweight': 'Overweight',
      'weight_unit': 'Weight unit',
      'volume_unit': 'Volume unit',
      'kg': 'kg',
      'lb': 'lb',
      'ml_unit': 'ml',
      'oz': 'oz',
      'welcome': 'Welcome! Quick setup',
      'start': 'Start',
      'whats_new': "What's new",
      'general_settings': 'General Settings',
      'how_much': 'Water intake profile',
      'height': 'Height',
      'all': 'All',
      'fact1': 'About 60% of your body is water.',
      'fact2': 'Even mild dehydration can reduce focus.',
      'fact3': 'Drinking water can boost metabolism slightly.',
      'fact4': 'Thirst can be mistaken for hunger.',
      'fact5': 'A glass of water in the morning helps wake the body.',
      'fact6': 'Caffeine may increase mild dehydration.',
      'fact7': 'Adequate water intake improves skin condition.',
      'fact8': 'Hydration is crucial during exercise.',
      'fact9': 'Low hydration can increase fatigue.',
      'fact10': 'Fruits are water-rich (watermelon, cucumber).',
      'welcome_back': 'Welcome Back',
      'create_account': 'Create Account',
      'email': 'Email',
      'password': 'Password',
      'login': 'Login',
      'signup': 'Sign Up',
      'no_account': 'No account? Sign Up',
      'have_account': 'Have an account? Login',
      'sign_out': 'Sign Out',
      'offline_mode': 'Enter Offline Mode',
      'water': 'Water',
      'coffee': 'Coffee',
      'tea': 'Tea',
      'juice': 'Juice',
      'milk': 'Milk',
    }
  };

  static String tr(BuildContext context, String key) {
    final code = AppSettings.locale.value.languageCode;
    return _t[code]?[key] ?? _t['en']![key] ?? key;
  }
}

class NotificationsService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  static Future<void> init() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings(requestAlertPermission: true, requestBadgePermission: true, requestSoundPermission: true);
    const init = InitializationSettings(android: android, iOS: ios);
    await _plugin.initialize(init);
    await _requestPermissions();
  }

  static Future<void> _requestPermissions() async {
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, badge: true, sound: true);
  }

  static NotificationDetails _details() {
    const android = AndroidNotificationDetails(
      'water_reminders',
      'Water Reminders',
      channelDescription: 'Reminders to drink water',
      importance: Importance.max,
      priority: Priority.high,
    );
    const ios = DarwinNotificationDetails();
    return const NotificationDetails(android: android, iOS: ios);
  }

  // Schedule the next occurrence for the provided time (today or tomorrow). One-shot; call again next app start.
  static Future<void> scheduleOneShotDailyLike(int id, TimeOfDay time, {String? title, String? body}) async {
    final now = DateTime.now();
    var target = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    if (target.isBefore(now)) {
      target = target.add(const Duration(days: 1));
    }
    await _plugin.zonedSchedule(
      id,
      title ?? 'Water Tracker',
      body ?? 'Time to drink water',
      tz.TZDateTime.from(target, tz.local),
      _details(),
      uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> cancel(int id) async {
    await _plugin.cancel(id);
  }

  static Future<void> cancelAll() async {
    await _plugin.cancelAll();
  }
}

 

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    tz.initializeTimeZones();
  } catch (_) {}
  await NotificationsService.init();

  // Initialization is handled within the app's FutureBuilder using _initFirebase
  runApp(const WaterTrackerApp());
}

class WaterTrackerApp extends StatefulWidget {
  const WaterTrackerApp({super.key});

  @override
  State<WaterTrackerApp> createState() => _WaterTrackerAppState();
}

class _WaterTrackerAppState extends State<WaterTrackerApp> {
  Future<bool> _initFirebase() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }
      return true;
    } catch (e) {
      print("Firebase init failed: $e");
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    AppSettings.load();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppSettings.themeMode,
      builder: (context, tm, _) {
        return ValueListenableBuilder<Locale>(
          valueListenable: AppSettings.locale,
          builder: (context, loc, __) {
            return MaterialApp(
              title: 'Су трекері',
              themeMode: tm,
              debugShowCheckedModeBanner: false,
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: ThemeData(
                brightness: Brightness.light,
                useMaterial3: true,
                colorScheme: const ColorScheme(
                  brightness: Brightness.light,
                  primary: Color(0xFF0EA5E9),
                  onPrimary: Colors.white,
                  secondary: Color(0xFF22C55E),
                  onSecondary: Colors.white,
                  error: Color(0xFFEF4444),
                  onError: Colors.white,
                  background: Color(0xFFF2F6FB),
                  onBackground: Color(0xFF0B1220),
                  surface: Color(0xFFF7FBFF),
                  onSurface: Color(0xFF0B1220),
                ),
                scaffoldBackgroundColor: const Color(0x00000000),
                textTheme: ThemeData.light().textTheme.apply(
                  bodyColor: const Color(0xFF0B1220),
                  displayColor: const Color(0xFF0B1220),
                ).copyWith(
                  titleLarge: const TextStyle(fontWeight: FontWeight.w700),
                  bodyLarge: const TextStyle(fontSize: 16),
                  labelLarge: const TextStyle(letterSpacing: 0.1),
                ),
                pageTransitionsTheme: const PageTransitionsTheme(builders: {
                  TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
                  TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
                  TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
                  TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
                  TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
                }),
                navigationBarTheme: NavigationBarThemeData(
                  height: 64,
                  indicatorColor: const Color(0xFF0EA5E9), // Solid Primary Blue
                  elevation: 0,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  labelTextStyle: MaterialStateProperty.resolveWith<TextStyle>((states) {
                    final onSurface = const Color(0xFF0B1220);
                    final color = states.contains(MaterialState.selected)
                        ? Colors.white // White text when selected
                        : onSurface.withOpacity(0.7);
                    return TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w500);
                  }),
                  iconTheme: MaterialStateProperty.resolveWith<IconThemeData>((states) {
                    final onSurface = const Color(0xFF0B1220);
                    final color = states.contains(MaterialState.selected)
                        ? Colors.white // White icon when selected
                        : onSurface.withOpacity(0.7);
                    return IconThemeData(color: color, size: 24);
                  }),
                ),
                cardTheme: CardThemeData(
                  color: Colors.white,
                  margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 0),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
              darkTheme: ThemeData(
                brightness: Brightness.dark,
                useMaterial3: true,
                colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xFF38BDF8),
                  brightness: Brightness.dark,
                ).copyWith(
                  secondary: const Color(0xFF34D399),
                  surface: const Color(0xFF0B1220),
                  error: const Color(0xFFF87171),
                ),
                scaffoldBackgroundColor: const Color(0x00000000),
                textTheme: ThemeData.dark().textTheme.copyWith(
                  titleLarge: const TextStyle(fontWeight: FontWeight.w700),
                  bodyLarge: const TextStyle(fontSize: 16),
                  labelLarge: const TextStyle(letterSpacing: 0.1),
                ),
                navigationBarTheme: const NavigationBarThemeData(
                  height: 64,
                  indicatorColor: Color(0x3322C55E),
                  elevation: 0,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                ),
                cardTheme: CardThemeData(
                  color: const Color(0xFF0F172A),
                  margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 0),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
              locale: loc,
              supportedLocales: const [
                Locale('kk'),
                Locale('ru'),
                Locale('en'),
              ],
              home: FutureBuilder<bool>(
                future: _initFirebase(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SplashScreen();
                  }
                  if (snapshot.hasError || snapshot.data == false) {
                     // Firebase failed - show Setup Screen
                     return Scaffold(
                       body: Center(
                         child: Padding(
                           padding: const EdgeInsets.all(24.0),
                           child: Column(
                             mainAxisAlignment: MainAxisAlignment.center,
                             children: [
                               const Icon(Icons.warning_amber_rounded, size: 64, color: Colors.orange),
                               const SizedBox(height: 16),
                               Text("Firebase Setup Required", style: Theme.of(context).textTheme.headlineSmall),
                               const SizedBox(height: 8),
                               const Text("Please run 'flutterfire configure' in your terminal and restart the app.", textAlign: TextAlign.center),
                               const SizedBox(height: 24),
                               const Text("To view the app in Offline Mode (Demo):"),
                               const SizedBox(height: 8),
                               ElevatedButton(
                                 onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_)=> const SplashScreen())), // Loop back to Splash->Main? No, MainScreen directly.
                                 child: const Text('Enter Offline Mode'),
                               )
                             ],
                           ),
                         ),
                       ),
                     );
                  }
                  
                  // Firebase OK
                  return StreamBuilder<User?>(
                    stream: AuthService().user,
                    builder: (context, userSnapshot) {
                      if (userSnapshot.connectionState == ConnectionState.active) {
                        final user = userSnapshot.data;
                        if (user == null) {
                          return const AuthScreen();
                        }
                        // Logged in: show splash then main within the same home widget
                        return const AuthFlowContainer();
                      }
                      return const Scaffold(body: Center(child: CircularProgressIndicator()));
                    },
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

class AuthFlowContainer extends StatefulWidget {
  const AuthFlowContainer({super.key});
  @override
  State<AuthFlowContainer> createState() => _AuthFlowContainerState();
}

class _AuthFlowContainerState extends State<AuthFlowContainer> {
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      switchInCurve: Curves.easeIn,
      switchOutCurve: Curves.easeOut,
      child: _showSplash 
          ? const SplashScreen(standalone: false, key: ValueKey('splash')) 
          : const MainScreen(key: ValueKey('main')),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class SplashScreen extends StatefulWidget {
  final bool standalone;
  const SplashScreen({this.standalone = true, super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _fadeCtrl;
  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 450))..forward();
    if (widget.standalone) {
      Future.delayed(const Duration(milliseconds: 1000), () {
        if (!mounted) return;
        Navigator.of(context).pushReplacement(PageRouteBuilder(
          pageBuilder: (_, __, ___) => const MainScreen(),
          transitionDuration: const Duration(milliseconds: 400),
          transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
        ));
      });
    }
  }
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Theme.of(context).colorScheme.surface,
          Theme.of(context).brightness == Brightness.light 
              ? Colors.lightBlueAccent.withOpacity(0.3) 
              : Theme.of(context).colorScheme.primary.withOpacity(0.10),
        ],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: FadeTransition(
            opacity: _fadeCtrl,
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(24),
              padding: const EdgeInsets.all(24),
              tint: Theme.of(context).colorScheme.surface,
              showSheen: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.water_drop, size: 64, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(height: 12),
                  Text(L.tr(context, 'appTitle'), style: Theme.of(context).textTheme.titleLarge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
  @override
  void dispose() {
    _fadeCtrl.dispose();
    super.dispose();
  }
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;

  final List<Widget> _pages = const [HomeTab(), RemindersTab(), HistoryTab(), SettingsTab()];

  void _onTap(int idx) {
    setState(() {
      _selectedIndex = idx;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowWelcome());
  }

  Future<void> _maybeShowWelcome() async {
    final p = await AppSettings.getProfile();
    if (p['firstLaunchDone'] == true) return;
    // Show fade-in welcome overlay first
    await _showWelcomeOverlay();
    String unitW = p['unitWeight'];
    String unitV = p['unitVolume'];
    String gender = p['gender'];
    double weightLocal = (p['weightKg'] as double) * (unitW == 'lb' ? 2.20462 : 1.0);

    final weightCtrl = TextEditingController(text: weightLocal.toStringAsFixed(0));
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(L.tr(context, 'welcome')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(child: Text(L.tr(context, 'weight'))),
              SizedBox(width: 120, child: TextField(controller: weightCtrl, keyboardType: TextInputType.number)),
              const SizedBox(width: 8),
              DropdownButton<String>(value: unitW, items: const [
                DropdownMenuItem(value: 'kg', child: Text('kg')),
                DropdownMenuItem(value: 'lb', child: Text('lb')),
              ], onChanged: (v){ if(v!=null){ unitW = v; }}),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(L.tr(context, 'gender'))),
              DropdownButton<String>(value: gender, items: [
                DropdownMenuItem(value: 'male', child: Text(L.tr(context,'male'))),
                DropdownMenuItem(value: 'female', child: Text(L.tr(context,'female'))),
              ], onChanged: (v){ if(v!=null){ gender = v; }}),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(L.tr(context, 'volume_unit'))),
              DropdownButton<String>(value: unitV, items: const [
                DropdownMenuItem(value: 'ml', child: Text('ml')),
                DropdownMenuItem(value: 'oz', child: Text('oz')),
              ], onChanged: (v){ if(v!=null){ unitV = v; }}),
            ]),
          ],
        ),
        actions: [
          _GlassTextButton(onPressed: ()=> Navigator.pop(context,false), label: L.tr(context,'cancel')),
          _GlassTextButton(onPressed: ()=> Navigator.pop(context,true), label: L.tr(context,'save')),
        ],
      ),
    );
    if (saved == true) {
      final wVal = double.tryParse(weightCtrl.text) ?? weightLocal;
      final kg = unitW == 'lb' ? wVal / 2.20462 : wVal;
      await AppSettings.setUnitWeight(unitW);
      await AppSettings.setUnitVolume(unitV);
      await AppSettings.setGender(gender);
      await AppSettings.setWeightKg(kg);
      await AppSettings.setFirstLaunchDone();
      // авто пересчёт цели: 35 мл на кг
      final mlGoal = (35.0 * kg).round();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('goal_ml', mlGoal);
      if (!mounted) return;
      setState((){});
    }
  }

  Future<void> _showWelcomeOverlay() async {
    if (!mounted) return;
    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'welcome',
      transitionDuration: const Duration(milliseconds: 450),
      pageBuilder: (context, anim1, anim2) {
        return const SizedBox.shrink();
      },
      transitionBuilder: (context, anim, secAnim, child) {
        return Opacity(
          opacity: anim.value,
          child: Center(
            child: LiquidGlass(
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(20),
              tint: Theme.of(context).colorScheme.surface,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.water_drop, size: 48, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 12),
                    Text(L.tr(context, 'appTitle'), style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
                    const SizedBox(height: 6),
                    Text(L.tr(context, 'welcome'), style: Theme.of(context).textTheme.bodyLarge, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    _GlassButton(onPressed: (){ Navigator.of(context).pop(); }, icon: Icons.arrow_forward, label: L.tr(context,'start')),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Theme.of(context).colorScheme.surface,
            Theme.of(context).brightness == Brightness.light 
                ? Colors.lightBlueAccent.withOpacity(0.3) 
                : Theme.of(context).colorScheme.primary.withOpacity(0.08),
          ],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: _pages[_selectedIndex],
        ),
        bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(24),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
          tint: Theme.of(context).colorScheme.surface,
          child: NavigationBar(
            backgroundColor: Colors.transparent,
            selectedIndex: _selectedIndex,
            onDestinationSelected: _onTap,
            destinations: [
              NavigationDestination(icon: const Icon(Icons.water_drop_outlined), label: L.tr(context, 'home')),
              NavigationDestination(icon: const Icon(Icons.alarm), label: L.tr(context, 'reminders')),
              NavigationDestination(icon: const Icon(Icons.history), label: L.tr(context, 'history')),
              NavigationDestination(icon: const Icon(Icons.settings), label: L.tr(context, 'settings')),
            ],
          ),
        ),
      ),
    ),
  );
}
}

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> with TickerProviderStateMixin {
  static const _kTodayKey = 'today_ml';
  static const _kGoalKey = 'goal_ml';
  static const _kHistoryKey = 'history_events';

  int _goal = 2000;
  List<String> _history = [];
  late final AnimationController _pulseController;
  List<bool> _visible = [];
  String _unitVolume = 'ml';
  String _unitWeight = 'kg';
  String _gender = 'male';
  double _weightKg = 70.0;
  DrinkType _drinkType = DrinkType.water;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final user = FirebaseAuth.instance.currentUser;
    
    setState(() {
       if (prefs.containsKey('unit_volume')) _unitVolume = prefs.getString('unit_volume')!;
       if (prefs.containsKey('unit_weight')) _unitWeight = prefs.getString('unit_weight')!;
       if (prefs.containsKey('profile_gender')) _gender = prefs.getString('profile_gender')!;
       if (prefs.containsKey('profile_weight')) _weightKg = prefs.getDouble('profile_weight')!;
        _goal = prefs.getInt(_kGoalKey) ?? 2000;
        _history = prefs.getStringList(_kHistoryKey) ?? [];
        final localToday = prefs.getInt(_kTodayKey) ?? 0;
        AppData.todayTotal.value = localToday; // Initialize from prefs
    });

    if (user != null) {
       final db = DatabaseService(user.uid);
       final profile = await db.getUserProfile();
       if (profile != null) {
          setState(() {
             _gender = profile['gender'] ?? _gender;
             _weightKg = (profile['weight'] ?? _weightKg).toDouble();
             _unitVolume = profile['unit_volume'] ?? _unitVolume;
             _unitWeight = profile['unit_weight'] ?? _unitWeight;
             _goal = (profile['daily_goal'] ?? _goal).toInt();
          });
          prefs.setString('unit_volume', _unitVolume);
          prefs.setString('unit_weight', _unitWeight);
          prefs.setString('profile_gender', _gender);
          prefs.setDouble('profile_weight', _weightKg);
          prefs.setInt(_kGoalKey, _goal);
       }
        final dbToday = await db.getTodayTotal();
        if (dbToday != AppData.todayTotal.value) {
           await AppData.setToday(dbToday);
        }
    }
    _checkPulse();
  }
  int get _drinkIndex => DrinkType.values.indexOf(_drinkType);
  void _changeDrink(int delta){
    final vals = DrinkType.values;
    var i = (vals.indexOf(_drinkType) + delta) % vals.length;
    if (i < 0) i += vals.length;
    setState(()=> _drinkType = vals[i]);
  }
  void _addDefault(){
    if (_unitVolume == 'ml') {
      _add(250);
    } else {
      final ml = (8 * _kMlPerOz).round();
      _add(ml);
    }
  }

  static const double _kMlPerOz = 29.5735;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _load();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kHistoryKey, _history);
  }

  void _add(int ml) async {
    final now = DateTime.now();
    final eff = (ml * _drinkType.factor).round();
    
    // Optimistic UI Update
    AppData.updateToday(eff);
    setState(() {
      _history.insert(0, '${now.toIso8601String()}|+$eff|${_drinkType.name}');
      _visible.insert(0, false);
      Future.delayed(const Duration(milliseconds: 50), () {
        if (!mounted) return;
        setState(() => _visible[0] = true);
      });
    });
    
    _save(); // Save to local prefs
    _checkPulse();

    // Save to Firestore
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final db = DatabaseService(user.uid);
      await db.addWaterEntry(eff, _drinkType.name, now);
    }
  }

  void _reset() {
    setState(() {
      _history.clear();
      _visible.clear();
    });
    AppData.setToday(0);
    _save();
    _checkPulse();
  }

  void _checkPulse() {
    if (AppData.todayTotal.value >= _goal) {
      if (!_pulseController.isAnimating) _pulseController.repeat(reverse: true);
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
        _pulseController.reset();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppData.todayTotal,
      builder: (context, today, _) {
        final progress = (today / (_goal == 0 ? 1 : _goal)).clamp(0, 1).toDouble();
        final displayToday = _unitVolume == 'ml' ? today.toDouble() : today / _kMlPerOz;
        final todayLabel = _unitVolume == 'ml' ? L.tr(context, 'ml_unit') : L.tr(context, 'oz');
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: LiquidGlass(
              padding: const EdgeInsets.all(12),
              borderRadius: BorderRadius.circular(20),
              blur: 12,
              tint: Theme.of(context).colorScheme.surface,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(L.tr(context, 'daily_goal'), style: Theme.of(context).textTheme.labelLarge),
                          const SizedBox(height: 4),
                          Builder(builder: (_) {
                            final isMl = _unitVolume == 'ml';
                            final label = isMl ? L.tr(context, 'ml_unit') : L.tr(context, 'oz');
                            final val = isMl ? _goal.toDouble() : _goal / _kMlPerOz;
                            return Text('${val.toStringAsFixed(val >= 100 ? 0 : 1)} $label', style: Theme.of(context).textTheme.titleLarge);
                          }),
                        ],
                      ),
                      const SizedBox.shrink(),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 220,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            FloatingActionButton.small(
                              heroTag: 'resetFab',
                              onPressed: _reset,
                              backgroundColor: Theme.of(context).colorScheme.primary.withOpacity(0.12),
                              elevation: 0,
                              child: Icon(Icons.restart_alt, color: Theme.of(context).colorScheme.primary),
                            ),
                            const Spacer(),
                          ],
                        ),
                        const SizedBox(height: 8),
                        GestureDetector(
                          onHorizontalDragEnd: (d) {
                            _changeDrink(d.primaryVelocity != null && d.primaryVelocity! < 0 ? 1 : -1);
                          },
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            transitionBuilder: (child, anim) {
                              final offset = Tween<Offset>(begin: const Offset(0.2, 0), end: Offset.zero).animate(CurvedAnimation(parent: anim, curve: Curves.easeOut));
                              return SlideTransition(position: offset, child: FadeTransition(opacity: anim, child: child));
                            },
                            child: Column(
                              key: ValueKey(_drinkType),
                              children: [
                                InkResponse(
                                  onTap: _addDefault,
                                  radius: 40,
                                  child: CircleAvatar(
                                    radius: 34,
                                    backgroundColor: Theme.of(context).colorScheme.primary.withOpacity(0.10),
                                    child: Icon(_drinkType.icon, size: 30, color: Theme.of(context).colorScheme.primary),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(L.tr(context, _drinkType.name.toLowerCase()).toUpperCase(), style: Theme.of(context).textTheme.labelLarge),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        _WaterBar(progress: progress, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(height: 8),
                        Builder(builder: (_) {
                          final remainingMl = (_goal - today).clamp(0, _goal);
                          final remDisplay = _unitVolume == 'ml' ? remainingMl.toDouble() : remainingMl / _kMlPerOz;
                          final remLabel = _unitVolume == 'ml' ? L.tr(context, 'ml_unit') : L.tr(context, 'oz');
                          return Text(progress >= 1 ? L.tr(context, 'goal_reached') : '${remDisplay.toStringAsFixed(remDisplay >= 100 ? 0 : 1)} $remLabel', style: Theme.of(context).textTheme.bodyLarge);
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        ..._buildAddButtons(context),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  LiquidGlass(
                    borderRadius: BorderRadius.circular(16),
                    padding: const EdgeInsets.all(12),
                    tint: Theme.of(context).colorScheme.surface,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.lightbulb_outline),
                        const SizedBox(width: 10),
                        Expanded(child: Text(_factOfTheDay(context)))
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildAddButtons(BuildContext context){
    if (_unitVolume == 'ml') {
      return [
        _GlassButton(onPressed: () => _add(100), icon: Icons.local_drink, label: '+100 ${L.tr(context,'ml_unit')}'),
        _GlassButton(onPressed: () => _add(250), icon: Icons.local_drink, label: '+250 ${L.tr(context,'ml_unit')}'),
        _GlassButton(onPressed: () => _add(500), icon: Icons.local_drink, label: '+500 ${L.tr(context,'ml_unit')}'),
      ];
    } else {
      int mlFromOz(num oz)=> (oz * _kMlPerOz).round();
      return [
        _GlassButton(onPressed: () => _add(mlFromOz(4)), icon: Icons.local_drink, label: '+4 ${L.tr(context,'oz')}'),
        _GlassButton(onPressed: () => _add(mlFromOz(8)), icon: Icons.local_drink, label: '+8 ${L.tr(context,'oz')}'),
        _GlassButton(onPressed: () => _add(mlFromOz(16)), icon: Icons.local_drink, label: '+16 ${L.tr(context,'oz')}'),
      ];
    }
  }

  String _factOfTheDay(BuildContext context) {
    final keys = ['fact1','fact2','fact3','fact4','fact5','fact6','fact7','fact8','fact9','fact10'];
    final day = DateTime.now().difference(DateTime(2025,1,1)).inDays;
    final k = keys[day % keys.length];
    return L.tr(context, k);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }
}

// ... (rest of the code remains the same)

class RemindersTab extends StatefulWidget {
  const RemindersTab({super.key});

  @override
  State<RemindersTab> createState() => _RemindersTabState();
}

class _RemindersTabState extends State<RemindersTab> {
  static const _kRemindersKey = 'reminders_list';
  List<TimeOfDay> _reminders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kRemindersKey) ?? [];
    setState(() {
      _reminders = raw.map((s) {
        final m = jsonDecode(s) as Map<String, dynamic>;
        return TimeOfDay(hour: m['h'] as int, minute: m['m'] as int);
      }).toList();
    });
    // Schedule current reminders on load
    await NotificationsService.cancelAll();
    for (final t in _reminders) {
      final id = t.hour * 60 + t.minute;
      await NotificationsService.scheduleOneShotDailyLike(id, t, title: 'Water Tracker', body: L.tr(context, 'reminders'));
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _reminders.map((t) => jsonEncode({'h': t.hour, 'm': t.minute})).toList();
    await prefs.setStringList(_kRemindersKey, raw);
    // Reschedule notifications
    await NotificationsService.cancelAll();
    for (final t in _reminders) {
      final id = t.hour * 60 + t.minute;
      await NotificationsService.scheduleOneShotDailyLike(id, t, title: 'Water Tracker', body: L.tr(context, 'reminders'));
    }
  }

  Future<void> _addReminder() async {
    final now = TimeOfDay.now();
    final picked = await showTimePicker(context: context, initialTime: now);
    if (picked != null) {
      setState(() => _reminders.add(picked));
      _reminders.sort((a, b) => a.hour != b.hour ? a.hour - b.hour : a.minute - b.minute);
      _save();
    }
  }

  void _remove(int idx) {
    setState(() => _reminders.removeAt(idx));
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(L.tr(context, 'reminders'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                _GlassIconButton(onPressed: _addReminder, icon: Icons.add)
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _reminders.isEmpty
                  ? Center(child: Text(L.tr(context, 'no_reminders')))
                  : ListView.separated(
                      itemCount: _reminders.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final t = _reminders[i];
                        final label = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
                        return GlassContainer(
                          borderRadius: BorderRadius.circular(16),
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            leading: const Icon(Icons.alarm),
                            title: Text(label),
                            trailing: IconButton(onPressed: () => _remove(i), icon: const Icon(Icons.delete_outline)),
                          ),
                        );
                      },
                    ),
            )
          ],
        ),
      ),
    );
  }
}

// ... (rest of the code remains the same)

class HistoryTab extends StatefulWidget {
  const HistoryTab({super.key});

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<HistoryTab> {
  final String _kHistoryKey = 'history_events';
  List<Map<String, String>> _items = [];
  bool _loading = true;
  String? _filterType; // null = all

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kHistoryKey) ?? [];
    setState(() {
      _items = list.map((s) {
        final parts = s.split('|');
        final time = parts.isNotEmpty ? parts[0] : '';
        String amt = parts.length > 1 ? parts[1] : '';
        String type = parts.length > 2 ? parts[2] : 'water';
        if (type.isEmpty && amt.contains('|')) {
          final p = amt.split('|');
          amt = p.first;
          type = p.length > 1 ? p[1] : 'water';
        }
        return {'time': time, 'amt': amt, 'type': type};
      }).toList();
      _loading = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = _items.map((m) => '${m['time']}|${m['amt']}|${m['type'] ?? 'water'}').toList();
    await prefs.setStringList(_kHistoryKey, raw);
  }

  void _deleteAt(int index) async {
    final user = FirebaseAuth.instance.currentUser;
    final item = _items[index];
    final id = item['id'];
    final ml = _parseMl(item['amt'] ?? '0');

    if (user != null && id != null) {
      await DatabaseService(user.uid).deleteWaterEntry(id);
    }

    // Update global state if it's today
    final timeStr = item['time'] ?? '';
    final dt = DateTime.tryParse(timeStr);
    final now = DateTime.now();
    if (dt != null && dt.day == now.day && dt.month == now.month && dt.year == now.year) {
      await AppData.updateToday(-ml);
    }

    setState(() {
      _items.removeAt(index);
    });
    await _persist();
  }

  int _parseMl(String amt){
    final n = amt.replaceAll('+', '').replaceAll('ml', '').trim();
    return int.tryParse(n) ?? 0;
  }

  Map<String,int> _totalsByType(){
    final m = <String,int>{};
    for (final it in _items){
      final t = it['type'] ?? 'water';
      m[t] = (m[t] ?? 0) + _parseMl(it['amt'] ?? '');
    }
    return m;
  }

  List<Map<String,String>> get _filteredItems {
    if (_filterType == null) return _items;
    return _items.where((e) => (e['type'] ?? 'water') == _filterType).toList();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    
    if (user != null) {
      return StreamBuilder<List<Map<String, dynamic>>>(
        stream: DatabaseService(user.uid).historyStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snapshot.data ?? [];
          
          // Map Firestore docs to our format
          _items = docs.map<Map<String, String>>((d) {
            final ts = d['timestamp'] as Timestamp?;
            final timeStr = ts != null ? ts.toDate().toIso8601String() : '';
            return {
              'id': d['id'] as String,
              'time': timeStr,
              'amt': (d['amount'] ?? 0).toString(),
              'type': d['type'] as String? ?? 'water',
            };
          }).toList();

          if (_items.isEmpty) return Center(child: Text(L.tr(context, 'no_entries')));
          
          return _buildList(context);
        },
      );
    }

    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_items.isEmpty) return Center(child: Text(L.tr(context, 'no_entries')));
    return _buildList(context);
  }

  Widget _buildList(BuildContext context) {
    final totals = _totalsByType();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: ListView.separated(
          itemCount: _filteredItems.length + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            if (i == 0) {
              final types = [
                {'t':'all','icon': Icons.all_inclusive},
                {'t':'water','icon': Icons.water_drop},
                {'t':'coffee','icon': Icons.local_cafe},
                {'t':'tea','icon': Icons.emoji_food_beverage},
                {'t':'juice','icon': Icons.local_drink},
                {'t':'milk','icon': Icons.icecream},
              ];
              return GlassContainer(
              borderRadius: BorderRadius.circular(16),
              padding: const EdgeInsets.all(8),
              child: Wrap(
                    spacing: 8,
                    children: [
                      for (final m in types)
                        ChoiceChip(
                           showCheckmark: false,
                           backgroundColor: Colors.white.withAlpha(Theme.of(context).brightness == Brightness.dark ? 25 : 15),
                           selectedColor: Theme.of(context).colorScheme.primary.withOpacity(0.2),
                           side: BorderSide(color: Theme.of(context).colorScheme.primary.withOpacity(0.08)),
                           labelStyle: TextStyle(
                             color: Theme.of(context).colorScheme.onSurface,
                             fontSize: 13,
                             fontWeight: _filterType == m['t'] ? FontWeight.bold : FontWeight.normal,
                           ),
                           selected: _filterType == null ? m['t']=='all' : _filterType == m['t'],
                          label: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(m['icon'] as IconData, size: 16, color: Theme.of(context).colorScheme.primary.withOpacity(0.8)),
                            const SizedBox(width: 6),
                             Text(m['t']=='all' ? L.tr(context,'all') : L.tr(context, m['t'] as String).toUpperCase()),
                            if (m['t']!='all') ...[
                              const SizedBox(width: 6),
                              Text('${totals[m['t']] ?? 0} ${L.tr(context,'ml_unit')}', style: const TextStyle(fontSize: 12)),
                            ]
                          ]),
                          onSelected: (_){ setState(()=> _filterType = (m['t']=='all') ? null : m['t'] as String); },
                        ),
                    ],
                  ),
                );
            }
            final item = _filteredItems[i-1];
            final time = DateTime.tryParse(item['time']!) ?? DateTime.now();
            final amt = item['amt'] ?? '';
            final type = item['type'] ?? 'water';
            final icon = _iconForDrink(type);
            final deleteBg = Container(
                decoration: BoxDecoration(
                  color: Colors.redAccent.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: const Icon(Icons.delete, color: Colors.white),
              );
            return Dismissible(
              key: ValueKey('${item['time']}-${item['amt']}'),
              background: deleteBg,
              secondaryBackground: deleteBg,
              onDismissed: (_) => _deleteAt(_items.indexOf(item)),
              child: GlassContainer(
              borderRadius: BorderRadius.circular(16),
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: Icon(icon),
                title: Text(amt),
                subtitle: Text('${time.day}.${time.month} ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}'),
                trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _deleteAt(_items.indexOf(item))),
              ),
            ),
            );
          },
        ),
      ),
    );
  }
}

// ... (rest of the code remains the same)

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  static const _kGoalKey = 'goal_ml';
  int _goal = 2000;
  String _unitWeight = 'kg';
  String _unitVolume = 'ml';
  String _gender = 'male';
  double _weightKg = 70.0;
  double _heightCm = 170.0;
  late TextEditingController _weightCtrl;
  late TextEditingController _heightCtrl;
  void _openLanguageSheet() {
    showModalBottomSheet(
      context: context,
      builder: (_) {
        final langs = const [Locale('kk'), Locale('ru'), Locale('en')];
        String labelFor(Locale l)=> {'kk':'Қазақша','ru':'Русский','en':'English'}[l.languageCode] ?? l.languageCode.toUpperCase();
        return Wrap(
          spacing: 8,
          children: [
            for (final l in langs)
              ListTile(
                title: Text(labelFor(l)),
                onTap: () async { await AppSettings.setLocale(l); if (Navigator.canPop(context)) Navigator.pop(context); },
              ),
          ],
        );
      },
    );
  }
  void _openThemeSheet() {
    showModalBottomSheet(
      context: context,
      builder: (_) {
        return Wrap(
          spacing: 8,
          children: [
            for (final m in [ThemeMode.light, ThemeMode.dark, ThemeMode.system])
              ListTile(
                title: Text(m == ThemeMode.dark ? L.tr(context,'dark') : (m == ThemeMode.system ? L.tr(context,'system') : L.tr(context,'light'))),
                onTap: () async { await AppSettings.setTheme(m); if (Navigator.canPop(context)) Navigator.pop(context); },
              ),
          ],
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _weightCtrl = TextEditingController();
    _heightCtrl = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _goal = prefs.getInt(_kGoalKey) ?? 2000);
    final profile = await AppSettings.getProfile();
    setState(() {
      _unitWeight = profile['unitWeight'] as String;
      _unitVolume = profile['unitVolume'] as String;
      _gender = profile['gender'] as String;
      _weightKg = (profile['weightKg'] as double);
      _heightCm = (profile['heightCm'] as double);
      final localWeight = _unitWeight == 'lb' ? (_weightKg * 2.20462) : _weightKg;
      _weightCtrl.text = localWeight.toStringAsFixed(0);
      _heightCtrl.text = _heightCm.toStringAsFixed(0);
    });
  }

  Future<void> _setGoal() async {
    final controller = TextEditingController(text: _goal.toString());
    final res = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(L.tr(context, 'goal_dialog')),
        content: TextField(controller: controller, keyboardType: TextInputType.number),
        actions: [
          _GlassTextButton(onPressed: () => Navigator.pop(context, false), label: L.tr(context,'cancel')),
          _GlassTextButton(onPressed: () => Navigator.pop(context, true), label: L.tr(context,'save')),
        ],
      ),
    );
    if (res == true) {
      final val = int.tryParse(controller.text) ?? _goal;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kGoalKey, val);
      setState(() => _goal = val);

      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await DatabaseService(user.uid).updateUserProfile(
          gender: _gender,
          weight: _weightKg,
          height: _heightCm,
          unitWeight: _unitWeight,
          unitVolume: _unitVolume,
          dailyGoal: val,
        );
      }
    }
  }

  Future<void> _saveProfile() async {
    final local = double.tryParse(_weightCtrl.text) ?? (_unitWeight == 'lb' ? _weightKg * 2.20462 : _weightKg);
    final kg = _unitWeight == 'lb' ? local / 2.20462 : local;
    final hLocal = double.tryParse(_heightCtrl.text) ?? _heightCm;
    
    await AppSettings.setUnitWeight(_unitWeight);
    await AppSettings.setUnitVolume(_unitVolume);
    await AppSettings.setGender(_gender);
    await AppSettings.setWeightKg(kg);
    await AppSettings.setHeightCm(hLocal);
    
    final double heightAdjPerCm = 0.4;
    final mlGoal = (35.0 * kg + heightAdjPerCm * (hLocal - 170.0)).round();
    
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kGoalKey, mlGoal);
    
    setState(() {
      _goal = mlGoal;
      _weightKg = kg;
      _heightCm = hLocal;
    });

    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await DatabaseService(user.uid).updateUserProfile(
        gender: _gender,
        weight: kg,
        height: hLocal,
        unitWeight: _unitWeight,
        unitVolume: _unitVolume,
        dailyGoal: mlGoal,
      );
    }
  }

  String _calcBodyType(double kg, String gender) {
    if (gender == 'female') {
      if (kg < 50) return L.tr(context, 'slim');
      if (kg < 65) return L.tr(context, 'regular');
      if (kg < 80) return L.tr(context, 'sporty');
      return L.tr(context, 'overweight');
    } else {
      if (kg < 60) return L.tr(context, 'slim');
      if (kg < 75) return L.tr(context, 'regular');
      if (kg < 90) return L.tr(context, 'sporty');
      return L.tr(context, 'overweight');
    }
  }

  @override
  void dispose() {
    _weightCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(16),
          padding: const EdgeInsets.all(16),
          tint: Theme.of(context).colorScheme.surface,
          child: SingleChildScrollView(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text(L.tr(context, 'settings_title'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.language),
                title: Text(L.tr(context, 'language')),
                subtitle: ValueListenableBuilder<Locale>(
                  valueListenable: AppSettings.locale,
                  builder: (context, loc, _) => Text(loc.languageCode.toUpperCase()),
                ),
                trailing: IconButton(icon: const Icon(Icons.more_vert), onPressed: _openLanguageSheet),
              ),
              const SizedBox.shrink(),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: Text(L.tr(context, 'theme')),
                subtitle: ValueListenableBuilder<ThemeMode>(
                  valueListenable: AppSettings.themeMode,
                  builder: (context, tm, _) {
                    String label(ThemeMode m)=> m == ThemeMode.dark ? L.tr(context,'dark') : (m == ThemeMode.system ? L.tr(context,'system') : L.tr(context,'light'));
                    return Text(label(tm));
                  },
                ),
                trailing: IconButton(icon: const Icon(Icons.more_vert), onPressed: _openThemeSheet),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.straighten),
                title: Text(L.tr(context,'weight_unit')),
                subtitle: Text(_unitWeight.toUpperCase()),
                trailing: DropdownButton<String>(
                  value: _unitWeight,
                  items: const [
                    DropdownMenuItem(value: 'kg', child: Text('kg')),
                    DropdownMenuItem(value: 'lb', child: Text('lb')),
                  ],
                  onChanged: (v){ if(v!=null){ setState(()=> _unitWeight = v); _saveProfile(); }},
                ),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.opacity),
                title: Text(L.tr(context,'volume_unit')),
                subtitle: Text(_unitVolume.toLowerCase()),
                trailing: DropdownButton<String>(
                  value: _unitVolume,
                  items: const [
                    DropdownMenuItem(value: 'ml', child: Text('ml')),
                    DropdownMenuItem(value: 'oz', child: Text('oz')),
                  ],
                  onChanged: (v){ if(v!=null){ setState(()=> _unitVolume = v); _saveProfile(); }},
                ),
              ),
              const SizedBox(height: 16),
              Text(L.tr(context, 'how_much'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(L.tr(context,'gender')),
                subtitle: Text(_gender == 'male' ? L.tr(context,'male') : L.tr(context,'female')),
                trailing: DropdownButton<String>(
                  value: _gender,
                  items: [
                    DropdownMenuItem(value: 'male', child: Text(L.tr(context,'male'))),
                    DropdownMenuItem(value: 'female', child: Text(L.tr(context,'female'))),
                  ],
                  onChanged: (v){ if(v!=null){ setState(()=> _gender = v); _saveProfile(); }},
                ),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.monitor_weight),
                title: Text(L.tr(context,'weight')),
                subtitle: Text('${_weightCtrl.text} ${_unitWeight.toUpperCase()}'),
                trailing: SizedBox(
                  width: 120,
                  child: TextField(
                    controller: _weightCtrl,
                    keyboardType: TextInputType.number,
                    onSubmitted: (_){ _saveProfile(); },
                  ),
                ),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.height),
                title: Text(L.tr(context,'height')),
                subtitle: Text('${_heightCtrl.text} cm'),
                trailing: SizedBox(
                  width: 120,
                  child: TextField(
                    controller: _heightCtrl,
                    keyboardType: TextInputType.number,
                    onSubmitted: (_){ _saveProfile(); },
                  ),
                ),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.fitness_center),
                title: Text(L.tr(context,'body_type')),
                subtitle: Text(_calcBodyType(_weightKg, _gender)),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.flag),
                title: Text(L.tr(context, 'change_goal')),
                subtitle: Builder(builder: (_) {
                  final isMl = _unitVolume == 'ml';
                  final label = isMl ? L.tr(context,'ml_unit') : L.tr(context,'oz');
                  final value = isMl ? _goal.toDouble() : (_goal / 29.5735);
                  return Text('${value.toStringAsFixed(value>=100?0:1)} $label');
                }),
                trailing: _GlassTextButton(onPressed: _setGoal, label: L.tr(context, 'edit')),
              ),
              Divider(height: 1, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.05)),
              ListTile(
                leading: const Icon(Icons.new_releases_outlined),
                title: Text(L.tr(context,'whats_new')),
                onTap: (){
                  showDialog(context: context, builder: (_)=> AlertDialog(
                    title: Text(L.tr(context,'whats_new')),
                    content: const Text('- Units (kg/lb, ml/oz)\n- Gender & Weight with auto body type\n- Ring progress redesign\n- History swipe delete\n- Welcome quick setup'),
                    actions: [ _GlassTextButton(onPressed: ()=> Navigator.pop(context), label: 'OK') ],
                  ));
                },
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: _GlassTextButton(
                  onPressed: () async {
                    await AuthService().signOut();
                  },
                  label: L.tr(context, 'sign_out'),
                  color: Colors.redAccent.withOpacity(0.8),
                ),
              ),
              const SizedBox(height: 24),
            ],
            ),
          ),
        ),
      ),
    );
  }
}

// removed obsolete _RingArcProgress and _RingArcPainter
