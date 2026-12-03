import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);
const Color _gold = Color(0xFFFFC107);
const Color _red = Color(0xFFE53935);
const Color _blue = Color(0xFF1E88E5);
const Color _ink = Color(0xFF263238);
const Color _paper = Color(0xFFF5F7FA);
const Color _wood = Color(0xFF8D6E63);
const Color _shaft = Color(0xFFD7CCC8);
const Color _fletch = Color(0xFFEF5350);

/// A shot that already landed on the board, stored as an offset from the board
/// centre so it travels with the (sometimes moving) board.
class _Hit {
  _Hit(this.dx, this.dy, this.points, this.color);

  final double dx;
  final double dy;
  final int points;
  final Color color;
}

/// Offline Archery Bullseye: pull the string, read the wind and stick arrows in
/// the gold.
///
/// [ArcheryScreen.isAlibiMode] opens on a believable mid-match card so a
/// quick-switch launch looks like a round already in progress.
class ArcheryScreen extends StatefulWidget {
  const ArcheryScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<ArcheryScreen> createState() => _ArcheryScreenState();
}

class _ArcheryScreenState extends State<ArcheryScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<ArcheryScreen>,
        SingleTickerProviderStateMixin {
  static const int _maxArrows = 10;
  static const double _maxPull = 170;
  static const double _aimScale = 1.05;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _time = 0;

  double _viewW = 0;
  double _viewH = 0;
  double _targetR = 92;
  double _bowX = 0;
  double _bowY = 0;
  double _targetBaseX = 0;
  double _targetBaseY = 0;

  int _shotIndex = 0;
  int _arrowsLeft = _maxArrows;
  int _matchScore = 0;
  int _best = 0;
  int _bullStreak = 0;
  int _bullseyes = 0;

  double _windAngle = 0;
  double _windSpeed = 0;
  Offset _windVec = Offset.zero;

  bool _dragging = false;
  Offset _dragStart = Offset.zero;
  Offset _dragCur = Offset.zero;

  bool _flying = false;
  double _flightT = 0;
  double _flightDur = 0.5;
  Offset _flightFrom = Offset.zero;
  Offset _flightTo = Offset.zero;
  Offset _flightCtrl = Offset.zero;
  Offset _pendingLanding = Offset.zero;

  final List<_Hit> _hits = <_Hit>[];

  String _banner = '';
  double _bannerT = 0;

  bool _matchOver = false;
  bool _dialogOpen = false;

  double get _swayAmp => 4 + math.min(_shotIndex, 8) * 1.2;
  double get _xSpeed => 0.9 + math.min(_shotIndex, 10) * 0.07;
  double get _xAmp => _viewW * (0.10 + math.min(_shotIndex, 10) * 0.012);
  double get _ySpeed => 1.15;
  double get _yAmp => _viewH * 0.05;
  double get _tension =>
      _dragging ? ((_dragCur - _dragStart).distance / _maxPull).clamp(0.0, 1.0) : 0;

  /// The board centre for the current frame, with the later-shot motion.
  Offset get _targetPos => Offset(
        _targetBaseX + (_shotIndex >= 3 ? math.sin(_time * _xSpeed) * _xAmp : 0),
        _targetBaseY +
            (_shotIndex >= 7 ? math.sin(_time * _ySpeed) * _yAmp : 0),
      );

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
    final best = await AppStorage.readArcheryBest();
    if (!mounted) return;
    _best = best;
    if (widget.isAlibiMode) {
      _shotIndex = 3 + _rng.nextInt(5);
      _arrowsLeft = 2 + _rng.nextInt(5);
      _matchScore = 18 + _rng.nextInt(52);
      _bullseyes = 1 + _rng.nextInt(3);
      if (_matchScore > _best) _best = _matchScore;
      await _persist();
    }
  }

  Future<void> _persist() async {
    if (_matchScore > _best) _best = _matchScore;
    await AppStorage.saveArcheryBest(_best);
  }

  // ------------------------------------------------------------- geometry

  void _syncGeometry(Size size) {
    _viewW = size.width;
    _viewH = size.height;
    _targetR = (size.width * 0.26).clamp(68, 132);
    _targetBaseX = size.width / 2;
    _targetBaseY = size.height * 0.26;
    _bowX = size.width / 2;
    _bowY = size.height - 62;
  }

  void _rollWind() {
    final sign = _rng.nextBool() ? 0.0 : math.pi;
    _windAngle = sign + (_rng.nextDouble() - 0.5) * 0.8;
    _windSpeed = 6 + _rng.nextDouble() * 9 + _shotIndex * 0.8;
    final mag = (9 + _shotIndex * 2.2).clamp(8.0, 32.0);
    _windVec = Offset(math.cos(_windAngle), math.sin(_windAngle)) * mag;
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      _time += step;
      if (_flying) {
        _flightT += step;
        if (_flightT >= _flightDur) {
          _flying = false;
          _resolveShot();
        }
      }
      _bannerT = math.max(0, _bannerT - step * 1.3);
    });
  }

  // ---------------------------------------------------------------- aiming

  /// The landing-offset the player is currently aiming at (with sway + clamp).
  Offset _computeAim() {
    final pull = _dragCur - _dragStart;
    var aim = -pull * _aimScale;
    aim += Offset(math.sin(_time * 2.3), math.cos(_time * 1.9)) * _swayAmp;
    final maxLen = _targetR * 1.25;
    if (aim.distance > maxLen && aim.distance > 0) {
      aim = aim / aim.distance * maxLen;
    }
    return aim;
  }

  void _shoot() {
    if (_flying || _matchOver || _arrowsLeft <= 0) return;
    final tension = _tension;
    if (tension < 0.08) {
      setState(() => _dragging = false);
      return;
    }

    final aim = _computeAim();
    final windFactor = (1.15 - tension);
    var landing = aim + _windVec * windFactor;
    if (tension < 0.2) {
      // Too little draw: the arrow drops short of the board.
      landing += Offset(0, (0.2 - tension) * 720);
    }

    final release = _targetPos;
    setState(() {
      _dragging = false;
      _flying = true;
      _flightT = 0;
      _flightDur = (0.6 - tension * 0.28).clamp(0.3, 0.6);
      _flightFrom = Offset(_bowX, _bowY);
      _flightTo = release + landing;
      _flightCtrl = Offset(
        (_flightFrom.dx + _flightTo.dx) / 2 + _windVec.dx * windFactor,
        (_flightFrom.dy + _flightTo.dy) / 2 - 40,
      );
      _pendingLanding = landing;
    });
  }

  void _resolveShot() {
    final landing = _pendingLanding;
    final points = _pointsFor(landing);
    _hits.add(_Hit(landing.dx, landing.dy, points, _colorFor(points)));
    _matchScore += points;
    if (points == 10) {
      _bullseyes += 1;
      _bullStreak += 1;
      _banner = 'Bullseye! +10';
      _bannerT = 1.1;
    } else {
      _bullStreak = 0;
      if (points == 8) {
        _banner = 'Great! +8';
        _bannerT = 1.0;
      } else if (points == 6) {
        _banner = 'Good! +6';
        _bannerT = 1.0;
      } else if (points > 0) {
        _banner = '+$points';
        _bannerT = 0.9;
      } else {
        _banner = 'Miss';
        _bannerT = 1.0;
      }
    }

    _arrowsLeft -= 1;
    if (_bullStreak >= 3) {
      _bullStreak = 0;
      _arrowsLeft += 1;
      _banner = 'Bullseye streak! +1 arrow';
      _bannerT = 1.4;
    }

    _shotIndex += 1;
    if (_matchScore > _best) _best = _matchScore;
    unawaited(_persist());
    _rollWind();

    if (_arrowsLeft <= 0) {
      _matchOver = true;
      unawaited(_showSummary());
    }
  }

  int _pointsFor(Offset offset) {
    final band = offset.distance / _targetR;
    if (band > 1.0) return 0;
    if (band <= 0.2) return 10;
    if (band <= 0.4) return 8;
    if (band <= 0.6) return 6;
    if (band <= 0.8) return 4;
    return 2;
  }

  Color _colorFor(int points) {
    switch (points) {
      case 10:
        return _gold;
      case 8:
        return _red;
      case 6:
        return _blue;
      case 4:
        return _ink;
      case 2:
        return _paper;
      default:
        return const Color(0xFF78909C);
    }
  }

  Future<void> _showSummary() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 420));
    if (!mounted) return;

    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Round complete'),
        content: Text(
          'Score: $_matchScore\nBullseyes: $_bullseyes\nBest: $_best',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('New round'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _dialogOpen = false;
    if (again == true) _newMatch();
  }

  void _newMatch() {
    setState(() {
      _shotIndex = 0;
      _arrowsLeft = _maxArrows;
      _matchScore = 0;
      _bullStreak = 0;
      _bullseyes = 0;
      _hits.clear();
      _dragging = false;
      _flying = false;
      _matchOver = false;
      _dialogOpen = false;
      _banner = '';
      _bannerT = 0;
      _targetBaseX = _viewW / 2;
      _targetBaseY = _viewH * 0.26;
      _rollWind();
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
            'Archery Bullseye',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'New round',
              onPressed: _newMatch,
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
                      onPanStart: (d) {
                        if (_matchOver || _flying || _arrowsLeft <= 0) return;
                        setState(() {
                          _dragging = true;
                          _dragStart = d.localPosition;
                          _dragCur = d.localPosition;
                        });
                      },
                      onPanUpdate: (d) {
                        if (!_dragging) return;
                        setState(() => _dragCur = d.localPosition);
                      },
                      onPanEnd: (_) {
                        if (!_dragging) return;
                        _shoot();
                      },
                      child: CustomPaint(
                        size: size,
                        painter: _ArcheryFieldPainter(
                          time: _time,
                          bowX: _bowX,
                          bowY: _bowY,
                          targetPos: _targetPos,
                          targetR: _targetR,
                          hits: _hits,
                          flying: _flying,
                          flightFrom: _flightFrom,
                          flightTo: _flightTo,
                          flightCtrl: _flightCtrl,
                          flightE: _flightDur > 0 ? _flightT / _flightDur : 0,
                          dragging: _dragging,
                          aimOffset: _dragging ? _computeAim() : Offset.zero,
                          pullDir: _dragging
                              ? (_dragCur - _dragStart)
                              : Offset.zero,
                          tension: _tension,
                          windAngle: _windAngle,
                          windSpeed: _windSpeed,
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
                  _matchOver
                      ? 'Round over - tap New round to play again'
                      : 'Pull the string back and release to shoot',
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
            label: 'ARROWS',
            value: '$_arrowsLeft',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'SCORE',
            value: '$_matchScore',
            color: const Color(0xFFFFD54F),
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

class _ArcheryFieldPainter extends CustomPainter {
  _ArcheryFieldPainter({
    required this.time,
    required this.bowX,
    required this.bowY,
    required this.targetPos,
    required this.targetR,
    required this.hits,
    required this.flying,
    required this.flightFrom,
    required this.flightTo,
    required this.flightCtrl,
    required this.flightE,
    required this.dragging,
    required this.aimOffset,
    required this.pullDir,
    required this.tension,
    required this.windAngle,
    required this.windSpeed,
    required this.banner,
    required this.bannerT,
  });

  final double time;
  final double bowX;
  final double bowY;
  final Offset targetPos;
  final double targetR;
  final List<_Hit> hits;
  final bool flying;
  final Offset flightFrom;
  final Offset flightTo;
  final Offset flightCtrl;
  final double flightE;
  final bool dragging;
  final Offset aimOffset;
  final Offset pullDir;
  final double tension;
  final double windAngle;
  final double windSpeed;
  final String banner;
  final double bannerT;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);
    _drawTarget(canvas, targetPos, targetR);
    _drawHits(canvas);
    if (dragging) _drawReticle(canvas, targetPos + aimOffset);
    _drawBow(canvas);
    if (flying) _drawFlyingArrow(canvas);
    _drawWindPill(canvas, size);
    if (dragging) _drawTension(canvas, size);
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
          colors: <Color>[Color(0xFF121a26), Color(0xFF0B0E15)],
        ).createShader(rect),
    );

    // A soft lawn and a couple of range distance markers.
    final groundTop = bowY + 8;
    canvas.drawRect(
      Rect.fromLTRB(0, groundTop, size.width, size.height),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFF16241C), Color(0xFF0D1712)],
        ).createShader(Rect.fromLTRB(0, groundTop, size.width, size.height)),
    );

    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.05)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = groundTop + i * 16.0;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
  }

  void _drawTarget(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c + const Offset(0, 6),
      r * 1.02,
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );

    canvas.drawCircle(c, r, Paint()..color = _paper);
    canvas.drawCircle(c, r * 0.8, Paint()..color = _ink);
    canvas.drawCircle(c, r * 0.6, Paint()..color = _blue);
    canvas.drawCircle(c, r * 0.4, Paint()..color = _red);
    canvas.drawCircle(c, r * 0.2, Paint()..color = _gold);

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Colors.black.withValues(alpha: 0.32);
    for (final f in <double>[0.2, 0.4, 0.6, 0.8, 1.0]) {
      canvas.drawCircle(c, r * f, ring);
    }

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = _wood;
    canvas.drawCircle(c, r, rim);
  }

  void _drawHits(Canvas canvas) {
    for (final hit in hits) {
      final at = targetPos + Offset(hit.dx, hit.dy);
      canvas.drawCircle(
        at,
        5.4,
        Paint()..color = Colors.black.withValues(alpha: 0.4),
      );
      canvas.drawCircle(at, 4.2, Paint()..color = hit.color);
      canvas.drawCircle(
        at,
        4.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.black.withValues(alpha: 0.5),
      );
    }
  }

  void _drawReticle(Canvas canvas, Offset at) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = _gold.withValues(alpha: 0.9);
    canvas.drawCircle(at, 15, paint);
    canvas.drawLine(at + const Offset(-22, 0), at + const Offset(-8, 0), paint);
    canvas.drawLine(at + const Offset(8, 0), at + const Offset(22, 0), paint);
    canvas.drawLine(at + const Offset(0, -22), at + const Offset(0, -8), paint);
    canvas.drawLine(at + const Offset(0, 8), at + const Offset(0, 22), paint);
    canvas.drawCircle(at, 2.2, Paint()..color = _gold);
  }

  void _drawBow(Canvas canvas) {
    final center = Offset(bowX, bowY);
    final limb = 34.0;
    final leftTip = center + Offset(-limb, -6);
    final rightTip = center + Offset(limb, -6);

    final bowPath = Path()
      ..moveTo(leftTip.dx, leftTip.dy)
      ..quadraticBezierTo(center.dx, center.dy + limb, rightTip.dx, rightTip.dy);
    canvas.drawPath(
      bowPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = _wood,
    );

    // String nock: pulled toward the pointer while aiming, resting otherwise.
    Offset nock = center + const Offset(0, -6);
    var aimDir = const Offset(0, -1);
    if (dragging && pullDir.distance > 1) {
      final dir = pullDir / pullDir.distance;
      final back = (pullDir.distance / _ArcheryScreenState._maxPull).clamp(0.0, 1.0);
      nock = center + const Offset(0, -6) + dir * (back * 26);
      aimDir = -dir;
    }

    final stringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..strokeWidth = 1.4;
    canvas.drawLine(leftTip, nock, stringPaint);
    canvas.drawLine(rightTip, nock, stringPaint);

    // Nocked arrow, pointing where it will fly.
    _drawArrow(canvas, nock + aimDir * 22, math.atan2(aimDir.dy, aimDir.dx), 1);
  }

  void _drawFlyingArrow(Canvas canvas) {
    final e = flightE.clamp(0.0, 1.0);
    final inv = 1 - e;
    final pos = flightFrom * (inv * inv) + flightCtrl * (2 * inv * e) + flightTo * (e * e);
    final tangent = (flightCtrl - flightFrom) * (2 * inv) + (flightTo - flightCtrl) * (2 * e);
    final angle = tangent.distance > 0.01
        ? math.atan2(tangent.dy, tangent.dx)
        : -math.pi / 2;

    // Fading trail.
    final trail = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i <= 5; i++) {
      final te = (e - i * 0.05).clamp(0.0, 1.0);
      final tinv = 1 - te;
      final tp = flightFrom * (tinv * tinv) +
          flightCtrl * (2 * tinv * te) +
          flightTo * (te * te);
      trail.color = Colors.white.withValues(alpha: 0.28 * (1 - i / 6));
      canvas.drawLine(tp, pos, trail);
    }

    _drawArrow(canvas, pos, angle, 1);
  }

  void _drawArrow(Canvas canvas, Offset pos, double angle, double scale) {
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(angle);
    final len = 48 * scale;

    canvas.drawLine(
      Offset(-len * 0.5, 0),
      Offset(len * 0.5, 0),
      Paint()
        ..color = _shaft
        ..strokeWidth = 2.4 * scale
        ..strokeCap = StrokeCap.round,
    );

    final head = Path()
      ..moveTo(len * 0.5, 0)
      ..lineTo(len * 0.5 - 9 * scale, -4.5 * scale)
      ..lineTo(len * 0.5 - 9 * scale, 4.5 * scale)
      ..close();
    canvas.drawPath(head, Paint()..color = const Color(0xFFB0BEC5));

    final fl = Path()
      ..moveTo(-len * 0.42, 0)
      ..lineTo(-len * 0.5, -6 * scale)
      ..lineTo(-len * 0.32, 0)
      ..lineTo(-len * 0.5, 6 * scale)
      ..close();
    canvas.drawPath(fl, Paint()..color = _fletch);

    canvas.restore();
  }

  void _drawWindPill(Canvas canvas, Size size) {
    const w = 168.0;
    const h = 34.0;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, 22),
      width: w,
      height: h,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(h / 2)),
      Paint()..color = _panelBg.withValues(alpha: 0.94),
    );

    final arrowCenter = Offset(rect.left + 24, rect.center.dy);
    canvas.save();
    canvas.translate(arrowCenter.dx, arrowCenter.dy);
    canvas.rotate(windAngle);
    final ap = Paint()
      ..color = _gold
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(-11, 0), const Offset(8, 0), ap);
    final tip = Path()
      ..moveTo(12, 0)
      ..lineTo(4, -5)
      ..lineTo(4, 5)
      ..close();
    canvas.drawPath(tip, Paint()..color = _gold);
    canvas.restore();

    final tp = TextPainter(
      text: TextSpan(
        text: 'WIND  ${windSpeed.round()} km/h',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(rect.left + 46, rect.center.dy - tp.height / 2));
  }

  void _drawTension(Canvas canvas, Size size) {
    final x = size.width - 26;
    final top = size.height * 0.32;
    const hh = 150.0;
    const ww = 12.0;
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, top, ww, hh),
      const Radius.circular(ww / 2),
    );
    canvas.drawRRect(track, Paint()..color = _panelBg);

    final filled = hh * tension;
    if (filled > 0) {
      final color = tension < 0.35
          ? const Color(0xFF4CAF50)
          : tension < 0.7
              ? const Color(0xFFFFC107)
              : const Color(0xFFE53935);
      final fill = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, top + (hh - filled), ww, filled),
        const Radius.circular(ww / 2),
      );
      canvas.drawRRect(fill, Paint()..color = color);
    }

    final tp = TextPainter(
      text: const TextSpan(
        text: 'POWER',
        style: TextStyle(
          color: Colors.white70,
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(x + ww / 2, top - 12);
    canvas.rotate(-math.pi / 2);
    tp.paint(canvas, Offset(-tp.width / 2, 0));
    canvas.restore();
  }

  void _drawBanner(Canvas canvas, Size size) {
    final alpha = bannerT.clamp(0.0, 1.0);
    final color = banner.startsWith('Bullseye')
        ? _gold
        : banner.startsWith('Miss')
            ? const Color(0xFFEF9A9A)
            : Colors.white;
    final tp = TextPainter(
      text: TextSpan(
        text: banner,
        style: TextStyle(
          color: color.withValues(alpha: alpha),
          fontSize: 26,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((size.width - tp.width) / 2, size.height * 0.5));
  }

  @override
  bool shouldRepaint(covariant _ArcheryFieldPainter oldDelegate) => true;
}
