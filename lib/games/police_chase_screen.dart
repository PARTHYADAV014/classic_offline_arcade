import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF1A1408);
const Color _panelBg = Color(0xFF241B0C);
const Color _sandA = Color(0xFFCBA05A);
const Color _sandB = Color(0xFFB98F4B);
const Color _gridColor = Color(0x33FFFFFF);
const Color _rockColor = Color(0xFF7A6A53);
const Color _rockLight = Color(0xFF9C8A6E);
const Color _copBlue = Color(0xFF1E3A8A);
const Color _copBody = Color(0xFF2A4FB5);
const Color _carRed = Color(0xFFE53935);
const Color _carDark = Color(0xFF8E1B1B);

/// A static rock/barrier in the arena.
class _Rock {
  _Rock(this.pos, this.r, this.seed);

  final Offset pos;
  final double r;
  final int seed;
}

/// A pursuing cruiser with a flashing light bar.
class _Cop {
  _Cop(this.pos, this.angle, this.speed);

  Offset pos;
  double angle;
  double speed;
  double phase = 0;
  double hitFlash = 0;
  bool alive = true;
}

/// A short-lived burst particle.
class _Burst {
  _Burst(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// Offline Police Chase Escape: drive the arena, lure cruisers into rocks and
/// each other, and survive as long as the durability holds.
///
/// [PoliceChaseScreen.isAlibiMode] opens mid-chase so a quick-switch launch
/// looks like a getaway already in progress.
class PoliceChaseScreen extends StatefulWidget {
  const PoliceChaseScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<PoliceChaseScreen> createState() => _PoliceChaseScreenState();
}

class _PoliceChaseScreenState extends State<PoliceChaseScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<PoliceChaseScreen>,
        SingleTickerProviderStateMixin {
  static const int _maxDurability = 3;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _unit = 1;
  double _worldW = 2600;
  double _worldH = 2600;

  Offset _player = Offset.zero;
  double _angle = -math.pi / 2;
  double _speed = 0;

  bool _steerLeft = false;
  bool _steerRight = false;

  final List<_Rock> _rocks = <_Rock>[];
  final List<_Cop> _cops = <_Cop>[];
  final List<_Burst> _bursts = <_Burst>[];

  int _wave = 0;
  double _waveDelay = 1.4;

  double _time = 0;
  int _bonus = 0;
  int _score = 0;
  int _best = 0;
  int _bestTime = 0;

  int _durability = _maxDurability;
  double _invulnT = 0;

  bool _gameOver = false;
  bool _dialogOpen = false;

  double get _playerR => 14 * _unit;
  double get _copR => 13 * _unit;
  double get _playerAccel => 62 * _unit;
  double get _playerMax => 340 * _unit;
  double get _turnRate => 2.7;
  double get _copTurn => 3.1;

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
    _best = await AppStorage.readPoliceChaseBest();
    _bestTime = await AppStorage.readPoliceChaseTime();
    if (!mounted) return;
    if (widget.isAlibiMode) {
      _time = 40 + _rng.nextInt(130).toDouble();
      _bonus = 20 + _rng.nextInt(220);
      _wave = 2 + _rng.nextInt(4);
      _durability = 1 + _rng.nextInt(_maxDurability);
      _recomputeScore();
      await _persist();
    }
  }

  Future<void> _persist() async {
    _recomputeScore();
    if (_score > _best) _best = _score;
    final secs = _time.floor();
    if (secs > _bestTime) _bestTime = secs;
    await AppStorage.savePoliceChaseBest(_best);
    await AppStorage.savePoliceChaseTime(_bestTime);
  }

  // ------------------------------------------------------------- geometry

  void _syncGeometry(Size size) {
    final first = _viewW == 0;
    _viewW = size.width;
    _viewH = size.height;
    _unit = (_viewW / 360).clamp(0.8, 1.4);
    if (first) {
      _worldW = _viewW * 6;
      _worldH = _viewH * 8;
      _player = Offset(_worldW / 2, _worldH / 2);
      _seedRocks();
      _spawnWave();
    }
  }

  void _seedRocks() {
    _rocks.clear();
    final count = 16;
    for (var i = 0; i < count; i++) {
      final r = (18 + _rng.nextDouble() * 16) * _unit;
      var pos = Offset(
        _viewW * 0.2 + _rng.nextDouble() * (_worldW - _viewW * 0.4),
        _viewH * 0.2 + _rng.nextDouble() * (_worldH - _viewH * 0.4),
      );
      if ((pos - _player).distance < _playerR * 6) {
        pos += const Offset(180, 180);
      }
      _rocks.add(_Rock(pos, r, _rng.nextInt(1000)));
    }
  }

  void _spawnWave() {
    final count = math.min(2 + _wave, 8);
    for (var i = 0; i < count; i++) {
      final a = _rng.nextDouble() * 2 * math.pi;
      final radius = 420 + _rng.nextDouble() * 280;
      var pos = _player + Offset(math.cos(a) * radius, math.sin(a) * radius);
      pos = Offset(
        pos.dx.clamp(_copR, _worldW - _copR),
        pos.dy.clamp(_copR, _worldH - _copR),
      );
      final speed =
          math.min((180 + _wave * 10).toDouble(), 300) * _unit * (0.9 + _rng.nextDouble() * 0.2);
      _cops.add(_Cop(pos, _angle, speed));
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
    if (_gameOver) {
      _updateBursts(step);
      return;
    }
    _time += step;
    _invulnT = math.max(0, _invulnT - step);

    final turn = (_steerRight ? 1 : 0) - (_steerLeft ? 1 : 0);
    _angle += turn * _turnRate * step;
    _speed = math.min(_speed + _playerAccel * step, _playerMax);
    _player += Offset(math.cos(_angle), math.sin(_angle)) * (_speed * step);
    _clampToWorld();

    _updateCops(step);
    _resolvePlayerRock();
    _updateBursts(step);
    _updateWaves(step);
    _recomputeScore();
  }

  void _clampToWorld() {
    _player = Offset(
      _player.dx.clamp(_playerR, _worldW - _playerR),
      _player.dy.clamp(_playerR, _worldH - _playerR),
    );
  }

  void _updateCops(double step) {
    for (final c in _cops) {
      final toP = _player - c.pos;
      final desired = math.atan2(toP.dy, toP.dx);
      var diff = desired - c.angle;
      diff = math.atan2(math.sin(diff), math.cos(diff));
      final maxTurn = _copTurn * step;
      c.angle += diff.clamp(-maxTurn, maxTurn);
      c.pos += Offset(math.cos(c.angle), math.sin(c.angle)) * (c.speed * step);
      c.pos = Offset(
        c.pos.dx.clamp(_copR, _worldW - _copR),
        c.pos.dy.clamp(_copR, _worldH - _copR),
      );
      c.phase += step * 9;
      c.hitFlash = math.max(0, c.hitFlash - step * 3);
    }

    _resolveCopVsCop();
    _resolveCopVsRock();
    _resolvePlayerVsCop();
  }

  void _resolveCopVsCop() {
    for (var i = 0; i < _cops.length; i++) {
      final a = _cops[i];
      if (!a.alive) continue;
      for (var j = i + 1; j < _cops.length; j++) {
        final b = _cops[j];
        if (!b.alive) continue;
        if ((a.pos - b.pos).distance < _copR * 2) {
          a.alive = false;
          b.alive = false;
          _burst(a.pos, _copBody, 14);
          _burst(b.pos, _copBody, 14);
          _bonus += 30;
          break;
        }
      }
    }
    _cops.removeWhere((c) => !c.alive);
  }

  void _resolveCopVsRock() {
    for (final c in _cops) {
      if (!c.alive) continue;
      for (final rk in _rocks) {
        if ((c.pos - rk.pos).distance < _copR + rk.r) {
          c.alive = false;
          _burst(c.pos, const Color(0xFFFFA726), 20);
          _bonus += 25;
          break;
        }
      }
    }
    _cops.removeWhere((c) => !c.alive);
  }

  void _resolvePlayerVsCop() {
    for (final c in _cops) {
      if ((c.pos - _player).distance >= _playerR + _copR) continue;
      if (_invulnT > 0) continue;
      _durability -= 1;
      _invulnT = 1.3;
      _burst(c.pos, _copBody, 18);
      final n = c.pos - _player;
      final d = n.distance;
      c.pos = _player + (d < 1e-3 ? Offset(_copR * 2, 0) : n / d * (_copR * 2.6));
      c.hitFlash = 1;
      if (_durability <= 0) {
        _durability = 0;
        _gameOver = true;
        unawaited(_persist());
        unawaited(_showGameOver());
      }
      break;
    }
  }

  void _resolvePlayerRock() {
    for (final rk in _rocks) {
      final d = _player - rk.pos;
      final dist = d.distance;
      final rr = _playerR + rk.r;
      if (dist < rr && dist > 1e-3) {
        _player = rk.pos + d / dist * rr;
        _speed = math.max(_speed * 0.86, 120 * _unit);
      }
    }
  }

  void _updateWaves(double step) {
    if (_cops.isNotEmpty) {
      _waveDelay = 1.4;
      return;
    }
    _waveDelay -= step;
    if (_waveDelay <= 0) {
      _wave += 1;
      _spawnWave();
    }
  }

  void _burst(Offset at, Color color, int count) {
    for (var i = 0; i < count; i++) {
      final a = _rng.nextDouble() * 2 * math.pi;
      final sp = 60 + _rng.nextDouble() * 260;
      _bursts.add(_Burst(
        at,
        Offset(math.cos(a) * sp, math.sin(a) * sp),
        i.isEven ? color : const Color(0xFFFFC107),
        2 + _rng.nextDouble() * 3.4,
      ));
    }
  }

  void _updateBursts(double step) {
    for (final b in _bursts) {
      b.pos += b.vel * step;
      b.vel *= 0.93;
      b.life -= step * 2.3;
    }
    _bursts.removeWhere((b) => b.life <= 0);
  }

  void _recomputeScore() {
    _score = _time.floor() * 2 + _bonus;
    if (_score > _best) _best = _score;
  }

  void _setSteer(double localX, double width) {
    final left = localX < width / 2;
    setState(() {
      _steerLeft = left;
      _steerRight = !left;
    });
  }

  void _clearSteer() {
    setState(() {
      _steerLeft = false;
      _steerRight = false;
    });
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
        title: const Text('Busted!'),
        content: Text(
          'Survived: ${_time.floor()}s\nScore: $_score\nBest: $_best\n'
          'Best time: ${_bestTime}s',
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
      _cops.clear();
      _bursts.clear();
      _time = 0;
      _bonus = 0;
      _score = 0;
      _wave = 0;
      _waveDelay = 1.4;
      _durability = _maxDurability;
      _invulnT = 0;
      _gameOver = false;
      _dialogOpen = false;
      _steerLeft = false;
      _steerRight = false;
      _speed = 0;
      _angle = -math.pi / 2;
      if (_viewW > 0) {
        _player = Offset(_worldW / 2, _worldH / 2);
        _seedRocks();
        _spawnWave();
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
            'Police Chase Escape',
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
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanDown: (d) {
                        if (_gameOver) return;
                        _setSteer(d.localPosition.dx, size.width);
                      },
                      onPanUpdate: (d) {
                        if (_gameOver) return;
                        _setSteer(d.localPosition.dx, size.width);
                      },
                      onPanEnd: (_) {
                        if (_gameOver) return;
                        _clearSteer();
                      },
                      onPanCancel: _clearSteer,
                      child: CustomPaint(
                        size: size,
                        painter: _ChaseFieldPainter(
                          cam: _player,
                          viewW: size.width,
                          viewH: size.height,
                          worldW: _worldW,
                          worldH: _worldH,
                          unit: _unit,
                          rocks: _rocks,
                          cops: _cops,
                          player: _player,
                          playerAngle: _angle,
                          playerR: _playerR,
                          copR: _copR,
                          invulnT: _invulnT,
                          bursts: _bursts,
                          steerLeft: _steerLeft,
                          steerRight: _steerRight,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Text(
                  'Hold the left or right half of the screen to steer. '
                  'Lure cruisers into rocks.',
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
            color: const Color(0xFFFFD54F),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'TIME',
            value: '${_time.floor()}s',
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
        const SizedBox(width: 8),
        _buildDurability(),
      ],
    );
  }

  Widget _buildDurability() {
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
            'CAR',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              for (var i = 0; i < _maxDurability; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Icon(
                    i < _durability
                        ? Icons.shield_rounded
                        : Icons.shield_outlined,
                    size: 15,
                    color: i < _durability
                        ? const Color(0xFF4FC3F7)
                        : Colors.white.withValues(alpha: 0.35),
                  ),
                ),
            ],
          ),
        ],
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

class _ChaseFieldPainter extends CustomPainter {
  _ChaseFieldPainter({
    required this.cam,
    required this.viewW,
    required this.viewH,
    required this.worldW,
    required this.worldH,
    required this.unit,
    required this.rocks,
    required this.cops,
    required this.player,
    required this.playerAngle,
    required this.playerR,
    required this.copR,
    required this.invulnT,
    required this.bursts,
    required this.steerLeft,
    required this.steerRight,
  });

  final Offset cam;
  final double viewW;
  final double viewH;
  final double worldW;
  final double worldH;
  final double unit;
  final List<_Rock> rocks;
  final List<_Cop> cops;
  final Offset player;
  final double playerAngle;
  final double playerR;
  final double copR;
  final double invulnT;
  final List<_Burst> bursts;
  final bool steerLeft;
  final bool steerRight;

  Offset _toScreen(Offset w) => w - cam + Offset(viewW / 2, viewH / 2);

  @override
  void paint(Canvas canvas, Size size) {
    _drawGround(canvas, size);
    _drawGrid(canvas, size);
    _drawBorder(canvas);
    for (final r in rocks) {
      _drawRock(canvas, r);
    }
    for (final c in cops) {
      _drawCop(canvas, c);
    }
    _drawCar(canvas, player, playerAngle, _carRed, _carDark, playerR,
        invulnT > 0 && (invulnT * 10).floor().isEven);
    for (final b in bursts) {
      _drawBurst(canvas, b);
    }
    _drawSteerHint(canvas, size);
  }

  void _drawGround(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[_sandA, _sandB],
        ).createShader(rect),
    );
  }

  void _drawGrid(Canvas canvas, Size size) {
    const grid = 130.0;
    final paint = Paint()
      ..color = _gridColor
      ..strokeWidth = 1;
    final left = cam.dx - viewW / 2;
    final top = cam.dy - viewH / 2;
    final startX = (left / grid).floor() * grid;
    for (var wx = startX; wx < left + viewW + grid; wx += grid) {
      final sx = wx - left;
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), paint);
    }
    final startY = (top / grid).floor() * grid;
    for (var wy = startY; wy < top + viewH + grid; wy += grid) {
      final sy = wy - top;
      canvas.drawLine(Offset(0, sy), Offset(size.width, sy), paint);
    }
  }

