import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);

/// The four colours shared by the ball, the rings and the bars.
const List<Color> _palette = <Color>[
  Color(0xFFE53935),
  Color(0xFFFDD835),
  Color(0xFF43A047),
  Color(0xFF29B6F6),
];

const double _quarter = math.pi / 2;

/// One coloured ring inside an obstacle.
class _Ring {
  _Ring({
    required this.radius,
    required this.thickness,
    required this.rot,
    required this.speed,
  });

  final double radius;
  final double thickness;
  double rot;
  double speed;
  bool armed = true;
}

/// A rotating obstacle: a single ring, a double counter-rotating ring, or a
/// horizontal colour bar.
class _Obstacle {
  _Obstacle({required this.y, required this.kind});

  final double y;
  final int kind; // 0 single ring, 1 double ring, 2 colour bar
  final List<_Ring> rings = <_Ring>[];
  double phase = 0;
  bool armed = true;
  bool starTaken = false;
}

/// A colour-changer orb sitting between two obstacles.
class _Orb {
  _Orb(this.y);

  final double y;
  bool used = false;
}

/// A shatter particle.
class _Shard {
  _Shard(this.pos, this.vel, this.color, this.life, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  double life;
  final double size;
}

/// Offline Color Switch: tap to bounce the ball up, passing only through the
/// ring or bar segment that matches the ball colour.
class ColorSwitchScreen extends StatefulWidget {
  const ColorSwitchScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<ColorSwitchScreen> createState() => _ColorSwitchScreenState();
}

class _ColorSwitchScreenState extends State<ColorSwitchScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<ColorSwitchScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  Size _size = Size.zero;
  double _cameraY = 0;
  bool _cameraReady = false;

  double _ballY = 0;
  double _ballVy = 0;
  int _ballColor = 0;

  final List<_Obstacle> _obstacles = <_Obstacle>[];
  final List<_Orb> _orbs = <_Orb>[];
  final List<_Shard> _shards = <_Shard>[];

  double _nextY = 0;
  int _index = 0;

  int _score = 0;
  int _best = 0;
  bool _gameOver = false;
  bool _dialogOpen = false;

