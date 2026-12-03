import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0B1420);
const Color _panelBg = Color(0xFF141F2E);
const Color _skyTop = Color(0xFF123A5E);
const Color _skyBottom = Color(0xFF3E7CA8);
const Color _hillFar = Color(0xFF2C4E63);
const Color _dirtTop = Color(0xFF6D5233);
const Color _dirtBody = Color(0xFF4A351F);
const Color _grassLine = Color(0xFF66BB6A);
const Color _carBody = Color(0xFFEF6C00);
const Color _carDark = Color(0xFF9E4A00);
const Color _carGlass = Color(0xFFB3E5FC);
const Color _coinColor = Color(0xFFFFC93C);
const Color _fuelColor = Color(0xFFE53935);

const double _terrainStep = 22.0;

enum _PickKind { fuel, coin }

/// A collectible fuel can or coin sitting on the terrain.
class _Pickup {
  _Pickup(this.x, this.kind);

  final double x;
  final _PickKind kind;
  bool taken = false;
}

/// A short-lived burst particle.
class _Bit {
  _Bit(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// Offline Hill Climb Drive: gas and brake over rolling hills, keep the tank
/// topped up and don't land on the roof.
///
/// [HillClimbScreen.isAlibiMode] opens a believable way up the first hill so a
/// quick-switch launch looks like a drive already underway.
class HillClimbScreen extends StatefulWidget {
  const HillClimbScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<HillClimbScreen> createState() => _HillClimbScreenState();
}

class _HillClimbScreenState extends State<HillClimbScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<HillClimbScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _unit = 1;
  double _groundBaseY = 0;
  double _camX = 0;
  double _startX = 0;

  final List<double> _heights = <double>[];

  Offset _carPos = Offset.zero;
  Offset _carVel = Offset.zero;
  double _angle = 0;
  double _angVel = 0;

  bool _gas = false;
  bool _brake = false;

  double _fuel = 1;
  int _coins = 0;
  double _dist = 0;
  int _best = 0;

  double _animT = 0;
  bool _gameOver = false;
  bool _dialogOpen = false;

  final List<_Pickup> _pickups = <_Pickup>[];
  final List<_Bit> _bits = <_Bit>[];
  double _nextPickupX = 0;

  double get _mass => 1;
  double get _wheelR => 13 * _unit;
  double get _wheelBase => 46 * _unit;
  double get _chassisW => 62 * _unit;
  double get _chassisH => 18 * _unit;
  double get _g => 1500 * _unit;
  double get _k => 180 * _unit;
  double get _c => 16 * _unit;
  double get _engine => 1500 * _unit;
  double get _brakeForce => 1500 * _unit;
  double get _inertia => _mass * _wheelBase * _wheelBase / 8;
  double get _pixelsPerMeter => 40.0;
  double get _restOffsetY => _chassisH / 2 + 5 * _unit + _wheelR;
  Offset get _rearLocal => Offset(-_wheelBase / 2, _chassisH / 2 + 5 * _unit);
  Offset get _frontLocal => Offset(_wheelBase / 2, _chassisH / 2 + 5 * _unit);

  int get _distMeters => _dist.floor();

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
    final best = await AppStorage.readHillClimbBest();
    if (!mounted) return;
    _best = math.max(_best, best);
    if (widget.isAlibiMode) {
      await _persist();
    }
  }

  Future<void> _persist() async {
    if (_distMeters > _best) _best = _distMeters;
    await AppStorage.saveHillClimbBest(_best);
  }

  // ------------------------------------------------------------- geometry

  double _genHeight(int i) {
    final x = i * _terrainStep;
    var h = 0.0;
    h += math.sin(x * 0.010) * 24;
    h += math.sin(x * 0.0041 + 1.3) * 44;
    h += math.sin(x * 0.021 + 2.1) * 9;
    return h;
  }

