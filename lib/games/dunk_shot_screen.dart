import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);
const Color _ballOrange = Color(0xFFF57C00);
const Color _ballSeam = Color(0xFF3E2723);
const Color _rimColor = Color(0xFFE53935);
const Color _boardColor = Color(0xFFECEFF1);
const Color _netColor = Color(0xFFF5F7FA);

/// A projectile ball with world-space position and velocity.
class _Ball {
  _Ball(this.pos, this.vel);

  Offset pos;
  Offset vel;
}

/// A hoop the ball must drop through, with optional horizontal motion/tilt.
class _Hoop {
  _Hoop({
    required this.x,
    required this.y,
    this.moving = false,
    this.moveAmp = 0,
    this.moveSpeed = 1,
    this.tilt = 0,
  });

  double x;
  double y;
  bool moving;
  double moveAmp;
  double moveSpeed;
  double tilt;
  double phase = 0;

  double get cx => moving ? x + math.sin(phase) * moveAmp : x;
}

/// A short-lived particle used for the trail and scoring bursts.
class _Spark {
  _Spark(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// Offline Dunk Shot: flick the ball into rising hoops and chase swish streaks.
///
/// [DunkShotScreen.isAlibiMode] seeds a believable mid-streak score so a
/// quick-switch launch looks like a run already underway.
class DunkShotScreen extends StatefulWidget {
  const DunkShotScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<DunkShotScreen> createState() => _DunkShotScreenState();
}

class _DunkShotScreenState extends State<DunkShotScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<DunkShotScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _unit = 1;

  double _cameraY = 0;
  double _camTarget = 0;

  _Ball? _ball;
  _Hoop? _hoop;

  int _baskets = 0;
  int _score = 0;
  int _best = 0;
  int _streak = 1;

  bool _aiming = true;
  bool _fired = false;
  bool _touchedRim = false;
  bool _scored = false;
  double _advanceTimer = 0;

  Offset _dragStart = Offset.zero;
  bool _dragging = false;
  Offset _launchVel = Offset.zero;

  String _banner = '';
  double _bannerT = 0;

  final List<_Spark> _sparks = <_Spark>[];

  bool _gameOver = false;
  bool _dialogOpen = false;

  double get _ballR => 15 * _unit;
  double get _rimR => 6 * _unit;
  double get _rimHalf => 56 * _unit;
  double get _openingHalf => _rimHalf - _rimR - _ballR * 0.5;
  double get _gravity => 1700 * _unit;
  double get _power => 7.2;
  double get _maxLaunch => 1900 * _unit;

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
    final best = await AppStorage.readDunkShotBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _baskets = 3 + _rng.nextInt(7);
      _score = 40 + _rng.nextInt(260);
      _streak = 2 + _rng.nextInt(4);
      if (_score > _best) _best = _score;
      await _persist();
    }
  }

  // ------------------------------------------------------------- geometry

  void _syncGeometry(Size size) {
    final first = _hoop == null;
    _viewW = size.width;
    _viewH = size.height;
    _unit = (_viewW / 360).clamp(0.8, 1.4);

    if (first) {
      _hoop = _Hoop(x: _viewW / 2, y: _viewH * 0.22);
      _resetBall();
      _cameraY = _camTarget;
    }
  }

  void _resetBall() {
    final hoop = _hoop!;
    _ball = _Ball(Offset(_viewW / 2, hoop.y + _viewH * 0.55), Offset.zero);
    _aiming = true;
    _fired = false;
    _touchedRim = false;
    _camTarget = _ball!.pos.dy - _viewH * 0.78;
  }

  Future<void> _persist() async {
    if (_score > _best) _best = _score;
    await AppStorage.saveDunkShotBest(_best);
  }

  // ----------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      final hoop = _hoop;
      if (hoop != null) hoop.phase += hoop.moveSpeed * step;

      if (!_gameOver) {
        if (!_aiming) {
          _updateBall(step);
          if (_streak >= 3 && !_scored) _spawnTrail();
          final upper = _ball!.pos.dy - _viewH * 0.28;
          if (upper < _camTarget) _camTarget = upper;
          if (!_scored &&
              _fired &&
              _ball!.pos.dy - _cameraY > _viewH + _ballR * 3) {
            _die();
          }
          if (_scored) {
            _advanceTimer -= step;
            if (_advanceTimer <= 0 && !_gameOver) _nextHoop();
          }
        }
        _updateCamera(step);
      }
      _bannerT = math.max(0, _bannerT - step * 1.4);
      _updateSparks(step);
    });
  }

  void _updateCamera(double step) {
    _cameraY += (_camTarget - _cameraY) * math.min(1, step * 7);
  }

  void _updateBall(double step) {
    final maxMove = _ballR * 0.6;
    var remaining = step;
    while (remaining > 0 && !_gameOver) {
      final speed = _ball!.vel.distance;
      final sub = speed > 1 ? math.min(remaining, maxMove / speed) : remaining;
      _stepBall(sub);
      remaining -= sub;
    }
  }

  void _stepBall(double dt) {
    final hoop = _hoop!;
    final ball = _ball!;
    final prevY = ball.pos.dy;

    ball.vel = ball.vel + Offset(0, _gravity * dt);
    ball.pos = ball.pos + ball.vel * dt;

    final cos = math.cos(hoop.tilt);
    final sin = math.sin(hoop.tilt);
    final left = Offset(hoop.cx - _rimHalf * cos, hoop.y - _rimHalf * sin);
    final right = Offset(hoop.cx + _rimHalf * cos, hoop.y + _rimHalf * sin);
    if (_bounceCircle(left, _rimR)) _touchedRim = true;
    if (_bounceCircle(right, _rimR)) _touchedRim = true;
    if (_bounceBoard(hoop.cx)) _touchedRim = true;

    if (!_scored &&
        prevY <= hoop.y &&
        ball.pos.dy > hoop.y &&
        ball.vel.dy > 0 &&
        (ball.pos.dx - hoop.cx).abs() < _openingHalf) {
      _scored = true;
      _onScore();
    }
  }

  bool _bounceCircle(Offset center, double radius) {
    final ball = _ball!;
    final diff = ball.pos - center;
    final dist = diff.distance;
    final rr = radius + _ballR;
    if (dist >= rr || dist < 1e-6) return false;
    final n = diff / dist;
    ball.pos = center + n * rr;
    final dot = ball.vel.dx * n.dx + ball.vel.dy * n.dy;
    ball.vel = (ball.vel - n * (2 * dot)) * 0.82;
    return true;
  }

  bool _bounceBoard(double cx) {
    final rect = Rect.fromLTWH(
      cx + _rimHalf + 6 * _unit,
      _hoop!.y - 92 * _unit,
      10 * _unit,
      116 * _unit,
    );
    final ball = _ball!;
    final nearest = Offset(
      ball.pos.dx.clamp(rect.left, rect.right),
      ball.pos.dy.clamp(rect.top, rect.bottom),
    );
    final diff = ball.pos - nearest;
    final dist = diff.distance;
    if (dist >= _ballR || dist < 1e-4) return false;
    final n = diff / dist;
    ball.pos = nearest + n * _ballR;
    final dot = ball.vel.dx * n.dx + ball.vel.dy * n.dy;
    ball.vel = (ball.vel - n * (2 * dot)) * 0.82;
    return true;
  }

  void _spawnTrail() {
    final ball = _ball!;
    _sparks.add(_Spark(
      Offset(ball.pos.dx, ball.pos.dy),
      Offset((_rng.nextDouble() - 0.5) * 40, (_rng.nextDouble() - 0.5) * 40),
      const Color(0xFFFFA726),
      _ballR * 0.55,
    ));
  }

  void _spawnBurst(Offset at) {
    for (var i = 0; i < 20; i++) {
      final dir = _rng.nextDouble() * 2 * math.pi;
      final speed = 80 + _rng.nextDouble() * 260;
      _sparks.add(_Spark(
        Offset(at.dx, at.dy + _viewH * 0.03),
        Offset(math.cos(dir) * speed, math.sin(dir) * speed),
        i.isEven ? const Color(0xFFFFC107) : const Color(0xFFFF7043),
        4 + _rng.nextDouble() * 4,
      ));
    }
  }

  void _updateSparks(double step) {
    for (final s in _sparks) {
      s.pos += s.vel * step;
      s.vel += Offset(0, _gravity * 0.35 * step);
      s.life -= step * 2.6;
    }
    _sparks.removeWhere((s) => s.life <= 0);
  }

  // ---------------------------------------------------------------- scoring

  void _onScore() {
    final swish = !_touchedRim;
    final base = swish ? 4 : 2;
    _score += base * _streak;
    if (_score > _best) _best = _score;
    _baskets++;
    _streak = math.min(_streak + 1, 999);
    if (swish) {
      _banner = 'Swish x$_streak';
      _bannerT = 1;
    }
    _spawnBurst(Offset(_ball!.pos.dx, _hoop!.y));
    _advanceTimer = 0.5;
    unawaited(_persist());
  }

  void _nextHoop() {
    final prev = _hoop!;
    final d = _baskets;
    final gap = _viewH * (0.85 + math.min(d, 12) * 0.015);
    final range = _viewW * (0.18 + math.min(d * 0.012, 0.14));
    final dx = (_rng.nextDouble() * 2 - 1) * range;
    final x = (prev.x + dx).clamp(_viewW * 0.24, _viewW * 0.76);
    final moving = d >= 3;
    final tilted = d >= 6;

    _hoop = _Hoop(
      x: x,
      y: prev.y - gap,
      moving: moving,
      moveAmp: moving ? _viewW * (0.05 + math.min(d, 10) * 0.006) : 0,
      moveSpeed: 1 + math.min(d, 10) * 0.05,
      tilt: tilted
          ? (_rng.nextBool() ? 1 : -1) * (0.1 + math.min(d, 10) * 0.012)
          : 0,
    );
    _resetBall();
    _scored = false;
    _advanceTimer = 0;
  }

  void _die() {
    _gameOver = true;
    unawaited(_persist());
    unawaited(_showGameOver());
  }

  Future<void> _showGameOver() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 380));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Missed the hoop!'),
        content: Text(
          'Baskets: $_baskets\nScore: $_score\nBest: $_best',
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
      _baskets = 0;
      _score = 0;
      _streak = 1;
      _banner = '';
      _bannerT = 0;
      _sparks.clear();
      _scored = false;
      _advanceTimer = 0;
      _dragging = false;
      _gameOver = false;
      _dialogOpen = false;
      if (_viewW > 0) {
        _hoop = _Hoop(x: _viewW / 2, y: _viewH * 0.22);
        _resetBall();
        _cameraY = _camTarget;
      }
    });
  }

  // ---------------------------------------------------------------- aiming

  Offset _computeLaunch(Offset pointer) {
    var v = (_dragStart - pointer) * _power;
    if (v.distance > _maxLaunch) v = v / v.distance * _maxLaunch;
    return v;
  }

  void _fire() {
    if (!_aiming || _gameOver) return;
    setState(() {
      _aiming = false;
      _fired = true;
      _touchedRim = false;
      _ball!.vel = _launchVel;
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
            'Dunk Shot',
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
                    _syncGeometry(
                      Size(constraints.maxWidth, constraints.maxHeight),
                    );
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) {
                        if (_gameOver || !_aiming) return;
                        setState(() {
                          _dragging = true;
                          _dragStart = d.localPosition;
                          _launchVel = Offset.zero;
                        });
                      },
                      onPanUpdate: (d) {
                        if (_gameOver || !_aiming || !_dragging) return;
                        setState(() => _launchVel = _computeLaunch(d.localPosition));
                      },
                      onPanEnd: (_) {
                        if (_gameOver || !_aiming || !_dragging) return;
                        _dragging = false;
                        if (_launchVel.distance > 40 * _unit) {
                          _fire();
                        } else {
                          setState(() => _launchVel = Offset.zero);
                        }
                      },
                      child: CustomPaint(
                        size: Size(constraints.maxWidth, constraints.maxHeight),
                        painter: _DunkFieldPainter(
                          cameraY: _cameraY,
                          hoop: _hoop,
                          ball: _ball,
                          ballR: _ballR,
                          rimR: _rimR,
                          rimHalf: _rimHalf,
                          unit: _unit,
                          aiming: _aiming && !_gameOver,
                          launchVel: _launchVel,
                          gravity: _gravity,
                          sparks: _sparks,
                          banner: _banner,
                          bannerT: _bannerT,
                          streak: _streak,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Text(
                  _aiming
                      ? 'Drag back and release to shoot'
                      : 'Ball in the air...',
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
            label: 'SCORE',
            value: '$_score',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'STREAK',
            value: 'x$_streak',
            color: const Color(0xFFFFB74D),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: '$_best',
            color: const Color(0xFF81C784),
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
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _DunkFieldPainter extends CustomPainter {
  _DunkFieldPainter({
    required this.cameraY,
    required this.hoop,
    required this.ball,
    required this.ballR,
    required this.rimR,
    required this.rimHalf,
    required this.unit,
    required this.aiming,
    required this.launchVel,
    required this.gravity,
    required this.sparks,
    required this.banner,
    required this.bannerT,
    required this.streak,
  });

  final double cameraY;
  final _Hoop? hoop;
  final _Ball? ball;
  final double ballR;
  final double rimR;
  final double rimHalf;
  final double unit;
  final bool aiming;
  final Offset launchVel;
  final double gravity;
  final List<_Spark> sparks;
  final String banner;
  final double bannerT;
  final int streak;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);

    canvas.save();
    canvas.translate(0, -cameraY);
    final h = hoop;
    if (h != null) _drawHoop(canvas, h);
    for (final s in sparks) {
      _drawSpark(canvas, s);
    }
    if (aiming && ball != null) _drawPreview(canvas);
    if (ball != null) _drawBall(canvas, ball!);
    canvas.restore();

    if (bannerT > 0) _drawBanner(canvas, size);
  }

  void _drawBackdrop(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF121826), Color(0xFF0B0E15)],
        ).createShader(rect),
    );

    // Faint vertical court guide lines for a sense of upward motion.
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.035)
      ..strokeWidth = 1;
    final spacing = 90 * unit;
    final offset = (-cameraY) % spacing;
    for (var y = offset - spacing; y < size.height + spacing; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  void _drawHoop(Canvas canvas, _Hoop h) {
    final cx = h.cx;
    final cos = math.cos(h.tilt);
    final sin = math.sin(h.tilt);
    final left = Offset(cx - rimHalf * cos, h.y - rimHalf * sin);
    final right = Offset(cx + rimHalf * cos, h.y + rimHalf * sin);

    // Backboard behind the rim.
    final board = Rect.fromLTWH(
      cx + rimHalf + 6 * unit,
      h.y - 92 * unit,
      10 * unit,
      116 * unit,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(board, Radius.circular(4 * unit)),
      Paint()..color = _boardColor,
    );
    final target = Rect.fromLTWH(
      board.left - 3 * unit,
      h.y - 34 * unit,
      6 * unit,
      50 * unit,
    );
    canvas.drawRect(
      target,
      Paint()
        ..color = _rimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * unit,
    );

    // Net.
    final netPaint = Paint()
      ..color = _netColor.withValues(alpha: 0.5)
      ..strokeWidth = 1.4 * unit;
    final bottomLeft = Offset(cx - rimHalf * 0.55 * cos, h.y + 46 * unit);
    final bottomRight = Offset(cx + rimHalf * 0.55 * cos, h.y + 46 * unit);
    for (var i = 0; i <= 5; i++) {
      final t = i / 5;
      canvas.drawLine(
        Offset.lerp(left, right, t)!,
        Offset.lerp(bottomLeft, bottomRight, t)!,
        netPaint,
      );
    }
    for (var i = 1; i <= 3; i++) {
      final t = i / 4;
      canvas.drawLine(
        Offset.lerp(left, bottomLeft, t)!,
        Offset.lerp(right, bottomRight, t)!,
        netPaint,
      );
    }

    // Rim rings.
    final rim = Paint()..color = _rimColor;
    canvas.drawCircle(left, rimR, rim);
    canvas.drawCircle(right, rimR, rim);
  }

  void _drawBall(Canvas canvas, _Ball b) {
    canvas.save();
    canvas.translate(b.pos.dx, b.pos.dy);
    canvas.drawCircle(Offset.zero, ballR, Paint()..color = _ballOrange);
    final seam = Paint()
      ..color = _ballSeam
      ..style = PaintingStyle.stroke
      ..strokeWidth = ballR * 0.16;
    canvas.drawLine(
      Offset(-ballR, 0),
      Offset(ballR, 0),
      seam,
    );
    canvas.drawLine(
      Offset(0, -ballR),
      Offset(0, ballR),
      seam,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: ballR * 0.62),
      -math.pi * 0.5,
      math.pi,
      false,
      seam,
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: ballR * 0.62),
      math.pi * 0.5,
      math.pi,
      false,
      seam,
    );
    canvas.restore();
  }

  void _drawPreview(Canvas canvas) {
    final b = ball!;
    var pos = b.pos;
    var vel = launchVel;
    if (vel.distance < 1) return;
    const dt = 0.02;
    final dot = Paint()..color = Colors.white.withValues(alpha: 0.5);
    for (var i = 0; i < 60; i++) {
      vel = vel + Offset(0, gravity * dt);
      pos = pos + vel * dt;
      if (i % 3 == 0) canvas.drawCircle(pos, 2.6 * unit, dot);
    }
  }

  void _drawSpark(Canvas canvas, _Spark s) {
    final alpha = s.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      s.pos,
      s.size * (0.5 + alpha * 0.5),
      Paint()..color = s.color.withValues(alpha: alpha),
    );
  }

  void _drawBanner(Canvas canvas, Size size) {
    final tp = TextPainter(
      text: TextSpan(
        text: banner,
        style: TextStyle(
          color: _ballOrange.withValues(alpha: bannerT.clamp(0.0, 1.0)),
          fontSize: 30,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset((size.width - tp.width) / 2, size.height * 0.16),
    );
  }

  @override
  bool shouldRepaint(covariant _DunkFieldPainter oldDelegate) => true;
}
