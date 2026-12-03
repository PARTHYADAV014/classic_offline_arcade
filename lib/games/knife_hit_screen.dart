import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);
const Color _woodA = Color(0xFFC08A52);
const Color _woodB = Color(0xFF8A5E33);
const Color _bladeColor = Color(0xFFE6ECF5);
const Color _handleColor = Color(0xFF6D4A2B);
const Color _appleColor = Color(0xFFE53935);

/// A knife already stuck into the log, stored as an angle relative to the log.
class _StuckKnife {
  _StuckKnife(this.angle);

  final double angle;
}

/// An apple attached to the log; slicing it pays a bonus.
class _LogApple {
  _LogApple(this.angle);

  final double angle;
  bool sliced = false;
}

/// A single wood-chip or juice particle.
class _Chip {
  _Chip(this.pos, this.vel, this.color, this.life, this.size, this.rot);

  Offset pos;
  Offset vel;
  final Color color;
  double life;
  final double size;
  double rot;
}

/// Offline Knife Hit: throw knives into a spinning log and avoid the ones
/// already stuck there.
///
/// [KnifeHitScreen.isAlibiMode] opens on a believable mid-stage position with a
/// few knives already in the log so a quick-switch launch looks like a game in
/// progress.
class KnifeHitScreen extends StatefulWidget {
  const KnifeHitScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<KnifeHitScreen> createState() => _KnifeHitScreenState();
}

