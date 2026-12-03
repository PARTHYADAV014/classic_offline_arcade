import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);
const double _gravity = 1250;

/// Fruit colours cycled through when a new fruit is launched.
const List<Color> _fruitColors = <Color>[
  Color(0xFFE53935),
  Color(0xFFFB8C00),
  Color(0xFFFDD835),
  Color(0xFF43A047),
  Color(0xFF8E24AA),
  Color(0xFFEC407A),
  Color(0xFF29B6F6),
];

/// A launched fruit or a bomb.
class _Item {
  _Item({
    required this.pos,
    required this.vel,
    required this.radius,
    required this.color,
    required this.isBomb,
  });

  Offset pos;
  Offset vel;
  final double radius;
  final Color color;
  final bool isBomb;
  double rot = 0;
  double spin = 0;
  bool sliced = false;
  bool entered = false;
}

/// A sliced half that keeps falling and spinning.
class _Half {
  _Half({
    required this.pos,
    required this.vel,
    required this.color,
    required this.angle,
    required this.spin,
    required this.radius,
  });

  Offset pos;
  Offset vel;
  final Color color;
  final double angle;
  final double spin;
  final double radius;
  double rot = 0;
}

/// A juice splash particle.
class _Juice {
  _Juice(this.pos, this.vel, this.color, this.life, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  double life;
  final double size;
}

/// One point of the glowing blade trail.
class _TrailPoint {
  _TrailPoint(this.pos, this.birth);

