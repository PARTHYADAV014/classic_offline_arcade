import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF101418);
const Color _panelBg = Color(0xFF1B2129);
const Color _lotColor = Color(0xFF3A4148);
const Color _lotLine = Color(0xFFE9EFF5);
const Color _wallColor = Color(0xFF6B7480);
const Color _wallTop = Color(0xFF878FA0);
const Color _coneColor = Color(0xFFEF6C00);
const Color _coneStripe = Color(0xFFFFFFFF);
const Color _bayColor = Color(0xFFFFD54F);
const Color _bayOk = Color(0xFF43A047);
const Color _carBody = Color(0xFFE53935);
const Color _carDark = Color(0xFF9E1C1C);
const Color _carGlass = Color(0xFFB3E5FC);
const Color _bumpRed = Color(0xFFFF5252);

/// Logical world size every level is authored in.
const double _worldW = 360;
const double _worldH = 520;

/// A solid rectangular obstacle: a boundary wall or another parked car.
class _Obs {
  _Obs(this.cx, this.cy, this.lenHalf, this.widHalf, this.ang, this.color);

  final double cx;
  final double cy;
  /// Half length along the forward (local +x) axis.
  final double lenHalf;
  /// Half width along the lateral (local +y) axis.
  final double widHalf;
  final double ang;
  final Color color;
}

/// A round traffic cone.
class _Cone {
  const _Cone(this.cx, this.cy, this.r);

  final double cx;
  final double cy;
  final double r;
}

/// The target bay the car must settle into.
class _Bay {
  _Bay(this.cx, this.cy, this.lenHalf, this.widHalf, this.ang);

  final double cx;
  final double cy;
  final double lenHalf;
  final double widHalf;
  final double ang;
}

/// A handcrafted Parking Master level.
class _Level {
  _Level({
    required this.name,
    required this.start,
    required this.startAng,
    required this.bay,
    required this.obs,
    required this.cones,
    required this.par,
  });

  final String name;
  final Offset start;
  final double startAng;
  final _Bay bay;
  final List<_Obs> obs;
  final List<_Cone> cones;
  final int par;
}

/// Offline Parking Master: steer, gear and throttle a car into the highlighted
/// bay across fifteen handcrafted lots without clipping cones or other cars.
///
/// [ParkingMasterScreen.isAlibiMode] opens on a mid level so a quick-switch
/// launch looks like a session already in progress.
class ParkingMasterScreen extends StatefulWidget {
  const ParkingMasterScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<ParkingMasterScreen> createState() => _ParkingMasterScreenState();
}

