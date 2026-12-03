import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_storage.dart';
import '../utils/board_screen_guard.dart';

const Color _pageBg = Color(0xFF0E1016);
const Color _panelBg = Color(0xFF141A26);
const Color _dangerColor = Color(0xFFE53935);
const Color _pickupColor = Color(0xFF43A047);
const Color _ballColor = Color(0xFFF5F7FA);
const Color _launchColor = Color(0xFF3D5AFE);

const int _cols = 7;
const double _ballRadius = 7.5;
const double _ballSpeed = 640;
const double _spawnGap = 0.05;
const double _recallAfter = 24;

/// One grid cell: either empty, a numbered block, or a "+1 ball" pickup.
class _Cell {
  _Cell({this.hp = 0, this.max = 0, this.pickup = false});

  int hp;
  final int max;
  final bool pickup;

  bool get isEmpty => hp <= 0 && !pickup;
}

/// A live ball with a constant-speed velocity.
class _Ball {
  _Ball(this.pos, this.vel);

  Offset pos;
  Offset vel;
}

/// An expanding pop ring left behind when a block breaks or a pickup is taken.
class _Pop {
  _Pop(this.pos, this.color);

  final Offset pos;
  final Color color;
  double t = 0;
}

/// Offline Ballz: aim a stream of balls at numbered blocks and keep the stack
/// from reaching the bottom line.
///
/// [BallzScreen.isAlibiMode] seeds a believable mid-game board so a quick-switch
/// launch looks like a round already in progress.
class BallzScreen extends StatefulWidget {
  const BallzScreen({super.key, this.isAlibiMode = false});

  final bool isAlibiMode;

  @override
  State<BallzScreen> createState() => _BallzScreenState();
}

