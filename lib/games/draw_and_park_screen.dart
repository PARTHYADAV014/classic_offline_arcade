import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0C1116);
const Color _panelBg = Color(0xFF161E27);
const Color _groundColor = Color(0xFF27313C);
const Color _groundLine = Color(0x1AFFFFFF);
const Color _wallColor = Color(0xFF55606D);
const Color _wallTop = Color(0xFF798594);

/// Palette shared by cars and their matching parking spots.
const List<Color> _dpColors = <Color>[
  Color(0xFFE53935),
  Color(0xFF1E88E5),
  Color(0xFF43A047),
  Color(0xFFFDD835),
];

const double _worldW = 360;
const double _worldH = 520;

const double _carLenHalf = 15;
const double _carWidHalf = 8;
const double _spotLenHalf = 19;
const double _spotWidHalf = 11;

/// A colour-coded car with a start pose.
class _DpCar {
  _DpCar(this.x, this.y, this.ang, this.color);

  final double x;
  final double y;
  final double ang;
  final int color;
}

/// A colour-coded parking spot.
class _DpSpot {
  _DpSpot(this.x, this.y, this.ang, this.color);

  final double x;
  final double y;
  final double ang;
  final int color;
}

/// A handcrafted Draw & Park level.
class _DpLevel {
  _DpLevel({required this.cars, required this.spots, required this.walls});

  final List<_DpCar> cars;
  final List<_DpSpot> spots;
  final List<Rect> walls;

  int get carCount => cars.length;
}

/// Result of sampling a drawn path.
class _PathSample {
  _PathSample(this.pos, this.ang);

  final Offset pos;
  final double ang;
}

/// Offline Draw & Park: sketch a smooth path from each coloured car to its
/// matching spot, then send the whole lot driving at once without collisions.
///
/// [DrawAndParkScreen.isAlibiMode] opens on a mid level so a quick-switch
/// launch looks like a session already in progress.
class DrawAndParkScreen extends StatefulWidget {
  const DrawAndParkScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<DrawAndParkScreen> createState() => _DrawAndParkScreenState();
}