class _KnifeHitScreenState extends State<KnifeHitScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<KnifeHitScreen>,
        SingleTickerProviderStateMixin {
  static const double _knifeSpeed = 1650;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  Size _size = Size.zero;
  double _cx = 0;
  double _cy = 0;
  double _logR = 90;

  int _stage = 1;
  int _score = 0;
  int _bestScore = 0;
  int _bestStage = 1;
  int _knivesLeft = 0;

  int _pattern = 0;
  double _logRotation = 0;
  double _stageTime = 0;
  double _rotSpeed = 1.3;
  double _swingBase = 0;
  double _swingAmp = 1.1;
  double _swingFreq = 1.4;

  final List<_StuckKnife> _stuck = <_StuckKnife>[];
  final List<_LogApple> _apples = <_LogApple>[];
  final List<_Chip> _chips = <_Chip>[];

  bool _flying = false;
  double _knifeTipY = 0;

  bool _gameOver = false;
  bool _deflecting = false;
  bool _showDeflect = false;
  Offset _deflectPos = Offset.zero;
  Offset _deflectVel = Offset.zero;
  double _deflectRot = 0;

  bool _isBoss = false;
  bool _dialogOpen = false;

  double get _unit => (_logR / 90).clamp(0.7, 1.5);
  double get _knifeW => 11 * _unit;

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
    final bestScore = await AppStorage.readKnifeHitBestScore();
    final bestStage = await AppStorage.readKnifeHitBestStage();
    if (!mounted) return;

    _bestScore = bestScore;
    _bestStage = bestStage < 1 ? 1 : bestStage;

    if (widget.isAlibiMode) {
      _startAlibi();
      await _persist();
    } else {
      _newGame();
    }
  }

  // ------------------------------------------------------------- game setup

  double _norm(double a) {
    while (a > math.pi) {
      a -= 2 * math.pi;
    }
    while (a < -math.pi) {
      a += 2 * math.pi;
    }
    return a;
  }

  double _angDiff(double a, double b) => _norm(a - b).abs();

  void _newGame() {
    setState(() {
      _stage = 1;
      _score = 0;
      _gameOver = false;
      _resetTransient();
      _loadStage();
    });
  }

  void _resetTransient() {
    _stuck.clear();
    _apples.clear();
    _chips.clear();
    _flying = false;
    _deflecting = false;
    _showDeflect = false;
    _deflectPos = Offset.zero;
    _deflectVel = Offset.zero;
    _deflectRot = 0;
    _dialogOpen = false;
  }

  void _loadStage() {
    _stuck.clear();
    _apples.clear();
    _flying = false;
    _deflecting = false;
    _showDeflect = false;
    _stageTime = 0;
    _logRotation = 0;
    _swingBase = 0;
    _isBoss = _stage % 5 == 0;
    _pattern = _stage % 3;
    _rotSpeed = (1.15 + _stage * 0.07) * (_pattern == 2 ? 0.85 : 1.0);
    if (_isBoss) _rotSpeed *= 1.3;
    _swingAmp = 1.0 + _stage * 0.05;
    _swingFreq = 1.2 + _stage * 0.03;

    _knivesLeft = 6 + (_stage % 4);

    final preStuck = _stage >= 3 ? math.min(_stage - 2, 6) : 0;
    final total = preStuck + (_isBoss ? 1 : 0);
    for (var i = 0; i < total; i++) {
      // Evenly spread with a guaranteed opening right under the throw line.
      final angle = math.pi / 2 + (i + 1) * 2 * math.pi / (total + 1);
      _stuck.add(_StuckKnife(_norm(angle)));
    }

    final appleCount = _stage >= 4 ? 2 : (_stage >= 2 ? 1 : 0);
    for (var i = 0; i < appleCount; i++) {
      _addAppleRandom();
    }
  }

  void _addAppleRandom() {
    for (var t = 0; t < 28; t++) {
      final angle = _rng.nextDouble() * 2 * math.pi - math.pi;
      var ok = true;
      for (final k in _stuck) {
        if (_angDiff(k.angle, angle) < 0.62) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      for (final a in _apples) {
        if (_angDiff(a.angle, angle) < 0.5) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      _apples.add(_LogApple(angle));
      return;
    }
  }

  void _startAlibi() {
    _resetTransient();
    _stage = 6 + _rng.nextInt(9);
    _score = 300 + _rng.nextInt(1500);
    _bestScore = math.max(_bestScore, _score);
    _gameOver = false;
    _loadStage();

    final extra = 1 + _rng.nextInt(3);
    for (var i = 0; i < extra; i++) {
      _addStuckRandom();
    }
    _knivesLeft = math.max(2, _knivesLeft - extra);
    if (_stage > _bestStage) _bestStage = _stage;
  }

  void _addStuckRandom() {
    for (var t = 0; t < 28; t++) {
      final angle = _rng.nextDouble() * 2 * math.pi - math.pi;
      if (_angDiff(angle, math.pi / 2) < 0.5) continue;
      var ok = true;
      for (final k in _stuck) {
        if (_angDiff(k.angle, angle) < 0.42) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      _stuck.add(_StuckKnife(angle));
      return;
    }
  }

  Future<void> _persist() async {
    if (_score > _bestScore) _bestScore = _score;
    await AppStorage.saveKnifeHitBestScore(_bestScore);
    await AppStorage.saveKnifeHitBestStage(_bestStage);
  }

  // ----------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_size == Size.zero) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      if (!_gameOver) {
        _stageTime += step;
        _updateRotation(step);
        if (_flying) _updateFlying(step);
      }
      if (_deflecting) _updateDeflect(step);
      _updateChips(step);
    });
  }

  void _updateRotation(double step) {
    switch (_pattern) {
      case 0:
        _logRotation += _rotSpeed * step;
      case 1:
        _logRotation = _swingBase + _swingAmp * math.sin(_stageTime * _swingFreq);
      case 2:
        final factor = 1.0 + 0.85 * math.sin(_stageTime * 2.0);
        _logRotation += _rotSpeed * factor * step;
    }
  }

  void _updateFlying(double step) {
    _knifeTipY -= _knifeSpeed * step;
    final hitY = _cy + _logR;
    if (_knifeTipY <= hitY) {
      _knifeTipY = hitY;
      _flying = false;
      _resolveHit();
    }
  }

  void _updateChips(double step) {
    for (final chip in _chips) {
      chip.pos += chip.vel * step;
      chip.vel += Offset(0, 900 * step);
      chip.rot += 6 * step;
      chip.life -= step * 1.4;
    }
    _chips.removeWhere((chip) => chip.life <= 0);
  }

  void _updateDeflect(double step) {
    _deflectPos += _deflectVel * step;
    _deflectVel += Offset(0, 1100 * step);
    _deflectRot += 10 * step;
    if (_deflectPos.dy > _size.height + 240) _showDeflect = false;
  }

  // ---------------------------------------------------------------- gameplay

  void _throw() {
    if (_gameOver || _flying || _knivesLeft <= 0) return;
    setState(() {
      _flying = true;
      _knifeTipY = _size.height + 40;
    });
  }

  void _resolveHit() {
    final rel = _norm(math.pi / 2 - _logRotation);
    final knifeThreshold = (_knifeW * 0.95) / _logR;

    for (final k in _stuck) {
      if (_angDiff(k.angle, rel) < knifeThreshold) {
        _triggerDeflect(rel);
        return;
      }
    }

    var slicedApple = false;
    final appleThreshold = knifeThreshold + (_logR * 0.17) / _logR;
    for (final a in _apples) {
      if (!a.sliced && _angDiff(a.angle, rel) < appleThreshold) {
        a.sliced = true;
        slicedApple = true;
        _score += 50;
        _spawnChips(rel, _appleColor, 10);
      }
    }

    _stuck.add(_StuckKnife(rel));
    _score += slicedApple ? 0 : 10;
    _spawnChips(rel, _woodB, 7);
    _knivesLeft--;

    if (_score > _bestScore) _bestScore = _score;

    if (_knivesLeft <= 0) {
      _stage += 1;
      if (_stage > _bestStage) _bestStage = _stage;
      _loadStage();
    }
    unawaited(_persist());
  }

  void _triggerDeflect(double rel) {
    _gameOver = true;
    _deflecting = true;
    _showDeflect = true;
    _deflectPos = Offset(_cx, _cy + _logR);
    final side = _rng.nextBool() ? 1.0 : -1.0;
    _deflectVel = Offset(side * (160 + _rng.nextDouble() * 140), 260);
    _deflectRot = 0;
    _spawnChips(rel, _handleColor, 12);
    unawaited(_persist());
    unawaited(_showGameOver());
  }

  void _spawnChips(double rel, Color color, int count) {
    final abs = rel + _logRotation;
    final anchor = Offset(_cx, _cy) + Offset(math.cos(abs), math.sin(abs)) * _logR;
    for (var i = 0; i < count; i++) {
      final dir = _rng.nextDouble() * 2 * math.pi;
      final speed = 60 + _rng.nextDouble() * 220;
      _chips.add(_Chip(
        anchor,
        Offset(math.cos(dir) * speed, math.sin(dir) * speed),
        color,
        0.6 + _rng.nextDouble() * 0.4,
        3 + _rng.nextDouble() * 4,
        _rng.nextDouble() * math.pi,
      ));
    }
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
        title: const Text('Knife clash!'),
        content: Text(
          'Your knife hit another one.\n\n'
          'Stage reached: $_stage\nScore: $_score\nBest score: $_bestScore\n'
          'Best stage: $_bestStage',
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
            'Knife Hit',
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
                  _cx = size.width / 2;
                  _cy = size.height * 0.34;
                  _logR = math.min(size.width * 0.34, size.height * 0.24);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => _throw(),
                    child: CustomPaint(
                      size: size,
                      painter: _KnifeFieldPainter(
                        cx: _cx,
                        cy: _cy,
                        logR: _logR,
                        rotation: _logRotation,
                        stuck: _stuck,
                        apples: _apples,
                        chips: _chips,
                        flying: _flying,
                        knifeTipY: _knifeTipY,
                        showDeflect: _showDeflect,
                        deflectPos: _deflectPos,
                        deflectRot: _deflectRot,
                        isBoss: _isBoss,
                        unit: _unit,
                        knifeW: _knifeW,
                      ),
                    ),
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Column(
                  children: <Widget>[
                    _buildKnivesLeft(),
                    const SizedBox(height: 10),
                    Text(
                      _gameOver
                          ? 'Round over'
                          : 'Tap anywhere to throw the knife',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 13,
                      ),
                    ),
                  ],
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
        Expanded(child: _StatChip(label: 'SCORE', value: '$_score', color: const Color(0xFF64B5F6))),
        const SizedBox(width: 8),
        Expanded(child: _StatChip(label: 'BEST', value: '$_bestScore', color: const Color(0xFF81C784))),
        const SizedBox(width: 8),
        Expanded(child: _StatChip(label: 'STAGE', value: '$_stage', color: const Color(0xFFFFB74D))),
        const SizedBox(width: 8),
        Expanded(child: _StatChip(label: 'BEST ST.', value: '$_bestStage', color: const Color(0xFFBA68C8))),
      ],
    );
  }

  Widget _buildKnivesLeft() {
    final icons = <Widget>[];
    final shown = math.min(_knivesLeft, 8);
    for (var i = 0; i < shown; i++) {
      icons.add(const _MiniKnife());
    }
    return Row(
      children: <Widget>[
        Text(
          'KNIVES LEFT',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Wrap(
            spacing: 5,
            runSpacing: 5,
            children: icons.isEmpty
                ? <Widget>[
                    Text(
                      '$_knivesLeft',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ]
                : icons,
          ),
        ),
        if (_isBoss)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFD84315),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'BOSS',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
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

/// A tiny blade-and-handle glyph used for the knives-left indicator.
class _MiniKnife extends StatelessWidget {
  const _MiniKnife();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 10,
      height: 24,
      child: Column(
        children: <Widget>[
          Container(
            width: 8,
            height: 14,
            decoration: const BoxDecoration(
              color: _bladeColor,
              borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
            ),
          ),
          Container(
            width: 10,
            height: 3,
            color: _woodB,
          ),
          Container(
            width: 8,
            height: 10,
            decoration: const BoxDecoration(
              color: _handleColor,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(3)),
            ),
          ),
        ],
      ),
    );
  }
}

