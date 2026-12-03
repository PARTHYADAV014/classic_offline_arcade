import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'app_storage.dart';
import 'board_theme.dart';
import 'game_board_screen.dart';
import 'games/archery_screen.dart';
import 'games/ballz_screen.dart';
import 'games/block_blast_screen.dart';
import 'games/bubble_shooter_screen.dart';
import 'games/color_switch_screen.dart';
import 'games/drag_shift_racer_screen.dart';
import 'games/draw_and_park_screen.dart';
import 'games/drift_king_screen.dart';
import 'games/dunk_shot_screen.dart';
import 'games/fruit_slash_screen.dart';
import 'games/hill_climb_screen.dart';
import 'games/knife_hit_screen.dart';
import 'games/minesweeper_screen.dart';
import 'games/parking_master_screen.dart';
import 'games/police_chase_screen.dart';
import 'games/space_blaster_screen.dart';
import 'games/water_sort_screen.dart';
import 'portal_view.dart';
import 'tips_viewer_screen.dart';

/// Home screen: access search field, arcade grid, theme picker and share.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final TextEditingController _searchController = TextEditingController();

  String _accessPin = AppStorage.defaultAccessPin;
  String _query = '';
  int _best = 0;
  int _blockBlastBest = 0;
  int _waterSortLevel = 1;
  int _minesweeperBest = 0;
  int _knifeHitBest = 0;
  int _fruitSlashBest = 0;
  int _colorSwitchBest = 0;
  int _ballzBest = 0;
  int _dunkShotBest = 0;
  int _archeryBest = 0;
  int _spaceBlasterBest = 0;
  int _bubbleShooterBest = 0;
  int _driftKingBest = 0;
  int _policeChaseBest = 0;
  int _hillClimbBest = 0;
  int _parkingLevel = 1;
  int _drawParkLevel = 1;
  int _dragShiftTime = 0;
  bool _hasSavedGame = false;
  BoardTheme _theme = currentBoardTheme.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    currentBoardTheme.addListener(_onThemeChanged);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    currentBoardTheme.removeListener(_onThemeChanged);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Re-read the pin and stats whenever the screen comes back to the front, so
    // a pin change or a finished game applies immediately.
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() => _theme = currentBoardTheme.value);
  }

  Future<void> _refresh() async {
    final pin = await AppStorage.readAccessPin();
    final best = await AppStorage.readBestScore();
    final blockBest = await AppStorage.readBlockBlastBest();
    final waterLevel = await AppStorage.readWaterSortLevel();
    final mineBest = await AppStorage.readMinesweeperBest();
    final knifeBest = await AppStorage.readKnifeHitBestScore();
    final fruitBest = await AppStorage.readFruitSlashBest();
    final colorBest = await AppStorage.readColorSwitchBest();
    final ballzBest = await AppStorage.readBallzBest();
    final dunkBest = await AppStorage.readDunkShotBest();
    final archeryBest = await AppStorage.readArcheryBest();
    final spaceBest = await AppStorage.readSpaceBlasterBest();
    final bubbleBest = await AppStorage.readBubbleShooterBest();
    final driftBest = await AppStorage.readDriftKingBest();
    final policeBest = await AppStorage.readPoliceChaseBest();
    final hillBest = await AppStorage.readHillClimbBest();
    final parkingLevel = await AppStorage.readParkingLevel();
    final drawParkLevel = await AppStorage.readDrawParkLevel();
    final dragTime = await AppStorage.readDragShiftTime();
    final savedGame = await AppStorage.hasSavedGame();
    final themeName = await AppStorage.readThemeName();
    if (!mounted) return;

    currentBoardTheme.value = boardThemeByName(themeName);
    setState(() {
      _accessPin = pin;
      _best = best;
      _blockBlastBest = blockBest;
      _waterSortLevel = waterLevel;
      _minesweeperBest = mineBest;
      _knifeHitBest = knifeBest;
      _fruitSlashBest = fruitBest;
      _colorSwitchBest = colorBest;
      _ballzBest = ballzBest;
      _dunkShotBest = dunkBest;
      _archeryBest = archeryBest;
      _spaceBlasterBest = spaceBest;
      _bubbleShooterBest = bubbleBest;
      _driftKingBest = driftBest;
      _policeChaseBest = policeBest;
      _hillClimbBest = hillBest;
      _parkingLevel = parkingLevel;
      _drawParkLevel = drawParkLevel;
      _dragShiftTime = dragTime;
      _hasSavedGame = savedGame;
      _theme = currentBoardTheme.value;
    });
  }

  // -------------------------------------------------------------- searching

  void _onSearchChanged(String raw) {
    // Access request: the moment the field contains the stored pin, wipe the
    // field, drop the keyboard and open the portal without any feedback.
    if (_accessPin.isNotEmpty && raw == _accessPin) {
      _searchController.clear();
      FocusScope.of(context).unfocus();
      setState(() => _query = '');
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PortalView()),
      );
      return;
    }

    setState(() => _query = raw.trim().toLowerCase());
  }

  bool _matches(String text) =>
      _query.isEmpty || text.toLowerCase().contains(_query);

  // ---------------------------------------------------------------- actions

  void _openGame({required bool quickSwitch}) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => GameBoardScreen(isAlibiMode: quickSwitch),
          ),
        )
        .then((_) => _refresh());
  }

  Future<void> _openBlockBlast() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const BlockBlastScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openWaterSort() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const WaterSortScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openMinesweeper() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const MinesweeperScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openKnifeHit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const KnifeHitScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openFruitSlash() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const FruitSlashScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openColorSwitch() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ColorSwitchScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openBallz() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const BallzScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openDunkShot() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const DunkShotScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openArchery() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ArcheryScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openSpaceBlaster() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SpaceBlasterScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openBubbleShooter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const BubbleShooterScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openDriftKing() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const DriftKingScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openPoliceChase() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PoliceChaseScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openHillClimb() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const HillClimbScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openParkingMaster() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ParkingMasterScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openDrawAndPark() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const DrawAndParkScreen()),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openDragShiftRacer() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const DragShiftRacerScreen()),
    );
    if (mounted) await _refresh();
  }

  /// Formats a best time in seconds as MM:SS, or a dash when unset.
  String _bestTimeLabel(int seconds) {
    if (seconds <= 0) return '--:--';
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return '$minutes:$rest';
  }

  /// Formats a best time stored in milliseconds as seconds, or a dash.
  String _bestMsLabel(int ms) {
    if (ms <= 0) return '--.--';
    return '${(ms / 1000).toStringAsFixed(2)}s';
  }

  Future<void> _share() async {
    await SharePlus.instance.share(
      ShareParams(
        text: 'I reached $_best points in 2048 Classic. Can you beat it?',
      ),
    );
  }

  void _selectTheme(BoardTheme theme) {
    currentBoardTheme.value = theme;
    AppStorage.writeThemeName(theme.name);
    setState(() => _theme = theme);
  }

  // ------------------------------------------------------------------- ui

  @override
  Widget build(BuildContext context) {
    final visibleThemes =
        boardThemes.where((theme) => _matches(theme.name)).toList(growable: false);
    final showTips = _matches('game tips rules help');
    final cards = _buildCards();

    return Scaffold(
      backgroundColor: _theme.pageBackground,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: <Widget>[
            _buildSearchField(),
            const SizedBox(height: 18),
            _buildHeader(),
            const SizedBox(height: 18),
            _buildBestScoreCard(),
            const SizedBox(height: 18),
            _buildSectionTitle('Arcade games'),
            const SizedBox(height: 10),
            if (cards.isEmpty) _buildNoResults() else _buildGrid(cards),
            const SizedBox(height: 18),
            _buildThemeSection(visibleThemes),
            const SizedBox(height: 18),
            _buildShareButton(),
            if (showTips) ...<Widget>[
              const SizedBox(height: 18),
              _buildTipsEntry(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      onChanged: _onSearchChanged,
      textInputAction: TextInputAction.search,
      // The keyboard must never learn or suggest the access pin.
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(
        hintText: 'Search games, themes & tips',
        prefixIcon: const Icon(Icons.search_rounded),
        filled: true,
        fillColor: _theme.isDark
            ? _theme.boardBackground
            : Colors.white.withValues(alpha: 0.85),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Arcade Hub',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w900,
            color: _theme.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Eighteen offline games. Tap a card to play.',
          style: TextStyle(
            fontSize: 14,
            color: _theme.onSurface.withValues(alpha: 0.8),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: _theme.onSurface,
      ),
    );
  }

  Widget _buildBestScoreCard() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 20),
      decoration: BoxDecoration(
        color: _theme.accent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.emoji_events_rounded, color: Colors.white, size: 34),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'BEST SCORE',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              Text(
                '$_best',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildCards() {
    final cards = <Widget>[];

    if (_matches('2048 classic numbers merge swipe tiles')) {
      cards.add(_gameCard(
        title: '2048 Classic',
        subtitle:
            _hasSavedGame ? 'Resume your saved board' : 'Swipe and merge tiles',
        icon: Icons.grid_4x4_rounded,
        gradient: const <Color>[Color(0xFFF2B179), Color(0xFFF65E3B)],
        statLabel: 'Best',
        statValue: '$_best',
        onTap: () => _openGame(quickSwitch: false),
      ));
    }

    if (_matches('block blast blocks puzzle grid combo')) {
      cards.add(_gameCard(
        title: 'Block Blast',
        subtitle: 'Drop blocks and clear lines',
        icon: Icons.apps_rounded,
        gradient: const <Color>[Color(0xFF4FC3F7), Color(0xFF3D5AFE)],
        statLabel: 'Best',
        statValue: '$_blockBlastBest',
        onTap: _openBlockBlast,
      ));
    }

    if (_matches('water sort colour colors tube liquid pour puzzle')) {
      cards.add(_gameCard(
        title: 'Water Sort',
        subtitle: 'Pour and sort the colours',
        icon: Icons.water_drop_rounded,
        gradient: const <Color>[Color(0xFF9575CD), Color(0xFF00ACC1)],
        statLabel: 'Level',
        statValue: '$_waterSortLevel',
        onTap: _openWaterSort,
      ));
    }

    if (_matches('mine minesweeper flags field grid bombsweeper')) {
      cards.add(_gameCard(
        title: 'Minesweeper',
        subtitle: 'Clear the field, avoid the mines',
        icon: Icons.flag_rounded,
        gradient: const <Color>[Color(0xFF26C6DA), Color(0xFF3949AB)],
        statLabel: 'Best',
        statValue: _bestTimeLabel(_minesweeperBest),
        onTap: _openMinesweeper,
      ));
    }

    if (_matches('knife hit throw blade target log stage stab')) {
      cards.add(_gameCard(
        title: 'Knife Hit',
        subtitle: 'Throw and stick the blades',
        icon: Icons.push_pin_rounded,
        gradient: const <Color>[Color(0xFFA1887F), Color(0xFF4E342E)],
        statLabel: 'Best',
        statValue: '$_knifeHitBest',
        onTap: _openKnifeHit,
      ));
    }

    if (_matches('fruit slash slice ninja swipe blade juice')) {
      cards.add(_gameCard(
        title: 'Fruit Slash',
        subtitle: 'Swipe to slice the fruit',
        icon: Icons.cut_rounded,
        gradient: const <Color>[Color(0xFFFF8A65), Color(0xFFD81B60)],
        statLabel: 'Best',
        statValue: '$_fruitSlashBest',
        onTap: _openFruitSlash,
      ));
    }

    if (_matches('color switch bounce ball rings paint paintblob')) {
      cards.add(_gameCard(
        title: 'Color Switch',
        subtitle: 'Match the colour and bounce up',
        icon: Icons.adjust_rounded,
        gradient: const <Color>[Color(0xFF7E57C2), Color(0xFF26A69A)],
        statLabel: 'Best',
        statValue: '$_colorSwitchBest',
        onTap: _openColorSwitch,
      ));
    }

    if (_matches('ballz balls bricks shooter aim bricks breaker')) {
      cards.add(_gameCard(
        title: 'Ballz',
        subtitle: 'Aim the ball stream at the bricks',
        icon: Icons.golf_course_rounded,
        gradient: const <Color>[Color(0xFF26A69A), Color(0xFF1E88E5)],
        statLabel: 'Best',
        statValue: '$_ballzBest',
        onTap: _openBallz,
      ));
    }

    if (_matches('dunk shot basketball flick hoop swish nets')) {
      cards.add(_gameCard(
        title: 'Dunk Shot',
        subtitle: 'Flick the ball through the hoop',
        icon: Icons.sports_basketball_rounded,
        gradient: const <Color>[Color(0xFFFB8C00), Color(0xFFE53935)],
        statLabel: 'Best',
        statValue: '$_dunkShotBest',
        onTap: _openDunkShot,
      ));
    }

    if (_matches('archery bullseye bow arrow target wind shoot')) {
      cards.add(_gameCard(
        title: 'Archery Bullseye',
        subtitle: 'Pull, aim and hit the gold',
        icon: Icons.my_location_rounded,
        gradient: const <Color>[Color(0xFF43A047), Color(0xFF1B5E20)],
        statLabel: 'Best',
        statValue: '$_archeryBest',
        onTap: _openArchery,
      ));
    }

    if (_matches('space blaster ship laser meteors waves shooter')) {
      cards.add(_gameCard(
        title: 'Space Blaster',
        subtitle: 'Blast waves of meteors and craft',
        icon: Icons.rocket_launch_rounded,
        gradient: const <Color>[Color(0xFF5C6BC0), Color(0xFF1A237E)],
        statLabel: 'Best',
        statValue: '$_spaceBlasterBest',
        onTap: _openSpaceBlaster,
      ));
    }

    if (_matches('bubble shooter bubbles pop match aim cannon')) {
      cards.add(_gameCard(
        title: 'Bubble Shooter',
        subtitle: 'Match three to pop the cluster',
        icon: Icons.bubble_chart_rounded,
        gradient: const <Color>[Color(0xFF26C6DA), Color(0xFF3949AB)],
        statLabel: 'Best',
        statValue: '$_bubbleShooterBest',
        onTap: _openBubbleShooter,
      ));
    }

    if (_matches('drift king car road coins race slip slide')) {
      cards.add(_gameCard(
        title: 'Drift King',
        subtitle: 'Hold to drift and chase the coins',
        icon: Icons.sports_motorsports_rounded,
        gradient: const <Color>[Color(0xFFEF6C00), Color(0xFFB71C1C)],
        statLabel: 'Best',
        statValue: '$_driftKingBest',
        onTap: _openDriftKing,
      ));
    }

    if (_matches('police chase escape car cops siren getaway arena')) {
      cards.add(_gameCard(
        title: 'Police Chase Escape',
        subtitle: 'Outrun the cruisers and survive',
        icon: Icons.local_police_rounded,
        gradient: const <Color>[Color(0xFF1E88E5), Color(0xFF0D47A1)],
        statLabel: 'Best',
        statValue: '$_policeChaseBest',
        onTap: _openPoliceChase,
      ));
    }

    if (_matches('hill climb drive car terrain gas fuel jumps hills')) {
      cards.add(_gameCard(
        title: 'Hill Climb Drive',
        subtitle: 'Climb the hills, mind the fuel',
        icon: Icons.terrain_rounded,
        gradient: const <Color>[Color(0xFF43A047), Color(0xFF33691E)],
        statLabel: 'Best',
        statValue: '$_hillClimbBest',
        onTap: _openHillClimb,
      ));
    }

    if (_matches('parking master car bay lot steer reverse garage stars')) {
      cards.add(_gameCard(
        title: 'Parking Master',
        subtitle: 'Steer into the bay, earn the stars',
        icon: Icons.local_parking_rounded,
        gradient: const <Color>[Color(0xFFFDD835), Color(0xFFF57F17)],
        statLabel: 'Level',
        statValue: '$_parkingLevel',
        onTap: _openParkingMaster,
      ));
    }

    if (_matches('draw park path cars puzzle route sketch paint lines')) {
      cards.add(_gameCard(
        title: 'Draw & Park',
        subtitle: 'Sketch a path for every car',
        icon: Icons.gesture_rounded,
        gradient: const <Color>[Color(0xFF7E57C2), Color(0xFF26A69A)],
        statLabel: 'Level',
        statValue: '$_drawParkLevel',
        onTap: _openDrawAndPark,
      ));
    }

    if (_matches('drag shift racer quarter mile gear race speed tachometer')) {
      cards.add(_gameCard(
        title: 'Drag Shift Racer',
        subtitle: 'Shift in the green for turbo',
        icon: Icons.speed_rounded,
        gradient: const <Color>[Color(0xFFEF5350), Color(0xFF7B1FA2)],
        statLabel: 'Best',
        statValue: _bestMsLabel(_dragShiftTime),
        onTap: _openDragShiftRacer,
      ));
    }

    return cards;
  }

  Widget _buildGrid(List<Widget> cards) {
    return GridView.count(
      crossAxisCount: 2,
      crossAxisSpacing: 14,
      mainAxisSpacing: 14,
      childAspectRatio: 0.82,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: cards,
    );
  }

  Widget _gameCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required List<Color> gradient,
    required String statLabel,
    required String statValue,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: gradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: Colors.white, size: 26),
                ),
                const Spacer(),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$statLabel: $statValue',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThemeSection(List<BoardTheme> visibleThemes) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _buildSectionTitle('Board theme'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: visibleThemes.map((theme) {
            final selected = theme.name == _theme.name;
            return ChoiceChip(
              label: Text(theme.name),
              selected: selected,
              onSelected: (_) => _selectTheme(theme),
              selectedColor: theme.accent,
              labelStyle: TextStyle(
                color: selected ? Colors.white : _theme.onSurface,
                fontWeight: FontWeight.w700,
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildShareButton() {
    return SizedBox(
      height: 50,
      child: OutlinedButton.icon(
        onPressed: _share,
        icon: const Icon(Icons.share_rounded),
        label: const Text('Share my score'),
      ),
    );
  }

  Widget _buildTipsEntry() {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.menu_book_rounded, color: Color(0xFF8F7A66)),
        title: const Text('Game tips', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Offline rules page for 2048.'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const TipsViewerScreen()),
        ),
      ),
    );
  }

  Widget _buildNoResults() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Text(
          'No results for "$_query"',
          style: TextStyle(color: _theme.onSurface.withValues(alpha: 0.7)),
        ),
      ),
    );
  }
}