  void _drawBorder(Canvas canvas) {
    final tl = _toScreen(Offset.zero);
    final br = _toScreen(Offset(worldW, worldH));
    canvas.drawRect(
      Rect.fromPoints(tl, br),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6 * unit
        ..color = const Color(0xFF6D5A38),
    );
  }

  void _drawRock(Canvas canvas, _Rock r) {
    final c = _toScreen(r.pos);
    canvas.drawCircle(c, r.r, Paint()..color = _rockColor);
    canvas.drawCircle(
      c + Offset(-r.r * 0.25, -r.r * 0.28),
      r.r * 0.6,
      Paint()..color = _rockLight.withValues(alpha: 0.7),
    );
    canvas.drawCircle(
      c,
      r.r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.black.withValues(alpha: 0.35),
    );
  }

  void _drawCop(Canvas canvas, _Cop c) {
    final shake = Offset(c.hitFlash * 2.5, 0);
    final cs = _toScreen(c.pos) + shake;
    _drawCar(canvas, cs, c.angle, _copBody, _copBlue, copR, false);
    // Flashing red / blue light bar across the roof.
    final on = (c.phase % 2).floor().isEven;
    canvas.save();
    canvas.translate(cs.dx, cs.dy);
    canvas.rotate(c.angle);
    final w = copR * 1.1;
    final h = copR * 0.4;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(-w * 0.5, 0), width: w, height: h),
        Radius.circular(h * 0.4),
      ),
      Paint()
        ..color = (on ? const Color(0xFFFF1744) : const Color(0xFFFF8A80))
            .withValues(alpha: 0.95),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(w * 0.5, 0), width: w, height: h),
        Radius.circular(h * 0.4),
      ),
      Paint()
        ..color = (on ? const Color(0xFF448AFF) : const Color(0xFF82B1FF))
            .withValues(alpha: 0.95),
    );
    canvas.restore();
  }

  void _drawCar(
    Canvas canvas,
    Offset center,
    double angle,
    Color body,
    Color dark,
    double r,
    bool blink,
  ) {
    if (blink) return;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle + math.pi / 2);
    final w = r * 1.05;
    final h = r * 1.6;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 2, height: h * 2),
        Radius.circular(w * 0.5),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 2, height: h * 2),
        Radius.circular(w * 0.5),
      ),
      Paint()..color = body,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, -h * 0.22),
          width: w * 1.3,
          height: h * 0.7,
        ),
        Radius.circular(w * 0.3),
      ),
      Paint()..color = const Color(0xFFB3E5FC).withValues(alpha: 0.85),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(0, h * 0.5),
          width: w * 1.2,
          height: h * 0.35,
        ),
        Radius.circular(w * 0.2),
      ),
      Paint()..color = dark,
    );
    canvas.restore();
  }

  void _drawBurst(Canvas canvas, _Burst b) {
    final alpha = b.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      _toScreen(b.pos),
      b.size * (0.4 + alpha * 0.6),
      Paint()..color = b.color.withValues(alpha: alpha),
    );
  }

  void _drawSteerHint(Canvas canvas, Size size) {
    if (!steerLeft && !steerRight) return;
    final onLeft = steerLeft;
    final rect = Rect.fromLTWH(
      onLeft ? 0 : size.width / 2,
      0,
      size.width / 2,
      size.height,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.06),
    );
  }

  @override
  bool shouldRepaint(covariant _ChaseFieldPainter oldDelegate) => true;
}