class _KnifeFieldPainter extends CustomPainter {
  _KnifeFieldPainter({
    required this.cx,
    required this.cy,
    required this.logR,
    required this.rotation,
    required this.stuck,
    required this.apples,
    required this.chips,
    required this.flying,
    required this.knifeTipY,
    required this.showDeflect,
    required this.deflectPos,
    required this.deflectRot,
    required this.isBoss,
    required this.unit,
    required this.knifeW,
  });

  final double cx;
  final double cy;
  final double logR;
  final double rotation;
  final List<_StuckKnife> stuck;
  final List<_LogApple> apples;
  final List<_Chip> chips;
  final bool flying;
  final double knifeTipY;
  final bool showDeflect;
  final Offset deflectPos;
  final double deflectRot;
  final bool isBoss;
  final double unit;
  final double knifeW;

  @override
  void paint(Canvas canvas, Size size) {
    _drawThrowLine(canvas, size);
    _drawLog(canvas);
    for (final apple in apples) {
      if (!apple.sliced) _drawApple(canvas, apple.angle + rotation);
    }
    for (final knife in stuck) {
      _drawKnife(canvas, knife.angle + rotation);
    }
    for (final chip in chips) {
      _drawChip(canvas, chip);
    }
    if (flying) {
      _drawFlyingKnife(canvas);
    }
    if (showDeflect) {
      _drawKnifeShape(
        canvas,
        tip: deflectPos,
        pointAngle: deflectRot,
      );
    }
  }