  void _ensureTerrain(double maxX) {
    while ((_heights.length - 1) * _terrainStep < maxX) {
      _heights.add(_genHeight(_heights.length));
    }
  }

  double _groundYAt(double x) {
    if (_heights.length < 2) return _groundBaseY;
    final fi = x / _terrainStep;
    var i0 = fi.floor();
    if (i0 < 0) i0 = 0;
    if (i0 > _heights.length - 2) i0 = _heights.length - 2;
    final t = fi - i0;
    final a = _heights[i0];
    final b = _heights[i0 + 1];
    return _groundBaseY + a + (b - a) * t;
  }

  void _syncGeometry(Size size) {
    final first = _viewW == 0;
    _viewW = size.width;
    _unit = (_viewW / 360).clamp(0.8, 1.4);
    _groundBaseY = size.height * 0.66;
    if (first) {
      _startX = size.width * 0.30;
      _heights.clear();
      for (var i = 0; i < 60; i++) {
        _heights.add(_genHeight(i));
      }
      final offset =
          widget.isAlibiMode ? (120 + _rng.nextInt(900)) * _pixelsPerMeter : 0.0;
      final x = _startX + offset;
      _carPos = Offset(x, _groundYAt(x) - _restOffsetY);
      _carVel = Offset.zero;
      _angle = 0;
      _angVel = 0;
      _nextPickupX = x + 420;
      if (widget.isAlibiMode) {
        _coins = _rng.nextInt(20);
        _dist = offset / _pixelsPerMeter;
        _fuel = 0.55 + _rng.nextDouble() * 0.4;
      }
    }
    _camX = _carPos.dx - size.width * 0.30;
  }

  void _ensurePickups() {
    final limit = _camX + _viewW + 500;
    while (_nextPickupX < limit) {
      _nextPickupX += 340 + _rng.nextDouble() * 320;
      final kind = _rng.nextDouble() < 0.4 ? _PickKind.fuel : _PickKind.coin;
      _pickups.add(_Pickup(_nextPickupX, kind));
    }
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
    _animT += step;
    if (!_gameOver) {
      _updatePhysics(step);
      _updateFuel(step);
      _ensureTerrain(_carPos.dx + _viewW);
      _ensurePickups();
      _collectPickups();
      _checkFlip();
      final d = (_carPos.dx - _startX) / _pixelsPerMeter;
      if (d > _dist) _dist = d;
      if (_distMeters > _best) _best = _distMeters;
    }
    _camX = _carPos.dx - _viewW * 0.30;
    _updateBits(step);
  }

  void _updatePhysics(double step) {
    var remaining = step;
    const maxSub = 1 / 240;
    while (remaining > 0) {
      final dt = math.min(remaining, maxSub);
      _physicsStep(dt);
      remaining -= dt;
    }
  }

