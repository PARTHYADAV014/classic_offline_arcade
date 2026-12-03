import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF070A12);
const Color _panelBg = Color(0xFF141A26);
const Color _laserColor = Color(0xFF69F0AE);
const Color _shipColor = Color(0xFF80D8FF);
const Color _meteorColor = Color(0xFF8D6E63);
const Color _craftColor = Color(0xFFEF5350);
const Color _shieldColor = Color(0xFF40C4FF);

/// One parallax star in the scrolling backdrop.
class _Star {
  _Star(this.x, this.y, this.speed, this.size);

  double x;
  double y;
  double speed;
  double size;
}

/// A player laser bolt.
class _Bolt {
  _Bolt(this.pos, this.vel);

  Offset pos;
  Offset vel;
}

enum _PowerKind { triple, rapid, shield }

/// A drifting collectible that grants a timed upgrade.
class _PowerUp {
  _PowerUp(this.pos, this.kind);

  Offset pos;
  final _PowerKind kind;
  double rot = 0;
}

/// A meteor or enemy craft falling down the screen.
class _Enemy {
  _Enemy({
    required this.pos,
    required this.vel,
    required this.radius,
    required this.hp,
    required this.isCraft,
    required this.points,
    required this.rotSpeed,
  }) : maxHp = hp;

  Offset pos;
  Offset vel;
  double radius;
  int hp;
  final int maxHp;
  final bool isCraft;
  final int points;
  double rot = 0;
  double rotSpeed;
  double hitFlash = 0;
}

/// A single explosion particle.
class _Particle {
  _Particle(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// Offline Space Blaster: drag the starship, keep up the laser fire and survive
/// waves of meteors and craft while grabbing glowing power-ups.
///
/// [SpaceBlasterScreen.isAlibiMode] opens mid-wave so a quick-switch launch
/// looks like a battle already underway.
class SpaceBlasterScreen extends StatefulWidget {
  const SpaceBlasterScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<SpaceBlasterScreen> createState() => _SpaceBlasterScreenState();
}

class _SpaceBlasterScreenState extends State<SpaceBlasterScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<SpaceBlasterScreen>,
        SingleTickerProviderStateMixin {
  static const int _maxHp = 3;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _unit = 1;

  Offset _player = Offset.zero;
  Offset _playerTarget = Offset.zero;

  final List<_Star> _stars = <_Star>[];
  final List<_Bolt> _bolts = <_Bolt>[];
  final List<_Enemy> _enemies = <_Enemy>[];
  final List<_PowerUp> _powerUps = <_PowerUp>[];
  final List<_Particle> _particles = <_Particle>[];

  int _wave = 1;
  int _score = 0;
  int _best = 0;
  int _hp = _maxHp;

  double _toSpawn = 0;
  double _spawnTimer = 0.8;
  double _fireTimer = 0;
  double _invulnT = 0;

  double _tripleT = 0;
  double _rapidT = 0;
  double _shieldT = 0;

  String _banner = '';
  double _bannerT = 0;

  bool _gameOver = false;
  bool _dialogOpen = false;

  double get _playerR => 15 * _unit;
  double get _fireInterval => _rapidT > 0 ? 0.07 : 0.15;
  double get _boltSpeed => 660 * _unit;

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
    final best = await AppStorage.readSpaceBlasterBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _wave = 3 + _rng.nextInt(6);
      _score = 60 + _rng.nextInt(340);
      _hp = 1 + _rng.nextInt(_maxHp);
      _shieldT = 3 + _rng.nextDouble() * 3;
      if (_score > _best) _best = _score;
      await _persist();
    }
  }

  Future<void> _persist() async {
    if (_score > _best) _best = _score;
    await AppStorage.saveSpaceBlasterBest(_best);
  }

  // ------------------------------------------------------------- geometry

  _Star _newStar({bool randomY = true}) {
    final depth = _rng.nextDouble();
    return _Star(
      _rng.nextDouble() * (_viewW == 0 ? 360 : _viewW),
      randomY ? _rng.nextDouble() * (_viewH == 0 ? 600 : _viewH) : -4,
      18 + depth * 70,
      0.8 + depth * 1.8,
    );
  }