class _DrawAndParkScreenState extends State<DrawAndParkScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<DrawAndParkScreen>,
        SingleTickerProviderStateMixin {
  static const int _levelCount = 20;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  final List<_DpLevel> _levels = _buildLevels();
  int _unlocked = 1;
  int _level = 1;
  bool _playing = false;

  final List<List<Offset>> _paths = <List<Offset>>[];
  int _activeCar = -1;

  bool _driving = false;
  final List<double> _progress = <double>[];
  final List<bool> _arrived = <bool>[];

  double _bonkT = 0;
  String _hint = '';
  bool _cleared = false;
  bool _dialogOpen = false;

  double _scale = 1;
  double _ox = 0;
  double _oy = 0;
  double _viewW = 0;

  double get _speed => 92;

  _DpLevel get _cur => _levels[_level - 1];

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
    final lvl = await AppStorage.readDrawParkLevel();
    if (!mounted) return;
    _unlocked = lvl.clamp(1, _levelCount);
    if (widget.isAlibiMode) {
      _level = (2 + _rng.nextInt(4)).clamp(1, _levelCount);
      if (_unlocked < _level) _unlocked = _level;
      _playing = true;
      _startLevel();
    } else {
      _startLevel();
    }
  }

  void _startLevel() {
    final level = _cur;
    _paths
      ..clear()
      ..addAll(List<List<Offset>>.generate(level.carCount, (_) => <Offset>[]));
    _progress
      ..clear()
      ..addAll(List<double>.filled(level.carCount, 0));
    _arrived
      ..clear()
      ..addAll(List<bool>.filled(level.carCount, false));
    _driving = false;
    _activeCar = -1;
    _bonkT = 0;
    _cleared = false;
    _hint = level.carCount == 2
        ? 'Drag each car to its matching spot.'
        : 'Draw a path for all ${level.carCount} cars.';
  }

  void _selectLevel(int level) {
    setState(() {
      _level = level;
      _playing = true;
      _startLevel();
    });
  }

  void _backToSelect() {
    setState(() {
      _playing = false;
      _dialogOpen = false;
    });
  }

  bool get _allPathsDrawn {
    for (final p in _paths) {
      if (p.length < 2) return false;
    }
    return _paths.isNotEmpty;
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    if (!_playing || _cleared || _dialogOpen) return;
    final step = raw.clamp(0.0, 0.05);
    if (_bonkT > 0 || _driving) {
      setState(() {
        if (_bonkT > 0) {
          _bonkT -= step;
          if (_bonkT < 0) _bonkT = 0;
        }
        if (_driving) _updateDrive(step);
      });
    }
  }

  void _updateDrive(double step) {
    final level = _cur;
    for (var i = 0; i < level.carCount; i++) {
      if (_arrived[i]) continue;
      final path = _paths[i];
      var len = 0.0;
      for (var k = 0; k < path.length - 1; k++) {
        len += (path[k + 1] - path[k]).distance;
      }
      _progress[i] += len <= 0 ? 1 : (_speed * step) / len;
      if (_progress[i] >= 1) {
        _progress[i] = 1;
        _arrived[i] = true;
      }
    }

    _checkDriveCollisions();

    if (_arrived.every((a) => a)) {
      _settle();
    }
  }

  void _checkDriveCollisions() {
    final level = _cur;
    final boxes = <List<Offset>>[];
    for (var i = 0; i < level.carCount; i++) {
      final s = _samplePath(_paths[i], _progress[i]);
      boxes.add(_obbCorners(s.pos.dx, s.pos.dy, _carLenHalf, _carWidHalf, s.ang));
    }
    for (var i = 0; i < level.carCount; i++) {
      for (final w in level.walls) {
        if (_polyOverlap(boxes[i], _rectCorners(w))) {
          _bonk('Clipped a barrier — redraw the path.');
          return;
        }
      }
    }
    for (var i = 0; i < level.carCount; i++) {
      for (var j = i + 1; j < level.carCount; j++) {
        if (_polyOverlap(boxes[i], boxes[j])) {
          _bonk('Cars collided — redraw and try again.');
          return;
        }
      }
    }
  }

  void _bonk(String message) {
    _bonkT = 0.5;
    _hint = message;
    _driving = false;
    for (var i = 0; i < _progress.length; i++) {
      _progress[i] = 0;
      _arrived[i] = false;
    }
  }

  void _settle() {
    final level = _cur;
    for (var i = 0; i < level.carCount; i++) {
      final s = _samplePath(_paths[i], 1);
      final spot = _spotForColor(level, level.cars[i].color);
      final ad = _angDiff(s.ang, spot.ang).abs();
      final aligned = ad < 0.35 || (math.pi - ad).abs() < 0.35;
      final dx = s.pos.dx - spot.x;
      final dy = s.pos.dy - spot.y;
      final ca = math.cos(-spot.ang);
      final sa = math.sin(-spot.ang);
      final lx = ca * dx - sa * dy;
      final ly = sa * dx + ca * dy;
      final parked = lx.abs() <= _spotLenHalf && ly.abs() <= _spotWidHalf;
      if (!parked || !aligned) {
        _bonk('Every car must finish inside its matching spot.');
        return;
      }
    }
    _cleared = true;
    if (_level < _levelCount && _unlocked < _level + 1) {
      _unlocked = _level + 1;
    }
    unawaited(AppStorage.saveDrawParkLevel(_unlocked));
    unawaited(_showCleared());
  }

  _DpSpot _spotForColor(_DpLevel level, int color) =>
      level.spots.firstWhere((s) => s.color == color);

  Future<void> _showCleared() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;
    final hasNext = _level < _levelCount;
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasNext ? 'Level $_level parked!' : 'Every lot parked!'),
        content: Text(
          hasNext
              ? 'Nice driving. Ready for the next lot?'
              : 'You cleared all $_levelCount levels. Well done!',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('levels'),
            child: const Text('Levels'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('retry'),
            child: const Text('Redraw'),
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
      setState(_startLevel);
    } else {
      _backToSelect();
    }
  }

  // ------------------------------------------------------------- geometry

  void _syncGeometry(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _viewW = size.width;
    _scale = math.min(size.width / _worldW, size.height / _worldH) * 0.96;
    _ox = (size.width - _worldW * _scale) / 2;
    _oy = (size.height - _worldH * _scale) / 2;
  }

  Offset _toWorld(Offset screen) => Offset(
        (screen.dx - _ox) / _scale,
        (screen.dy - _oy) / _scale,
      );

  _PathSample _samplePath(List<Offset> pts, double frac) {
    if (pts.isEmpty) return _PathSample(Offset.zero, 0);
    if (pts.length == 1) return _PathSample(pts.first, 0);
    final segs = <double>[];
    var total = 0.0;
    for (var i = 0; i < pts.length - 1; i++) {
      final d = (pts[i + 1] - pts[i]).distance;
      segs.add(d);
      total += d;
    }
    if (total < 1e-6) {
      return _PathSample(pts.first, _segAng(pts, 0));
    }
    final target = frac.clamp(0.0, 1.0) * total;
    var acc = 0.0;
    for (var i = 0; i < segs.length; i++) {
      if (acc + segs[i] >= target || i == segs.length - 1) {
        final t = segs[i] < 1e-6 ? 0.0 : (target - acc) / segs[i];
        final p = Offset.lerp(pts[i], pts[i + 1], t.clamp(0.0, 1.0))!;
        final d = pts[i + 1] - pts[i];
        return _PathSample(p, math.atan2(d.dy, d.dx));
      }
      acc += segs[i];
    }
    return _PathSample(pts.last, _segAng(pts, segs.length - 1));
  }

  double _segAng(List<Offset> pts, int i) {
    if (pts.length < 2) return 0;
    final a = math.min(i, pts.length - 2);
    final d = pts[a + 1] - pts[a];
    return math.atan2(d.dy, d.dx);
  }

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

  // ---------------------------------------------------------- interaction

  void _onPanStart(Offset local) {
    if (_driving) return;
    final world = _toWorld(local);
    var best = -1;
    var bestDist = 34.0;
    final level = _cur;
    for (var i = 0; i < level.carCount; i++) {
      final c = level.cars[i];
      final d = (Offset(c.x, c.y) - world).distance;
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    setState(() {
      _activeCar = best;
      if (best >= 0) {
        _paths[best] = <Offset>[Offset(level.cars[best].x, level.cars[best].y)];
        _hint = 'Drag to the matching spot.';
      }
    });
  }

  void _onPanUpdate(Offset local) {
    if (_driving || _activeCar < 0) return;
    final world = _toWorld(local);
    final path = _paths[_activeCar];
    if (path.isEmpty) {
      path.add(world);
    } else if ((world - path.last).distance > 6) {
      path.add(world);
    }
    setState(() {});
  }

  void _onPanEnd() {
    setState(() => _activeCar = -1);
  }

  void _go() {
    if (_driving || _cleared) return;
    if (!_allPathsDrawn) {
      setState(() => _hint = 'Give every car a path first.');
      return;
    }
    setState(() {
      _driving = true;
      _hint = 'Cars rolling...';
      for (var i = 0; i < _progress.length; i++) {
        _progress[i] = 0;
        _arrived[i] = false;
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
            'Draw & Park',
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
            'Pick a lot  •  $_unlocked of $_levelCount cleared',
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
              crossAxisCount: 4,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1,
            ),
            itemCount: _levelCount,
            itemBuilder: (context, i) {
              final level = i + 1;
              final locked = level > _unlocked;
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: locked ? null : () => _selectLevel(level),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: locked ? _panelBg : _groundColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: locked
                            ? Colors.white12
                            : _dpColors[0].withValues(alpha: 0.5),
                        width: 1.4,
                      ),
                    ),
                    child: Center(
                      child: locked
                          ? const Icon(Icons.lock_rounded,
                              color: Colors.white38, size: 22)
                          : Text(
                              '$level',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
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
              _syncGeometry(Size(constraints.maxWidth, constraints.maxHeight));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) => _onPanStart(d.localPosition),
                onPanUpdate: (d) => _onPanUpdate(d.localPosition),
                onPanEnd: (_) => _onPanEnd(),
                onPanCancel: _onPanEnd,
                child: CustomPaint(
                  size: Size(constraints.maxWidth, constraints.maxHeight),
                  painter: _DpPainter(state: this),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _hint,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: (_driving || _cleared) ? null : _go,
                style: FilledButton.styleFrom(
                  backgroundColor: _dpColors[2],
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Go'),
              ),
            ],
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
            label: 'CARS',
            value: '${_cur.carCount}',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BEST',
            value: '$_unlocked',
            color: const Color(0xFFFFD54F),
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

/// Renders the lot, the drawn paths, every car and the target spots.
class _DpPainter extends CustomPainter {
  _DpPainter({required this.state});

  final _DrawAndParkScreenState state;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _pageBg);
    canvas.save();
    canvas.translate(state._ox, state._oy);
    canvas.scale(state._scale);

    canvas.drawRect(
      Rect.fromLTWH(0, 0, _worldW, _worldH),
      Paint()..color = _groundColor,
    );
    _grid(canvas);

    final level = state._cur;
    for (final w in level.walls) {
      _wall(canvas, w);
    }
    for (final spot in level.spots) {
      _spot(canvas, spot);
    }
    _paths(canvas, level);
    _cars(canvas, level);
    canvas.restore();

    if (state._bonkT > 0) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..color = const Color(0xFFFF5252)
              .withValues(alpha: (state._bonkT / 0.5) * 0.32),
      );
    }
  }

  void _grid(Canvas canvas) {
    final paint = Paint()
      ..color = _groundLine
      ..strokeWidth = 1.5;
    for (var x = 40.0; x < _worldW; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, _worldH), paint);
    }
    for (var y = 40.0; y < _worldH; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(_worldW, y), paint);
    }
  }

  void _wall(Canvas canvas, Rect w) {
    final rrect = RRect.fromRectAndRadius(w, const Radius.circular(6));
    canvas.drawRRect(
      rrect.shift(const Offset(0, 3)),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );
    canvas.drawRRect(rrect, Paint()..color = _wallColor);
    canvas.drawRRect(
      rrect.deflate(4),
      Paint()..color = _wallTop.withValues(alpha: 0.45),
    );
  }

  void _spot(Canvas canvas, _DpSpot spot) {
    final color = _dpColors[spot.color % _dpColors.length];
    canvas.save();
    canvas.translate(spot.x, spot.y);
    canvas.rotate(spot.ang);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: _spotLenHalf * 2,
      height: _spotWidHalf * 2,
    );
    canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.28));
    canvas.drawRect(
      rect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawCircle(
      Offset.zero,
      4,
      Paint()..color = color.withValues(alpha: 0.9),
    );
    canvas.restore();
  }

  void _paths(Canvas canvas, _DpLevel level) {
    for (var i = 0; i < level.carCount; i++) {
      final path = state._paths[i];
      if (path.length < 2) continue;
      final color = _dpColors[level.cars[i].color % _dpColors.length];
      final p = Path()..moveTo(path.first.dx, path.first.dy);
      for (var k = 1; k < path.length; k++) {
        p.lineTo(path[k].dx, path[k].dy);
      }
      canvas.drawPath(
        p,
        Paint()
          ..color = color.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  void _cars(Canvas canvas, _DpLevel level) {
    for (var i = 0; i < level.carCount; i++) {
      final color = _dpColors[level.cars[i].color % _dpColors.length];
      final _PathSample s;
      if (state._driving && state._paths[i].length >= 2) {
        s = state._samplePath(state._paths[i], state._progress[i]);
      } else {
        s = _PathSample(
          Offset(level.cars[i].x, level.cars[i].y),
          level.cars[i].ang,
        );
      }
      _car(canvas, s.pos, s.ang, color, i == state._activeCar);
    }
  }

  void _car(Canvas canvas, Offset pos, double ang, Color color, bool active) {
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(ang);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: const Offset(1.5, 2.5),
          width: _carLenHalf * 2,
          height: _carWidHalf * 2,
        ),
        Radius.circular(_carWidHalf * 0.5),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.3),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: _carLenHalf * 2,
          height: _carWidHalf * 2,
        ),
        Radius.circular(_carWidHalf * 0.5),
      ),
      Paint()..color = color,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(_carLenHalf * 0.1, 0),
          width: _carLenHalf * 0.9,
          height: _carWidHalf * 1.1,
        ),
        Radius.circular(_carWidHalf * 0.35),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.7),
    );
    if (active) {
      canvas.drawCircle(
        Offset.zero,
        _carLenHalf + 4,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DpPainter oldDelegate) => true;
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

List<Offset> _rectCorners(Rect r) => <Offset>[
      Offset(r.left, r.top),
      Offset(r.right, r.top),
      Offset(r.right, r.bottom),
      Offset(r.left, r.bottom),
    ];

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

// -------------------------------------------------------------- level data

const double _right = 0;
const double _down = math.pi / 2;

/// Builds a left-to-right level: cars on the left edge, matching spots on the
/// right edge in the same order so lanes never force a head-on crossing.
_DpLevel _lanesH(List<double> ys, List<Rect> walls) {
  return _DpLevel(
    cars: <_DpCar>[
      for (var i = 0; i < ys.length; i++) _DpCar(60, ys[i], _right, i),
    ],
    spots: <_DpSpot>[
      for (var i = 0; i < ys.length; i++) _DpSpot(300, ys[i], _right, i),
    ],
    walls: walls,
  );
}

/// Builds a top-to-bottom level with matching spots directly below.
_DpLevel _lanesV(List<double> xs, List<Rect> walls) {
  return _DpLevel(
    cars: <_DpCar>[
      for (var i = 0; i < xs.length; i++) _DpCar(xs[i], 70, _down, i),
    ],
    spots: <_DpSpot>[
      for (var i = 0; i < xs.length; i++) _DpSpot(xs[i], 450, _down, i),
    ],
    walls: walls,
  );
}

/// Twenty handcrafted path-drawing lots of increasing difficulty.
List<_DpLevel> _buildLevels() {
  return <_DpLevel>[
    _lanesH(<double>[140, 380], const <Rect>[]),
    _lanesH(<double>[140, 380], <Rect>[Rect.fromLTWH(160, 220, 40, 60)]),
    _lanesH(<double>[120, 400], <Rect>[
      Rect.fromLTWH(120, 245, 40, 55),
      Rect.fromLTWH(200, 120, 40, 60),
    ]),
    _lanesH(<double>[110, 260, 410], const <Rect>[]),
    _lanesH(<double>[110, 260, 410], <Rect>[
      Rect.fromLTWH(150, 190, 60, 45),
      Rect.fromLTWH(150, 310, 60, 45),
    ]),
    _lanesV(<double>[110, 180, 250], <Rect>[
      Rect.fromLTWH(140, 220, 30, 60),
      Rect.fromLTWH(190, 300, 30, 60),
    ]),
    _lanesH(<double>[100, 260, 420], <Rect>[
      Rect.fromLTWH(150, 165, 50, 40),
      Rect.fromLTWH(150, 320, 50, 40),
    ]),
    _lanesV(<double>[100, 180, 260], <Rect>[
      Rect.fromLTWH(130, 230, 30, 55),
      Rect.fromLTWH(220, 290, 30, 55),
      Rect.fromLTWH(300, 200, 30, 55),
    ]),
    _lanesH(<double>[120, 260, 400], <Rect>[
      Rect.fromLTWH(160, 195, 40, 45),
      Rect.fromLTWH(160, 290, 40, 45),
    ]),
    _lanesH(<double>[90, 260, 430], <Rect>[
      Rect.fromLTWH(150, 150, 40, 70),
      Rect.fromLTWH(150, 300, 40, 70),
    ]),
    _lanesH(<double>[90, 195, 300, 420], const <Rect>[]),
    _lanesV(<double>[70, 150, 230, 310], const <Rect>[]),
    _lanesH(<double>[90, 195, 300, 420], <Rect>[
      Rect.fromLTWH(150, 140, 44, 40),
      Rect.fromLTWH(150, 250, 44, 40),
      Rect.fromLTWH(150, 360, 44, 40),
    ]),
    _lanesV(<double>[70, 150, 230, 310], <Rect>[
      Rect.fromLTWH(110, 160, 30, 50),
      Rect.fromLTWH(190, 160, 30, 50),
      Rect.fromLTWH(270, 160, 30, 50),
    ]),
    _lanesH(<double>[80, 190, 320, 440], <Rect>[
      Rect.fromLTWH(150, 140, 40, 40),
      Rect.fromLTWH(150, 250, 40, 40),
      Rect.fromLTWH(150, 380, 40, 40),
    ]),
    _lanesV(<double>[70, 150, 230, 310], <Rect>[
      Rect.fromLTWH(110, 240, 30, 50),
      Rect.fromLTWH(190, 240, 30, 50),
      Rect.fromLTWH(270, 240, 30, 50),
      Rect.fromLTWH(150, 350, 60, 40),
    ]),
    _lanesH(<double>[85, 200, 315, 430], <Rect>[
      Rect.fromLTWH(140, 150, 46, 40),
      Rect.fromLTWH(200, 150, 46, 40),
      Rect.fromLTWH(150, 275, 40, 40),
      Rect.fromLTWH(150, 390, 60, 40),
    ]),
    _lanesV(<double>[70, 150, 230, 310], <Rect>[
      Rect.fromLTWH(105, 150, 34, 44),
      Rect.fromLTWH(185, 210, 34, 44),
      Rect.fromLTWH(265, 150, 34, 44),
      Rect.fromLTWH(130, 330, 60, 44),
    ]),
    _lanesH(<double>[90, 195, 300, 415], <Rect>[
      Rect.fromLTWH(140, 145, 40, 44),
      Rect.fromLTWH(200, 230, 40, 44),
      Rect.fromLTWH(140, 330, 40, 44),
      Rect.fromLTWH(210, 380, 40, 44),
    ]),
    _lanesH(<double>[90, 195, 300, 415], <Rect>[
      Rect.fromLTWH(130, 140, 44, 46),
      Rect.fromLTWH(196, 140, 44, 46),
      Rect.fromLTWH(130, 250, 44, 46),
      Rect.fromLTWH(196, 250, 44, 46),
      Rect.fromLTWH(163, 360, 44, 46),
    ]),
  ];
}