class _ParkingMasterScreenState extends State<ParkingMasterScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<ParkingMasterScreen>,
        SingleTickerProviderStateMixin {
  static const int _levelCount = 15;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;

  final List<_Level> _levels = _buildLevels();
  final List<int> _stars = List<int>.filled(_levelCount, 0);
  int _unlocked = 1;
  int _level = 1;
  bool _playing = false;

  // Car state (world coordinates).
  double _cx = 0;
  double _cy = 0;
  double _ang = 0;
  double _speed = 0;
  double _steer = 0;

  bool _gas = false;
  bool _brake = false;
  bool _left = false;
  bool _right = false;
  bool _gearDrive = true;

  double _elapsed = 0;
  int _bumps = 0;
  double _bumpT = 0;
  double _holdT = 0;
  bool _aligned = false;
  bool _cleared = false;
  bool _dialogOpen = false;

  // ------------------------------------------------------------- car sizes

  double get _lenHalf => 22;
  double get _widHalf => 12;
  double get _wheelBase => 30;
  double get _maxSteer => 0.52;
  double get _gasAccel => 96;
  double get _brakeAccel => 150;
  double get _maxFwd => 100;
  double get _maxRev => 72;
  double get _dragDecel => 62;

  _Level get _cur => _levels[_level - 1];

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
    final lvl = await AppStorage.readParkingLevel();
    final csv = await AppStorage.readParkingStars();
    if (!mounted) return;
    final parsed = csv
        .split(',')
        .where((s) => s.isNotEmpty)
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    for (var i = 0; i < _levelCount && i < parsed.length; i++) {
      _stars[i] = parsed[i].clamp(0, 3);
    }
    _unlocked = lvl.clamp(1, _levelCount);
    if (widget.isAlibiMode) {
      final seed = 6 + _rng.nextInt(6);
      _level = seed.clamp(1, _levelCount);
      for (var i = 0; i < _level - 1; i++) {
        if (_stars[i] == 0) _stars[i] = 1 + _rng.nextInt(3);
      }
      if (_unlocked < _level) _unlocked = _level;
      _playing = true;
      _spawnCar();
      await _persist();
    } else {
      _spawnCar();
    }
  }

  Future<void> _persist() async {
    await AppStorage.saveParkingLevel(_unlocked);
    await AppStorage.saveParkingStars(
      _stars.map((s) => s.toString()).join(','),
    );
  }

  void _spawnCar() {
    final lvl = _cur;
    _cx = lvl.start.dx;
    _cy = lvl.start.dy;
    _ang = lvl.startAng;
    _speed = 0;
    _steer = 0;
    _elapsed = 0;
    _bumps = 0;
    _bumpT = 0;
    _holdT = 0;
    _aligned = false;
    _cleared = false;
    _gas = false;
    _brake = false;
    _left = false;
    _right = false;
    _gearDrive = true;
  }

  void _selectLevel(int level) {
    setState(() {
      _level = level;
      _playing = true;
      _spawnCar();
    });
  }

  void _backToSelect() {
    setState(() {
      _playing = false;
      _dialogOpen = false;
    });
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    if (!_playing || _cleared || _dialogOpen) return;
    final step = raw.clamp(0.0, 0.05);
    setState(() => _update(step));
  }

  void _update(double step) {
    if (_bumpT > 0) {
      _bumpT -= step;
      if (_bumpT <= 0) _bumpT = 0;
    }

    // Steering eases toward the requested lock.
    final input = (_right ? 1.0 : 0.0) - (_left ? 1.0 : 0.0);
    _steer += (input * _maxSteer - _steer) * math.min(1, step * 7);

    final dir = _gearDrive ? 1.0 : -1.0;
    if (_gas) {
      _speed += dir * _gasAccel * step;
    } else if (_brake) {
      _speed -= dir * _brakeAccel * step;
      if (dir > 0 && _speed < 0) _speed = 0;
      if (dir < 0 && _speed > 0) _speed = 0;
    } else {
      if (_speed.abs() < _dragDecel * step) {
        _speed = 0;
      } else {
        _speed -= _speed.sign * _dragDecel * step;
      }
    }
    _speed = _speed.clamp(-_maxRev, _maxFwd);

    final turn = (_speed / _wheelBase) * math.tan(_steer) * step;
    _ang += turn;
    _cx += math.cos(_ang) * _speed * step;
    _cy += math.sin(_ang) * _speed * step;

    _elapsed += step;
    _checkCollisions();
    _checkBay(step);
  }

  void _syncGeometry(Size size) {
    _viewW = size.width;
  }

  void _checkCollisions() {
    final corners = _carCorners();
    for (final o in _cur.obs) {
      final oc = _obbCorners(o.cx, o.cy, o.lenHalf, o.widHalf, o.ang);
      if (_polyOverlap(corners, oc)) {
        _onBump();
        return;
      }
    }
    for (final c in _cur.cones) {
      if (_circleObb(c.cx, c.cy, c.r, _cx, _cy, _lenHalf, _widHalf, _ang)) {
        _onBump();
        return;
      }
    }
  }

  void _onBump() {
    if (_bumpT > 0) return;
    _bumps++;
    _bumpT = 0.5;
    final lvl = _cur;
    _cx = lvl.start.dx;
    _cy = lvl.start.dy;
    _ang = lvl.startAng;
    _speed = 0;
    _steer = 0;
    _holdT = 0;
    _aligned = false;
  }

  void _checkBay(double step) {
    final bay = _cur.bay;
    final inBay = _carInsideBay(bay);
    _aligned = inBay && _speed.abs() < 8;
    if (_aligned) {
      _holdT += step;
      if (_holdT >= 1.1) _complete();
    } else {
      _holdT = 0;
    }
  }

  bool _carInsideBay(_Bay bay) {
    final ad = _angDiff(_ang, bay.ang).abs();
    // A car may settle facing either way along the bay axis.
    if (ad > 0.22 && (math.pi - ad).abs() > 0.22) return false;
    final dx = _cx - bay.cx;
    final dy = _cy - bay.cy;
    final ca = math.cos(-bay.ang);
    final sa = math.sin(-bay.ang);
    final lx = ca * dx - sa * dy;
    final ly = sa * dx + ca * dy;
    if (lx.abs() > bay.lenHalf - _lenHalf * 0.55) return false;
    if (ly.abs() > bay.widHalf - _widHalf * 0.55) return false;
    return true;
  }

  int _earnedStars() {
    final par = _cur.par;
    if (_bumps == 0 && _elapsed <= par) return 3;
    if (_bumps <= 1 && _elapsed <= par * 1.7) return 2;
    return 1;
  }

  void _complete() {
    _cleared = true;
    _speed = 0;
    final earned = _earnedStars();
    if (earned > _stars[_level - 1]) _stars[_level - 1] = earned;
    if (_level < _levelCount && _unlocked < _level + 1) {
      _unlocked = _level + 1;
    }
    unawaited(_persist());
    unawaited(_showCleared(earned));
  }

  Future<void> _showCleared(int earned) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    final hasNext = _level < _levelCount;
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasNext ? 'Level $_level cleared!' : 'All levels cleared!'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List<Widget>.generate(
                3,
                (i) => Icon(
                  i < earned ? Icons.star_rounded : Icons.star_border_rounded,
                  color: _bayColor,
                  size: 38,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Time: ${_elapsed.toStringAsFixed(1)}s   Bumps: $_bumps',
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('levels'),
            child: const Text('Levels'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('retry'),
            child: const Text('Retry'),
          ),
          if (hasNext)
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('next'),
              child: const Text('Next'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    _dialogOpen = false;
    if (action == 'next') {
      _selectLevel(_level + 1);
    } else if (action == 'retry') {
      setState(_spawnCar);
    } else {
      _backToSelect();
    }
  }

  // ------------------------------------------------------------- geometry

  List<Offset> _carCorners() => _obbCorners(_cx, _cy, _lenHalf, _widHalf, _ang);

  double _angDiff(double a, double b) {
    var d = a - b;
    while (d > math.pi) {
      d -= 2 * math.pi;
    }
    while (d < -math.pi) {
      d += 2 * math.pi;
    }
    return d;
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
            'Parking Master',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: <Widget>[
            if (_playing)
              IconButton(
                tooltip: 'Levels',
                onPressed: _backToSelect,
                icon: const Icon(Icons.grid_view_rounded),
              ),
          ],
        ),
        body: SafeArea(
          child: _playing ? _buildPlay() : _buildSelect(),
        ),
      ),
    );
  }

  Widget _buildSelect() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Text(
            'Pick a lot  •  $_unlocked of $_levelCount unlocked',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.8),
              fontSize: 14,
            ),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.92,
            ),
            itemCount: _levelCount,
            itemBuilder: (context, i) {
              final level = i + 1;
              final locked = level > _unlocked;
              final stars = _stars[i];
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: locked ? null : () => _selectLevel(level),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: locked ? _panelBg : _lotColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: locked
                            ? Colors.white12
                            : _bayColor.withValues(alpha: 0.5),
                        width: 1.4,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        if (locked)
                          const Icon(Icons.lock_rounded,
                              color: Colors.white38, size: 26)
                        else
                          Text(
                            '$level',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List<Widget>.generate(
                            3,
                            (s) => Icon(
                              s < stars
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 15,
                              color: s < stars
                                  ? _bayColor
                                  : Colors.white24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildPlay() {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: _buildStats(),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              _syncGeometry(size);
              return Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      child: CustomPaint(
                        size: size,
                        painter: _LotPainter(state: this),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    bottom: 14,
                    child: _buildSteer(),
                  ),
                  Positioned(
                    right: 14,
                    bottom: 14,
                    child: _buildPedals(),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: Center(child: _buildGear()),
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Text(
            'Steer, switch D / R gear and use GAS / BRAKE to line up in the bay.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStats() {
    return Row(
      children: <Widget>[
        Expanded(
          child: _StatChip(
            label: 'LEVEL',
            value: '$_level',
            color: const Color(0xFF81C784),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'TIME',
            value: '${_elapsed.toStringAsFixed(1)}s',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BUMPS',
            value: '$_bumps',
            color: _bumpRed,
          ),
        ),
      ],
    );
  }

  Widget _buildSteer() {
    return Column(
      children: <Widget>[
        _holdButton(
          icon: Icons.rotate_left_rounded,
          onChanged: (v) => setState(() => _left = v),
          color: const Color(0xFF455A64),
        ),
        const SizedBox(height: 10),
        _holdButton(
          icon: Icons.rotate_right_rounded,
          onChanged: (v) => setState(() => _right = v),
          color: const Color(0xFF455A64),
        ),
      ],
    );
  }

  Widget _buildPedals() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        _holdButton(
          icon: Icons.horizontal_rule_rounded,
          onChanged: (v) => setState(() => _brake = v),
          color: const Color(0xFFB71C1C),
          size: 62,
        ),
        const SizedBox(width: 12),
        _holdButton(
          icon: Icons.keyboard_double_arrow_up_rounded,
          onChanged: (v) => setState(() => _gas = v),
          color: const Color(0xFF2E7D32),
          size: 62,
        ),
      ],
    );
  }

  Widget _buildGear() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _gearDrive = !_gearDrive),
        child: Container(
          width: 92,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _gearDrive
                ? const Color(0xFF1565C0)
                : const Color(0xFF8E24AA),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            _gearDrive ? 'GEAR D' : 'GEAR R',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 15,
              letterSpacing: 0.6,
            ),
          ),
        ),
      ),
    );
  }

  Widget _holdButton({
    required IconData icon,
    required ValueChanged<bool> onChanged,
    required Color color,
    double size = 58,
  }) {
    return Listener(
      onPointerDown: (_) => onChanged(true),
      onPointerUp: (_) => onChanged(false),
      onPointerCancel: (_) => onChanged(false),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 6,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Icon(icon, color: Colors.white, size: size * 0.5),
      ),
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
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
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
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// Draws the parking lot, obstacles, the target bay and the player car.
class _LotPainter extends CustomPainter {
  _LotPainter({required this.state});

  final _ParkingMasterScreenState state;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final scale =
        math.min(canvasSize.width / _worldW, canvasSize.height / _worldH) * 0.96;
    final offset = Offset(
      (canvasSize.width - _worldW * scale) / 2,
      (canvasSize.height - _worldH * scale) / 2,
    );

    canvas.drawRect(Offset.zero & canvasSize, Paint()..color = _pageBg);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);

    final lot = Rect.fromLTWH(0, 0, _worldW, _worldH);
    canvas.drawRect(lot, Paint()..color = _lotColor);
    _drawLotLines(canvas);

    final level = state._cur;
    _drawBay(canvas, level.bay);
    for (final o in level.obs) {
      _drawObs(canvas, o);
    }
    for (final c in level.cones) {
      _drawCone(canvas, c);
    }
    _drawCar(canvas);
    canvas.restore();

    if (state._bumpT > 0) {
      final a = (state._bumpT / 0.5) * 0.35;
      canvas.drawRect(
        Offset.zero & canvasSize,
        Paint()..color = _bumpRed.withValues(alpha: a),
      );
    }
    _drawHoldBar(canvas, canvasSize);
  }

  void _drawLotLines(Canvas canvas) {
    final paint = Paint()
      ..color = _lotLine.withValues(alpha: 0.10)
      ..strokeWidth = 2;
    for (var x = 40.0; x < _worldW; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, _worldH), paint);
    }
    for (var y = 40.0; y < _worldH; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(_worldW, y), paint);
    }
  }

  void _drawBay(Canvas canvas, _Bay bay) {
    final color = state._aligned ? _bayOk : _bayColor;
    canvas.save();
    canvas.translate(bay.cx, bay.cy);
    canvas.rotate(bay.ang);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: bay.lenHalf * 2,
      height: bay.widHalf * 2,
    );
    canvas.drawRect(
      rect,
      Paint()..color = color.withValues(alpha: 0.30),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    // Side entry marks.
    final mark = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(-bay.lenHalf, -bay.widHalf),
      Offset(-bay.lenHalf + 10, -bay.widHalf),
      mark,
    );
    canvas.drawLine(
      Offset(-bay.lenHalf, bay.widHalf),
      Offset(-bay.lenHalf + 10, bay.widHalf),
      mark,
    );
    canvas.restore();
  }

  void _drawObs(Canvas canvas, _Obs o) {
    canvas.save();
    canvas.translate(o.cx, o.cy);
    canvas.rotate(o.ang);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: o.lenHalf * 2,
      height: o.widHalf * 2,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
    canvas.drawRRect(
      rrect.shift(const Offset(0, 2)),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );
    canvas.drawRRect(rrect, Paint()..color = o.color);
    canvas.drawRRect(
      rrect.deflate(3),
      Paint()..color = _wallTop.withValues(alpha: 0.5),
    );
    canvas.restore();
  }

  void _drawCone(Canvas canvas, _Cone c) {
    canvas.drawCircle(
      Offset(c.cx, c.cy + 2),
      c.r,
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );
    canvas.drawCircle(Offset(c.cx, c.cy), c.r, Paint()..color = _coneColor);
    canvas.drawCircle(
      Offset(c.cx, c.cy),
      c.r * 0.62,
      Paint()..color = _coneStripe.withValues(alpha: 0.9),
    );
    canvas.drawCircle(Offset(c.cx, c.cy), c.r * 0.32, Paint()..color = _coneColor);
  }

  void _drawCar(Canvas canvas) {
    canvas.save();
    canvas.translate(state._cx, state._cy);
    canvas.rotate(state._ang);
    final len = state._lenHalf;
    final wid = state._widHalf;

    // Shadow.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: const Offset(2, 3), width: len * 2, height: wid * 2),
        Radius.circular(wid * 0.5),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.3),
    );

    // Body (long axis along local +x).
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: len * 2, height: wid * 2),
        Radius.circular(wid * 0.45),
      ),
      Paint()..color = _carBody,
    );
    // Cabin.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-len * 0.05, 0),
          width: len * 1.2,
          height: wid * 1.25,
        ),
        Radius.circular(wid * 0.35),
      ),
      Paint()..color = _carGlass,
    );
    // Front bonnet stripe.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(len * 0.62, 0),
          width: len * 0.4,
          height: wid * 0.7,
        ),
        Radius.circular(wid * 0.2),
      ),
      Paint()..color = _carDark,
    );
    // Wheels.
    final tyre = Paint()..color = const Color(0xFF17171A);
    for (final dx in <double>[-len * 0.6, len * 0.6]) {
      for (final dy in <double>[-wid * 1.02, wid * 1.02]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(dx, dy),
              width: len * 0.28,
              height: wid * 0.34,
            ),
            Radius.circular(wid * 0.15),
          ),
          tyre,
        );
      }
    }
    // Headlights at the nose (+x).
    canvas.drawCircle(
      Offset(len * 0.95, -wid * 0.55),
      wid * 0.2,
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.drawCircle(
      Offset(len * 0.95, wid * 0.55),
      wid * 0.2,
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.restore();
  }

  void _drawHoldBar(Canvas canvas, Size canvasSize) {
    if (!state._aligned || state._holdT <= 0) return;
    final w = canvasSize.width * 0.5;
    final rect = Rect.fromLTWH(
      (canvasSize.width - w) / 2,
      canvasSize.height - 92,
      w,
      12,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    final fill = Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width * (state._holdT / 1.1).clamp(0.0, 1.0),
      rect.height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(fill, const Radius.circular(6)),
      Paint()..color = _bayOk,
    );
  }

  @override
  bool shouldRepaint(covariant _LotPainter oldDelegate) => true;
}

