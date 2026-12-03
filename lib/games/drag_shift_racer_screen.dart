import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0A0E14);
const Color _panelBg = Color(0xFF141C26);
const Color _skyTop = Color(0xFF1B2A41);
const Color _skyBottom = Color(0xFF0C121B);
const Color _roadColor = Color(0xFF23262C);
const Color _roadEdge = Color(0xFFF4D35E);
const Color _laneLine = Color(0x66FFFFFF);
const Color _playerBody = Color(0xFFE53935);
const Color _playerDark = Color(0xFF9E1C1C);
const Color _glass = Color(0xFFB3E5FC);
const Color _perfectGreen = Color(0xFF00E676);
const Color _redlineRed = Color(0xFFFF1744);
const Color _amber = Color(0xFFFFC107);

/// Quarter-mile length in metres.
const double _track = 402.3;

/// Speed bands (m/s) for the five forward gears.
const List<List<double>> _gearBands = <List<double>>[
  <double>[0, 13],
  <double>[13, 24],
  <double>[24, 35],
  <double>[35, 46],
  <double>[46, 58],
];

/// Pull (m/s^2) available in each gear.
const List<double> _gearAccel = <double>[7.0, 6.0, 5.0, 4.0, 3.2];

/// Lower edge of the highlighted green "Perfect Shift" zone (rpm fraction).
const double _perfectLo = 0.66;
const double _perfectHi = 0.92;

/// A fast-moving parallax streak used for the speed blur.
class _Streak {
  _Streak(this.x, this.y, this.len, this.thick, this.parallax);

  final double x;
  final double y;
  final double len;
  final double thick;
  final double parallax;
}

/// A distant skyline block drawn behind the road.
class _Building {
  _Building(this.x, this.w, this.h, this.shade);

  final double x;
  final double w;
  final double h;
  final double shade;
}

/// A roadside marker pole that whips past at speed.
class _Pole {
  _Pole(this.x);

  final double x;
}

/// Offline Drag Shift Racer: a side-view quarter-mile sprint against an
/// escalating rival. Tap SHIFT UP while the tachometer needle sits in the green
/// zone for a turbo burst; shift early or bounce off the limiter and lose speed.
///
/// [DragShiftRacerScreen.isAlibiMode] opens on a race already in progress so a
/// quick-switch launch looks like a session underway.
class DragShiftRacerScreen extends StatefulWidget {
  const DragShiftRacerScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<DragShiftRacerScreen> createState() => _DragShiftRacerScreenState();
}