class _BallzScreenState extends State<BallzScreen>
    with
        WidgetsBindingObserver,
        BoardScreenGuard<BallzScreen>,
        SingleTickerProviderStateMixin {
  final math.Random _rng = math.Random();
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;

  Size _size = Size.zero;
  double _launchX = 0;
  double _launchY = 0;
  final double _fieldLeft = 0;
  final double _fieldTop = 6;
  double _cell = 50;
  int _rows = 0;

  List<List<_Cell>> _grid = <List<_Cell>>[];
  bool _pendingSeed = true;
  int _seedRows = 2;

  int _round = 1;
  int _score = 0;
  int _best = 0;
  int _ballCount = 1;

  Offset _aim = const Offset(0, -1);
  bool _dragging = false;
  bool _aiming = true;
  bool _fastForward = false;

  int _pending = 0;
  double _spawnTimer = 0;
  double _shotTime = 0;
  final List<_Ball> _balls = <_Ball>[];
  final List<_Pop> _pops = <_Pop>[];

  bool _gameOver = false;
  bool _dialogOpen = false;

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
    final best = await AppStorage.readBallzBest();
    if (!mounted) return;
    _best = best;

    if (widget.isAlibiMode) {
      _seasonAlibi();
      await _persist();
    } else {
      _newGame();
    }
  }

  // ------------------------------------------------------------- game setup

  void _newGame() {
    setState(() {
      _round = 1;
      _score = 0;
      _ballCount = 1;
      _seedRows = 2;
      _grid = <List<_Cell>>[];
      _pendingSeed = true;
      _pending = 0;
      _spawnTimer = 0;
      _shotTime = 0;
      _balls.clear();
      _pops.clear();
      _aim = const Offset(0, -1);
      _dragging = false;
      _aiming = true;
      _fastForward = false;
      _gameOver = false;
      _dialogOpen = false;
    });
  }

  void _seasonAlibi() {
    _round = 3 + _rng.nextInt(5);
    _score = 120 + _rng.nextInt(900);
    _ballCount = 2 + _rng.nextInt(4);
    if (_score > _best) _best = _score;
    _seedRows = 3;
    _grid = <List<_Cell>>[];
    _pendingSeed = true;
    _aiming = true;
    _gameOver = false;
  }

  List<_Cell> _emptyRow() =>
      List<_Cell>.generate(_cols, (_) => _Cell(), growable: false);

  List<_Cell> _makeRow(int round) {
    final row = _emptyRow();
    final maxHp = (1 + round ~/ 2).clamp(1, 6);
    for (var c = 0; c < _cols; c++) {
      if (_rng.nextDouble() < 0.12) continue; // leave a gap
      final hp = 1 + _rng.nextInt(maxHp);
      row[c] = _Cell(hp: hp, max: hp);
    }
    if (_rng.nextDouble() < 0.3) {
      final c = _rng.nextInt(_cols);
      row[c] = _Cell(pickup: true);
    }
    return row;
  }

  void _seedStart() {
    _pendingSeed = false;
    if (_grid.length != _rows) return;
    for (var r = 0; r < _seedRows && r < _rows; r++) {
      _grid[r] = _makeRow(_round);
    }
  }

  Future<void> _persist() async {
    if (_score > _best) _best = _score;
    await AppStorage.saveBallzBest(_best);
  }

  /// Fits the grid to the canvas and seeds a fresh board when requested.
  void _syncGeometry(Size size) {
    _size = size;
    _launchX = size.width / 2;
    _launchY = size.height - 26;
    _cell = size.width / _cols;
    final avail = _launchY - 34 - _fieldTop;
    final rows = (avail / _cell).floor().clamp(5, 11);

    if (rows != _rows || _grid.length != rows) {
      final old = _grid;
      _grid = List<List<_Cell>>.generate(rows, (_) => _emptyRow());
      for (var r = 0; r < old.length && r < rows; r++) {
        _grid[r] = old[r];
      }
      _rows = rows;
    }
    if (_pendingSeed) _seedStart();
  }

  // ----------------------------------------------------------------- ticker

  void _onTick(Duration elapsed) {
    final raw = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (_size == Size.zero) return;
    var step = raw.clamp(0.0, 0.05);
    if (_fastForward) step *= 3.5;

    setState(() {
      if (!_gameOver) {
        _updateSpawn(step);
        if (_pending > 0 || _balls.isNotEmpty) _shotTime += step;
        if (_shotTime > _recallAfter) _recall();
        _updateBalls(step);
        if (_pending == 0 && _balls.isEmpty && !_aiming) _endRound();
      }
      _updatePops(step);
    });
  }

  void _updateSpawn(double step) {
    _spawnTimer -= step;
    while (_pending > 0 && _spawnTimer <= 0) {
      _balls.add(_Ball(Offset(_launchX, _launchY), _aim * _ballSpeed));
      _pending--;
      _spawnTimer += _spawnGap;
    }
  }

  void _updateBalls(double step) {
    final maxMove = _ballRadius * 0.7;
    for (final ball in _balls) {
      var remaining = step;
      while (remaining > 0) {
        final sub = math.min(remaining, maxMove / _ballSpeed);
        _stepBall(ball, sub);
        remaining -= sub;
        if (ball.pos.dy - _ballRadius > _size.height) break;
      }
    }
    _balls.removeWhere((b) => b.pos.dy - _ballRadius > _size.height);
  }

  void _stepBall(_Ball ball, double step) {
    ball.pos += ball.vel * step;

    if (ball.pos.dx - _ballRadius < 0) {
      ball.pos = Offset(_ballRadius, ball.pos.dy);
      ball.vel = Offset(-ball.vel.dx, ball.vel.dy);
    } else if (ball.pos.dx + _ballRadius > _size.width) {
      ball.pos = Offset(_size.width - _ballRadius, ball.pos.dy);
      ball.vel = Offset(-ball.vel.dx, ball.vel.dy);
    }
    if (ball.pos.dy - _ballRadius < 0) {
      ball.pos = Offset(ball.pos.dx, _ballRadius);
      ball.vel = Offset(ball.vel.dx, -ball.vel.dy);
    }

    _resolveBlocks(ball);
  }

  void _resolveBlocks(_Ball ball) {
    final minCol = ((ball.pos.dx - _ballRadius - _fieldLeft) / _cell)
        .floor()
        .clamp(0, _cols - 1);
    final maxCol = ((ball.pos.dx + _ballRadius - _fieldLeft) / _cell)
        .floor()
        .clamp(0, _cols - 1);
    final minRow = ((ball.pos.dy - _ballRadius - _fieldTop) / _cell)
        .floor()
        .clamp(0, _rows - 1);
    final maxRow = ((ball.pos.dy + _ballRadius - _fieldTop) / _cell)
        .floor()
        .clamp(0, _rows - 1);

    for (var r = minRow; r <= maxRow; r++) {
      for (var c = minCol; c <= maxCol; c++) {
        final cell = _grid[r][c];
        if (cell.isEmpty) continue;
        final rect = Rect.fromLTWH(
          _fieldLeft + c * _cell,
          _fieldTop + r * _cell,
          _cell,
          _cell,
        );
        if (_hitRect(ball, rect)) {
          _damage(r, c);
          return;
        }
      }
    }
  }

  bool _hitRect(_Ball ball, Rect rect) {
    final nearest = Offset(
      ball.pos.dx.clamp(rect.left, rect.right),
      ball.pos.dy.clamp(rect.top, rect.bottom),
    );
    final diff = ball.pos - nearest;
    final dist = diff.distance;
    if (dist >= _ballRadius) return false;

    Offset normal;
    if (dist > 1e-4) {
      normal = diff / dist;
      ball.pos = nearest + normal * _ballRadius;
    } else {
      final leftPen = ball.pos.dx - rect.left;
      final rightPen = rect.right - ball.pos.dx;
      final topPen = ball.pos.dy - rect.top;
      final bottomPen = rect.bottom - ball.pos.dy;
      final m = math.min(
        math.min(leftPen, rightPen),
        math.min(topPen, bottomPen),
      );
      if (m == leftPen) {
        normal = const Offset(-1, 0);
        ball.pos = Offset(rect.left - _ballRadius, ball.pos.dy);
      } else if (m == rightPen) {
        normal = const Offset(1, 0);
        ball.pos = Offset(rect.right + _ballRadius, ball.pos.dy);
      } else if (m == topPen) {
        normal = const Offset(0, -1);
        ball.pos = Offset(ball.pos.dx, rect.top - _ballRadius);
      } else {
        normal = const Offset(0, 1);
        ball.pos = Offset(ball.pos.dx, rect.bottom + _ballRadius);
      }
    }

    final dot = ball.vel.dx * normal.dx + ball.vel.dy * normal.dy;
    ball.vel = ball.vel - normal * (2 * dot);
    return true;
  }

  void _damage(int r, int c) {
    final cell = _grid[r][c];
    final center = Offset(
      _fieldLeft + c * _cell + _cell / 2,
      _fieldTop + r * _cell + _cell / 2,
    );

    if (cell.pickup) {
      _grid[r][c] = _Cell();
      _ballCount++;
      _score += 5;
      _pops.add(_Pop(center, _pickupColor));
      return;
    }

    cell.hp -= 1;
    _score += 1;
    if (cell.hp <= 0) {
      _score += 9;
      _pops.add(_Pop(center, _blockColor(cell.max)));
      _grid[r][c] = _Cell();
    }
  }

  void _updatePops(double step) {
    for (final pop in _pops) {
      pop.t += step / 0.32;
    }
    _pops.removeWhere((pop) => pop.t >= 1);
  }

  void _recall() {
    _balls.clear();
    _pending = 0;
    _spawnTimer = 0;
  }

  void _endRound() {
    final bottom = _grid[_rows - 1];
    if (bottom.any((cell) => !cell.isEmpty)) {
      _gameOver = true;
      unawaited(_persist());
      unawaited(_showGameOver());
      return;
    }

    _grid.removeAt(_rows - 1);
    _grid.insert(0, _makeRow(_round + 1));
    _round++;
    _aiming = true;
    _dragging = false;
    _fastForward = false;
    _shotTime = 0;
    _spawnTimer = 0;
    _pending = 0;
    _aim = const Offset(0, -1);
    unawaited(_persist());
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
        title: const Text('Blocks reached the line!'),
        content: Text(
          'Round: $_round\nScore: $_score\nBest: $_best',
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

  // ---------------------------------------------------------------- aiming

  void _updateAim(Offset pointer) {
    final v = pointer - Offset(_launchX, _launchY);
    if (v.dy < -8 && v.distance > 1) {
      _aim = v / v.distance;
    }
  }

  void _fire() {
    if (!_aiming || _gameOver) return;
    setState(() {
      _aiming = false;
      _dragging = false;
      _pending = _ballCount;
      _spawnTimer = 0;
      _shotTime = 0;
      _balls.clear();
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
            'Ballz',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'Fast-forward',
              onPressed: _aiming ? null : () {
                setState(() => _fastForward = !_fastForward);
              },
              icon: Icon(
                Icons.fast_forward_rounded,
                color: _fastForward ? _launchColor : Colors.white,
              ),
            ),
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
                        if (_gameOver || !_aiming) return;
                        setState(() {
                          _dragging = true;
                          _updateAim(d.localPosition);
                        });
                      },
                      onPanUpdate: (d) {
                        if (_gameOver || !_aiming || !_dragging) return;
                        setState(() => _updateAim(d.localPosition));
                      },
                      onPanEnd: (_) {
                        if (_gameOver || !_aiming || !_dragging) return;
                        _dragging = false;
                        _fire();
                      },
                      child: CustomPaint(
                        size: size,
                        painter: _BallzFieldPainter(
                          fieldLeft: _fieldLeft,
                          fieldTop: _fieldTop,
                          cell: _cell,
                          cols: _cols,
                          rows: _rows,
                          grid: _grid,
                          launchX: _launchX,
                          launchY: _launchY,
                          aim: _aim,
                          aiming: _aiming && !_gameOver,
                          balls: _balls,
                          pops: _pops,
                          ballRadius: _ballRadius,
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
                      ? 'Drag to aim, release to launch'
                      : 'Balls in play...',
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
            label: 'ROUND',
            value: '$_round',
            color: const Color(0xFFFFB74D),
          ),
        ),
        const SizedBox(width: 8),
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
        const SizedBox(width: 8),
        Expanded(
          child: _StatChip(
            label: 'BALLS',
            value: '$_ballCount',
            color: const Color(0xFFBA68C8),
          ),
        ),
      ],
    );
  }
}