// ---------------------------------------------------------------- helpers

List<Offset> _obbCorners(
  double cx,
  double cy,
  double lenHalf,
  double widHalf,
  double ang,
) {
  final f = Offset(math.cos(ang), math.sin(ang));
  final l = Offset(-math.sin(ang), math.cos(ang));
  final c = Offset(cx, cy);
  return <Offset>[
    c + f * lenHalf + l * widHalf,
    c + f * lenHalf - l * widHalf,
    c - f * lenHalf - l * widHalf,
    c - f * lenHalf + l * widHalf,
  ];
}

bool _polyOverlap(List<Offset> a, List<Offset> b) {
  for (final poly in <List<Offset>>[a, b]) {
    for (var i = 0; i < poly.length; i++) {
      final p1 = poly[i];
      final p2 = poly[(i + 1) % poly.length];
      final axis = Offset(-(p2.dy - p1.dy), p2.dx - p1.dx);
      final len = axis.distance;
      if (len < 1e-6) continue;
      final n = axis / len;
      var minA = double.infinity;
      var maxA = -double.infinity;
      for (final p in a) {
        final d = p.dx * n.dx + p.dy * n.dy;
        minA = math.min(minA, d);
        maxA = math.max(maxA, d);
      }
      var minB = double.infinity;
      var maxB = -double.infinity;
      for (final p in b) {
        final d = p.dx * n.dx + p.dy * n.dy;
        minB = math.min(minB, d);
        maxB = math.max(maxB, d);
      }
      if (maxA < minB || maxB < minA) return false;
    }
  }
  return true;
}

