import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0B1020);
const Color _panelBg = Color(0xFF151B2A);
const Color _dangerColor = Color(0xFFFF5252);

/// The six bright glossy bubble colours.
const List<Color> _palette = <Color>[
  Color(0xFFFF5252),
  Color(0xFF448AFF),
  Color(0xFF4CD97B),
  Color(0xFFFFD54F),
  Color(0xFFB06BFF),
  Color(0xFF4DD0E1),
];

/// A short-lived burst particle left behind by a popped bubble.
class _Pop {
  _Pop(this.pos, this.vel, this.color, this.size);

  Offset pos;
  Offset vel;
  final Color color;
  final double size;
  double life = 1;
}

/// A bubble that lost its ceiling anchor and is falling away.
class _Falling {
  _Falling(this.pos, this.vel, this.color);

  Offset pos;
  Offset vel;
  final Color color;
  double rot = 0;
}

/// Offline Bubble Shooter: aim the cannon, match three or more bubbles and
/// drop the ones left floating.
///
/// [BubbleShooterScreen.isAlibiMode] opens on a believable mid-level board so a
/// quick-switch launch looks like a run already in progress.
class BubbleShooterScreen extends StatefulWidget {
  const BubbleShooterScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<BubbleShooterScreen> createState() => _BubbleShooterScreenState();
}

