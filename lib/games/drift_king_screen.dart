import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E120C);
const Color _panelBg = Color(0xFF1A2016);
const Color _roadDark = Color(0xFF2B2B31);
const Color _roadLine = Color(0xFFF4E9C8);
const Color _grassLight = Color(0xFF336D33);
const Color _grassDark = Color(0xFF2A5C2B);
const Color _coinColor = Color(0xFFFFC93C);
const Color _coinRim = Color(0xFFB8860B);
const Color _carBody = Color(0xFFE53935);
const Color _carDark = Color(0xFF9E1C1C);
const Color _carGlass = Color(0xFFB3E5FC);

/// A fading dual tire skid mark left on the road while drifting.
class _Skid {
  _Skid(this.pos, this.tilt);

  Offset pos;
  final double tilt;
  double life = 1;
}

/// A puff of drift smoke drifting off the rear tires.
class _Smoke {
  _Smoke(this.pos, this.vel, this.size);

  Offset pos;
  Offset vel;
  final double size;
  double life = 1;
}

/// A collectible gold coin sitting on the road.
class _Coin {
  _Coin(this.u, this.x);

  final double u;
  final double x;
  bool taken = false;
  double spin = 0;
}

/// A short-lived burst particle, used when a coin is collected.
class _Bit {
  _Bit(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// Offline Drift King: hold to drift right, release to drift left and keep the
/// car on an endless zigzag road while grabbing coins.
///
/// [DriftKingScreen.isAlibiMode] opens mid-run with a believable score so a
/// quick-switch launch looks like a drive already underway.
class DriftKingScreen extends StatefulWidget {
  const DriftKingScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<DriftKingScreen> createState() => _DriftKingScreenState();
}

class _DriftKingScreenState extends State<DriftKingScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<DriftKingScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _unit = 1;

  double _scroll = 0;
  double _carX = 0;
  double _carY = 0;
  double _latVel = 0;
  double _tilt = 0;
  bool _pressed = false;

  final List<_Skid> _skids = <_Skid>[];
  final List<_Smoke> _smoke = <_Smoke>[];
  final List<_Coin> _coins = <_Coin>[];
  final List<_Bit> _bits = <_Bit>[];

  int _coinsTaken = 0;
  int _score = 0;
  int _best = 0;
  double _nextCoinU = 0;

  bool _crashing = false;
  double _crashT = 0;
  bool _gameOver = false;
  bool _dialogOpen = false;

  double get _roadHalf => _viewW * 0.30;
  double get _carHalfW => 13 * _unit;
  double get _carHalfH => 21 * _unit;
  double get _latAccel => _viewW * 5.5;
  double get _maxLat => _viewW * 0.95;
  int get _distMeters => (_scroll / 22).floor();
  double get _scrollSpeed => (230 + math.min(_distMeters * 0.85, 330)) * _unit;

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
    final best = await AppStorage.readDriftKingBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _scroll = 900 + _rng.nextInt(2600).toDouble();
      _coinsTaken = 2 + _rng.nextInt(9);
      _recomputeScore();
      if (_score > _best) _best = _score;
      await _persist();
    }
  }

  Future<void> _persist() async {
    if (_score > _best) _best = _score;
    await AppStorage.saveDriftKingBest(_best);
  }

  // ------------------------------------------------------------- geometry

  /// Road centre (in screen x) for a given world distance coordinate [u].
  double _roadCenterX(double u) {
    return _viewW / 2 +
        math.sin(u * 0.0016) * _viewW * 0.09 +
        math.sin(u * 0.00061 + 1.7) * _viewW * 0.07;
  }

  void _syncGeometry(Size size) {
    final first = _carY == 0;
    _viewW = size.width;
    _viewH = size.height;
    _unit = (_viewW / 360).clamp(0.8, 1.4);
    if (first) {
      _carX = _viewW / 2;
      _carY = _viewH * 0.72;
      _nextCoinU = _viewH * 1.2;
      for (var i = 0; i < 6; i++) {
        _skids.add(_Skid(Offset(_carX, _carY + _carHalfH * 0.7), 0));
      }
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
    if (!_gameOver && !_crashing) {
      final steer = _pressed ? 1.0 : -1.0;
      _latVel += steer * _latAccel * step;
      _latVel = _latVel.clamp(-_maxLat, _maxLat);
      _carX += _latVel * step;
      _carX = _carX.clamp(_carHalfW, _viewW - _carHalfW);
      final targetTilt = (_latVel / _maxLat) * 0.5;
      _tilt += (targetTilt - _tilt) * math.min(1, step * 8);
      _scroll += _scrollSpeed * step;
    }

    _updateSkids(step);
    _updateSmoke(step);
    _updateBits(step);

    if (_crashing) {
      _crashT += step;
      _tilt += step * 9;
      _scroll += _scrollSpeed * 0.4 * (1 - (_crashT / 0.9).clamp(0.0, 1.0)) * step;
      if (_crashT >= 0.9 && !_gameOver) {
        _gameOver = true;
        unawaited(_persist());
        unawaited(_showGameOver());
      }
      return;
    }

    if (_gameOver) return;

    _emitSkids();
    _checkCoins();
    _ensureCoins();
    _checkOffRoad();
    _recomputeScore();
  }

  void _checkOffRoad() {
    final u = _scroll + (_viewH - _carY);
    final center = _roadCenterX(u);
    if ((_carX - center).abs() > _roadHalf - _carHalfW * 0.4) {
      _crashing = true;
      _crashT = 0;
    }
  }

  void _emitSkids() {
    if (_latVel.abs() < _maxLat * 0.22) return;
    final base = Offset(_carX, _carY + _carHalfH * 0.7);
    for (final dx in <double>[-_carHalfW * 0.9, _carHalfW * 0.9]) {
      _skids.add(_Skid(base + Offset(dx, 0), _tilt));
    }
    if (_latVel.abs() > _maxLat * 0.7 && _rng.nextDouble() < 0.5) {
      _smoke.add(_Smoke(
        Offset(base.dx, base.dy + 4),
        Offset((_rng.nextDouble() - 0.5) * 30, 34 + _rng.nextDouble() * 40),
        6 + _rng.nextDouble() * 6,
      ));
    }
  }

  void _updateSkids(double step) {
    final drift = _scrollSpeed * step;
    for (final s in _skids) {
      s.pos += Offset(0, drift);
      s.life -= step * 0.8;
    }
    _skids.removeWhere((s) => s.life <= 0 || s.pos.dy > _viewH + 30);
  }

  void _updateSmoke(double step) {
    for (final s in _smoke) {
      s.pos += s.vel * step + Offset(0, _scrollSpeed * step);
      s.pos += Offset((_rng.nextDouble() - 0.5) * 8, 0);
      s.life -= step * 1.3;
    }
    _smoke.removeWhere((s) => s.life <= 0 || s.pos.dy > _viewH + 30);
  }

  void _updateBits(double step) {
    for (final b in _bits) {
      b.pos += b.vel * step;
      b.vel += Offset(0, 260 * _unit) * step;
      b.life -= step * 2.2;
    }
    _bits.removeWhere((b) => b.life <= 0);
  }

  void _ensureCoins() {
    final limit = _scroll + _viewH + 260;
    while (_nextCoinU < limit) {
      _nextCoinU += 90 + _rng.nextDouble() * 160;
      final cx = _roadCenterX(_nextCoinU) +
          (_rng.nextDouble() * 2 - 1) * _roadHalf * 0.68;
      _coins.add(_Coin(_nextCoinU, cx));
    }
  }

  double _screenYFor(double u) => _viewH - (u - _scroll);

  void _checkCoins() {
    for (final c in _coins) {
      if (c.taken) continue;
      c.spin += 0.12;
      final y = _screenYFor(c.u);
      if (y < _carY - _carHalfH * 1.4 || y > _carY + _carHalfH * 1.4) continue;
      if ((c.x - _carX).abs() > _carHalfW + 14 * _unit) continue;
      c.taken = true;
      _coinsTaken++;
      for (var i = 0; i < 10; i++) {
        final a = _rng.nextDouble() * 2 * math.pi;
        final sp = 60 + _rng.nextDouble() * 160;
        _bits.add(_Bit(
          Offset(c.x, y),
          Offset(math.cos(a) * sp, math.sin(a) * sp),
          _coinColor,
          2 + _rng.nextDouble() * 3,
        ));
      }
    }
    _coins.removeWhere((c) => c.taken || _screenYFor(c.u) > _viewH + 40);
  }

  void _recomputeScore() {
    _score = _distMeters + _coinsTaken * 10;
    if (_score > _best) _best = _score;
  }

  Future<void> _showGameOver() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 360));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Off the road!'),
        content: Text(
          'Distance: $_distMeters m\nCoins: $_coinsTaken\nScore: $_score\n'
          'Best: $_best',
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
      _scroll = 0;
      _latVel = 0;
      _tilt = 0;
      _coinsTaken = 0;
      _score = 0;
      _crashing = false;
      _crashT = 0;
      _gameOver = false;
      _dialogOpen = false;
      _skids.clear();
      _smoke.clear();
      _coins.clear();
      _bits.clear();
      if (_viewW > 0) {
        _carX = _viewW / 2;
        _carY = _viewH * 0.72;
        _nextCoinU = _viewH * 1.2;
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
            'Drift King',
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
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) {
                        if (_gameOver || _crashing) return;
                        setState(() => _pressed = true);
                      },
                      onPointerUp: (_) => setState(() => _pressed = false),
                      onPointerCancel: (_) => setState(() => _pressed = false),
                      child: CustomPaint(
                        size: size,
                        painter: _DriftFieldPainter(
                          scroll: _scroll,
                          roadCenterAt: _roadCenterX,
                          roadHalf: _roadHalf,
                          coins: _coins,
                          screenYFor: _screenYFor,
                          skids: _skids,
                          smoke: _smoke,
                          bits: _bits,
                          carX: _carX,
                          carY: _carY,
                          carHalfW: _carHalfW,
                          carHalfH: _carHalfH,
                          tilt: _tilt,
                          unit: _unit,
                          pressed: _pressed,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Text(
                  'Hold to drift right, release to drift left. Grab the coins.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 13,
                  ),
                ),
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
            label: 'DISTANCE',
            value: '$_distMeters m',
            color: const Color(0xFF81C784),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'COINS',
            value: '$_coinsTaken',
            color: _coinColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: '$_best',
            color: const Color(0xFF64B5F6),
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

class _DriftFieldPainter extends CustomPainter {
  _DriftFieldPainter({
    required this.scroll,
    required this.roadCenterAt,
    required this.roadHalf,
    required this.coins,
    required this.screenYFor,
    required this.skids,
    required this.smoke,
    required this.bits,
    required this.carX,
    required this.carY,
    required this.carHalfW,
    required this.carHalfH,
    required this.tilt,
    required this.unit,
    required this.pressed,
  });

  final double scroll;
  final double Function(double) roadCenterAt;
  final double roadHalf;
  final List<_Coin> coins;
  final double Function(double) screenYFor;
  final List<_Skid> skids;
  final List<_Smoke> smoke;
  final List<_Bit> bits;
  final double carX;
  final double carY;
  final double carHalfW;
  final double carHalfH;
  final double tilt;
  final double unit;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    _drawGrass(canvas, size);
    _drawRoad(canvas, size);
    for (final s in skids) {
      _drawSkid(canvas, s);
    }
    for (final c in coins) {
      if (c.taken) continue;
      _drawCoin(canvas, c);
    }
    for (final s in smoke) {
      _drawSmoke(canvas, s);
    }
    _drawCar(canvas);
    for (final b in bits) {
      _drawBit(canvas, b);
    }
  }

  void _drawGrass(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = _grassDark,
    );
    const band = 90.0;
    final shift = scroll % (band * 2);
    for (var y = -shift; y < size.height + band; y += band) {
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width, band),
        Paint()..color = _grassLight.withValues(alpha: 0.35),
      );
    }
  }

  List<double> _centers(Size size) {
    final list = <double>[];
    const stepPx = 8.0;
    for (var y = 0.0; y <= size.height + stepPx; y += stepPx) {
      final u = scroll + (size.height - y);
      list.add(roadCenterAt(u));
    }
    return list;
  }

  void _drawRoad(Canvas canvas, Size size) {
    final centers = _centers(size);
    const stepPx = 8.0;
    final path = Path();
    path.moveTo(centers.first - roadHalf, 0);
    for (var i = 1; i < centers.length; i++) {
      path.lineTo(centers[i] - roadHalf, i * stepPx);
    }
    for (var i = centers.length - 1; i >= 0; i--) {
      path.lineTo(centers[i] + roadHalf, i * stepPx);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = _roadDark);

    final edge = Paint()
      ..color = _roadLine
      ..strokeWidth = 3 * unit
      ..style = PaintingStyle.stroke;
    for (final s in <int>[-1, 1]) {
      final p = Path();
      p.moveTo(centers.first + roadHalf * s, 0);
      for (var i = 1; i < centers.length; i++) {
        p.lineTo(centers[i] + roadHalf * s, i * stepPx);
      }
      canvas.drawPath(p, edge);
    }

    // Dashed lane line down the middle.
    final dash = Paint()
      ..color = _roadLine.withValues(alpha: 0.55)
      ..strokeWidth = 4 * unit
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < centers.length - 2; i += 3) {
      canvas.drawLine(
        Offset(centers[i], i * stepPx),
        Offset(centers[i + 1], (i + 1) * stepPx),
        dash,
      );
    }
  }

  void _drawSkid(Canvas canvas, _Skid s) {
    final alpha = (s.life * 0.5).clamp(0.0, 1.0);
    canvas.save();
    canvas.translate(s.pos.dx, s.pos.dy);
    canvas.rotate(s.tilt);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: 6 * unit,
          height: 22 * unit,
        ),
        Radius.circular(3 * unit),
      ),
      Paint()..color = Colors.black.withValues(alpha: alpha),
    );
    canvas.restore();
  }

  void _drawSmoke(Canvas canvas, _Smoke s) {
    final alpha = (s.life * 0.4).clamp(0.0, 1.0);
    canvas.drawCircle(
      s.pos,
      s.size * (1.4 - s.life * 0.4),
      Paint()..color = Colors.white.withValues(alpha: alpha),
    );
  }

  void _drawCoin(Canvas canvas, _Coin c) {
    final y = screenYFor(c.u);
    final cx = c.x + math.sin(c.spin) * 2 * unit;
    final r = 9 * unit * (0.72 + 0.28 * math.cos(c.spin).abs());
    canvas.drawCircle(
      Offset(cx, y),
      r,
      Paint()..color = _coinRim,
    );
    canvas.drawCircle(
      Offset(cx, y),
      r * 0.78,
      Paint()..color = _coinColor,
    );
    canvas.drawCircle(
      Offset(cx, y),
      r * 0.34,
      Paint()..color = _coinRim.withValues(alpha: 0.7),
    );
  }

  void _drawBit(Canvas canvas, _Bit b) {
    final alpha = b.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      b.pos,
      b.size * (0.4 + alpha * 0.6),
      Paint()..color = b.color.withValues(alpha: alpha),
    );
  }

  void _drawCar(Canvas canvas) {
    canvas.save();
    canvas.translate(carX, carY);
    canvas.rotate(tilt);
    final w = carHalfW;
    final h = carHalfH;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 2, height: h * 2),
        Radius.circular(w * 0.5),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );

    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: w * 2, height: h * 2),
          Radius.circular(w * 0.5),
        ),
      );
    canvas.drawPath(body, Paint()..color = _carBody);

    // Cabin / windscreen.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, -h * 0.18),
          width: w * 1.3,
          height: h * 0.78,
        ),
        Radius.circular(w * 0.3),
      ),
      Paint()..color = _carGlass,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, h * 0.42),
          width: w * 1.2,
          height: h * 0.4,
        ),
        Radius.circular(w * 0.2),
      ),
      Paint()..color = _carDark,
    );

    // Wheels poke out on the sides.
    final tyre = Paint()..color = const Color(0xFF17171A);
    for (final dy in <double>[-h * 0.55, h * 0.55]) {
      for (final dx in <double>[-w * 1.05, w * 1.05]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(dx, dy),
              width: w * 0.34,
              height: h * 0.4,
            ),
            Radius.circular(w * 0.16),
          ),
          tyre,
        );
      }
    }

    // Headlights at the nose.
    canvas.drawCircle(
      Offset(-w * 0.55, -h * 0.95),
      w * 0.2,
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.drawCircle(
      Offset(w * 0.55, -h * 0.95),
      w * 0.2,
      Paint()..color = const Color(0xFFFFF59D),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DriftFieldPainter oldDelegate) => true;
}