bool _circleObb(
  double cx,
  double cy,
  double r,
  double ox,
  double oy,
  double lenHalf,
  double widHalf,
  double ang,
) {
  final dx = cx - ox;
  final dy = cy - oy;
  final ca = math.cos(-ang);
  final sa = math.sin(-ang);
  final lx = ca * dx - sa * dy;
  final ly = sa * dx + ca * dy;
  final qx = lx.clamp(-lenHalf, lenHalf);
  final qy = ly.clamp(-widHalf, widHalf);
  final ddx = lx - qx;
  final ddy = ly - qy;
  return ddx * ddx + ddy * ddy <= r * r;
}

// -------------------------------------------------------------- level data

List<_Obs> _perimeter() => <_Obs>[
      _Obs(_worldW / 2, -12, 220, 12, 0, _wallColor),
      _Obs(_worldW / 2, _worldH + 12, 220, 12, 0, _wallColor),
      _Obs(-12, _worldH / 2, 300, 12, math.pi / 2, _wallColor),
      _Obs(_worldW + 12, _worldH / 2, 300, 12, math.pi / 2, _wallColor),
    ];

_Obs _parked(double cx, double cy, {bool horizontal = false}) => _Obs(
      cx,
      cy,
      22,
      12,
      horizontal ? 0 : math.pi / 2,
      const Color(0xFF37474F),
    );