  void _drawThrowLine(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 2;
    canvas.drawLine(
      Offset(cx, cy + logR + 40),
      Offset(cx, size.height),
      paint,
    );
  }

  void _drawLog(Canvas canvas) {
    final center = Offset(cx, cy);
    final base = Paint()..color = _woodA;
    canvas.drawCircle(center, logR, base);

    final ring = Paint()
      ..color = _woodB
      ..style = PaintingStyle.stroke
      ..strokeWidth = logR * 0.09;
    canvas.drawCircle(center, logR * 0.78, ring);

    final inner = Paint()..color = _woodB.withValues(alpha: 0.55);
    canvas.drawCircle(center, logR * 0.22, inner);

    final spoke = Paint()
      ..color = _woodB.withValues(alpha: 0.7)
      ..strokeWidth = logR * 0.05;
    for (var i = 0; i < 8; i++) {
      final a = rotation + i * math.pi / 4;
      final start = center + Offset(math.cos(a), math.sin(a)) * (logR * 0.26);
      final end = center + Offset(math.cos(a), math.sin(a)) * (logR * 0.72);
      canvas.drawLine(start, end, spoke);
    }

    final border = Paint()
      ..color = (isBoss ? _appleColor : _woodB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = logR * 0.1;
    canvas.drawCircle(center, logR, border);

    if (isBoss) {
      final spike = Paint()..color = _appleColor;
      for (var i = 0; i < 16; i++) {
        final a = rotation + i * math.pi / 8;
        final dir = Offset(math.cos(a), math.sin(a));
        final basePt = center + dir * (logR + logR * 0.05);
        final tip = center + dir * (logR + logR * 0.16);
        final perp = Offset(-dir.dy, dir.dx) * (logR * 0.05);
        final path = Path()
          ..moveTo(basePt.dx - perp.dx, basePt.dy - perp.dy)
          ..lineTo(basePt.dx + perp.dx, basePt.dy + perp.dy)
          ..lineTo(tip.dx, tip.dy)
          ..close();
        canvas.drawPath(path, spike);
      }
    }
  }

  void _drawApple(Canvas canvas, double absAngle) {
    final dir = Offset(math.cos(absAngle), math.sin(absAngle));
    final pos = Offset(cx, cy) + dir * (logR + logR * 0.14);
    final r = logR * 0.16;
    canvas.drawCircle(
      pos,
      r,
      Paint()..color = _appleColor,
    );
    canvas.drawCircle(
      pos + Offset(-r * 0.3, -r * 0.3),
      r * 0.28,
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );
    final stem = Paint()
      ..color = const Color(0xFF5D4037)
      ..strokeWidth = r * 0.16
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      pos + Offset(0, -r * 0.8),
      pos + Offset(r * 0.2, -r * 1.4),
      stem,
    );
  }