  void _physicsStep(double dt) {
    var force = Offset(0, _mass * _g);
    double torque = 0;

    final cosA = math.cos(_angle);
    final sinA = math.sin(_angle);
    Offset rot(Offset l) =>
        Offset(l.dx * cosA - l.dy * sinA, l.dx * sinA + l.dy * cosA);

    for (final l in <Offset>[_rearLocal, _frontLocal]) {
      final r = rot(l);
      final wheel = _carPos + r;
      final groundY = _groundYAt(wheel.dx);
      final bottom = wheel.dy + _wheelR;
      if (bottom <= groundY) continue;

      final pen = math.min(bottom - groundY, 26 * _unit);
      final slope = (_groundYAt(wheel.dx + 3) - _groundYAt(wheel.dx - 3)) / 6;
      final len = math.sqrt(slope * slope + 1);
      final n = Offset(slope / len, -1 / len);
      final vel = _carVel + Offset(-_angVel * r.dy, _angVel * r.dx);
      final vn = vel.dx * n.dx + vel.dy * n.dy;
      var mag = _k * pen - _c * vn;
      if (mag < 0) mag = 0;
      if (mag > 6000 * _unit) mag = 6000 * _unit;
      final f = n * mag;
      force += f;
      torque += r.dx * f.dy - r.dy * f.dx;

      final t = Offset(-n.dy, n.dx);
      if (_gas) {
        final df = t * _engine;
        force += df;
        torque += r.dx * df.dy - r.dy * df.dx;
      }
      if (_brake) {
        final df = t * -_brakeForce;
        force += df;
        torque += r.dx * df.dy - r.dy * df.dx;
      }
      final vt = vel.dx * t.dx + vel.dy * t.dy;
      final rf = t * (-vt * 3.0);
      force += rf;
      torque += r.dx * rf.dy - r.dy * rf.dx;
    }

    force -= _carVel * 0.6;
    torque -= _angVel * 4.0 * _unit;

    _carVel += force / _mass * dt;
    if (_carVel.distance > 1500 * _unit) {
      _carVel = _carVel / _carVel.distance * (1500 * _unit);
    }
    _carPos += _carVel * dt;
    _angVel += torque / _inertia * dt;
    _angVel = _angVel.clamp(-9.0, 9.0);
    _angle += _angVel * dt;
  }

  void _updateFuel(double step) {
    final rate = 0.03 + (_gas ? 0.025 : 0.0);
    _fuel = (_fuel - rate * step).clamp(0.0, 1.0);
    if (_fuel <= 0 && !_gameOver) _die('Out of fuel!');
  }

  void _collectPickups() {
    for (final p in _pickups) {
      if (p.taken) continue;
      final target = Offset(p.x, _groundYAt(p.x) - 24 * _unit);
      if ((target - _carPos).distance > 34 * _unit) continue;
      p.taken = true;
      if (p.kind == _PickKind.fuel) {
        _fuel = math.min(1, _fuel + 0.35);
      } else {
        _coins += 1;
      }
      final color = p.kind == _PickKind.fuel ? _fuelColor : _coinColor;
      for (var i = 0; i < 8; i++) {
        final a = _rng.nextDouble() * 2 * math.pi;
        final sp = 50 + _rng.nextDouble() * 140;
        _bits.add(_Bit(
          target,
          Offset(math.cos(a) * sp, math.sin(a) * sp),
          color,
          2 + _rng.nextDouble() * 3,
        ));
      }
    }
    _pickups.removeWhere((p) => p.taken || p.x < _camX - 200);
  }

  void _updateBits(double step) {
    for (final b in _bits) {
      b.pos += b.vel * step;
      b.vel += Offset(0, 300 * _unit) * step;
      b.life -= step * 2.2;
    }
    _bits.removeWhere((b) => b.life <= 0);
  }

  void _checkFlip() {
    if (_gameOver) return;
    final cosA = math.cos(_angle);
    final sinA = math.sin(_angle);
    final h = _chassisH + _wheelR;
    // Roof point: local (0, -h) rotated.
    final roof = _carPos + Offset(h * sinA, -h * cosA);
    if (roof.dy > _groundYAt(roof.dx)) _die('Rolled over!');
  }

  void _die(String reason) {
    if (_gameOver) return;
    _gameOver = true;
    unawaited(_persist());
    unawaited(_showGameOver(reason));
  }

  Future<void> _showGameOver(String reason) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(reason),
        content: Text(
          'Distance: $_distMeters m\nCoins: $_coins\nBest: $_best m',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Replay'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _dialogOpen = false;
    if (again == true) _newGame();
  }