const double _halfPi = math.pi / 2;

/// Fifteen handcrafted lots of increasing difficulty.
List<_Level> _buildLevels() {
  final list = <_Level>[];
  final bays = <_Bay>[
    _Bay(180, 390, 28, 16, _halfPi),
    _Bay(180, 390, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
    _Bay(180, 120, 28, 16, _halfPi),
    _Bay(300, 380, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
    _Bay(180, 150, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
    _Bay(180, 410, 28, 16, _halfPi),
    _Bay(180, 120, 28, 16, _halfPi),
    _Bay(300, 380, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
    _Bay(180, 130, 28, 16, _halfPi),
    _Bay(180, 400, 28, 16, _halfPi),
  ];

  // 1 - Pull Straight In.
  list.add(_Level(
    name: 'Pull Straight In',
    start: const Offset(180, 110),
    startAng: _halfPi,
    bay: bays[0],
    obs: _perimeter(),
    cones: const <_Cone>[],
    par: 12,
  ));

  // 2 - Beside A Neighbour.
  list.add(_Level(
    name: 'Beside A Neighbour',
    start: const Offset(180, 110),
    startAng: _halfPi,
    bay: bays[1],
    obs: <_Obs>[..._perimeter(), _parked(120, 390)],
    cones: const <_Cone>[],
    par: 14,
  ));

  // 3 - Narrow Lane.
  list.add(_Level(
    name: 'Narrow Lane',
    start: const Offset(180, 110),
    startAng: _halfPi,
    bay: bays[2],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(120, 300, 130, 10, _halfPi, _wallColor),
      _Obs(240, 300, 130, 10, _halfPi, _wallColor),
    ],
    cones: const <_Cone>[],
    par: 16,
  ));

  // 4 - Cone Chicane.
  list.add(_Level(
    name: 'Cone Chicane',
    start: const Offset(180, 100),
    startAng: _halfPi,
    bay: bays[3],
    obs: _perimeter(),
    cones: const <_Cone>[
      _Cone(140, 210, 12),
      _Cone(220, 280, 12),
      _Cone(140, 340, 12),
    ],
    par: 18,
  ));

  // 5 - Reverse Slot (bay near the top).
  list.add(_Level(
    name: 'Reverse Slot',
    start: const Offset(180, 400),
    startAng: -_halfPi,
    bay: bays[4],
    obs: _perimeter(),
    cones: const <_Cone>[
      _Cone(230, 250, 12),
      _Cone(130, 250, 12),
    ],
    par: 20,
  ));

  // 6 - The L Turn.
  list.add(_Level(
    name: 'The L Turn',
    start: const Offset(90, 120),
    startAng: 0,
    bay: bays[5],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(180, 250, 120, 12, 0, _wallColor),
      _Obs(300, 250, 120, 12, _halfPi, _wallColor),
    ],
    cones: const <_Cone>[],
    par: 22,
  ));

  // 7 - Between Neighbours.
  list.add(_Level(
    name: 'Between Neighbours',
    start: const Offset(180, 110),
    startAng: _halfPi,
    bay: bays[6],
    obs: <_Obs>[
      ..._perimeter(),
      _parked(120, 400),
      _parked(240, 400),
    ],
    cones: const <_Cone>[],
    par: 20,
  ));

  // 8 - Reverse Into The Gap.
  list.add(_Level(
    name: 'Reverse Into The Gap',
    start: const Offset(180, 400),
    startAng: -_halfPi,
    bay: bays[7],
    obs: <_Obs>[
      ..._perimeter(),
      _parked(120, 150),
      _parked(240, 150),
    ],
    cones: const <_Cone>[],
    par: 22,
  ));

  // 9 - Wall And Cone.
  list.add(_Level(
    name: 'Wall And Cone',
    start: const Offset(90, 110),
    startAng: 0,
    bay: bays[8],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(180, 260, 12, 130, 0, _wallColor),
    ],
    cones: const <_Cone>[
      _Cone(250, 180, 12),
      _Cone(110, 330, 12),
    ],
    par: 24,
  ));

  // 10 - Parallel Parking.
  list.add(_Level(
    name: 'Parallel Parking',
    start: const Offset(180, 140),
    startAng: _halfPi,
    bay: bays[9],
    obs: <_Obs>[
      ..._perimeter(),
      _parked(180, 320),
      _parked(180, 500),
    ],
    cones: const <_Cone>[],
    par: 26,
  ));

  // 11 - Reverse Alley.
  list.add(_Level(
    name: 'Reverse Alley',
    start: const Offset(180, 420),
    startAng: -_halfPi,
    bay: bays[10],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(120, 260, 130, 10, _halfPi, _wallColor),
      _Obs(240, 260, 130, 10, _halfPi, _wallColor),
    ],
    cones: const <_Cone>[
      _Cone(180, 330, 11),
    ],
    par: 26,
  ));

  // 12 - S Bend.
  list.add(_Level(
    name: 'S Bend',
    start: const Offset(80, 90),
    startAng: 0,
    bay: bays[11],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(160, 220, 12, 90, 0, _wallColor),
      _Obs(300, 320, 12, 90, 0, _wallColor),
    ],
    cones: const <_Cone>[
      _Cone(220, 150, 11),
      _Cone(240, 420, 11),
    ],
    par: 28,
  ));

  // 13 - Crowded Lot.
  list.add(_Level(
    name: 'Crowded Lot',
    start: const Offset(180, 100),
    startAng: _halfPi,
    bay: bays[12],
    obs: <_Obs>[
      ..._perimeter(),
      _parked(120, 400),
      _parked(240, 400),
      _parked(60, 300, horizontal: true),
      _parked(300, 300, horizontal: true),
    ],
    cones: const <_Cone>[],
    par: 30,
  ));

  // 14 - Tight Reverse.
  list.add(_Level(
    name: 'Tight Reverse',
    start: const Offset(180, 430),
    startAng: -_halfPi,
    bay: bays[13],
    obs: <_Obs>[
      ..._perimeter(),
      _parked(120, 130),
      _parked(240, 130),
      _Obs(180, 300, 100, 10, 0, _wallColor),
    ],
    cones: const <_Cone>[
      _Cone(120, 250, 11),
    ],
    par: 30,
  ));

  // 15 - The Gauntlet.
  list.add(_Level(
    name: 'The Gauntlet',
    start: const Offset(70, 80),
    startAng: 0,
    bay: bays[14],
    obs: <_Obs>[
      ..._perimeter(),
      _Obs(150, 200, 12, 70, 0, _wallColor),
      _Obs(280, 300, 12, 70, 0, _wallColor),
      _parked(180, 490, horizontal: true),
      _parked(120, 400),
    ],
    cones: const <_Cone>[
      _Cone(220, 140, 11),
      _Cone(90, 320, 11),
      _Cone(240, 430, 11),
    ],
    par: 34,
  ));

  return list;
}