Color _blockColor(int v) {
  switch (v) {
    case 1:
      return const Color(0xFF42A5F5);
    case 2:
      return const Color(0xFF26A69A);
    case 3:
      return const Color(0xFF66BB6A);
    case 4:
      return const Color(0xFFFFB300);
    case 5:
      return const Color(0xFFEF5350);
    default:
      return const Color(0xFFAB47BC);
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

class _BallzFieldPainter extends CustomPainter {
  _BallzFieldPainter({
    required this.fieldLeft,
    required this.fieldTop,
    required this.cell,
    required this.cols,
    required this.rows,
    required this.grid,
    required this.launchX,
    required this.launchY,
    required this.aim,
    required this.aiming,
    required this.balls,
    required this.pops,
    required this.ballRadius,
  });

  final double fieldLeft;
  final double fieldTop;
  final double cell;
  final int cols;
  final int rows;
  final List<List<_Cell>> grid;
  final double launchX;
  final double launchY;
  final Offset aim;
  final bool aiming;
  final List<_Ball> balls;
  final List<_Pop> pops;
  final double ballRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows == 0) return;

    _drawField(canvas, size);
    if (aiming) _drawAim(canvas);
    _drawGrid(canvas);
    for (final pop in pops) {
      _drawPop(canvas, pop);
    }
    for (final ball in balls) {
      canvas.drawCircle(
        ball.pos,
        ballRadius,
        Paint()..color = _ballColor,
      );
    }
    _drawLauncher(canvas);
  }

  void _drawField(Canvas canvas, Size size) {
    final field = Rect.fromLTWH(
      fieldLeft,
      fieldTop,
      cell * cols,
      cell * rows,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(field, const Radius.circular(8)),
      Paint()..color = const Color(0xFF131A26),
    );

    final lineY = fieldTop + cell * rows + 6;
    final line = Paint()
      ..color = _dangerColor
      ..strokeWidth = 2.5;
    for (var x = fieldLeft; x < fieldLeft + cell * cols; x += 14) {
      canvas.drawLine(Offset(x, lineY), Offset(x + 7, lineY), line);
    }
  }

  void _drawGrid(Canvas canvas) {
    final textPaint = Paint()..color = Colors.white;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final cellData = grid[r][c];
        if (cellData.isEmpty) continue;
        final rect = Rect.fromLTWH(
          fieldLeft + c * cell + 3,
          fieldTop + r * cell + 3,
          cell - 6,
          cell - 6,
        );
        final center = rect.center;

        if (cellData.pickup) {
          canvas.drawCircle(
            center,
            cell * 0.3,
            Paint()..color = _pickupColor,
          );
          _drawText(
            canvas,
            '+1',
            center,
            TextStyle(
              color: Colors.white,
              fontSize: cell * 0.26,
              fontWeight: FontWeight.w900,
            ),
          );
          continue;
        }

        final color = _blockColor(cellData.max);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(cell * 0.18)),
          Paint()..color = color,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(cell * 0.18)),
          Paint()
            ..color = Colors.black.withValues(alpha: 0.18)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        textPaint.color = Colors.white;
        _drawText(
          canvas,
          '${cellData.hp}',
          center,
          TextStyle(
            color: Colors.white,
            fontSize: cell * 0.34,
            fontWeight: FontWeight.w900,
          ),
        );
      }
    }
  }

  void _drawPop(Canvas canvas, _Pop pop) {
    final t = pop.t.clamp(0.0, 1.0);
    final radius = cell * (0.16 + 0.5 * t);
    final paint = Paint()
      ..color = pop.color.withValues(alpha: (1 - t) * 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 * (1 - t) + 1;
    canvas.drawCircle(pop.pos, radius, paint);
  }

  void _drawAim(Canvas canvas) {
    var pos = Offset(launchX, launchY);
    var dir = aim;
    const step = 12.0;
    const count = 46;
    var bounces = 0;
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.55);

    for (var i = 0; i < count; i++) {
      final next = pos + dir * step;
      var reflected = false;

      if (next.dx - ballRadius < 0 && dir.dx < -1e-6) {
        final t = (ballRadius - pos.dx) / dir.dx;
        pos = pos + dir * t;
        dir = Offset(-dir.dx, dir.dy);
        reflected = true;
      } else if (next.dx + ballRadius > cell * cols &&
          dir.dx > 1e-6) {
        final t = (fieldLeft + cell * cols - ballRadius - pos.dx) / dir.dx;
        pos = pos + dir * t;
        dir = Offset(-dir.dx, dir.dy);
        reflected = true;
      } else if (next.dy - ballRadius < 0 && dir.dy < -1e-6) {
        final t = (ballRadius - pos.dy) / dir.dy;
        pos = pos + dir * t;
        dir = Offset(dir.dx, -dir.dy);
        reflected = true;
      }

      if (reflected) {
        canvas.drawCircle(pos, 3.2, Paint()..color = Colors.white);
        bounces++;
        if (bounces > 1) break;
        continue;
      }

      pos = next;
      canvas.drawCircle(pos, 2.4, dotPaint);
      if (pos.dy < ballRadius || pos.dy > launchY) break;
    }
  }

  void _drawLauncher(Canvas canvas) {
    final base = Offset(launchX, launchY);
    canvas.drawCircle(base, 13, Paint()..color = _panelBg);
    canvas.drawCircle(
      base,
      13,
      Paint()
        ..color = _launchColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    final tip = base + aim * 18;
    final perp = Offset(-aim.dy, aim.dx) * 7;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(base.dx + perp.dx, base.dy + perp.dy)
      ..lineTo(base.dx - perp.dx, base.dy - perp.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = _launchColor);
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center,
    TextStyle style,
  ) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      center - Offset(tp.width / 2, tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _BallzFieldPainter oldDelegate) => true;
}