class _BubbleShooterScreenState extends State<BubbleShooterScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<BubbleShooterScreen>,
        SingleTickerProviderStateMixin {
  static const int _cols = 9;
  static const double _gridTopY = 6;

  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  double _viewW = 0;
  double _viewH = 0;
  double _r = 20;
  double _d = 40;
  double _rowH = 34;
  double _dangerY = 0;
  Offset _cannon = Offset.zero;

  int _maxRows = 12;

  final List<List<int>> _grid = <List<int>>[];
  final List<bool> _evenRow = <bool>[];

  int _level = 1;
  int _score = 0;
  int _bestScore = 0;
  int _bestLevel = 1;
  int _missShots = 0;

  int _currentColor = 1;
  int _nextColor = 2;

  Offset _aimDir = const Offset(0, -1);
  bool _aiming = false;
  List<Offset> _preview = <Offset>[];

  bool _shotActive = false;
  Offset _shotPos = Offset.zero;
  Offset _shotVel = Offset.zero;

  final List<_Pop> _pops = <_Pop>[];
  final List<_Falling> _falling = <_Falling>[];

  String _banner = '';
  double _bannerT = 0;

  bool _gameOver = false;
  bool _dialogOpen = false;

  int get _colorCount => _level >= 3 ? 6 : 5;
  double get _shotSpeed => _r * 46;
  int _colsInRow(int row) => _evenRow[row] ? _cols : _cols - 1;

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
    final best = await AppStorage.readBubbleShooterBest();
    final level = await AppStorage.readBubbleShooterLevel();
    if (!mounted) return;
    _bestScore = best;
    _bestLevel = level < 1 ? 1 : level;
    if (widget.isAlibiMode) {
      _level = 2 + _rng.nextInt(4);
      _score = 90 + _rng.nextInt(520);
      _missShots = 1 + _rng.nextInt(4);
      if (_score > _bestScore) _bestScore = _score;
      if (_level > _bestLevel) _bestLevel = _level;
      await _persist();
    }
    if (mounted) {
      setState(() {
        if (_viewW > 0) _buildGrid();
      });
    }
  }

  Future<void> _persist() async {
    if (_score > _bestScore) _bestScore = _score;
    if (_level > _bestLevel) _bestLevel = _level;
    await AppStorage.saveBubbleShooterBest(_bestScore);
    await AppStorage.saveBubbleShooterLevel(_bestLevel);
  }

  // ------------------------------------------------------------- geometry

  void _syncGeometry(Size size) {
    _viewW = size.width;
    _viewH = size.height;
    _r = size.width / (2 * _cols);
    _d = 2 * _r;
    _rowH = _d * math.sqrt(3) / 2;
    _cannon = Offset(size.width / 2, size.height - 44);
    _dangerY = size.height - 104;
    _maxRows = (((_dangerY - _gridTopY) / _rowH).ceil() + 2).clamp(8, 22);
    if (_grid.isEmpty) _buildGrid();
  }

  Offset _cellCenter(int row, int col) {
    final x = _r + col * _d + (_evenRow[row] ? 0 : _r);
    final y = _gridTopY + _r + row * _rowH;
    return Offset(x, y);
  }

  void _buildGrid() {
    _grid.clear();
    _evenRow.clear();
    final startRows = (4 + (_level - 1)).clamp(4, 8);
    for (var r = 0; r < _maxRows; r++) {
      final even = r.isEven;
      _evenRow.add(even);
      final n = even ? _cols : _cols - 1;
      _grid.add(List<int>.generate(
        n,
        (_) => r < startRows ? 1 + _rng.nextInt(_colorCount) : 0,
      ));
    }
    _rollNextColors();
  }

  int _randomGridColor() {
    final present = <int>{};
    for (final row in _grid) {
      for (final v in row) {
        if (v != 0) present.add(v);
      }
    }
    if (present.isEmpty) return 1 + _rng.nextInt(_colorCount);
    final list = present.toList(growable: false);
    return list[_rng.nextInt(list.length)];
  }

  void _rollNextColors() {
    _currentColor = _randomGridColor();
    _nextColor = _randomGridColor();
  }

  // ---------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_viewW == 0) return;
    final step = raw.clamp(0.0, 0.05);

    setState(() {
      if (!_gameOver) {
        if (_shotActive) _updateShot(step);
      }
      if (_aiming && !_shotActive && !_gameOver) {
        _preview = _computePreview();
      }
      _updateFalling(step);
      _updatePops(step);
      _bannerT = math.max(0, _bannerT - step * 1.2);
    });
  }

  void _updateShot(double step) {
    var remaining = step;
    final maxMove = _r * 0.6;
    while (remaining > 0 && _shotActive) {
      final sub = math.min(remaining, maxMove / _shotSpeed);
      _stepShot(sub);
      remaining -= sub;
    }
  }

  void _stepShot(double dt) {
    _shotPos += _shotVel * dt;

    if (_shotPos.dx - _r < 0) {
      _shotPos = Offset(_r, _shotPos.dy);
      _shotVel = Offset(-_shotVel.dx, _shotVel.dy);
    } else if (_shotPos.dx + _r > _viewW) {
      _shotPos = Offset(_viewW - _r, _shotPos.dy);
      _shotVel = Offset(-_shotVel.dx, _shotVel.dy);
    }

    if (_shotPos.dy - _r <= _gridTopY) {
      _shotPos = Offset(_shotPos.dx, _gridTopY + _r);
      _land();
      return;
    }
    if (_hitsBubble(_shotPos)) {
      _land();
      return;
    }
    if (_shotPos.dy > _viewH) _land();
  }

  bool _hitsBubble(Offset pos) {
    final guess = ((pos.dy - _gridTopY - _r) / _rowH).round();
    for (var r = math.max(0, guess - 1);
        r <= math.min(_maxRows - 1, guess + 1);
        r++) {
      for (var c = 0; c < _colsInRow(r); c++) {
        if (_grid[r][c] == 0) continue;
        if ((_cellCenter(r, c) - pos).distance < _d * 0.9) return true;
      }
    }
    return false;
  }

  List<Offset> _computePreview() {
    final points = <Offset>[];
    var pos = _cannon;
    var dir = _aimDir;
    var bounces = 0;
    const stepLen = 8.0;
    while (points.length < 240) {
      pos += dir * stepLen;
      if (pos.dx - _r < 0) {
        pos = Offset(_r, pos.dy);
        dir = Offset(-dir.dx, dir.dy);
        bounces++;
      } else if (pos.dx + _r > _viewW) {
        pos = Offset(_viewW - _r, pos.dy);
        dir = Offset(-dir.dx, dir.dy);
        bounces++;
      }
      points.add(pos);
      if (bounces > 2) break;
      if (pos.dy - _r <= _gridTopY) break;
      if (_hitsBubble(pos)) break;
    }
    return points;
  }

  // ---------------------------------------------------------------- aiming

  void _updateAim(Offset pointer) {
    final raw = pointer - _cannon;
    if (raw.distance < 1) return;
    var angle = math.atan2(raw.dy, raw.dx);
    const lo = -math.pi + 0.13;
    const hi = -0.13;
    angle = angle.clamp(lo, hi);
    _aimDir = Offset(math.cos(angle), math.sin(angle));
  }

  void _shoot() {
    if (_shotActive || _gameOver) return;
    setState(() {
      _aiming = false;
      _preview = <Offset>[];
      _shotActive = true;
      _shotPos = _cannon;
      _shotVel = _aimDir * _shotSpeed;
    });
  }

  void _swapBubbles() {
    if (_shotActive || _gameOver) return;
    setState(() {
      final tmp = _currentColor;
      _currentColor = _nextColor;
      _nextColor = tmp;
    });
  }

  // ------------------------------------------------------------ resolution

  void _land() {
    _shotActive = false;
    final cell = _nearestEmptyCell(_shotPos);
    if (cell == null) {
      _triggerGameOver();
      return;
    }
    final row = cell.$1;
    final col = cell.$2;
    final color = _currentColor;
    _grid[row][col] = color;

    final cluster = _clusterAt(row, col, color);
    if (cluster.length >= 3) {
      var gained = 0;
      for (final cell in cluster) {
        _pops.add(_Pop(
          _cellCenter(cell.$1, cell.$2),
          Offset((_rng.nextDouble() - 0.5) * 90,
              (_rng.nextDouble() - 0.5) * 90 - 40),
          _palette[_grid[cell.$1][cell.$2] - 1],
          _r * (0.4 + _rng.nextDouble() * 0.5),
        ));
        gained += 10;
      }
      for (final cell in cluster) {
        _grid[cell.$1][cell.$2] = 0;
      }

      final floating = _floatingCells();
      for (final cell in floating) {
        final at = _cellCenter(cell.$1, cell.$2);
        _falling.add(_Falling(
          at,
          Offset((_rng.nextDouble() - 0.5) * 60, -40 - _rng.nextDouble() * 40),
          _palette[_grid[cell.$1][cell.$2] - 1],
        ));
        gained += 20;
      }
      for (final cell in floating) {
        _grid[cell.$1][cell.$2] = 0;
      }

      _score += gained;
      _missShots = 0;
      _banner = '+$gained';
      _bannerT = 0.9;
    } else {
      _missShots += 1;
      if (_missShots >= 5) {
        _missShots = 0;
        _addTopRow();
      }
    }

    _currentColor = _nextColor;
    _nextColor = _randomGridColor();
    _afterTurn();
  }

  (int, int)? _nearestEmptyCell(Offset pos) {
    final guess = ((pos.dy - _gridTopY - _r) / _rowH).round();
    int bestRow = -1;
    int bestCol = -1;
    var bestDist = double.infinity;
    for (var r = math.max(0, guess - 2);
        r <= math.min(_maxRows - 1, guess + 2);
        r++) {
      for (var c = 0; c < _colsInRow(r); c++) {
        if (_grid[r][c] != 0) continue;
        final dist = (_cellCenter(r, c) - pos).distance;
        if (dist < bestDist) {
          bestDist = dist;
          bestRow = r;
          bestCol = c;
        }
      }
    }
    if (bestRow < 0) return null;
    return (bestRow, bestCol);
  }

  List<(int, int)> _neighbors(int row, int col) {
    final result = <(int, int)>[];
    void add(int r, int c) {
      if (r < 0 || r >= _maxRows) return;
      if (c < 0 || c >= _colsInRow(r)) return;
      result.add((r, c));
    }

    add(row, col - 1);
    add(row, col + 1);
    if (_evenRow[row]) {
      add(row - 1, col - 1);
      add(row - 1, col);
      add(row + 1, col - 1);
      add(row + 1, col);
    } else {
      add(row - 1, col);
      add(row - 1, col + 1);
      add(row + 1, col);
      add(row + 1, col + 1);
    }
    return result;
  }

  List<(int, int)> _clusterAt(int row, int col, int color) {
    final seen = <int>{};
    final stack = <(int, int)>[(row, col)];
    final result = <(int, int)>[];
    while (stack.isNotEmpty) {
      final cell = stack.removeLast();
      final key = cell.$1 * 100 + cell.$2;
      if (!seen.add(key)) continue;
      if (_grid[cell.$1][cell.$2] != color) continue;
      result.add(cell);
      for (final n in _neighbors(cell.$1, cell.$2)) {
        if (_grid[n.$1][n.$2] == color) stack.add(n);
      }
    }
    return result;
  }

  List<(int, int)> _floatingCells() {
    final anchored = <int>{};
    final stack = <(int, int)>[];
    for (var c = 0; c < _colsInRow(0); c++) {
      if (_grid[0][c] != 0) stack.add((0, c));
    }
    while (stack.isNotEmpty) {
      final cell = stack.removeLast();
      final key = cell.$1 * 100 + cell.$2;
      if (!anchored.add(key)) continue;
      for (final n in _neighbors(cell.$1, cell.$2)) {
        if (_grid[n.$1][n.$2] != 0) stack.add(n);
      }
    }

    final floating = <(int, int)>[];
    for (var r = 0; r < _maxRows; r++) {
      for (var c = 0; c < _colsInRow(r); c++) {
        if (_grid[r][c] != 0 && !anchored.contains(r * 100 + c)) {
          floating.add((r, c));
        }
      }
    }
    return floating;
  }

  void _addTopRow() {
    if (_grid.last.any((v) => v != 0)) {
      _triggerGameOver();
      return;
    }
    final even = !_evenRow.first;
    final n = even ? _cols : _cols - 1;
    _grid.insert(0, List<int>.generate(n, (_) => 1 + _rng.nextInt(_colorCount)));
    _evenRow.insert(0, even);
    _grid.removeLast();
    _evenRow.removeLast();
    _banner = 'New row!';
    _bannerT = 0.9;
  }

  void _afterTurn() {
    if (_isGridEmpty()) {
      _score += 200;
      if (_score > _bestScore) _bestScore = _score;
      _level += 1;
      if (_level > _bestLevel) _bestLevel = _level;
      _missShots = 0;
      _banner = 'Level cleared! +200';
      _bannerT = 1.6;
      unawaited(_persist());
      _buildGrid();
      return;
    }
    _checkDanger();
  }

  void _checkDanger() {
    if (_gameOver) return;
    for (var r = _grid.length - 1; r >= 0; r--) {
      if (_grid[r].any((v) => v != 0)) {
        final y = _gridTopY + _r + r * _rowH;
        if (y + _r > _dangerY) _triggerGameOver();
        return;
      }
    }
  }

  bool _isGridEmpty() {
    for (final row in _grid) {
      for (final v in row) {
        if (v != 0) return false;
      }
    }
    return true;
  }

  void _updateFalling(double step) {
    for (final f in _falling) {
      f.vel += Offset(0, 900 * (0.5 + _r / 40)) * step;
      f.pos += f.vel * step;
      f.rot += step * 3;
    }
    _falling.removeWhere((f) => f.pos.dy - _r > _viewH);
  }

  void _updatePops(double step) {
    for (final p in _pops) {
      p.pos += p.vel * step;
      p.vel *= 0.94;
      p.life -= step * 2.2;
    }
    _pops.removeWhere((p) => p.life <= 0);
  }

  void _triggerGameOver() {
    if (_gameOver) return;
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
        title: const Text('Bubbles reached the line!'),
        content: Text(
          'Level: $_level\nScore: $_score\nBest: $_bestScore',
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
      _level = 1;
      _score = 0;
      _missShots = 0;
      _gameOver = false;
      _dialogOpen = false;
      _shotActive = false;
      _aiming = false;
      _preview = <Offset>[];
      _pops.clear();
      _falling.clear();
      _banner = '';
      _bannerT = 0;
      _aimDir = const Offset(0, -1);
      if (_viewW > 0) _buildGrid();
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
            'Bubble Shooter',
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
                      onPanStart: (d) {
                        if (_gameOver || _shotActive) return;
                        setState(() {
                          _aiming = true;
                          _updateAim(d.localPosition);
                          _preview = _computePreview();
                        });
                      },
                      onPanUpdate: (d) {
                        if (_gameOver || _shotActive || !_aiming) return;
                        setState(() {
                          _updateAim(d.localPosition);
                          _preview = _computePreview();
                        });
                      },
                      onPanEnd: (_) {
                        if (_gameOver || _shotActive || !_aiming) return;
                        _shoot();
                      },
                      child: CustomPaint(
                        size: size,
                        painter: _BubbleFieldPainter(
                          grid: _grid,
                          evenRow: _evenRow,
                          colsInRow: _colsInRow,
                          cellCenter: _cellCenter,
                          maxRows: _maxRows,
                          radius: _r,
                          dangerY: _dangerY,
                          gridTopY: _gridTopY,
                          cannon: _cannon,
                          aimDir: _aimDir,
                          aiming: _aiming && !_shotActive && !_gameOver,
                          preview: _preview,
                          shotActive: _shotActive,
                          shotPos: _shotPos,
                          currentColor: _palette[_currentColor - 1],
                          nextColor: _palette[_nextColor - 1],
                          pops: _pops,
                          falling: _falling,
                          banner: _banner,
                          bannerT: _bannerT,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Drag to aim, release to shoot',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _swapBubbles,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                      label: const Text('Swap'),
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
        Expanded(
          child: _StatChip(
            label: 'LEVEL',
            value: '$_level',
            color: const Color(0xFF64B5F6),
          ),
        ),
        const SizedBox(width: 8),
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
            label: 'BEST',
            value: '$_bestScore',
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

class _BubbleFieldPainter extends CustomPainter {
  _BubbleFieldPainter({
    required this.grid,
    required this.evenRow,
    required this.colsInRow,
    required this.cellCenter,
    required this.maxRows,
    required this.radius,
    required this.dangerY,
    required this.gridTopY,
    required this.cannon,
    required this.aimDir,
    required this.aiming,
    required this.preview,
    required this.shotActive,
    required this.shotPos,
    required this.currentColor,
    required this.nextColor,
    required this.pops,
    required this.falling,
    required this.banner,
    required this.bannerT,
  });

  final List<List<int>> grid;
  final List<bool> evenRow;
  final int Function(int) colsInRow;
  final Offset Function(int, int) cellCenter;
  final int maxRows;
  final double radius;
  final double dangerY;
  final double gridTopY;
  final Offset cannon;
  final Offset aimDir;
  final bool aiming;
  final List<Offset> preview;
  final bool shotActive;
  final Offset shotPos;
  final Color currentColor;
  final Color nextColor;
  final List<_Pop> pops;
  final List<_Falling> falling;
  final String banner;
  final double bannerT;

  @override
  void paint(Canvas canvas, Size size) {
    _drawBackdrop(canvas, size);
    _drawGrid(canvas);
    _drawDanger(canvas, size);
    for (final f in falling) {
      _drawBubble(canvas, f.pos, radius, f.color);
    }
    if (aiming && preview.isNotEmpty) _drawPreview(canvas);
    if (shotActive) _drawBubble(canvas, shotPos, radius, currentColor);
    _drawCannon(canvas);
    for (final p in pops) {
      _drawPop(canvas, p);
    }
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
          colors: <Color>[Color(0xFF16203A), Color(0xFF0A0F1E)],
        ).createShader(rect),
    );
  }

  void _drawGrid(Canvas canvas) {
    for (var r = 0; r < maxRows; r++) {
      for (var c = 0; c < colsInRow(r); c++) {
        final v = grid[r][c];
        if (v == 0) continue;
        _drawBubble(canvas, cellCenter(r, c), radius, _palette[v - 1]);
      }
    }
  }

  void _drawBubble(Canvas canvas, Offset center, double r, Color color) {
    final rect = Rect.fromCircle(center: center, radius: r);
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 0.95,
          colors: <Color>[
            Color.lerp(color, Colors.white, 0.55)!,
            color,
            Color.lerp(color, Colors.black, 0.28)!,
          ],
          stops: const <double>[0.0, 0.58, 1.0],
        ).createShader(rect),
    );
    canvas.drawCircle(
      center,
      r * 0.98,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, r * 0.09)
        ..color = Colors.black.withValues(alpha: 0.2),
    );
    canvas.drawCircle(
      center + Offset(-r * 0.32, -r * 0.36),
      r * 0.22,
      Paint()..color = Colors.white.withValues(alpha: 0.75),
    );
  }

  void _drawDanger(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _dangerColor.withValues(alpha: 0.65)
      ..strokeWidth = 2;
    const dash = 12.0;
    const gap = 9.0;
    for (var x = 0.0; x < size.width; x += dash + gap) {
      canvas.drawLine(
        Offset(x, dangerY),
        Offset(math.min(x + dash, size.width), dangerY),
        paint,
      );
    }
  }

  void _drawPreview(Canvas canvas) {
    final dot = Paint()..color = Colors.white.withValues(alpha: 0.55);
    for (var i = 0; i < preview.length; i += 3) {
      final fade = 1 - i / (preview.length + 1);
      dot.color = Colors.white.withValues(alpha: 0.2 + 0.5 * fade);
      canvas.drawCircle(preview[i], radius * 0.13, dot);
    }
  }

  void _drawCannon(Canvas canvas) {
    final angle = math.atan2(aimDir.dy, aimDir.dx);
    canvas.drawCircle(
      cannon,
      radius * 1.5,
      Paint()..color = const Color(0xFF2A3350),
    );
    canvas.drawCircle(
      cannon,
      radius * 1.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white.withValues(alpha: 0.35),
    );

    canvas.save();
    canvas.translate(cannon.dx, cannon.dy);
    canvas.rotate(angle);
    final barrel = Rect.fromLTWH(0, -radius * 0.42, radius * 1.9, radius * 0.84);
    canvas.drawRRect(
      RRect.fromRectAndRadius(barrel, Radius.circular(radius * 0.3)),
      Paint()..color = const Color(0xFF3D4A6B),
    );
    canvas.restore();

    // Loaded bubble at the muzzle.
    if (!shotActive) {
      _drawBubble(canvas, cannon + aimDir * (radius * 1.9), radius, currentColor);
    }

    // Next queued bubble to the side.
    _drawBubble(
      canvas,
      cannon + Offset(radius * 3.4, radius * 0.2),
      radius * 0.72,
      nextColor,
    );
  }

  void _drawPop(Canvas canvas, _Pop p) {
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
          fontSize: 26,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((size.width - tp.width) / 2, size.height * 0.46));
  }

  @override
  bool shouldRepaint(covariant _BubbleFieldPainter oldDelegate) => true;
}
