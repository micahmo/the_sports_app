import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/models.dart';
import '../api/backend.dart';
import '../car.dart';
import '../theme.dart';
import '../tv.dart';
import '../generated/app_data.dart' show TvLayout;
import '../widgets/focus_ink.dart';
import '../widgets/match_widgets.dart';
import '../widgets/keep_fresh.dart';
import 'matches_screen.dart';
import 'settings_screen.dart';
import 'streams_screen.dart';

class SportsScreen extends StatefulWidget {
  const SportsScreen({super.key});
  @override
  State<SportsScreen> createState() => _SportsScreenState();
}

class _HomeData {
  _HomeData({required this.sports, required this.liveByCategory, required this.liveTotal, required this.top});
  final List<Sport> sports;
  final Map<String, int> liveByCategory;

  /// Null when the live list could not be loaded.
  final int? liveTotal;

  /// The most-watched live matches, biggest first.
  final List<ApiMatch> top;
}

class _SportsScreenState extends State<SportsScreen> with KeepFresh {
  final Backend _api = Backend.current;
  late Future<_HomeData> _future;

  // A background refresh: keep showing the current data while it loads.
  bool _quiet = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_HomeData> _load() async {
    // The sports list is what Home cannot do without. Live counts and the
    // most-watched list are extras, so if those fail they are simply left out.
    final Future<List<Sport>> sportsF = _api.fetchSports();
    final Future<List<ApiMatch>?> liveF = _api.fetchLiveMatches().then<List<ApiMatch>?>((List<ApiMatch> l) => l).catchError((Object _) => null);
    final Future<List<ApiMatch>> topF = _api.fetchLiveViewCounts().catchError((Object _) => <ApiMatch>[]);

    final List<Sport> sports = await sportsF;
    final List<ApiMatch>? live = await liveF;
    final List<ApiMatch> counted = await topF;

    for (final Sport s in sports) {
      sportsNames[s.id] = s.name;
    }

    final Map<String, int> byCategory = <String, int>{};
    for (final ApiMatch m in live ?? const <ApiMatch>[]) {
      byCategory[m.category] = (byCategory[m.category] ?? 0) + 1;
    }

    final List<ApiMatch> top = counted.where((ApiMatch m) => m.viewers != null).toList()..sort((ApiMatch a, ApiMatch b) => b.viewers!.compareTo(a.viewers!));

    return _HomeData(sports: sports, liveByCategory: byCategory, liveTotal: live?.length, top: top.take(3).toList());
  }