  void _newGame() {
    setState(() {
      _coins = 0;
      _dist = 0;
      _fuel = 1;
      _bits.clear();
      _pickups.clear();
      _gameOver = false;
      _dialogOpen = false;
      _gas = false;
      _brake = false;
      if (_viewW > 0) {
        _heights.clear();
        for (var i = 0; i < 60; i++) {
          _heights.add(_genHeight(i));
        }
        _carPos = Offset(_startX, _groundYAt(_startX) - _restOffsetY);
        _carVel = Offset.zero;
        _angle = 0;
        _angVel = 0;
        _nextPickupX = _startX + 420;
        _camX = _carPos.dx - _viewW * 0.30;
      }
    });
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
            'Hill Climb Drive',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'Restart',
              onPressed: _newGame,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: _buildStats(),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size =
                        Size(constraints.maxWidth, constraints.maxHeight);
                    _syncGeometry(size);
                    return Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _ClimbFieldPainter(
                              camX: _camX,
                              groundYAt: _groundYAt,
                              unit: _unit,
                              carPos: _carPos,
                              carAngle: _angle,
                              wheelR: _wheelR,
                              wheelBase: _wheelBase,
                              chassisW: _chassisW,
                              chassisH: _chassisH,
                              rearLocal: _rearLocal,
                              frontLocal: _frontLocal,
                              pickups: _pickups,
                              bits: _bits,
                              animT: _animT,
                            ),
                          ),
                        ),
                        Positioned(
                          left: 22,
                          bottom: 26,
                          child: _pedal(
                            'BRAKE',
                            _brake,
                            const Color(0xFFB71C1C),
                            (v) => setState(() => _brake = v),
                          ),
                        ),
                        Positioned(
                          right: 22,
                          bottom: 26,
                          child: _pedal(
                            'GAS',
                            _gas,
                            const Color(0xFF2E7D32),
                            (v) => setState(() => _gas = v),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pedal(
    String label,
    bool active,
    Color color,
    ValueChanged<bool> onChange,
  ) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onChange(true),
      onPointerUp: (_) => onChange(false),
      onPointerCancel: (_) => onChange(false),
      child: Container(
        width: 78,
        height: 78,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? color : color.withValues(alpha: 0.35),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.55),
            width: 2,
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 13,
            letterSpacing: 0.6,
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
            label: 'DISTANCE',
            value: '$_distMeters m',
            color: const Color(0xFF81C784),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'COINS',
            value: '$_coins',
            color: _coinColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: '$_best m',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'FUEL',
            value: '${(_fuel * 100).round()}%',
            color: _fuel > 0.3 ? _grassLine : _fuelColor,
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
              fontSize: 9.5,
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
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _ClimbFieldPainter extends CustomPainter {
  _ClimbFieldPainter({
    required this.camX,
    required this.groundYAt,
    required this.unit,
    required this.carPos,
    required this.carAngle,
    required this.wheelR,
    required this.wheelBase,
    required this.chassisW,
    required this.chassisH,
    required this.rearLocal,
    required this.frontLocal,
    required this.pickups,
    required this.bits,
    required this.animT,
  });

  final double camX;
  final double Function(double) groundYAt;
  final double unit;
  final Offset carPos;
  final double carAngle;
  final double wheelR;
  final double wheelBase;
  final double chassisW;
  final double chassisH;
  final Offset rearLocal;
  final Offset frontLocal;
  final List<_Pickup> pickups;
  final List<_Bit> bits;
  final double animT;

  double _sx(double worldX) => worldX - camX;

  @override
  void paint(Canvas canvas, Size size) {
    _drawSky(canvas, size);
    _drawFarHills(canvas, size);
    _drawTerrain(canvas, size);
    for (final p in pickups) {
      if (!p.taken) _drawPickup(canvas, p);
    }
    for (final b in bits) {
      _drawBit(canvas, b);
    }
    _drawCar(canvas);
  }

  void _drawSky(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[_skyTop, _skyBottom],
        ).createShader(rect),
    );
  }

  void _drawFarHills(Canvas canvas, Size size) {
    final path = Path()..moveTo(0, size.height);
    for (var sx = 0.0; sx <= size.width; sx += 16) {
      final wx = camX * 0.45 + sx;
      final y = size.height * 0.52 +
          math.sin(wx * 0.006) * 40 +
          math.sin(wx * 0.0021 + 1.0) * 60;
      path.lineTo(sx, y);
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = _hillFar);
  }

  void _drawTerrain(Canvas canvas, Size size) {
    final top = Path();
    top.moveTo(0, groundYAt(camX));
    const dx = 8.0;
    for (var sx = dx; sx <= size.width + dx; sx += dx) {
      top.lineTo(sx, groundYAt(camX + sx));
    }
    final body = Path.from(top)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(body, Paint()..color = _dirtBody);
    canvas.drawPath(
      Path.from(top),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6 * unit
        ..color = _grassLine,
    );
    canvas.drawPath(
      Path.from(top),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = _dirtTop,
    );
  }

  void _drawPickup(Canvas canvas, _Pickup p) {
    final y = groundYAt(p.x) - 24 * unit;
    final bob = math.sin(animT * 3 + p.x * 0.01) * 3 * unit;
    final c = Offset(_sx(p.x), y + bob);
    if (p.kind == _PickKind.fuel) {
      final rect = Rect.fromCenter(
        center: c,
        width: 20 * unit,
        height: 26 * unit,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(4 * unit)),
        Paint()..color = _fuelColor,
      );
      canvas.drawRect(
        Rect.fromLTWH(c.dx - 4 * unit, c.dy - 16 * unit, 8 * unit, 5 * unit),
        Paint()..color = Colors.black.withValues(alpha: 0.5),
      );
      final tp = TextPainter(
        text: TextSpan(
          text: 'F',
          style: TextStyle(
            color: Colors.white,
            fontSize: 14 * unit,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    } else {
      canvas.drawCircle(c, 11 * unit, Paint()..color = const Color(0xFFB8860B));
      canvas.drawCircle(c, 8.5 * unit, Paint()..color = _coinColor);
      canvas.drawCircle(
        c,
        3.4 * unit,
        Paint()..color = const Color(0xFFB8860B).withValues(alpha: 0.8),
      );
    }
  }

  void _drawBit(Canvas canvas, _Bit b) {
    final alpha = b.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      Offset(_sx(b.pos.dx), b.pos.dy),
      b.size * (0.4 + alpha * 0.6),
      Paint()..color = b.color.withValues(alpha: alpha),
    );
  }

  void _drawCar(Canvas canvas) {
    final cosA = math.cos(carAngle);
    final sinA = math.sin(carAngle);
    Offset rot(Offset l) =>
        Offset(l.dx * cosA - l.dy * sinA, l.dx * sinA + l.dy * cosA);

    for (final l in <Offset>[rearLocal, frontLocal]) {
      final w = carPos + rot(l);
      final gy = groundYAt(w.dx);
      final drawY = math.min(w.dy + wheelR, gy) - wheelR;
      final c = Offset(_sx(w.dx), drawY);
      canvas.drawCircle(c, wheelR, Paint()..color = const Color(0xFF1B1B1F));
      canvas.drawCircle(
        c,
        wheelR * 0.45,
        Paint()..color = const Color(0xFF9E9E9E),
      );
    }

    canvas.save();
    canvas.translate(_sx(carPos.dx), carPos.dy);
    canvas.rotate(carAngle);
    final w = chassisW;
    final h = chassisH;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        Radius.circular(h * 0.35),
      ),
      Paint()..color = _carBody,
    );
    // Cabin.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(-w * 0.12, -h * 0.55),
          width: w * 0.5,
          height: h * 0.7,
        ),
        Radius.circular(h * 0.25),
      ),
      Paint()..color = _carGlass,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        Radius.circular(h * 0.35),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = _carDark,
    );
    canvas.drawCircle(
      Offset(w * 0.42, -h * 0.15),
      h * 0.16,
      Paint()..color = const Color(0xFFFFF176),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ClimbFieldPainter oldDelegate) => true;
}