class _DragShiftRacerScreenState extends State<DragShiftRacerScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<DragShiftRacerScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _unit = 1;

  // phase: 0 = countdown, 1 = racing, 2 = result
  int _phase = 0;
  double _countdown = 3.0;
  double _goT = 0;

  double _playerDist = 0;
  double _aiDist = 0;
  double _playerSpeed = 0;
  double _aiSpeed = 0;
  int _playerGear = 1;
  int _aiGear = 1;
  double _turboT = 0;
  double _elapsed = 0;
  double _playerFinishT = -1;
  double _aiFinishT = -1;
  bool _won = false;

  String _shiftMsg = '';
  double _shiftMsgT = 0;
  bool _shiftGood = false;

  double _roadScroll = 0;
  bool _dialogOpen = false;

  int _streak = 0;
  int _tier = 1;
  int _bestTimeMs = 0;
  int _bestStreak = 0;

  final List<_Streak> _streaks = <_Streak>[];
  final List<_Building> _buildings = <_Building>[];
  final List<_Pole> _poles = <_Pole>[];
  bool _sceneryReady = false;

  double get _aiPower => 0.84 + math.min(_tier, 11) * 0.022;
  double get _aiShiftPoint => (0.72 + math.min(_tier, 12) * 0.016).clamp(0.70, 0.93);
  double get _pxPerM => _viewW * 0.021;
  double get _rpmNorm => _rpmFor(_playerSpeed, _playerGear);
  int get _timeMs => _elapsed <= 0 ? 0 : (_elapsed * 1000).round();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _bootstrap();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final time = await AppStorage.readDragShiftTime();
    final streak = await AppStorage.readDragShiftStreak();
    if (!mounted) return;
    _bestTimeMs = time;
    _bestStreak = streak;
    if (widget.isAlibiMode) {
      _tier = 3 + _rng.nextInt(5);
      _streak = 2 + _rng.nextInt(6);
      if (_streak > _bestStreak) _bestStreak = _streak;
      if (_bestTimeMs == 0) _bestTimeMs = 9000 + _rng.nextInt(3500);
      _playerDist = _track * 0.62;
      _aiDist = _track * 0.55;
      _playerSpeed = 44;
      _aiSpeed = 42;
      _playerGear = 5;
      _aiGear = 5;
      _elapsed = 9.5 + _rng.nextDouble() * 3;
      _phase = 1;
      await _persist();
    }
  }

  Future<void> _persist() async {
    await AppStorage.saveDragShiftTime(_bestTimeMs);
    await AppStorage.saveDragShiftStreak(_bestStreak);
  }

  // ------------------------------------------------------------- geometry

  double _gearLo(int gear) => _gearBands[gear - 1][0];
  double _gearHi(int gear) => _gearBands[gear - 1][1];

  double _rpmFor(double speed, int gear) =>
      ((speed - _gearLo(gear)) / (_gearHi(gear) - _gearLo(gear))).clamp(0.0, 1.0);

  void _ensureScenery() {
    if (_sceneryReady) return;
    for (var i = 0; i < 22; i++) {
      _streaks.add(_Streak(
        _rng.nextDouble(),
        _rng.nextDouble(),
        40 + _rng.nextDouble() * 90,
        1.5 + _rng.nextDouble() * 2.5,
        1.4 + _rng.nextDouble() * 0.5,
      ));
    }
    for (var i = 0; i < 14; i++) {
      _buildings.add(_Building(
        i / 14,
        0.05 + _rng.nextDouble() * 0.05,
        0.14 + _rng.nextDouble() * 0.22,
        _rng.nextDouble(),
      ));
    }
    for (var i = 0; i < 10; i++) {
      _poles.add(_Pole(i / 10));
    }
    _sceneryReady = true;
  }

  void _syncGeometry(Size size) {
    _viewW = size.width;
    _viewH = size.height;
    _unit = (_viewW / 360).clamp(0.8, 1.6);
    _ensureScenery();
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    final step = raw.clamp(0.0, 0.05);
    setState(() => _update(step));
  }

  void _update(double step) {
    if (_shiftMsgT > 0) _shiftMsgT -= step;

    if (_phase == 0) {
      _countdown -= step;
      if (_countdown <= 0) {
        _phase = 1;
        _goT = 0.8;
      }
      return;
    }

    if (_phase != 1) return;

    _elapsed += step;
    if (_goT > 0) _goT -= step;
    _accelPlayer(step);
    _accelAi(step);
    _roadScroll += _playerSpeed * step;

    if (_aiDist >= _track && _aiFinishT < 0) _aiFinishT = _elapsed;
    if (_playerDist >= _track && _playerFinishT < 0) {
      _playerFinishT = _elapsed;
      _finishRace();
    }
  }

  void _accelPlayer(double step) {
    final accel = _gearAccel[_playerGear - 1];
    final hi = _gearHi(_playerGear);
    final mult = _turboT > 0 ? 1.7 : 1.0;
    if (_playerSpeed < hi) {
      _playerSpeed = math.min(hi, _playerSpeed + accel * mult * step);
    } else {
      // Pinned against the limiter: the engine bogs and bleeds speed.
      _playerSpeed = math.max(hi - 6, _playerSpeed - 3.5 * step);
    }
    if (_turboT > 0) _turboT -= step;
    if (_playerSpeed < 0) _playerSpeed = 0;
    _playerDist += _playerSpeed * step;
  }

  void _accelAi(double step) {
    final accel = _gearAccel[_aiGear - 1] * _aiPower;
    final hi = _gearHi(_aiGear);
    if (_aiSpeed < hi) {
      _aiSpeed = math.min(hi, _aiSpeed + accel * step);
    } else {
      _aiSpeed = math.max(hi - 6, _aiSpeed - 3.0 * step);
    }
    if (_aiGear < 5 && _rpmFor(_aiSpeed, _aiGear) >= _aiShiftPoint) {
      _aiGear++;
    }
    if (_aiSpeed < 0) _aiSpeed = 0;
    _aiDist += _aiSpeed * step;
  }

  // ---------------------------------------------------------------- input

  void _shiftUp() {
    if (_phase != 1 || _playerGear >= 5) return;
    final rpm = _rpmNorm;
    if (rpm >= _perfectLo && rpm <= _perfectHi) {
      _playerGear++;
      _playerSpeed = math.min(_gearHi(_playerGear), _playerSpeed + 2.2);
      _turboT = 0.7;
      _flash('PERFECT!', true);
    } else if (rpm < _perfectLo) {
      _playerGear++;
      _playerSpeed = math.max(0, _playerSpeed - 2.5);
      _flash('EARLY', false);
    } else {
      _playerGear++;
      _playerSpeed = math.max(0, _playerSpeed - 1.2);
      _flash('REDLINE', false);
    }
    setState(() {});
  }

  void _flash(String message, bool good) {
    _shiftMsg = message;
    _shiftMsgT = 0.8;
    _shiftGood = good;
  }

  // --------------------------------------------------------------- result

  void _finishRace() {
    _won = _aiFinishT < 0 || _playerFinishT < _aiFinishT;
    if (_won) {
      _streak++;
      if (_streak > _bestStreak) _bestStreak = _streak;
      _tier = math.min(_tier + 1, 12);
    } else {
      _streak = 0;
    }
    final ms = (_playerFinishT * 1000).round();
    if (_bestTimeMs == 0 || ms < _bestTimeMs) _bestTimeMs = ms;
    _phase = 2;
    unawaited(_persist());
    unawaited(_showResult());
  }

  Future<void> _showResult() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(_won ? 'You win!' : 'Beaten!'),
        content: Text(
          'Quarter mile: ${_fmtTime(_timeMs)} s\n'
          'Win streak: $_streak\n'
          'Opponent tier: $_tier\n'
          'Best time: ${_fmtTime(_bestTimeMs)} s\n'
          'Highest streak: $_bestStreak',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Race again'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _dialogOpen = false;
    if (again == true) _newRace();
  }

  void _newRace() {
    setState(() {
      _phase = 0;
      _countdown = 3.0;
      _goT = 0;
      _playerDist = 0;
      _aiDist = 0;
      _playerSpeed = 0;
      _aiSpeed = 0;
      _playerGear = 1;
      _aiGear = 1;
      _turboT = 0;
      _elapsed = 0;
      _playerFinishT = -1;
      _aiFinishT = -1;
      _shiftMsg = '';
      _shiftMsgT = 0;
      _roadScroll = 0;
      _won = false;
      _dialogOpen = false;
    });
  }

  String _fmtTime(int ms) => ms <= 0 ? '--.--' : (ms / 1000).toStringAsFixed(2);

  Color _aiBodyFor(int tier) {
    const palette = <Color>[
      Color(0xFF42A5F5),
      Color(0xFFAB47BC),
      Color(0xFF26A69A),
      Color(0xFFEF6C00),
      Color(0xFF7E57C2),
      Color(0xFF00ACC1),
    ];
    return palette[tier % palette.length];
  }

  // ------------------------------------------------------------------- ui

  @override
  Widget build(BuildContext context) {
    return guardBoard(
      Scaffold(
        backgroundColor: _pageBg,
        appBar: AppBar(
          backgroundColor: _panelBg,
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Back',
            onPressed: handleBoardBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: const Text(
            'Drag Shift Racer',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'Restart',
              onPressed: _newRace,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: _buildStats(),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size =
                        Size(constraints.maxWidth, constraints.maxHeight);
                    _syncGeometry(size);
                    return CustomPaint(
                      size: size,
                      painter: _RacePainter(
                        unit: _unit,
                        viewW: _viewW,
                        viewH: _viewH,
                        playerDist: _playerDist,
                        aiDist: _aiDist,
                        playerSpeed: _playerSpeed,
                        aiSpeed: _aiSpeed,
                        pxPerM: _pxPerM,
                        roadScroll: _roadScroll,
                        streaks: _streaks,
                        buildings: _buildings,
                        poles: _poles,
                        phase: _phase,
                        countdown: _countdown,
                        goT: _goT,
                        shiftMsg: _shiftMsg,
                        shiftMsgT: _shiftMsgT,
                        shiftGood: _shiftGood,
                        aiColor: _aiBodyFor(_tier),
                        tier: _tier,
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                child: _buildControls(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStats() {
    return Row(
      children: <Widget>[
        Expanded(
          child: _StatChip(
            label: 'TIME',
            value: _fmtTime(_timeMs),
            color: const Color(0xFF81C784),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _StatChip(
            label: 'STREAK',
            value: '$_streak',
            color: _amber,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _StatChip(
            label: 'TIER',
            value: '$_tier',
            color: const Color(0xFFEF5350),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: _fmtTime(_bestTimeMs),
            color: const Color(0xFF64B5F6),
          ),
        ),
      ],
    );
  }

  Widget _buildControls() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 128,
          height: 128,
          child: CustomPaint(
            painter: _TachPainter(
              rpmNorm: _rpmNorm,
              gear: _playerGear,
              speedKmh: _playerSpeed * 3.6,
              unit: _unit,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _phase == 0
                    ? 'Get ready...'
                    : 'Tap when the needle hits the green zone',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 66,
                child: FilledButton(
                  onPressed: _phase == 1 && _playerGear < 5 ? _shiftUp : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF1565C0),
                    disabledBackgroundColor: const Color(0xFF243040),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: Text(
                    _playerGear >= 5 ? 'TOP GEAR' : 'SHIFT UP',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      decoration: BoxDecoration(
        color: _panelBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws the track, both cars, the parallax scenery and the countdown banner.
class _RacePainter extends CustomPainter {
  _RacePainter({
    required this.unit,
    required this.viewW,
    required this.viewH,
    required this.playerDist,
    required this.aiDist,
    required this.playerSpeed,
    required this.aiSpeed,
    required this.pxPerM,
    required this.roadScroll,
    required this.streaks,
    required this.buildings,
    required this.poles,
    required this.phase,
    required this.countdown,
    required this.goT,
    required this.shiftMsg,
    required this.shiftMsgT,
    required this.shiftGood,
    required this.aiColor,
    required this.tier,
  });

  final double unit;
  final double viewW;
  final double viewH;
  final double playerDist;
  final double aiDist;
  final double playerSpeed;
  final double aiSpeed;
  final double pxPerM;
  final double roadScroll;
  final List<_Streak> streaks;
  final List<_Building> buildings;
  final List<_Pole> poles;
  final int phase;
  final double countdown;
  final double goT;
  final String shiftMsg;
  final double shiftMsgT;
  final bool shiftGood;
  final Color aiColor;
  final int tier;

  @override
  void paint(Canvas canvas, Size size) {
    _drawSky(canvas, size);
    _drawBuildings(canvas, size);
    _drawRoad(canvas, size);
    _drawPoles(canvas, size);
    _drawStreaks(canvas, size);
    _drawCars(canvas, size);
    _drawProgress(canvas, size);
    _drawBanner(canvas, size);
  }

  void _drawSky(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[_skyTop, _skyBottom],
        ).createShader(Offset.zero & size),
    );
  }

  double _wrap(double base, double parallax) {
    final span = viewW + 160;
    final off = (roadScroll * parallax) % span;
    final v = (base * span - off) % span;
    return (v < 0 ? v + span : v) - 80;
  }

  void _drawBuildings(Canvas canvas, Size size) {
    final groundY = size.height * 0.30;
    for (final b in buildings) {
      final x = _wrap(b.x, 0.22);
      final w = b.w * size.width;
      final h = b.h * size.height;
      final shade = (26 + b.shade * 26).toInt();
      canvas.drawRect(
        Rect.fromLTWH(x, groundY - h, w, h),
        Paint()..color = Color.fromARGB(255, shade, shade + 6, shade + 16),
      );
    }
  }

  void _drawRoad(Canvas canvas, Size size) {
    final top = size.height * 0.30;
    final bottom = size.height * 0.92;
    canvas.drawRect(
      Rect.fromLTWH(0, top, size.width, bottom - top),
      Paint()..color = _roadColor,
    );

    // Outer edges.
    final edge = Paint()
      ..color = _roadEdge
      ..strokeWidth = 3 * unit;
    canvas.drawLine(Offset(0, top), Offset(size.width, top), edge);
    canvas.drawLine(Offset(0, bottom), Offset(size.width, bottom), edge);

    // Dashed centre divider separating the two lanes.
    final mid = (top + bottom) / 2;
    const dashW = 34.0;
    const gapW = 26.0;
    final period = dashW + gapW;
    final offset = (roadScroll * 1.0) % period;
    final dash = Paint()
      ..color = _laneLine
      ..strokeWidth = 4 * unit
      ..strokeCap = StrokeCap.round;
    for (var x = -offset; x < size.width + period; x += period) {
      canvas.drawLine(
        Offset(x, mid),
        Offset(x + dashW, mid),
        dash,
      );
    }
  }

  void _drawPoles(Canvas canvas, Size size) {
    final top = size.height * 0.30;
    final paint = Paint()..color = const Color(0xFF39424E);
    for (final p in poles) {
      final x = _wrap(p.x, 1.05);
      canvas.drawRect(
        Rect.fromLTWH(x, top - 26 * unit, 4 * unit, 26 * unit),
        paint,
      );
    }
  }

  void _drawStreaks(Canvas canvas, Size size) {
    final top = size.height * 0.30;
    final bottom = size.height * 0.92;
    final speedFrac = (playerSpeed / 58).clamp(0.0, 1.0);
    final alpha = (speedFrac * 0.5).clamp(0.0, 0.5);
    if (alpha <= 0.01) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final s in streaks) {
      final x = _wrap(s.x, s.parallax);
      final y = top + s.y * (bottom - top);
      paint
        ..color = Colors.white.withValues(alpha: alpha)
        ..strokeWidth = s.thick * unit;
      canvas.drawLine(Offset(x, y), Offset(x + s.len * unit, y), paint);
    }
  }

  void _drawCars(Canvas canvas, Size size) {
    final top = size.height * 0.30;
    final bottom = size.height * 0.92;
    final laneH = (bottom - top) / 2;
    final aiY = top + laneH * 0.42;
    final playerY = top + laneH * 1.5;

    final gapPx = (aiDist - playerDist) * pxPerM;
    final aiX = (viewW * 0.5 + gapPx).clamp(30.0, viewW - 30.0);

    // Rival in the far lane.
    _drawCar(canvas, aiX, aiY, 0.84, aiColor, _darken(aiColor), -playerSpeed / 900);

    // Player fixed at centre of the near lane, so the camera rides with them.
    _drawCar(
      canvas,
      viewW * 0.5,
      playerY,
      1.0,
      _playerBody,
      _playerDark,
      -playerSpeed / 1100,
    );
  }

  Color _darken(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness * 0.55).clamp(0.0, 1.0)).toColor();
  }

  void _drawCar(
    Canvas canvas,
    double cx,
    double cy,
    double scale,
    Color body,
    Color dark,
    double tilt,
  ) {
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(tilt);

    final l = 76 * scale * unit;
    final h = 30 * scale * unit;

    final shadow = Paint()..color = Colors.black.withValues(alpha: 0.28);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, h * 0.42), width: l, height: h * 0.4),
        Radius.circular(6 * unit),
      ),
      shadow,
    );

    // Lower body.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, h * 0.06), width: l, height: h * 0.72),
        Radius.circular(7 * unit * scale),
      ),
      Paint()..color = body,
    );
    // Cabin.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-l * 0.06, -h * 0.5),
          width: l * 0.52,
          height: h * 0.72,
        ),
        Radius.circular(7 * unit * scale),
      ),
      Paint()..color = dark,
    );
    // Window.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-l * 0.05, -h * 0.46),
          width: l * 0.42,
          height: h * 0.42,
        ),
        Radius.circular(4 * unit * scale),
      ),
      Paint()..color = _glass,
    );

    // Wheels.
    final tyre = Paint()..color = const Color(0xFF14161A);
    final rim = Paint()..color = const Color(0xFF6B7480);
    for (final dx in <double>[-l * 0.28, l * 0.28]) {
      canvas.drawCircle(Offset(dx, h * 0.42), 9 * scale * unit, tyre);
      canvas.drawCircle(Offset(dx, h * 0.42), 3.4 * scale * unit, rim);
    }

    // Headlight (front, +x) and taillight.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(l * 0.47, h * 0.02),
          width: l * 0.08,
          height: h * 0.22,
        ),
        Radius.circular(2 * unit),
      ),
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-l * 0.47, h * 0.02),
          width: l * 0.07,
          height: h * 0.22,
        ),
        Radius.circular(2 * unit),
      ),
      Paint()..color = const Color(0xFFFF5252),
    );

    canvas.restore();
  }

  void _drawProgress(Canvas canvas, Size size) {
    final y = 14.0;
    final trackW = size.width - 24;
    final pFrac = (playerDist / _track).clamp(0.0, 1.0);
    final aFrac = (aiDist / _track).clamp(0.0, 1.0);

    void bar(double top, Color color, double frac) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(12, top, trackW, 7),
          const Radius.circular(4),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.10),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(12, top, trackW * frac, 7),
          const Radius.circular(4),
        ),
        Paint()..color = color,
      );
    }

    bar(y, _playerBody, pFrac);
    bar(y + 12, aiColor, aFrac);
  }

  void _drawBanner(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.5);

    if (phase == 0) {
      final n = countdown.ceil().clamp(1, 3);
      _text(canvas, '$n', center, 92 * unit, Colors.white, FontWeight.w900);
    } else if (goT > 0) {
      _text(canvas, 'GO!', center, 84 * unit, _perfectGreen, FontWeight.w900);
    }

    if (shiftMsgT > 0 && shiftMsg.isNotEmpty) {
      final alpha = (shiftMsgT / 0.8).clamp(0.0, 1.0);
      final color = (shiftGood ? _perfectGreen : _redlineRed)
          .withValues(alpha: alpha);
      _text(
        canvas,
        shiftMsg,
        Offset(size.width / 2, size.height * 0.30 + 44 * unit),
        34 * unit,
        color,
        FontWeight.w900,
      );
    }

    // Opponent tier tag in the far corner.
    _text(
      canvas,
      'RIVAL TIER $tier',
      Offset(size.width - 12, size.height * 0.92 + 16 * unit),
      11 * unit,
      Colors.white.withValues(alpha: 0.6),
      FontWeight.w700,
      alignRight: true,
    );
  }

  void _text(
    Canvas canvas,
    String text,
    Offset center,
    double size,
    Color color,
    FontWeight weight, {
    bool alignRight = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: weight,
          letterSpacing: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignRight ? center.dx - tp.width : center.dx - tp.width / 2;
    tp.paint(canvas, Offset(dx, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _RacePainter oldDelegate) => true;
}

/// Draws the circular RPM tachometer with the green Perfect Shift zone.
class _TachPainter extends CustomPainter {
  _TachPainter({
    required this.rpmNorm,
    required this.gear,
    required this.speedKmh,
    required this.unit,
  });

  final double rpmNorm;
  final int gear;
  final double speedKmh;
  final double unit;

  static const double _start = math.pi * 0.75;
  static const double _sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) / 2 - 8 * unit;
    final rect = Rect.fromCircle(center: c, radius: r);
    final stroke = 9 * unit;

    // Base rail.
    canvas.drawArc(
      rect,
      _start,
      _sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF0B0F14),
    );

    // Green perfect-shift band.
    canvas.drawArc(
      rect,
      _start + _sweep * _perfectLo,
      _sweep * (_perfectHi - _perfectLo),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = _perfectGreen.withValues(alpha: 0.9),
    );

    // Redline band.
    canvas.drawArc(
      rect,
      _start + _sweep * _perfectHi,
      _sweep * (1 - _perfectHi),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = _redlineRed.withValues(alpha: 0.9),
    );

    // Tick marks.
    final tick = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 2 * unit;
    for (var i = 0; i <= 10; i++) {
      final a = _start + _sweep * (i / 10);
      final outer = c + Offset(math.cos(a), math.sin(a)) * r;
      final inner = c + Offset(math.cos(a), math.sin(a)) * (r - 8 * unit);
      canvas.drawLine(inner, outer, tick);
    }

    // Needle.
    final na = _start + _sweep * rpmNorm.clamp(0.0, 1.0);
    final needleColor = rpmNorm > _perfectHi ? _redlineRed : Colors.white;
    canvas.drawLine(
      c,
      c + Offset(math.cos(na), math.sin(na)) * (r - 6 * unit),
      Paint()
        ..color = needleColor
        ..strokeWidth = 3.4 * unit
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(c, 5 * unit, Paint()..color = needleColor);

    // Gear + speed readout in the middle.
    _label(canvas, 'G$gear', c + Offset(0, -14 * unit), 22 * unit,
        const Color(0xFF64B5F6));
    _label(canvas, '${speedKmh.round()}', c + Offset(0, 12 * unit), 20 * unit,
        Colors.white);
    _label(canvas, 'KM/H', c + Offset(0, 26 * unit), 8.5 * unit,
        Colors.white.withValues(alpha: 0.6));
  }

  void _label(Canvas canvas, String text, Offset center, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _TachPainter oldDelegate) => true;
}