  @override
  void refreshInBackground() {
    final Future<_HomeData> current = _future;
    setState(() {
      _quiet = true;
      _future = _load().catchError((Object _) => current);
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _quiet = false;
      _future = _load();
    });
    try {
      await _future;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    // On wide windows the buttons line up with the content's right edge.
    final bool wide = isWide(MediaQuery.sizeOf(context).width);
    return ScreenFrame(
      child: Scaffold(
        appBar: AppBar(
          actionsPadding: wide ? const EdgeInsets.only(right: 4) : null,
          // On a car's screen the app is fullscreen, with no system back, so
          // Home has a way out, back to Android Auto.
          leading: onCarScreen.value ? IconButton(tooltip: 'Exit', icon: const Icon(Icons.arrow_back), onPressed: SystemNavigator.pop) : null,
          title: const ScreenTitle('Sports'),
          actions: <Widget>[
            // Phones pull to refresh; a mouse or a remote can't, so desktop and
            // TV get the button the match lists have.
            if (isDesktop || onTv) TvLeftmost(child: IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _refresh)),
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
              },
            ),
          ],
        ),
        // Clear of a landscape phone's camera cutout, as the app bar is.
        body: SafeArea(
          top: false,
          bottom: false,
          child: FutureBuilder<_HomeData>(
            future: _future,
            builder: (BuildContext ctx, AsyncSnapshot<_HomeData> snap) {
              if (snap.connectionState == ConnectionState.waiting && !(_quiet && snap.hasData)) {
                return const ScreenSpinner();
              }
              if (snap.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(loadErrorText(snap.error)),
                      const SizedBox(height: 12),
                      TextButton(onPressed: _refresh, child: const Text('Retry')),
                    ],
                  ),
                );
              }

              final _HomeData d = snap.data!;
              return LayoutBuilder(
                builder: (BuildContext _, BoxConstraints box) {
                  // Desktop windows (the frame keeps the width in hand): use the
                  // room for more columns rather than longer rows.
                  final bool wide = isWide(box.maxWidth);
                  const double side = 16;
                  final double content = box.maxWidth - 2 * side;
                  // Desktop: the TV's gaps between cards and above sections.
                  final bool tv = tvSpaced(context);
                  final double gap = tv ? tvSpacing(TvLayout.gap) : 8;
                  final double rowGap = tv ? tvSpacing(16) : 8;
                  final double above = tv ? tvSpacing(TvLayout.sectionGap) - 16 : 0;
                  final List<Widget> sections = <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: _ShortcutTile(
                            icon: Icons.live_tv,
                            color: liveColor(context),
                            label: 'Live now',
                            count: d.liveTotal,
                            autofocus: true,
                            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MatchesScreen.live())),
                          ),
                        ),
                        SizedBox(width: gap),
                        Expanded(
                          child: _ShortcutTile(
                            icon: Icons.local_fire_department,
                            color: popularColor(context),
                            label: 'Popular',
                            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MatchesScreen.livePopular())),
                          ),
                        ),
                        SizedBox(width: gap),
                        Expanded(
                          child: _ShortcutTile(
                            icon: Icons.favorite,
                            color: favoriteColor(context),
                            label: 'Favorites',
                            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MatchesScreen.liveFavorites())),
                          ),
                        ),
                      ],
                    ),
                    if (d.top.isNotEmpty) ...<Widget>[
                      SizedBox(height: above),
                      const SectionLabel('Most watched now'),
                      if (wide)
                        // Side by side as separate cards; each opens the live
                        // list with that match's streams alongside.
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              for (int i = 0; i < d.top.length; i++) ...<Widget>[
                                if (i > 0) SizedBox(width: gap),
                                Expanded(
                                  child: CardSegment(
                                    first: true,
                                    last: true,
                                    horizontalMargin: 0,
                                    fill: true,
                                    child: MatchRow(
                                      match: d.top[i],
                                      categoryLabel: sportsNames[d.top[i].category] ?? d.top[i].category,
                                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MatchesScreen.live(initialMatch: d.top[i]))),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )
                      else
                        for (int i = 0; i < d.top.length; i++)
                          CardSegment(
                            first: i == 0,
                            last: i == d.top.length - 1,
                            horizontalMargin: 0,
                            child: MatchRow(
                              match: d.top[i],
                              categoryLabel: sportsNames[d.top[i].category] ?? d.top[i].category,
                              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => StreamsScreen(matchItem: d.top[i]))),
                            ),
                          ),
                    ],
                    SizedBox(height: above),
                    const SectionLabel('All sports'),
                  ];
                  // Two on a phone; on desktop as many ~260px tiles as fit.
                  Widget grid(int columns, double tileHeight) => GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: rowGap,
                      crossAxisSpacing: gap,
                      mainAxisExtent: tileHeight,
                    ),
                    itemCount: d.sports.length,
                    itemBuilder: (BuildContext _, int i) {
                      final Sport s = d.sports[i];
                      return _SportTile(
                        sport: s,
                        live: d.liveByCategory[s.id] ?? 0,
                        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MatchesScreen.forSport(s))),
                      );
                    },
                  );
                  // On a TV everything fits on the screen, never scrolled:
                  // the Roku's four to a row at its height, and with more
                  // sports than that has room for, shorter tiles, then more
                  // to a row.
                  if (onTv) {
                    return Padding(
                      padding: EdgeInsets.fromLTRB(side, 4, side, MediaQuery.paddingOf(context).bottom),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          ...sections,
                          Expanded(
                            child: LayoutBuilder(
                              builder: (BuildContext _, BoxConstraints room) {
                                int columns = 4;
                                double fit() {
                                  final int rows = (d.sports.length / columns).ceil().clamp(1, 100);
                                  return (room.maxHeight - (rows - 1) * rowGap) / rows;
                                }

                                while (fit() < 32 && columns < 6) {
                                  columns++;
                                }
                                return grid(columns, fit().clamp(24, tvSpacing(84)).toDouble());
                              },
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: _refresh,
                    notificationPredicate: pullToRefresh,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(side, 4, side, 24 + MediaQuery.paddingOf(context).bottom),
                      children: <Widget>[...sections, grid(wide ? (content / 260).floor().clamp(2, 6) : 2, 56)],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({required this.icon, required this.color, required this.label, required this.onTap, this.count, this.autofocus = false});
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
  final int? count;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color live = liveColor(context);
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: FocusInk(
        onTap: onTap,
        radius: 16,
        autofocus: autofocus,
        child: SizedBox(
          height: onTv ? tvSpacing(120) : 72,
          child: Padding(
            padding: onTv ? const EdgeInsets.fromLTRB(12, 7, 12, 6) : const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(icon, size: 24, color: color),
                    const Spacer(),
                    if (count != null) ...<Widget>[
                      Transform.translate(
                        offset: Offset(0, capsCenterShift(17)),
                        child: Container(width: 6, height: 6, decoration: BoxDecoration(color: live, shape: BoxShape.circle)),
                      ),
                      const SizedBox(width: 4),
                      Text('$count', style: condensed(17, FontWeight.w700, color: live)),
                    ],
                  ],
                ),
                Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: cs.onSurface)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SportTile extends StatelessWidget {
  const _SportTile({required this.sport, required this.live, required this.onTap});
  final Sport sport;
  final int live;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color liveC = liveColor(context);
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: FocusInk(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: <Widget>[
              Icon(sportIcon(sport.id), size: 20, color: cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(sport.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.2, color: cs.onSurface)),
              ),
              if (live > 0) ...<Widget>[
                const SizedBox(width: 6),
                Transform.translate(
                  offset: Offset(0, capsCenterShift(16)),
                  child: Container(width: 6, height: 6, decoration: BoxDecoration(color: liveC, shape: BoxShape.circle)),
                ),
                const SizedBox(width: 4),
                Text('$live', style: condensed(16, FontWeight.w700, color: liveC)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Map<String, String> sportsNames = {};