  void _drawKnife(Canvas canvas, double absAngle) {
    final dir = Offset(math.cos(absAngle), math.sin(absAngle));
    final tip = Offset(cx, cy) + dir * (logR * 0.55);
    _drawKnifeShape(canvas, tip: tip, pointAngle: absAngle);
  }

  void _drawFlyingKnife(Canvas canvas) {
    _drawKnifeShape(
      canvas,
      tip: Offset(cx, knifeTipY),
      pointAngle: math.pi / 2,
    );
  }

  /// Draws a knife whose tip sits at [tip] and whose body extends along
  /// [pointAngle] (the direction from the tip toward the handle).
  void _drawKnifeShape(
    Canvas canvas, {
    required Offset tip,
    required double pointAngle,
  }) {
    final bladeLen = 30 * unit;
    final handleLen = 26 * unit;
    final w = knifeW;

    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(pointAngle);

    final blade = Path()
      ..moveTo(0, 0)
      ..lineTo(bladeLen, -w / 2)
      ..lineTo(bladeLen, w / 2)
      ..close();
    canvas.drawPath(blade, Paint()..color = _bladeColor);

    final shine = Path()
      ..moveTo(0, 0)
      ..lineTo(bladeLen * 0.92, -w * 0.12)
      ..lineTo(bladeLen * 0.92, w * 0.06)
      ..close();
    canvas.drawPath(shine, Paint()..color = Colors.white.withValues(alpha: 0.7));

    canvas.drawRect(
      Rect.fromLTWH(bladeLen, -w * 0.34, w * 0.28, w * 0.68),
      Paint()..color = _woodB,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(bladeLen + w * 0.3, -w * 0.4, handleLen, w * 0.8),
        Radius.circular(w * 0.25),
      ),
      Paint()..color = _handleColor,
    );

    canvas.restore();
  }

  void _drawChip(Canvas canvas, _Chip chip) {
    final alpha = chip.life.clamp(0.0, 1.0);
    final paint = Paint()..color = chip.color.withValues(alpha: alpha);
    canvas.save();
    canvas.translate(chip.pos.dx, chip.pos.dy);
    canvas.rotate(chip.rot);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: chip.size,
        height: chip.size * 0.6,
      ),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KnifeFieldPainter oldDelegate) => true;
}