  double get _viewH => _size.height == 0 ? 600 : _size.height;
  double get _cx => _size.width / 2;
  double get _ballR => math.min(_size.width, _size.height) * 0.022;
  double get _ringR => math.min(_size.width * 0.30, _size.height * 0.17);
  double get _spacing => _size.height == 0 ? 260 : _size.height * 0.44;
  double get _gravity => _viewH * 2.6;
  double get _bounce => _viewH * 1.5;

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
    final best = await AppStorage.readColorSwitchBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _score = 6 + _rng.nextInt(14);
      _ballColor = _rng.nextInt(4);
      if (_score > _best) _best = _score;
      await AppStorage.saveColorSwitchBest(_best);
    }
  }

  // ------------------------------------------------------------- world set-up

  void _resetWorld() {
    _obstacles.clear();
    _orbs.clear();
    _shards.clear();
    _nextY = -_spacing * 0.9;
    _index = 0;
    _ballY = 0;
    _ballVy = 0;
    _ballColor = 0;
    _cameraY = _ballY - _viewH * 0.62;
    _cameraReady = true;
    _gameOver = false;
    _dialogOpen = false;
  }

  void _newGame() {
    setState(() {
      _score = 0;
      _resetWorld();
    });
  }

  int _obstacleKind(int index) {
    if (index < 2) return 0;
    return index % 3;
  }

  void _generate() {
    // Keep generating one full screen ahead of the camera.
    var guard = 0;
    while (_nextY > _cameraY - _viewH && guard < 12) {
      guard++;
      _buildObstacle(_nextY, _index);
      _orbs.add(_Orb(_nextY + _spacing * 0.5));
      _nextY -= _spacing;
      _index++;
    }
  }

  void _buildObstacle(double y, int index) {
    final kind = _obstacleKind(index);
    final obs = _Obstacle(y: y, kind: kind);
    final base = 0.9 + index * 0.035;

    if (kind == 0) {
      obs.rings.add(_Ring(
        radius: _ringR,
        thickness: _ringR * 0.5,
        rot: _rng.nextDouble() * 2 * math.pi,
        speed: (_rng.nextBool() ? 1 : -1) * base,
      ));
    } else if (kind == 1) {
      obs.rings.add(_Ring(
        radius: _ringR,
        thickness: _ringR * 0.42,
        rot: _rng.nextDouble() * 2 * math.pi,
        speed: base,
      ));
      obs.rings.add(_Ring(
        radius: _ringR * 0.62,
        thickness: _ringR * 0.34,
        rot: _rng.nextDouble() * 2 * math.pi,
        speed: -base * 1.25,
      ));
    }
    _obstacles.add(obs);
  }

  double get _barHeight => math.max(_ringR * 0.5, 26);
  double get _barWidth => math.min(_size.width * 0.92, _ringR * 4.4);

  int _phaseIndex(_Obstacle obs) => obs.phase.floor() % 4;

  int _barSegmentIndex() {
    final segW = _barWidth / 4;
    final left = _cx - _barWidth / 2;
    return ((_cx - left) / segW).floor().clamp(0, 3);
  }

  int _ringColorIndex(_Ring ring) {
    var a = (_quarter - ring.rot) % (2 * math.pi);
    if (a < 0) a += 2 * math.pi;
    return (a / _quarter).floor() % 4;
  }

  // ----------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_size == Size.zero) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      if (!_gameOver) {
        _physics(step);
        _generate();
        _spin(step);
        _collide();
      }
      _updateShards(step);
    });
  }

  void _physics(double step) {
    _ballVy += _gravity * step;
    _ballY += _ballVy * step;
    final follow = _ballY - _viewH * 0.62;
    if (follow < _cameraY) _cameraY = follow;

    if (_ballY - _cameraY > _viewH + _ballR) {
      _die();
    }
  }

  void _spin(double step) {
    for (final obs in _obstacles) {
      obs.phase += step * 1.1;
      for (final ring in obs.rings) {
        ring.rot += ring.speed * step;
      }
    }
  }

  void _collide() {
    for (final obs in _obstacles) {
      if (obs.kind == 2) {
        final bottom = obs.y + _barHeight / 2;
        if (obs.armed && _ballY <= bottom && _ballY > obs.y - _barHeight / 2) {
          obs.armed = false;
          final color =
              _palette[(_barSegmentIndex() + _phaseIndex(obs)) % 4];
          if (color != _palette[_ballColor]) {
            _die();
            return;
          }
        }
        if (!obs.armed && _ballY > bottom + 10) obs.armed = true;
      } else {
        for (final ring in obs.rings) {
          final bottom = obs.y + ring.radius;
          if (ring.armed && _ballY <= bottom && _ballY > obs.y) {
            ring.armed = false;
            if (_ringColorIndex(ring) != _ballColor) {
              _die();
              return;
            }
          }
          if (!ring.armed && _ballY > bottom + 10) ring.armed = true;
        }
      }

      if (!obs.starTaken) {
        final dist = (Offset(_cx, obs.y) - Offset(_cx, _ballY)).distance;
        if (dist < _ballR + _ringR * 0.16) {
          obs.starTaken = true;
          _score += 1;
          if (_score > _best) _best = _score;
        }
      }
    }

    for (final orb in _orbs) {
      if (orb.used) continue;
      final dist = (Offset(_cx, orb.y) - Offset(_cx, _ballY)).distance;
      if (dist < _ballR + _ringR * 0.18) {
        orb.used = true;
        _ballColor = (_ballColor + 1) % 4;
      }
    }

    _obstacles.removeWhere((obs) => obs.y - _cameraY > _viewH + 500);
    _orbs.removeWhere((orb) => orb.y - _cameraY > _viewH + 500);
  }

  void _updateShards(double step) {
    for (final shard in _shards) {
      shard.pos += shard.vel * step;
      shard.vel += Offset(0, _gravity * 0.6 * step);
      shard.life -= step * 1.3;
    }
    _shards.removeWhere((shard) => shard.life <= 0);
  }

  void _bounceBall() {
    if (_gameOver) return;
    setState(() => _ballVy = -_bounce);
  }

  void _die() {
    if (_gameOver) return;
    _gameOver = true;
    _shatter(Offset(_cx, _ballY));
    unawaited(_persist());
    unawaited(_showGameOver());
  }

  void _shatter(Offset pos) {
    for (var i = 0; i < 26; i++) {
      final dir = _rng.nextDouble() * 2 * math.pi;
      final speed = 80 + _rng.nextDouble() * 260;
      _shards.add(_Shard(
        pos,
        Offset(math.cos(dir) * speed, math.sin(dir) * speed),
        _palette[_ballColor],
        0.6 + _rng.nextDouble() * 0.5,
        3 + _rng.nextDouble() * 4,
      ));
    }
  }

  Future<void> _persist() async {
    if (_score > _best) _best = _score;
    await AppStorage.saveColorSwitchBest(_best);
  }

  Future<void> _showGameOver() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 520));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Colours collided!'),
        content: Text('Score: $_score\nBest: $_best'),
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
            'Color Switch',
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
                child: LayoutBuilder(builder: (context, constraints) {
                  final size = Size(constraints.maxWidth, constraints.maxHeight);
                  if (_size != size) {
                    _size = size;
                    if (!_cameraReady) {
                      _cameraY = _ballY - _viewH * 0.62;
                      _cameraReady = true;
                    }
                  }
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _bounceBall,
                    child: CustomPaint(
                      size: size,
                      painter: _SwitchPainter(
                        cameraY: _cameraY,
                        ballX: _cx,
                        ballY: _ballY,
                        ballR: _ballR,
                        ballColor: _palette[_ballColor],
                        obstacles: _obstacles,
                        orbs: _orbs,
                        shards: _shards,
                        barHeight: _barHeight,
                        barWidth: _barWidth,
                        ringR: _ringR,
                        phaseIndex: _phaseIndex,
                        barSegmentIndex: _barSegmentIndex(),
                      ),
                    ),
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Text(
                  'Tap to bounce — pass only through your colour',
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
            label: 'BEST',
            value: '$_best',
            color: const Color(0xFF81C784),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          'BALL',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
          ),
        ),
        const SizedBox(width: 8),
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: _palette[_ballColor],
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: _palette[_ballColor].withValues(alpha: 0.6),
                blurRadius: 12,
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
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      decoration: BoxDecoration(
        color: _panelBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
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

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required this.cameraY,
    required this.ballX,
    required this.ballY,
    required this.ballR,
    required this.ballColor,
    required this.obstacles,
    required this.orbs,
    required this.shards,
    required this.barHeight,
    required this.barWidth,
    required this.ringR,
    required this.phaseIndex,
    required this.barSegmentIndex,
  });

  final double cameraY;
  final double ballX;
  final double ballY;
  final double ballR;
  final Color ballColor;
  final List<_Obstacle> obstacles;
  final List<_Orb> orbs;
  final List<_Shard> shards;
  final double barHeight;
  final double barWidth;
  final double ringR;
  final int Function(_Obstacle) phaseIndex;
  final int barSegmentIndex;

  double _sy(double worldY) => worldY - cameraY;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);
    for (final obs in obstacles) {
      _drawObstacle(canvas, obs);
    }
    for (final orb in orbs) {
      _drawOrb(canvas, orb);
    }
    for (final shard in shards) {
      _drawShard(canvas, shard);
    }
    _drawBall(canvas);
  }

  void _drawBackdrop(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF141B2C), Color(0xFF090C13)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint);
  }

  void _drawObstacle(Canvas canvas, _Obstacle obs) {
    final center = Offset(ballX, _sy(obs.y));
    if (center.dy < -ringR * 4 || center.dy > _sy(cameraY) + ringR * 40) {
      // Cheap culling; still render inside the visible band below.
    }

    if (obs.kind == 2) {
      _drawBar(canvas, obs, center);
    } else {
      for (final ring in obs.rings) {
        _drawRing(canvas, ring, center);
      }
    }
    _drawStar(canvas, center, obs.starTaken);
  }

  void _drawRing(Canvas canvas, _Ring ring, Offset center) {
    final rect = Rect.fromCircle(center: center, radius: ring.radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ring.thickness;
    for (var i = 0; i < 4; i++) {
      paint.color = _palette[i];
      canvas.drawArc(rect, ring.rot + i * _quarter, _quarter, false, paint);
    }
  }

  void _drawBar(Canvas canvas, _Obstacle obs, Offset center) {
    final segW = barWidth / 4;
    final left = center.dx - barWidth / 2;
    final top = center.dy - barHeight / 2;
    final phase = phaseIndex(obs);
    for (var i = 0; i < 4; i++) {
      final color = _palette[(i + phase) % 4];
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left + i * segW, top, segW, barHeight),
        const Radius.circular(6),
      );
      canvas.drawRRect(rect, Paint()..color = color);
    }
    // Marker so the crossing segment is easy to read.
    final markerX = left + (barSegmentIndex + 1) * segW;
    canvas.drawLine(
      Offset(markerX, top - 6),
      Offset(markerX, top + barHeight + 6),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.5)
        ..strokeWidth = 2,
    );
  }

  void _drawStar(Canvas canvas, Offset center, bool taken) {
    if (taken) return;
    final r = ringR * 0.16;
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final radius = i.isEven ? r : r * 0.45;
      final a = -math.pi / 2 + i * math.pi / 5;
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFFD54F)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFF59D));
  }

  void _drawOrb(Canvas canvas, _Orb orb) {
    final center = Offset(ballX, _sy(orb.y));
    canvas.drawCircle(
      center,
      ringR * 0.22,
      Paint()
        ..color = Colors.white.withValues(alpha: orb.used ? 0.15 : 0.75)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      center,
      ringR * 0.13,
      Paint()..color = orb.used ? Colors.white24 : Colors.white,
    );
    if (!orb.used) {
      canvas.drawCircle(
        center,
        ringR * 0.07,
        Paint()..color = const Color(0xFF9E9E9E),
      );
    }
  }

  void _drawShard(Canvas canvas, _Shard shard) {
    final alpha = shard.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      Offset(shard.pos.dx, _sy(shard.pos.dy)),
      shard.size,
      Paint()..color = shard.color.withValues(alpha: alpha),
    );
  }

  void _drawBall(Canvas canvas) {
    final center = Offset(ballX, _sy(ballY));
    canvas.drawCircle(
      center,
      ballR * 2.1,
      Paint()
        ..color = ballColor.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawCircle(center, ballR, Paint()..color = ballColor);
    canvas.drawCircle(
      center + Offset(-ballR * 0.3, -ballR * 0.3),
      ballR * 0.3,
      Paint()..color = Colors.white.withValues(alpha: 0.75),
    );
  }

  @override
  bool shouldRepaint(covariant _SwitchPainter oldDelegate) => true;
}