  void _syncGeometry(Size size) {
    final first = _viewW == 0;
    _viewW = size.width;
    _viewH = size.height;
    _unit = (_viewW / 360).clamp(0.8, 1.4);
    if (first) {
      _stars.clear();
      for (var i = 0; i < 90; i++) {
        _stars.add(_newStar());
      }
      _player = Offset(size.width / 2, size.height * 0.82);
      _playerTarget = _player;
    }
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      if (!_gameOver) _update(step);
      _updateStars(step);
      _updateParticles(step);
      _bannerT = math.max(0, _bannerT - step * 1.2);
    });
  }

  void _update(double step) {
    _invulnT = math.max(0, _invulnT - step);
    _tripleT = math.max(0, _tripleT - step);
    _rapidT = math.max(0, _rapidT - step);
    _shieldT = math.max(0, _shieldT - step);

    _player += (_playerTarget - _player) * math.min(1, step * 14);

    _updateFire(step);
    _updateBolts(step);
    _updateSpawns(step);
    _updateEnemies(step);
    _updatePowerUps(step);
  }

  void _updateFire(double step) {
    _fireTimer -= step;
    while (_fireTimer <= 0) {
      _fireTimer += _fireInterval;
      final nose = _player + Offset(0, -_playerR - 4);
      if (_tripleT > 0) {
        for (final a in <double>[-0.22, 0, 0.22]) {
          final dir = Offset(math.sin(a), -math.cos(a));
          _bolts.add(_Bolt(nose, dir * _boltSpeed));
        }
      } else {
        _bolts.add(_Bolt(nose, Offset(0, -_boltSpeed)));
      }
    }
  }

  void _updateBolts(double step) {
    for (final bolt in _bolts) {
      bolt.pos += bolt.vel * step;
    }
    _bolts.removeWhere((b) => b.pos.dy < -20 || b.pos.dx < -20 || b.pos.dx > _viewW + 20);
  }

  void _updateSpawns(double step) {
    if (_toSpawn <= 0) return;
    _spawnTimer -= step;
    if (_spawnTimer <= 0) {
      _spawnTimer = (0.85 - math.min(_wave, 8) * 0.06).clamp(0.24, 0.85);
      _spawnEnemy();
      _toSpawn -= 1;
    }
  }

  void _spawnEnemy() {
    final craftChance = _wave >= 2 ? math.min(0.12 + _wave * 0.05, 0.5) : 0.0;
    final isCraft = _rng.nextDouble() < craftChance;
    final radius = (isCraft ? 17.0 : 14.0 + _rng.nextDouble() * 12) * _unit;
    final x = radius + 8 + _rng.nextDouble() * (_viewW - radius * 2 - 16);

    final int hp;
    final int points;
    final double speed;
    if (isCraft) {
      hp = 2 + (_wave >= 6 ? 1 : 0);
      points = 15 + (hp - 2) * 6;
      speed = (46 + _wave * 5) * _unit;
    } else {
      hp = _wave >= 8 ? 3 : (_wave >= 4 ? 2 : 1);
      points = 5 + (hp - 1) * 4;
      speed = (58 + _wave * 7) * _unit;
    }

    _enemies.add(_Enemy(
      pos: Offset(x, -radius),
      vel: Offset((_rng.nextDouble() - 0.5) * 30 * _unit, speed),
      radius: radius,
      hp: hp,
      isCraft: isCraft,
      points: points,
      rotSpeed: (_rng.nextDouble() - 0.5) * (isCraft ? 1.6 : 3.0),
    ));
  }

  void _updateEnemies(double step) {
    final playerX = _player.dx;
    for (final e in _enemies) {
      if (e.isCraft) {
        final steer = (playerX - e.pos.dx).clamp(-1.0, 1.0) * 42 * _unit;
        e.vel = Offset(e.vel.dx + steer * step, e.vel.dy);
      }
      e.pos += e.vel * step;
      e.rot += e.rotSpeed * step;
      e.hitFlash = math.max(0, e.hitFlash - step * 4);
    }

    _resolveBulletHits();

    // Collisions with the player.
    final remaining = <_Enemy>[];
    for (final e in _enemies) {
      final d = (e.pos - _player).distance;
      if (d < e.radius + _playerR) {
        if (_shieldT > 0) {
          _explode(e.pos, _shieldColor, 16);
          _score += e.points;
        } else {
          _damagePlayer();
          _explode(e.pos, _craftColor, 22);
        }
        continue;
      }
      if (e.pos.dy - e.radius > _viewH) {
        // A ship slipped past the line.
        _damagePlayer();
        continue;
      }
      remaining.add(e);
    }
    _enemies
      ..clear()
      ..addAll(remaining);

    if (!_gameOver && _toSpawn <= 0 && _enemies.isEmpty) {
      _nextWave();
    }
  }

  void _resolveBulletHits() {
    for (final bolt in _bolts) {
      if (bolt.pos.dy < -20) continue;
      for (final e in _enemies) {
        if (e.hp <= 0) continue;
        final d = (e.pos - bolt.pos).distance;
        if (d < e.radius + 3.5 * _unit) {
          final hitAt = bolt.pos;
          e.hp -= 1;
          e.hitFlash = 1;
          bolt.pos = const Offset(0, -100);
          _explode(hitAt, _laserColor, 4);
          if (e.hp <= 0) {
            _onEnemyDestroyed(e);
          }
          break;
        }
      }
    }
    _bolts.removeWhere((b) => b.pos.dy < -20);
    _enemies.removeWhere((e) => e.hp <= 0);
  }

  void _onEnemyDestroyed(_Enemy e) {
    _score += e.points;
    if (_score > _best) _best = _score;
    unawaited(_persist());
    _explode(e.pos, e.isCraft ? _craftColor : _meteorColor, e.isCraft ? 24 : 18);
    final dropChance = e.isCraft ? 0.4 : 0.16;
    if (_rng.nextDouble() < dropChance) {
      _powerUps.add(_PowerUp(
        e.pos,
        _PowerKind.values[_rng.nextInt(_PowerKind.values.length)],
      ));
    }
  }

  void _updatePowerUps(double step) {
    final remaining = <_PowerUp>[];
    for (final p in _powerUps) {
      p.pos += Offset(0, 60 * _unit) * step;
      p.rot += step * 2.4;
      final d = (p.pos - _player).distance;
      if (d < _playerR + 16 * _unit) {
        _collect(p.kind);
        continue;
      }
      if (p.pos.dy > _viewH + 24) continue;
      remaining.add(p);
    }
    _powerUps
      ..clear()
      ..addAll(remaining);
  }

  void _collect(_PowerKind kind) {
    switch (kind) {
      case _PowerKind.triple:
        _tripleT = 8;
        _banner = 'Triple Shot!';
        break;
      case _PowerKind.rapid:
        _rapidT = 8;
        _banner = 'Rapid Fire!';
        break;
      case _PowerKind.shield:
        _shieldT = math.max(_shieldT, 6);
        _banner = 'Energy Shield!';
        break;
    }
    _bannerT = 1.2;
  }

  void _damagePlayer() {
    if (_invulnT > 0 || _shieldT > 0 || _gameOver) return;
    _hp -= 1;
    _invulnT = 1.2;
    if (_hp <= 0) {
      _hp = 0;
      _gameOver = true;
      unawaited(_persist());
      unawaited(_showGameOver());
    }
  }

  void _nextWave() {
    _wave += 1;
    _toSpawn = (3 + _wave * 2).clamp(4, 26).toDouble();
    _spawnTimer = 0.7;
    _banner = 'Wave $_wave';
    _bannerT = 1.4;
  }

  void _updateStars(double step) {
    final boost = 1 + math.min(_wave, 10) * 0.05;
    for (final s in _stars) {
      s.y += s.speed * boost * step;
      if (s.y > _viewH + 4) {
        s.y = -4;
        s.x = _rng.nextDouble() * _viewW;
      }
    }
  }

  void _explode(Offset at, Color color, int count) {
    for (var i = 0; i < count; i++) {
      final dir = _rng.nextDouble() * 2 * math.pi;
      final speed = 40 + _rng.nextDouble() * 240;
      _particles.add(_Particle(
        at,
        Offset(math.cos(dir) * speed, math.sin(dir) * speed),
        i.isEven ? color : const Color(0xFFFFC107),
        2 + _rng.nextDouble() * 3.4,
      ));
    }
  }

  void _updateParticles(double step) {
    for (final p in _particles) {
      p.pos += p.vel * step;
      p.vel *= 0.94;
      p.life -= step * 2.4;
    }
    _particles.removeWhere((p) => p.life <= 0);
  }

  Future<void> _showGameOver() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ship destroyed'),
        content: Text(
          'Wave: $_wave\nScore: $_score\nBest: $_best',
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
      _score = 0;
      _wave = 1;
      _hp = _maxHp;
      _gameOver = false;
      _dialogOpen = false;
      _bolts.clear();
      _enemies.clear();
      _powerUps.clear();
      _particles.clear();
      _tripleT = 0;
      _rapidT = 0;
      _shieldT = 0;
      _invulnT = 0;
      _banner = '';
      _bannerT = 0;
      _toSpawn = 5;
      _spawnTimer = 0.6;
      _fireTimer = 0;
      if (_viewW > 0) {
        _player = Offset(_viewW / 2, _viewH * 0.82);
        _playerTarget = _player;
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
            'Space Blaster',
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
                      onPanUpdate: (d) {
                        if (_gameOver) return;
                        setState(() {
                          _playerTarget = Offset(
                            (_playerTarget.dx + d.delta.dx)
                                .clamp(_playerR + 6, _viewW - _playerR - 6),
                            (_playerTarget.dy + d.delta.dy)
                                .clamp(_viewH * 0.5, _viewH - _playerR - 8),
                          );
                        });
                      },
                      child: CustomPaint(
                        size: size,
                        painter: _SpaceFieldPainter(
                          stars: _stars,
                          bolts: _bolts,
                          enemies: _enemies,
                          powerUps: _powerUps,
                          particles: _particles,
                          player: _player,
                          playerR: _playerR,
                          unit: _unit,
                          invulnT: _invulnT,
                          shieldT: _shieldT,
                          banner: _banner,
                          bannerT: _bannerT,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Text(
                  'Drag to fly. Lasers fire automatically.',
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
            label: 'WAVE',
            value: '$_wave',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'SCORE',
            value: '$_score',
            color: const Color(0xFF69F0AE),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: '$_best',
            color: const Color(0xFFFFD54F),
          ),
        ),
        const SizedBox(width: 8),
        _buildHearts(),
      ],
    );
  }

  Widget _buildHearts() {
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
            'SHIP',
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
              for (var i = 0; i < _maxHp; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Icon(
                    i < _hp
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 15,
                    color: i < _hp
                        ? const Color(0xFFFF5252)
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
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _SpaceFieldPainter extends CustomPainter {
  _SpaceFieldPainter({
    required this.stars,
    required this.bolts,
    required this.enemies,
    required this.powerUps,
    required this.particles,
    required this.player,
    required this.playerR,
    required this.unit,
    required this.invulnT,
    required this.shieldT,
    required this.banner,
    required this.bannerT,
  });

  final List<_Star> stars;
  final List<_Bolt> bolts;
  final List<_Enemy> enemies;
  final List<_PowerUp> powerUps;
  final List<_Particle> particles;
  final Offset player;
  final double playerR;
  final double unit;
  final double invulnT;
  final double shieldT;
  final String banner;
  final double bannerT;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);
    _drawStars(canvas);
    for (final p in powerUps) {
      _drawPowerUp(canvas, p);
    }
    for (final e in enemies) {
      _drawEnemy(canvas, e);
    }
    for (final b in bolts) {
      _drawBolt(canvas, b);
    }
    _drawShip(canvas);
    for (final p in particles) {
      _drawParticle(canvas, p);
    }
    if (bannerT > 0) _drawBanner(canvas, size);
  }

  void _drawBackdrop(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.7),
          radius: 1.4,
          colors: <Color>[Color(0xFF101b30), Color(0xFF060910)],
        ).createShader(rect),
    );
  }

  void _drawStars(Canvas canvas) {
    for (final s in stars) {
      canvas.drawCircle(
        Offset(s.x, s.y),
        s.size,
        Paint()..color = Colors.white.withValues(alpha: 0.25 + s.size * 0.16),
      );
    }
  }

  void _drawBolt(Canvas canvas, _Bolt b) {
    final rect = Rect.fromCenter(center: b.pos, width: 5 * unit, height: 16 * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(2.5 * unit)),
      Paint()..color = _laserColor,
    );
    canvas.drawCircle(
      b.pos,
      8 * unit,
      Paint()..color = _laserColor.withValues(alpha: 0.18),
    );
  }

  void _drawEnemy(Canvas canvas, _Enemy e) {
    canvas.save();
    canvas.translate(e.pos.dx, e.pos.dy);
    canvas.rotate(e.rot);
    if (e.isCraft) {
      _drawCraftBody(canvas, e);
    } else {
      _drawMeteorBody(canvas, e);
    }
    canvas.restore();

    if (e.hitFlash > 0) {
      canvas.drawCircle(
        e.pos,
        e.radius,
        Paint()..color = Colors.white.withValues(alpha: e.hitFlash * 0.6),
      );
    }

    if (e.maxHp > 1) _drawHpBar(canvas, e);
  }

  void _drawMeteorBody(Canvas canvas, _Enemy e) {
    final r = e.radius;
    final body = Paint()..color = _meteorColor;
    canvas.drawCircle(Offset.zero, r, body);

    final shade = Paint()..color = Colors.black.withValues(alpha: 0.22);
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * 0.96),
      math.pi * 0.15,
      math.pi * 0.7,
      true,
      shade,
    );
    canvas.drawCircle(Offset(-r * 0.3, -r * 0.25), r * 0.2, Paint()..color = Colors.black.withValues(alpha: 0.3));
    canvas.drawCircle(Offset(r * 0.25, r * 0.1), r * 0.28, Paint()..color = Colors.black.withValues(alpha: 0.25));
    canvas.drawCircle(Offset(r * 0.05, r * 0.45), r * 0.15, Paint()..color = Colors.black.withValues(alpha: 0.3));
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.black.withValues(alpha: 0.35),
    );
  }

  void _drawCraftBody(Canvas canvas, _Enemy e) {
    final r = e.radius;
    final body = Path()
      ..moveTo(0, r)
      ..lineTo(-r, -r * 0.2)
      ..lineTo(-r * 0.4, -r * 0.7)
      ..lineTo(r * 0.4, -r * 0.7)
      ..lineTo(r, -r * 0.2)
      ..close();
    canvas.drawPath(body, Paint()..color = _craftColor);
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.black.withValues(alpha: 0.4),
    );
    canvas.drawCircle(Offset.zero, r * 0.32, Paint()..color = const Color(0xFFFFF176));
    canvas.drawCircle(Offset(0, r * 0.45), r * 0.18, Paint()..color = const Color(0xFFFF8A65));
  }

  void _drawHpBar(Canvas canvas, _Enemy e) {
    final w = e.radius * 2;
    final top = e.pos - Offset(e.radius, e.radius + 9 * unit);
    final bg = Rect.fromLTWH(top.dx, top.dy, w, 4 * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bg, Radius.circular(2 * unit)),
      Paint()..color = Colors.black.withValues(alpha: 0.5),
    );
    final frac = (e.hp / e.maxHp).clamp(0.0, 1.0);
    final fg = Rect.fromLTWH(top.dx, top.dy, w * frac, 4 * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(fg, Radius.circular(2 * unit)),
      Paint()
        ..color = frac > 0.5
            ? const Color(0xFF66BB6A)
            : frac > 0.25
                ? const Color(0xFFFFCA28)
                : const Color(0xFFEF5350),
    );
  }

  void _drawPowerUp(Canvas canvas, _PowerUp p) {
    final color = switch (p.kind) {
      _PowerKind.triple => const Color(0xFF40C4FF),
      _PowerKind.rapid => const Color(0xFFFFAB40),
      _PowerKind.shield => const Color(0xFF69F0AE),
    };
    final pulse = 0.75 + 0.25 * math.sin(p.rot * 3);
    canvas.drawCircle(
      p.pos,
      20 * unit * pulse,
      Paint()..color = color.withValues(alpha: 0.16),
    );
    canvas.save();
    canvas.translate(p.pos.dx, p.pos.dy);
    canvas.rotate(p.rot);
    final rect = Rect.fromCenter(center: Offset.zero, width: 18 * unit, height: 18 * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(5 * unit)),
      Paint()..color = color,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(5 * unit)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.8),
    );
    canvas.restore();

    final label = switch (p.kind) {
      _PowerKind.triple => '3',
      _PowerKind.rapid => 'R',
      _PowerKind.shield => 'S',
    };
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.black.withValues(alpha: 0.8),
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, p.pos - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawShip(Canvas canvas) {
    final blink = invulnT > 0 && (invulnT * 10).floor().isEven;
    if (blink) return;

    canvas.save();
    canvas.translate(player.dx, player.dy);
    final r = playerR;

    // Engine flame.
    final flick = 0.6 + 0.4 * math.sin(player.dx * 0.3 + DateTime.now().microsecond * 0.01);
    final flame = Path()
      ..moveTo(-r * 0.4, r * 0.9)
      ..lineTo(r * 0.4, r * 0.9)
      ..lineTo(0, r * (1.7 + flick * 0.5))
      ..close();
    canvas.drawPath(flame, Paint()..color = const Color(0xFFFFAB40));

    final body = Path()
      ..moveTo(0, -r * 1.2)
      ..lineTo(-r, r * 0.7)
      ..lineTo(-r * 0.45, r * 0.9)
      ..lineTo(r * 0.45, r * 0.9)
      ..lineTo(r, r * 0.7)
      ..close();
    canvas.drawPath(body, Paint()..color = _shipColor);
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white.withValues(alpha: 0.7),
    );
    canvas.drawCircle(Offset(0, -r * 0.2), r * 0.34, Paint()..color = const Color(0xFF1A237E));
    canvas.drawCircle(Offset(0, -r * 0.2), r * 0.18, Paint()..color = Colors.white.withValues(alpha: 0.8));
    canvas.restore();

    if (shieldT > 0) {
      canvas.drawCircle(
        player,
        r * 2.1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = _shieldColor.withValues(alpha: 0.75),
      );
      canvas.drawCircle(
        player,
        r * 2.1,
        Paint()..color = _shieldColor.withValues(alpha: 0.12),
      );
    }
  }

  void _drawParticle(Canvas canvas, _Particle p) {
    final alpha = p.life.clamp(0.0, 1.0);
    canvas.drawCircle(
      p.pos,
      p.size * (0.4 + alpha * 0.6),
      Paint()..color = p.color.withValues(alpha: alpha),
    );
  }

  void _drawBanner(Canvas canvas, Size size) {
    final alpha = bannerT.clamp(0.0, 1.0);
    final tp = TextPainter(
      text: TextSpan(
        text: banner,
        style: TextStyle(
          color: Colors.white.withValues(alpha: alpha),
          fontSize: 28,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((size.width - tp.width) / 2, size.height * 0.32));
  }

  @override
  bool shouldRepaint(covariant _SpaceFieldPainter oldDelegate) => true;
}