  final Offset pos;
  final double birth;
}

/// Offline Fruit Slash: swipe to slice launched fruit, avoid the bombs.
///
/// [FruitSlashScreen.isAlibiMode] opens with fruit already flying and a modest
/// score, so a quick-switch launch looks like a game in progress.
class FruitSlashScreen extends StatefulWidget {
  const FruitSlashScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<FruitSlashScreen> createState() => _FruitSlashScreenState();
}

class _FruitSlashScreenState extends State<FruitSlashScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<FruitSlashScreen>,
        SingleTickerProviderStateMixin {
  static const int _maxLives = 3;
  static const double _trailLife = 0.34;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  Size _size = Size.zero;
  double _time = 0;

  final List<_Item> _items = <_Item>[];
  final List<_Half> _halves = <_Half>[];
  final List<_Juice> _juice = <_Juice>[];
  final List<_TrailPoint> _trail = <_TrailPoint>[];

  int _score = 0;
  int _best = 0;
  int _lives = _maxLives;

  double _spawnTimer = 0.8;
  bool _gameOver = false;
  bool _flash = false;
  bool _dialogOpen = false;

  int _swipeSlices = 0;
  bool _comboAwarded = false;
  String _comboText = '';
  double _comboTimer = 0;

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
    final best = await AppStorage.readFruitSlashBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _startAlibi();
      await AppStorage.saveFruitSlashBest(_best);
    }
  }

  void _startAlibi() {
    _score = 120 + _rng.nextInt(380);
    if (_score > _best) _best = _score;
    _spawnTimer = 0.4;
    // A couple of fruits already in flight look like an active round.
    for (var i = 0; i < 2; i++) {
      _spawnFruit(factor: 0.5 + i * 0.35);
    }
  }

  // ----------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_size == Size.zero) return;
    final step = raw.clamp(0.0, 0.05);
    _time += step;

    setState(() {
      if (!_gameOver) {
        _updateSpawn(step);
        _updateItems(step);
        _checkMisses();
      }
      _updateHalves(step);
      _updateJuice(step);
      if (_comboTimer > 0) _comboTimer -= step;
      _trail.removeWhere((point) => _time - point.birth > _trailLife);
    });
  }

  double get _spawnInterval => (1.5 - _time * 0.012).clamp(0.72, 1.5);

  void _updateSpawn(double step) {
    _spawnTimer -= step;
    if (_spawnTimer > 0) return;
    _spawnTimer = _spawnInterval;

    var count = 1 + _rng.nextInt(2);
    if (_score > 120 && _rng.nextBool()) count++;
    for (var i = 0; i < count; i++) {
      _spawnFruit(factor: 1.0 - i * 0.12);
    }
  }

  void _spawnFruit({double factor = 1.0}) {
    final w = _size.width;
    final h = _size.height;

    final makeBomb = _score > 60 && _rng.nextDouble() < 0.16;
    final x = w * (0.14 + _rng.nextDouble() * 0.72);
    final radius = math.min(w, h) * (makeBomb ? 0.052 : 0.058);
    final rise = h * (0.55 + _rng.nextDouble() * 0.12) * factor;
    final vy = -math.sqrt(2 * _gravity * rise);
    final vx = (w / 2 - x) * 0.35 + (_rng.nextDouble() - 0.5) * 120;

    _items.add(_Item(
      pos: Offset(x, h + radius + 10),
      vel: Offset(vx, vy),
      radius: radius,
      color: makeBomb
          ? const Color(0xFF263238)
          : _fruitColors[_rng.nextInt(_fruitColors.length)],
      isBomb: makeBomb,
    ));
  }

  void _updateItems(double step) {
    for (final item in _items) {
      item.pos += item.vel * step;
      item.vel += Offset(0, _gravity * step);
      item.rot += step * 1.6;
      if (item.pos.dy < _size.height * 0.92) item.entered = true;
    }
  }

  void _checkMisses() {
    final missed = <_Item>[];
    for (final item in _items) {
      if (!item.isBomb &&
          item.entered &&
          item.pos.dy - item.radius > _size.height + 40) {
        missed.add(item);
      }
    }
    for (final item in missed) {
      _items.remove(item);
      _lives--;
    }
    _items.removeWhere(
      (item) => item.pos.dy - item.radius > _size.height + 140,
    );
    if (_lives <= 0) _endGame('You missed too many fruits!');
  }

  void _updateHalves(double step) {
    for (final half in _halves) {
      half.pos += half.vel * step;
      half.vel += Offset(0, _gravity * step);
      half.rot += half.spin * step;
    }
    _halves.removeWhere((half) => half.pos.dy - half.radius > _size.height + 120);
  }

  void _updateJuice(double step) {
    for (final drop in _juice) {
      drop.pos += drop.vel * step;
      drop.vel += Offset(0, _gravity * 0.8 * step);
      drop.life -= step * 1.5;
    }
    _juice.removeWhere((drop) => drop.life <= 0);
  }

  // ---------------------------------------------------------------- slicing

  void _onPanStart(DragStartDetails details) {
    if (_gameOver) return;
    _trail.clear();
    _swipeSlices = 0;
    _comboAwarded = false;
    _trail.add(_TrailPoint(details.localPosition, _time));
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_gameOver) return;
    final point = details.localPosition;
    final last = _trail.isEmpty ? null : _trail.last.pos;
    _trail.add(_TrailPoint(point, _time));
    if (_trail.length > 24) _trail.removeAt(0);
    if (last != null) _sliceAlong(last, point);
  }

  void _onPanEnd(DragEndDetails details) {
    _swipeSlices = 0;
    _comboAwarded = false;
  }

  void _sliceAlong(Offset a, Offset b) {
    final dir = b - a;
    final len = dir.distance;
    if (len < 0.5) return;
    final unit = dir / len;

    final targets = <_Item>[];
    for (final item in _items) {
      if (item.sliced) continue;
      if (_distanceToSegment(item.pos, a, b) <= item.radius) targets.add(item);
    }

    var slicedFruit = false;
    for (final item in targets) {
      if (item.isBomb) {
        _triggerBomb(item.pos);
        return;
      }
      item.sliced = true;
      slicedFruit = true;
      _addHalves(item, unit);
      _spawnJuice(item.pos, item.color, 14);
      _score += 10;
      _swipeSlices++;
    }

    if (slicedFruit) {
      _items.removeWhere((item) => item.sliced);
      if (_swipeSlices >= 3 && !_comboAwarded) {
        _comboAwarded = true;
        _score += 30;
        _comboText = '+Combo x$_swipeSlices!';
        _comboTimer = 0.9;
      }
      if (_score > _best) _best = _score;
      unawaited(AppStorage.saveFruitSlashBest(_best));
    }
  }

  void _addHalves(_Item item, Offset unit) {
    final perp = Offset(-unit.dy, unit.dx);
    final angle = math.atan2(unit.dy, unit.dx);
    for (final sign in <double>[1, -1]) {
      _halves.add(_Half(
        pos: item.pos + perp * (sign * item.radius * 0.5),
        vel: item.vel + perp * (sign * 210),
        color: item.color,
        angle: angle,
        spin: sign * 4,
        radius: item.radius,
      ));
    }
  }

  void _spawnJuice(Offset pos, Color color, int count) {
    for (var i = 0; i < count; i++) {
      final dir = _rng.nextDouble() * 2 * math.pi;
      final speed = 60 + _rng.nextDouble() * 240;
      _juice.add(_Juice(
        pos,
        Offset(math.cos(dir) * speed, math.sin(dir) * speed),
        color,
        0.7 + _rng.nextDouble() * 0.5,
        2 + _rng.nextDouble() * 4,
      ));
    }
  }

  double _distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    var t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / lenSq;
    t = t.clamp(0.0, 1.0);
    final proj = a + ab * t;
    return (p - proj).distance;
  }

  void _triggerBomb(Offset pos) {
    if (_gameOver) return;
    _flash = true;
    _spawnJuice(pos, const Color(0xFFFF6D00), 30);
    _endGame('You sliced a bomb!');
  }

  Future<void> _endGame(String reason) async {
    if (_dialogOpen) return;
    _gameOver = true;
    _items.clear();
    _trail.clear();
    await AppStorage.saveFruitSlashBest(_best);
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 560));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(reason),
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

  void _newGame() {
    setState(() {
      _items.clear();
      _halves.clear();
      _juice.clear();
      _trail.clear();
      _score = 0;
      _lives = _maxLives;
      _gameOver = false;
      _flash = false;
      _dialogOpen = false;
      _comboText = '';
      _comboTimer = 0;
      _swipeSlices = 0;
      _comboAwarded = false;
      _spawnTimer = 0.8;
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
            'Fruit Slash',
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
                  _size = size;
                  return Stack(
                    children: <Widget>[
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: _onPanStart,
                        onPanUpdate: _onPanUpdate,
                        onPanEnd: _onPanEnd,
                        child: CustomPaint(
                          size: size,
                          painter: _SlashPainter(
                            items: _items,
                            halves: _halves,
                            juice: _juice,
                            trail: _trail,
                            now: _time,
                            trailLife: _trailLife,
                          ),
                        ),
                      ),
                      if (_comboTimer > 0)
                        IgnorePointer(
                          child: Center(
                            child: Opacity(
                              opacity: (_comboTimer / 0.9).clamp(0.0, 1.0),
                              child: Text(
                                _comboText,
                                style: const TextStyle(
                                  color: Color(0xFFFFD54F),
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  shadows: <Shadow>[
                                    Shadow(color: Colors.black87, blurRadius: 10),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_flash)
                        const Positioned.fill(
                          child: IgnorePointer(
                            child: ColoredBox(color: Color(0xCCFFFFFF)),
                          ),
                        ),
                    ],
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Text(
                  'Swipe across the screen to slice the fruit',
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
        Row(
          children: List<Widget>.generate(_maxLives, (index) {
            final alive = index < _lives;
            return Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Icon(
                alive ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: alive ? const Color(0xFFEF5350) : Colors.white24,
                size: 24,
              ),
            );
          }),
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

class _SlashPainter extends CustomPainter {
  _SlashPainter({
    required this.items,
    required this.halves,
    required this.juice,
    required this.trail,
    required this.now,
    required this.trailLife,
  });

  final List<_Item> items;
  final List<_Half> halves;
  final List<_Juice> juice;
  final List<_TrailPoint> trail;
  final double now;
  final double trailLife;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);
    for (final half in halves) {
      _drawHalf(canvas, half);
    }
    for (final item in items) {
      _drawItem(canvas, item);
    }
    for (final drop in juice) {
      _drawJuice(canvas, drop);
    }
    _drawTrail(canvas);
  }

  void _drawBackdrop(Canvas canvas, Size size) {
    final gradient = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[Color(0xFF101623), Color(0xFF0A0D14)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), gradient);
  }

  void _drawItem(Canvas canvas, _Item item) {
    if (item.sliced) return;
    if (item.isBomb) {
      _drawBomb(canvas, item);
    } else {
      _drawFruit(canvas, item.pos, item.radius, item.color, item.rot);
    }
  }

  void _drawFruit(
    Canvas canvas,
    Offset pos,
    double radius,
    Color color,
    double rot,
  ) {
    canvas.drawCircle(pos, radius, Paint()..color = color);
    canvas.drawCircle(
      pos,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.16
        ..color = Colors.black.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      pos + Offset(-radius * 0.32, -radius * 0.32),
      radius * 0.28,
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );

    final stemStart = pos + Offset(0, -radius * 0.85);
    final stemEnd = pos +
        Offset(math.cos(rot) * radius * 0.32, -radius * 1.35);
    canvas.drawLine(
      stemStart,
      stemEnd,
      Paint()
        ..color = const Color(0xFF5D4037)
        ..strokeWidth = radius * 0.15
        ..strokeCap = StrokeCap.round,
    );
    final leaf = Path()
      ..moveTo(stemEnd.dx, stemEnd.dy)
      ..quadraticBezierTo(
        stemEnd.dx + radius * 0.6,
        stemEnd.dy - radius * 0.4,
        stemEnd.dx + radius * 0.9,
        stemEnd.dy + radius * 0.1,
      )
      ..quadraticBezierTo(
        stemEnd.dx + radius * 0.4,
        stemEnd.dy + radius * 0.25,
        stemEnd.dx,
        stemEnd.dy,
      )
      ..close();
    canvas.drawPath(leaf, Paint()..color = const Color(0xFF66BB6A));
  }

  void _drawBomb(Canvas canvas, _Item item) {
    final pos = item.pos;
    final radius = item.radius;
    canvas.drawCircle(pos, radius, Paint()..color = const Color(0xFF263238));
    canvas.drawCircle(
      pos,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.18
        ..color = const Color(0xFF11151C),
    );
    canvas.drawCircle(
      pos + Offset(-radius * 0.3, -radius * 0.32),
      radius * 0.22,
      Paint()..color = Colors.white.withValues(alpha: 0.4),
    );
    // Fuse and spark.
    final fuseTop = pos + Offset(radius * 0.2, -radius * 1.5);
    canvas.drawLine(
      pos + Offset(0, -radius * 0.9),
      fuseTop,
      Paint()
        ..color = const Color(0xFF8D6E63)
        ..strokeWidth = radius * 0.16
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      fuseTop,
      radius * 0.28,
      Paint()..color = const Color(0xFFFFB300),
    );
    canvas.drawCircle(
      fuseTop,
      radius * 0.14,
      Paint()..color = const Color(0xFFFFF176),
    );
  }

  void _drawHalf(Canvas canvas, _Half half) {
    canvas.save();
    canvas.translate(half.pos.dx, half.pos.dy);
    canvas.rotate(half.rot);
    final cut = RRect.fromRectAndRadius(
      Rect.fromLTWH(-half.radius, -half.radius, half.radius, half.radius * 2),
      Radius.circular(half.radius * 0.2),
    );
    canvas.drawRRect(cut, Paint()..color = half.color);
    canvas.drawRRect(
      cut,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = half.radius * 0.14
        ..color = Colors.white.withValues(alpha: 0.35),
    );
    canvas.restore();
  }

  void _drawJuice(Canvas canvas, _Juice drop) {
    final alpha = drop.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      drop.pos,
      drop.size,
      Paint()..color = drop.color.withValues(alpha: alpha),
    );
  }

  void _drawTrail(Canvas canvas) {
    final points = <Offset>[];
    for (final point in trail) {
      final age = now - point.birth;
      if (age > trailLife) continue;
      points.add(point.pos);
    }
    if (points.length < 2) return;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFFB3E5FC).withValues(alpha: 0.35)
        ..strokeWidth = 24
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.95)
        ..strokeWidth = 6,
    );
  }

  @override
  bool shouldRepaint(covariant _SlashPainter oldDelegate) => true;
}
