import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:window_manager/window_manager.dart';
import '../api/models.dart';
import '../api/backend.dart';
import '../car.dart';
import '../desktop/window_state.dart';
import '../generated/app_data.dart';
import '../player/player_log.dart';
import '../player/player_webview.dart';
import '../player/recents.dart';
import '../player/stream_quality.dart';
import '../player/streams_row.dart';
import '../theme.dart';
import '../tv.dart';
import '../widgets/focus_ink.dart';
import '../widgets/match_widgets.dart';
import '../widgets/keep_fresh.dart';
import 'sports_screen.dart' show sportsNames;

const MethodChannel _nowPlaying = MethodChannel('nowplaying');

class StreamsScreen extends StatefulWidget {
  const StreamsScreen({super.key, required this.matchItem, this.embedded = false, this.enter, this.onLeft});
  final ApiMatch matchItem;

  /// Just the content, no app bar: shown beside the match list on wide windows.
  final bool embedded;

  /// TV: set to this game's id when its streams should take the remote's focus.
  final ValueNotifier<String?>? enter;

  /// TV: Left from the streams.
  final VoidCallback? onLeft;

  @override
  State<StreamsScreen> createState() => _StreamsScreenState();
}

class _StreamsScreenState extends State<StreamsScreen> with KeepFresh {
  final Backend _api = Backend.current;
  late Future<List<_SourceGroup>> _future;

  // A background refresh: keep showing the current streams while they load.
  bool _quiet = false;

  // The stream this game was last played on (see _loadLastPlayed).
  String? _lastPlayedUrl;

  // TV: the streams' focus, by embed URL, and the one to start on: the last
  // played, else the first.
  final Map<String, FocusNode> _nodes = <String, FocusNode>{};
  String? _entryUrl;

  // The remote is waiting to come over (StreamsScreen.enter): take the focus if
  // the streams are up. Called again once they are.
  void _takeFocus() {
    if (!mounted || widget.enter == null || widget.enter!.value != widget.matchItem.id) return;
    final FocusNode? n = _nodes[_entryUrl];
    if (n?.context == null) return;
    widget.enter!.value = null;
    n!.requestFocus();
  }

  // What streams measured when they were played (see StreamQuality), and
  // which recently failed (see StreamFailures).
  Map<String, StreamQuality> _qualities = <String, StreamQuality>{};
  Map<String, DateTime> _failures = <String, DateTime>{};

  @override
  void initState() {
    super.initState();
    widget.enter?.addListener(_takeFocus);
    _future = _loadAllStreams();
    _loadQualities();
    _loadLastPlayed();
    // The player's backdrop (_Backdrop), fetched now so it's there from the
    // first moment a stream starts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final String url = Backend.current.backdropUrl(widget.matchItem);
      if (url.isNotEmpty && mounted) precacheImage(CachedNetworkImageProvider(url), context).catchError((Object _) {});
    });

    // A TV has no notifications to show it in.
    if (onTv) return;
    // Ask, then show once granted
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _ensureNotifPermission();
      if (!mounted) return;
      await _showNowPlaying();
    });
  }

  @override
  void refreshInBackground() {
    final Future<List<_SourceGroup>> current = _future;
    setState(() {
      _quiet = true;
      _future = _loadAllStreams().catchError((Object _) => current);
    });
  }

  Future<List<_SourceGroup>> _loadAllStreams() async {
    // The sources of the list it was opened from, plus any the site's other
    // lists give it (see currentSources); a failure fetching those extra ones
    // just leaves them out.
    final List<MatchSourceRef> known = widget.matchItem.sources;
    final List<MatchSourceRef> more = (await _api.currentSources(widget.matchItem.id).catchError((Object _) => null)) ?? <MatchSourceRef>[];
    final List<MatchSourceRef> all = Backend.mergeSources(<List<MatchSourceRef>>[known, more]);
    // Best sources first, the way the website presents them. List.sort is not
    // stable, so tie-break on the original index to keep unranked sources in
    // the order the API gave them.
    final List<int> order = List<int>.generate(all.length, (int i) => i)
      ..sort((int a, int b) {
        final int byRank = sourceRank(all[a].source).compareTo(sourceRank(all[b].source));
        return byRank != 0 ? byRank : a.compareTo(b);
      });
    final List<MatchSourceRef> sources = <MatchSourceRef>[for (final int i in order) all[i]];
    // Fetch all sources in parallel
    final List<List<StreamInfo>> results = await Future.wait(
      sources.map((MatchSourceRef s) {
        final Future<List<StreamInfo>> f = _api.fetchStreams(s);
        return known.contains(s) ? f : f.catchError((Object _) => <StreamInfo>[]);
      }),
      eagerError: true,
    );

    // Grouped by each stream's own source, in the order first met: on a site
    // with sources (streamed.pk's admin, golf...) that's the source; on one
    // that lists a game's feeds itself (ppv.st), the broadcaster.
    final Map<String, List<StreamInfo>> bySource = <String, List<StreamInfo>>{};
    for (final List<StreamInfo> r in results) {
      for (final StreamInfo st in r) {
        bySource.putIfAbsent(st.source, () => <StreamInfo>[]).add(st);
      }
    }
    return <_SourceGroup>[for (final MapEntry<String, List<StreamInfo>> e in bySource.entries) _SourceGroup(e.key, e.value)];
  }

  Future<void> _play(StreamInfo s, List<_SourceGroup> groups) async {
    // Set before navigating so it shows even if user backs out
    setState(() => _lastPlayedUrl = s.embedUrl);
    final List<StreamInfo> all = <StreamInfo>[for (final _SourceGroup g in groups) ...g.streams];
    // Not snapshotted while it opens: the page animation otherwise moves a
    // still picture of the player, so its spinner sat frozen until it ended.
    await Navigator.push(context, MaterialPageRoute<void>(allowSnapshotting: false, builder: (_) => StreamPlayerScreen(stream: s, match: widget.matchItem, streams: all)));
    // The player measured it; show that on its row. And if another of this
    // game's streams was picked in the player (or fallen back to), that's the
    // one last played now.
    _loadQualities();
    _loadLastPlayed();
  }

  // The stream this game was last watched on, from the recents, so the mark
  // survives this screen being rebuilt (desktop's Refresh empties the list
  // while it loads, which drops the streams side) and the app restarting.
  Future<void> _loadLastPlayed() async {
    for (final RecentGame r in await Recents.all()) {
      if (r.match.id != widget.matchItem.id) continue;
      if (mounted) setState(() => _lastPlayedUrl = r.stream.embedUrl);
      break;
    }
  }

  Future<void> _loadQualities() async {
    final Map<String, StreamQuality> q = await StreamQuality.all();
    final Map<String, DateTime> f = await StreamFailures.all();
    if (mounted) {
      setState(() {
        _qualities = q;
        _failures = f;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget body = FutureBuilder<List<_SourceGroup>>(
      future: _future,
      builder: (BuildContext ctx, AsyncSnapshot<List<_SourceGroup>> snap) {
        final List<_SourceGroup> groups = snap.data ?? <_SourceGroup>[];
        // Prefer the site's own match total, so the number matches the row you
        // tapped. Summing the streams undercounts: sources that return nothing
        // right now still have viewers in that total.
        final int? watching =
            widget.matchItem.viewers ?? (snap.hasData ? groups.expand((_SourceGroup g) => g.streams).fold<int>(0, (int sum, StreamInfo s) => sum + (s.viewers ?? 0)) : null);
        final Widget header = _MatchHeader(match: widget.matchItem, watching: watching);

        if (snap.connectionState == ConnectionState.waiting && !(_quiet && snap.hasData)) {
          return ListView(children: <Widget>[header, const SizedBox(height: 120), const Center(child: CircularProgressIndicator())]);
        }
        if (snap.hasError) {
          return ListView(children: <Widget>[header, const SizedBox(height: 80), Center(child: Text(loadErrorText(snap.error)))]);
        }
        if (groups.isEmpty) {
          return ListView(children: <Widget>[header, const SizedBox(height: 80), const Center(child: Text('No streams available.'))]);
        }

        if (onTv) {
          final List<String> urls = <String>[for (final _SourceGroup g in groups) ...g.streams.map((StreamInfo s) => s.embedUrl)];
          _entryUrl = urls.contains(_lastPlayedUrl) ? _lastPlayedUrl : urls.first;
          WidgetsBinding.instance.addPostFrameCallback((_) => _takeFocus());
        }
        return ListView(
          padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
          children: <Widget>[
            header,
            for (final _SourceGroup g in groups) ...<Widget>[
              _SourceHeading(source: g.source, description: sourceDescriptions[g.source]),
              for (int i = 0; i < g.streams.length; i++)
                CardSegment(
                  first: i == 0,
                  last: i == g.streams.length - 1,
                  child: _StreamRow(
                    stream: g.streams[i],
                    lastPlayed: g.streams[i].embedUrl == _lastPlayedUrl,
                    quality: _qualities[g.streams[i].embedUrl],
                    failedAt: _failures[g.streams[i].embedUrl],
                    onTap: () => _play(g.streams[i], groups),
                    focusNode: onTv ? _nodes.putIfAbsent(g.streams[i].embedUrl, FocusNode.new) : null,
                    onLeft: widget.onLeft,
                  ),
                ),
            ],
          ],
        );
      },
    );

    if (widget.embedded) return body;
    return ScreenFrame(
      child: Scaffold(
        appBar: AppBar(title: const ScreenTitle('Streams')),
        // Clear of a landscape phone's camera cutout, as the app bar is.
        body: SafeArea(top: false, bottom: false, child: body),
      ),
    );
  }

  @override
  void dispose() {
    widget.enter?.removeListener(_takeFocus);
    for (final FocusNode n in _nodes.values) {
      n.dispose();
    }
    _hideNowPlaying();
    super.dispose();
  }

  Future<void> _showNowPlaying() async {
    try {
      await _nowPlaying.invokeMethod('show', <String, dynamic>{'title': widget.matchItem.title});
    } catch (_) {}
  }

  Future<void> _hideNowPlaying() async {
    try {
      await _nowPlaying.invokeMethod('hide');
    } catch (_) {}
  }

  Future<void> _ensureNotifPermission() async {
    if (Platform.isAndroid) {
      // Android 13+ only (notification runtime permission)
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
    }
  }
}

class _SourceGroup {
  _SourceGroup(this.source, this.streams);
  final String source;
  final List<StreamInfo> streams;
}

/// Both teams large with their badges, then LIVE, sport, start time and how
/// many are watching across every source.
class _MatchHeader extends StatelessWidget {
  const _MatchHeader({required this.match, required this.watching});
  final ApiMatch match;
  final int? watching;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<TeamInfo>? teams = orderedTeams(match);
    final TextStyle nameStyle = condensed(25, FontWeight.w600, color: cs.onSurface);
    final int total = watching ?? 0;
    final String meta = <String>[
      sportsNames[match.category] ?? match.category,
      matchTimeLabel(match),
      if (total > 0) '${formatViewers(total)} watching',
    ].join(' · ').toUpperCase();

    Widget line(Widget lead, String text, int maxLines) {
      return Row(
        children: <Widget>[
          lead,
          const SizedBox(width: 12),
          Expanded(child: Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: nameStyle)),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(onTv ? kTvCardRadius : 20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (teams != null) ...<Widget>[
            line(TeamBadge(badgeId: teams[0].badge, category: match.category, size: 36), teams[0].name, 2),
            const SizedBox(height: 10),
            line(TeamBadge(badgeId: teams[1].badge, category: match.category, size: 36), teams[1].name, 2),
          ] else
            line(PosterDisc(match: match, size: 44), match.title, 3),
          const SizedBox(height: 12),
          // On one baseline: LIVE and the smaller meta text are different faces,
          // and centring their boxes leaves the capitals at different heights.
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              if (isLiveNow(match)) ...<Widget>[const LiveTag(size: 15), const SizedBox(width: 10)],
              Expanded(child: Text(meta, style: TextStyle(fontSize: 12, letterSpacing: 0.8, color: cs.onSurfaceVariant))),
            ],
          ),
        ],
      ),
    );
  }
}

/// A source's name, with the site's description of it alongside.
class _SourceHeading extends StatelessWidget {
  const _SourceHeading({required this.source, this.description});
  final String source;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(source.toUpperCase(), style: condensed(17, FontWeight.w700, color: cs.onSurface, letterSpacing: 1.7)),
          const SizedBox(width: 12),
          if (description != null)
            Expanded(
              child: Text(description!, textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: cs.outline)),
            ),
        ],
      ),
    );
  }
}

class _StreamRow extends StatelessWidget {
  const _StreamRow({required this.stream, required this.lastPlayed, required this.quality, required this.failedAt, required this.onTap, this.focusNode, this.onLeft});
  final StreamInfo stream;
  final bool lastPlayed;
  final VoidCallback onTap;

  /// TV (see FocusInk).
  final FocusNode? focusNode;
  final VoidCallback? onLeft;

  /// What it measured when played, on a quiet second line; null if never played.
  final StreamQuality? quality;

  /// When it failed, if recently: said in the quality's place (see StreamFailures).
  final DateTime? failedAt;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    // The last-played stream picks up the accent and goes bold, viewer count
    // included, so nothing on its line is left in the old colour.
    final Color? accent = lastPlayed ? cs.primary : null;
    return Semantics(
      selected: lastPlayed,
      child: FocusInk(
        onTap: onTap,
        radius: kTvCardRadius,
        focusNode: focusNode,
        onLeft: onLeft,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: <Widget>[
              // HD and SD differ by one letter, so colour carries the difference.
              Container(
                width: 40,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: stream.hd ? hdColor(context) : sdColor(context), borderRadius: BorderRadius.circular(7)),
                child: Text(stream.hd ? 'HD' : 'SD', style: condensed(15, FontWeight.w700, color: theme.scaffoldBackgroundColor, letterSpacing: 0.6)),
              ),
              const SizedBox(width: 12),
              // Every row is two lines tall, as on the TV: a lone name sits
              // centered rather than the row growing when a quality arrives.
              Expanded(
                child: Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: <Widget>[
                    Visibility(
                      visible: false,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text('', style: condensed(19, FontWeight.w700)),
                          const Padding(padding: EdgeInsets.only(top: 2), child: Text('', style: TextStyle(fontSize: 12))),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: <Widget>[
                            Text('Stream ${stream.streamNo}', style: condensed(19, lastPlayed ? FontWeight.w700 : FontWeight.w500, color: accent ?? cs.onSurface)),
                            if (stream.language.isNotEmpty) ...<Widget>[
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(stream.language, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: accent ?? cs.onSurfaceVariant)),
                              ),
                            ],
                          ],
                        ),
                        if (failedAt != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(StreamFailures.note(failedAt!), style: TextStyle(fontSize: 12, color: failedColor(context))),
                          )
                        else if (quality != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(quality!.label, style: TextStyle(fontSize: 12, color: cs.outline)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (stream.viewers != null) ...<Widget>[const SizedBox(width: 12), ViewerCount(stream.viewers!, color: accent)],
            ],
          ),
        ),
      ),
    );
  }
}

// embed.st hands the WebView a valid HLS url, then its own player bootstrap
// bails out and paints "Remove sandbox attributes on the iframe tag" over the
// page. That url is bound to the page session, so it cannot be fetched from
// Dart -- but it plays fine inside this WebView. So we let the page fetch the
// url, then throw its player away and run our own <video> + hls.js on it.
const String _takeoverJs = r'''
(function () {
  if (window.__appPlayer) return;
  window.__appPlayer = { url: null, built: false, revealed: false };

  var HLS_SRC = "https://cdn.jsdelivr.net/npm/hls.js@1.5.17/dist/hls.min.js";
  var hls = null;
  var video = null;
  // Our own pinned hls.js. Where the page's player still runs (WebView2 on
  // Windows), it has put its own P2P-patched hls.js on window.Hls; built on
  // that one, fragment timings come out wrong and the live edge lands hours
  // past the buffer. So never use whatever window.Hls happens to be.
  var OurHls = null;
  var lastTime = -1;
  var stalledFor = 0;
  // When the video last played on (or was paused on purpose); see watch().
  var lastProgressAt = Date.now();
  // For measure(): the last few segments' sizes and lengths, and when it last
  // reported.
  var fragStats = [];
  var lastMeasure = 0;
  // Quality: the source's feeds, best first, and which is playing. Feeds that
  // line up are one master left to hls.js; separate ones (admin's) are
  // switched between here, by loading the other afresh at live (adapt()).
  var feeds = [];
  var cur = 0;
  var ownSwitching = false;
  // No lower feed of its own, but the game has an SD stream (ppv lists each
  // 540p copy as a stream of its own): the app switches to that instead
  // (down()). And the stream stepped down from, {bw, h}, offered back.
  var lowerStream = __LOWER__;
  var upStream = __UP_STREAM__;
  var askedLower = false;
  // When the picture froze for want of video (hls.js's stalls), for
  // stuttering().
  var stalls = [];
  var startedAt = 0;
  var slowRun = 0;
  // Offering the better feed (see adapt()): since when it's looked good
  // enough, how long it must, and when the last switch up was.
  var upOkSince = 0, upHold = __UP_HOLD_MS__, lastUpAt = 0, switchedAt = 0, offering = false;
  var weakTold = false;
  var slowStartTold = false;
  // How many times faster than it plays the last segment came (0: none yet).
  var lastRatio = 0;
  // Segment downloads under way (hedgedLoader), for inflight().
  var loading = [];
  // The stream's own frame rate, from the frames in each segment (see build());
  // 0 until one reads as a standard rate.
  var streamFps = 0;
  // Whether we have told the app to lift its spinner; whether we've since told
  // it we're stuck, and how many checks in a row have played on since.
  var announced = false;
  var toldStuck = false;
  var goodTicks = 0;
  // The playhead over the last 2 s, [when, where], for progress.
  var trail = [];
  var waitingFor = 0;
  // When we last recovered from a media error, pushed playback past a stuck
  // spot, and caught up with live (the error handler, watch(), catchUp()).
  var mediaRecoveredAt = 0;
  var forcedAt = 0;
  var caughtUpAt = 0;

  // Lift the app's spinner once, when there is something to see.
  function announce() {
    if (announced) return;
    announced = true;
    // The 20 s without progress counts from here, not from the start: a slow
    // first segment (23 s on a weak connection) otherwise read as stalled the
    // moment it began to play, and the app started it all over.
    lastProgressAt = Date.now();
    post("playing");
  }

  // The player's overlays, drawn here on Windows, where the web view is a
  // native window the app can't draw over (see PlayerWebView). The app keeps
  // all the logic and sends what to show (render()); this only draws it, in
  // the app's own sizes, fonts and colours, and sends clicks back ("ui:...").
  // Sizes are the app's logical pixels, scaled up with the window as the app
  // scales (WindowScale: the window's width over 1360).
  window.__appOverlay = (function () {
    var root = null, state = null, fontsCss = null, last = {};
    var CSS =
      ".r{position:fixed;left:0;top:0;transform-origin:0 0;pointer-events:none;" +
      "font-family:'Segoe UI',sans-serif;color:#fff;-webkit-font-smoothing:antialiased;user-select:none}" +
      "*{box-sizing:border-box;visibility:visible!important}" +
      ".f{transition:opacity 150ms}" +
      // Hidden things can't be clicked, their buttons included (a parent's
      // pointer-events doesn't reach a child that sets its own).
      ".off,.off *{pointer-events:none!important}.off{opacity:0}" +
      ".hit{pointer-events:auto;cursor:pointer;overflow:hidden}" +
      ".rip{position:absolute;border-radius:50%;background:rgba(255,255,255,.16);transform:scale(0);pointer-events:none;transition:transform 225ms cubic-bezier(.4,0,.2,1),opacity 200ms linear}" +
      ".ic{font-family:'MaterialIcons';font-weight:normal;font-style:normal;line-height:1;display:inline-block;-webkit-font-feature-settings:'liga'}" +
      // Alone in a round button the browser sets a glyph 0.12 em higher than
      // Flutter centres it (measured: the hamburger 2 px above its circle's
      // centre). Beside text (the pill, notes) it already lines up as Flutter's.
      ".ao-btn .ic{transform:translateY(.12em)}" +
      ".cd{font-family:'BarlowSemiCondensed',sans-serif;line-height:1.15}" +
      ".ao-bar{position:absolute;left:0;right:0;top:0;background:rgba(0,0,0,__OVERLAY__);padding:10px 16px;display:flex;align-items:center;gap:12px}" +
      ".ao-bar .m{flex:1;min-width:0}" +
      // The game's badges, bigger than on the cards (TitleDiscs).
      ".ao-bar .lg{display:flex;flex:none}.ao-bar .lg .ao-disc{width:32px;height:32px;padding:4px}.ao-bar .lg .ao-disc.poster{padding:0}.ao-bar .lg .ao-disc+.ao-disc{margin-left:-8px!important}" +
      // The viewer count, as the lists show it (ViewerCount).
      ".ao-bar .v{display:flex;align-items:center;gap:4px;font-size:19px;font-weight:600;font-variant-numeric:tabular-nums}" +
      ".ao-bar .t{font-size:19px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}" +
      ".ao-bar .s{font-size:12px;color:rgba(255,255,255,.7);margin-top:2px}" +
      ".ao-pill{position:absolute;bottom:16px;left:50%;transform:translateX(-50%);background:rgba(0,0,0,__OVERLAY__);border-radius:999px;padding:7px 16px 7px 12px;display:flex;align-items:center;gap:6px;font-size:13px;white-space:nowrap}" +
      ".ao-pill:hover,.ao-btn:hover{background-color:rgba(40,40,40,.85)}" +
      "#aoUp .ao-pill{transform:translateX(-100%)}#aoUp.mid .ao-pill{transform:translateX(-50%)}" +
      ".ao-note{position:absolute;bottom:24px;left:50%;transform:translateX(-50%);background:rgba(0,0,0,__OVERLAY__);border-radius:8px;padding:8px 14px;display:flex;align-items:center;gap:8px;font-size:13px;white-space:nowrap;transition:opacity 250ms}" +
      ".ao-row{position:absolute;left:0;right:0;bottom:0;background:rgba(0,0,0,__OVERLAY__);padding:10px 0 12px;pointer-events:auto;overflow-x:auto;scrollbar-width:none}" +
      ".ao-row::-webkit-scrollbar{display:none}" +
      ".ao-rowin{display:flex;align-items:flex-start;padding:0 12px;width:max-content}" +
      ".ao-sec .l{font-size:11px;letter-spacing:.8px;color:rgba(255,255,255,.6);height:14px;line-height:14px;margin:0 0 6px 2px}" +
      ".ao-cards{display:flex;gap:8px}" +
      ".ao-div{width:1px;height:96px;background:rgba(255,255,255,.24);margin:20px 12px 0}" +
      ".ao-card{width:150px;height:96px;border-radius:10px;background:rgba(43,47,54,.94);padding:9px;display:flex;flex-direction:column;border:1.5px solid transparent}" +
      ".ao-card:hover{border-color:#fff}" +
      ".ao-card .top{height:24px;display:flex;align-items:center}" +
      ".ao-card .tag{padding:1px 6px;border-radius:5px;font-size:14px;font-weight:700;letter-spacing:.5px;color:#000}" +
      ".ao-card .nm{margin-top:5px;font-size:15px;font-weight:600;overflow:hidden;display:-webkit-box;-webkit-box-orient:vertical}" +
      ".ao-card .dt{margin-top:auto;font-size:11px;line-height:1.3;color:rgba(255,255,255,.7);overflow:hidden;display:-webkit-box;-webkit-box-orient:vertical}" +
      ".ao-disc{width:24px;height:24px;border-radius:50%;background:#E6E8EE;padding:3px;display:flex;align-items:center;justify-content:center;overflow:hidden}" +
      ".ao-disc img{max-width:100%;max-height:100%}" +
      ".ao-disc.poster{padding:0}.ao-disc.poster img{width:100%;height:100%;max-width:none;max-height:none;object-fit:cover}" +
      ".ao-disc.poster{position:relative}.ao-disc.poster img.crop{position:absolute;object-fit:fill}" +
      ".ao-fab{position:absolute;right:16px;bottom:16px;display:flex;flex-direction:column-reverse;align-items:center;gap:5px}" +
      ".ao-btn{width:32px;height:32px;border-radius:50%;background:#000;display:flex;align-items:center;justify-content:center;box-shadow:0 3px 5px -1px rgba(0,0,0,.2),0 6px 10px 0 rgba(0,0,0,.14),0 1px 18px 0 rgba(0,0,0,.12)}" +
      ".ao-fab .c{transform:scale(0);pointer-events:none!important}" +
      ".ao-fab .c0{transition:transform 150ms ease}.ao-fab .c1{transition:transform 75ms ease}" +
      ".ao-fab.open .c{transform:scale(1);pointer-events:auto!important}.ao-fab.open .c1{transition-delay:75ms}";

    // Nothing of the site's may sit over the player: its ad scripts add a
    // transparent full-window layer (seen: div#dontfoid, z-index 2147483647)
    // that ate the first click on the overlay (to open an ad; blocked). Once
    // build() has the page, all it should hold is our video, this overlay and
    // the hidden frame that fetches fresh links.
    // Only once build() has run: before that the site's own player has to
    // run, to fetch the stream's link.
    var KEEP_OUT = "body>*:not(#appPlayer):not(#appFreeze):not(#appOverlay):not(iframe[name=appRelink]),html>*:not(head):not(body){display:none!important;pointer-events:none!important}";
    function keepOut() { return window.__appPlayer && window.__appPlayer.built ? KEEP_OUT : ""; }

    function esc(s) { return String(s == null ? "" : s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
    function icon(cp, size, color) { return "<span class='ic' style='font-size:" + size + "px;color:" + (color || "#fff") + "'>" + String.fromCharCode(cp) + "</span>"; }

    // In a shadow root, so the site's own styles (in force until build()
    // replaces its page) can't reach it: they centred the title for a moment.
    // Fonts are declared page-level (an @font-face in a shadow root isn't used).
    var host = null;
    function ensure() {
      if (root && host && host.isConnected) return;
      var ft = document.getElementById("appOverlayFonts");
      if (!ft) {
        ft = document.createElement("style");
        ft.id = "appOverlayFonts";
        ft.textContent = keepOut() + (fontsCss || "");
        (document.head || document.documentElement).appendChild(ft);
      }
      host = document.createElement("div");
      host.id = "appOverlay";
      host.style.cssText = "all:initial!important;position:fixed!important;left:0!important;top:0!important;width:0!important;height:0!important;" +
        "z-index:2147483647!important;visibility:visible!important;pointer-events:none!important;display:block!important";
      var sr = host.attachShadow({ mode: "open" });
      var st = document.createElement("style");
      st.textContent = CSS;
      sr.appendChild(st);
      root = document.createElement("div");
      root.className = "r";
      sr.appendChild(root);
      (document.body || document.documentElement).appendChild(host);
      root.addEventListener("pointerdown", function (e) {
        var t = e.target.closest ? e.target.closest(".hit") : null;
        if (!t) return;
        var r = t.getBoundingClientRect(), z = r.width / t.offsetWidth || 1;
        var x = (e.clientX - r.left) / z, y = (e.clientY - r.top) / z;
        var w = t.offsetWidth, h = t.offsetHeight;
        var d = 2 * Math.sqrt(Math.max(x, w - x) * Math.max(x, w - x) + Math.max(y, h - y) * Math.max(y, h - y));
        var rip = document.createElement("span");
        rip.className = "rip";
        rip.style.cssText = "left:" + (x - d / 2) + "px;top:" + (y - d / 2) + "px;width:" + d + "px;height:" + d + "px";
        if (getComputedStyle(t).position === "static") t.style.position = "relative";
        t.appendChild(rip);
        requestAnimationFrame(function () { rip.style.transform = "scale(1)"; });
        function done() {
          window.removeEventListener("pointerup", done, true);
          setTimeout(function () { rip.style.opacity = "0"; setTimeout(function () { rip.remove(); }, 220); }, 120);
        }
        window.addEventListener("pointerup", done, true);
      });
      root.addEventListener("click", function (e) {
        var t = e.target.closest ? e.target.closest("[data-ui]") : null;
        if (t) { e.stopPropagation(); post("ui:" + t.getAttribute("data-ui")); }
      });
      last = {};
      fit();
    }

    // As the app's WindowScale: lay out at most 1360 wide, scaled up to fill.
    function fit() {
      if (!root) return;
      var w = window.innerWidth, h = window.innerHeight, s = Math.max(1, w / 1360);
      root.style.width = (w / s) + "px";
      root.style.height = (h / s) + "px";
      root.style.transform = "scale(" + s + ")";
    }
    window.addEventListener("resize", fit);

    // One part of the overlay: rebuilt only when what it shows changes.
    function part(id, html, cls) {
      var el = root.querySelector("#" + id);
      if (!el) { el = document.createElement("div"); el.id = id; root.appendChild(el); }
      if (last[id] !== html) { el.innerHTML = html; last[id] = html; }
      if (cls !== undefined && el.className !== cls) el.className = cls;
      return el;
    }

    // A team's badge; a logo cut from a bigger picture (crop: left, top,
    // width, height as fractions of it) fills the disc.
    function badgeImg(b) {
      if (!b.crop) return "<img src='" + esc(b.url) + "'>";
      var c = b.crop;
      return "<img class='crop' src='" + esc(b.url) + "' style='width:" + 100 / c[2] + "%;height:" + 100 / c[3] + "%;left:" + -100 * c[0] / c[2] + "%;top:" + -100 * c[1] / c[3] + "%'>";
    }

    // A game's badges, overlapped (its poster in a disc without two teams, else
    // its sport's icon): the recents cards and the title bar.
    function discs(c) {
      return c.badges ? c.badges.map(function (b, k) { return "<span class='ao-disc" + (b && b.crop ? " poster" : "") + "' style='" + (k ? "margin-left:-6px" : "") + "'>" + (b ? badgeImg(b) : icon(c.sportIcon, 15, "#55585F")) + "</span>"; }).join("")
        : (c.poster ? "<span class='ao-disc poster'><img src='" + esc(c.poster) + "'></span>" : "<span class='ao-disc'>" + icon(c.sportIcon, 15, "#55585F") + "</span>");
    }

    function card(c, i, kind) {
      var top = c.tag
        ? "<span class='tag cd' style='background:" + c.tagColor + "'>" + esc(c.tag) + "</span>"
        : discs(c);
      var lines = c.detailLines || 1;
      var detail = (c.warning ? "<span style='color:" + c.warningColor + "'>" + esc(c.warning) + "</span>" + (c.detail ? " · " : "") : "") + esc(c.detail);
      return "<div class='ao-card hit' data-ui='" + kind + ":" + i + "'><div class='top'>" + top + "</div>" +
        "<div class='nm cd' style='-webkit-line-clamp:" + (lines > 1 ? 1 : 2) + "'>" + esc(c.title) + "</div>" +
        "<div class='dt' style='-webkit-line-clamp:" + lines + "'>" + detail + "</div></div>";
    }

    function draw() {
      if (!state) return;
      ensure();
      var s = state;
      // Spinners, status and "unavailable" are the app's own: the page is
      // only in place over a playing stream (see _reveal), so this draws only
      // what sits over a video.
      part("aoBar", "<div class='ao-bar'><div class='lg'>" + discs(s.discs) + "</div><div class='m'><div class='t cd'>" + esc(s.title) + "</div><div class='s'>" + esc(s.subtitle) + "</div></div>" +
        (s.viewers ? "<div class='v cd'>" + icon(s.icons.viewers, 17, "rgba(255,255,255,.7)") + "<span>" + esc(s.viewers) + "</span></div>" : "") + "</div>", "f" + (s.chrome ? "" : " off"));
      part("aoPill", s.pill ? "<div class='ao-pill hit' data-ui='pill'>" + icon(s.icons.pill, 17) + "<span>" + esc(s.pillLabel) + "</span></div>" : "", "f" + (s.chrome ? "" : " off"));
      // The better feed on offer: left of the Streams pill, which stays put;
      // the first time, "1080p available" by itself where the notes go.
      var up = part("aoUp", s.up ? "<div class='ao-pill hit' data-ui='up'>" + icon(s.icons.up, 17) + "<span>" + esc(s.up.label) + "</span></div>" : "", "f" + (s.up && s.up.shown ? "" : " off") + (s.pill ? "" : " mid"));
      var pillEl = s.pill ? root.querySelector("#aoPill .ao-pill") : null, upEl = up.firstChild;
      if (upEl) upEl.style.left = pillEl ? "calc(50% - " + (pillEl.offsetWidth / 2 + 8) + "px)" : "50%";
      part("aoUpNote", s.up && !s.up.shown ? "<div class='ao-pill hit' data-ui='up'>" + icon(s.icons.up, 17) + "<span>" + esc(s.up.long) + "</span></div>" : "", "f" + (s.up && s.up.popup ? "" : " off"));
      part("aoNote", s.note ? "<div class='ao-note'>" + icon(s.note.icon, 16) + "<span>" + esc(s.note.text) + "</span></div>" : "");
      var row = "";
      if (s.row) {
        var secs = [];
        if (s.row.streams.length) secs.push("<div class='ao-sec'><div class='l'>" + esc(s.row.thisLabel) + "</div><div class='ao-cards'>" + s.row.streams.map(function (c, i) { return card(c, i, "stream"); }).join("") + "</div></div>");
        if (s.row.streams.length && s.row.recent.length) secs.push("<div class='ao-div'></div>");
        if (s.row.recent.length) secs.push("<div class='ao-sec'><div class='l'>" + esc(s.row.recentLabel) + "</div><div class='ao-cards'>" + s.row.recent.map(function (c, i) { return card(c, i, "recent"); }).join("") + "</div></div>");
        row = "<div class='ao-row'><div class='ao-rowin'>" + secs.join("") + "</div></div>";
      }
      // Fading out with the title bar when it goes by itself (rowFading).
      part("aoRow", row, "f" + (s.rowFading ? " off" : ""));
      var fab = "";
      if (s.menu) {
        // The hamburger at the size the app's SpeedDial really draws it: a
        // 56 px button shrunk to 32, its 22 px icon with it (measured on the
        // old desktop app: 13 x 8 px of lines in a 45 px circle at 1.41x).
        fab = "<div class='ao-fab'><div class='ao-btn hit' data-ui='menu'>" + icon(s.icons.menu, 22 * 32 / 56) + "</div>" +
          "<div class='ao-btn hit c c0' data-ui='mute'>" + icon(s.menu.muted ? s.icons.volumeOff : s.icons.volumeOn, 18) + "</div>" +
          "<div class='ao-btn hit c c1' data-ui='refresh'>" + icon(s.icons.refresh, 18) + "</div></div>";
      }
      var fabEl = part("aoFab", fab, "f" + (s.chrome ? "" : " off"));
      if (fabEl.firstChild) fabEl.firstChild.classList.toggle("open", !!(s.menu && s.menu.open));
      document.documentElement.style.cursor = s.hideCursor ? "none" : "";
    }

    return {
      render: function (s) { state = s; draw(); },
      // The app's fonts (Barlow Semi Condensed, Material Icons), once per page.
      fonts: function (css) { fontsCss = css; var ft = document.getElementById("appOverlayFonts"); if (ft) ft.textContent = keepOut() + css; draw(); },
      // After build() replaced the document: everything again.
      redraw: function () { root = null; host = null; draw(); },
      // A click on the overlay isn't a click on the video.
      owns: function (e) {
        var path = e.composedPath ? e.composedPath() : [];
        for (var i = 0; i < path.length; i++) {
          var c = path[i].classList;
          if (c && (c.contains("hit") || c.contains("ao-row"))) return true;
        }
        return false;
      }
    };
  })();

  function post(msg) {
    // The app puts its spinner up for these; say when it plays on (watch()).
    if (msg === "stalled" || msg === "fatal") { toldStuck = true; goodTicks = 0; }
    // What we tell the app about the stream, for the log (not the chatter:
    // pointer moves, keys, quality readings, log lines themselves).
    if (!/^(pointer|key:|quality:|log:)/.test(msg)) log("tell app: " + msg);
    try { AppPlayer.postMessage(msg); } catch (e) {}
  }

  // What the player does about trouble, for the app's log (adb logcat), and
  // the page's console (desktop has no log to read; see DESIGN_NOTES Debugging).
  // The last few hundred lines, in memory, for looking back over the debug
  // port on desktop (it has no log to read; see DESIGN_NOTES Debugging).
  var history = window.__appLog = [];
  function log(msg) {
    history.push(new Date().toISOString().slice(11, 23) + " " + msg);
    if (history.length > 300) history.shift();
    post("log:" + msg);
    try { console.log("[player] " + msg); } catch (e) {}
  }

  // hls.js's own segment downloader, plus a second copy of any download that
  // has gone quiet (still running after 4 s, nothing new for a second);
  // whichever finishes first is used, as on the Roku. These
  // sources' servers sometimes sit on a request (seen: ~11 s for a 6 s
  // segment) while a fresh one comes straight back, and hls.js fetches one
  // segment at a time, so one stuck request was enough to pause playback.
  // Everything else (retries, timeouts, quality) stays hls.js's.
  // Requests for the link hls.js was given, sent to the fresh one once that
  // link has died (see linkFailing): hls.js never knows the link changed, so it
  // carries on with its buffer and timeline. (Handing it the new link instead
  // restarted both: a 12 s freeze and a jump back, tested 2026-10-11.)
  var hlsSrc = null, linkTo = null, restartTimer = null;
  // The newest segment the playlist has listed, and when it last grew.
  var lastEndSN = -1, lastAdvanceAt = 0;
  function dirOf(u) { return u.slice(0, u.lastIndexOf("/") + 1); }
  function relinked(u) {
    if (!linkTo || !hlsSrc) return u;
    if (u === hlsSrc) return linkTo;
    var from = dirOf(hlsSrc);
    return u.indexOf(from) === 0 ? dirOf(linkTo) + u.slice(from.length) : u;
  }
  // The playlist hls.js gets keeps the last 45 s of segments, not just the few
  // the source lists (admin lists its last 4: 12 s with 3 s segments), and
  // hls.js aims 18 s behind live (or 3 segments, if longer). With only 3 s
  // segments it held ~9 s, and a playlist standing still 11-13 s froze the
  // picture (four times on 2026-10-18); and with nothing listed further back,
  // a player that fell behind in a stall jumped to live, losing what it had
  // banked. The source's servers still have a segment minutes after it leaves
  // the list (as the TV's proxy relies on, see StreamTask's longerWindow).
  // Per playlist, through fresh links (relinked maps the old ones). Starts over
  // when segments were missed (a gap in the numbering) or it restarts, and
  // leaves alone playlists this doesn't follow (keys, maps, byte ranges, an end).
  var lists = {}, refused = {};
  function longerList(key, text, base) {
    if (text.indexOf("#EXTINF") < 0) return text;
    var q = /#EXT-X-MEDIA-SEQUENCE:(\d+)/.exec(text);
    if (!q || /#EXT-X-(ENDLIST|KEY|MAP|BYTERANGE)/.test(text)) { delete lists[key]; return text; }
    var seq = parseInt(q[1], 10);
    var ds = /#EXT-X-DISCONTINUITY-SEQUENCE:(\d+)/.exec(text);
    var t = /#EXT-X-TARGETDURATION:(\d+)/.exec(text);
    if (t && hls) hls.config.liveSyncDurationCount = Math.max(3, Math.ceil(18 / Math.max(1, parseInt(t[1], 10))));
    var header = [], items = [], tags = [];
    text.split("\n").forEach(function (raw) {
      var line = raw.trim();
      if (!line) return;
      if (line.charAt(0) !== "#") {
        var d = 0, disc = false;
        tags.forEach(function (x) {
          if (x.indexOf("#EXTINF:") === 0) d = parseFloat(x.slice(8)) || 0;
          if (x === "#EXT-X-DISCONTINUITY") disc = true;
        });
        items.push({ lines: tags.concat([new URL(line, base).href]), dur: d, disc: disc });
        tags = [];
      } else if (!items.length && !tags.length && !/^#EXTINF|^#EXT-X-(DISCONTINUITY$|PROGRAM-DATE-TIME|GAP|BITRATE)/.test(line)) {
        header.push(line);
      } else {
        tags.push(line);
      }
    });
    if (!items.length) return text;
    var w = lists[key];
    if (w && seq > w.next) log("playlist: missed " + (seq - w.next) + " segment(s); listing afresh");
    if (w && (seq > w.next || seq + items.length < w.next - 100)) w = null;
    if (!w) w = { items: [], next: seq };
    items.forEach(function (it, i) {
      if (seq + i < w.next) {
        // Its tags as the source has them now: the clock (program date time)
        // goes on whichever segment the source lists first.
        w.items.forEach(function (k) { if (k.seq === seq + i) k.lines = it.lines; });
        return;
      }
      it.seq = seq + i;
      w.items.push(it);
      w.next = it.seq + 1;
    });
    var total = 0;
    w.items.forEach(function (it) { total += it.dur; });
    while (w.items.length > 1 && total - w.items[0].dur >= 45) total -= w.items.shift().dur;
    lists[key] = w;
    // Each discontinuity still listed that the source has dropped was counted
    // in its discontinuity sequence: back out of it.
    var dseq = ds ? parseInt(ds[1], 10) : 0;
    w.items.forEach(function (it) { if (it.seq < seq && it.disc) dseq--; });
    if (dseq < 0) return text;
    var out = header.map(function (l) {
      if (l.indexOf("#EXT-X-MEDIA-SEQUENCE:") === 0) return "#EXT-X-MEDIA-SEQUENCE:" + w.items[0].seq;
      if (l.indexOf("#EXT-X-DISCONTINUITY-SEQUENCE:") === 0) return "#EXT-X-DISCONTINUITY-SEQUENCE:" + dseq;
      return l;
    });
    w.items.forEach(function (it) { Array.prototype.push.apply(out, it.lines); });
    return out.join("\n") + "\n";
  }

  // Playlist requests under way, for relink() to send again on a fresh link.
  var playlistLoads = [];
  function relinkedLoader(Base) {
    function Relinked(config) {
      this.config = config;
      this.inner = new Base(config);
      this.stats = this.inner.stats;
      this.context = null;
      this.gen = 0;
    }
    function done(self) {
      var i = playlistLoads.indexOf(self);
      if (i !== -1) playlistLoads.splice(i, 1);
    }
    Relinked.prototype.load = function (context, loaderConfig, callbacks) {
      this.key = context.url;
      this.loaderConfig = loaderConfig;
      this.callbacks = callbacks;
      this.context = context;
      if (playlistLoads.indexOf(this) === -1) playlistLoads.push(this);
      this.start();
    };
    // Each attempt answers only while it's the latest (again() drops one).
    Relinked.prototype.start = function () {
      var self = this, gen = ++self.gen, key = self.key, callbacks = self.callbacks;
      self.context.url = relinked(key);
      function latest() { return gen === self.gen; }
      var cbs = {
        onSuccess: function (response, stats, ctx, details) {
          if (!latest()) return;
          done(self);
          if (response && typeof response.data === "string") {
            try { response.data = longerList(key, response.data, response.url || ctx.url); } catch (e) {}
          }
          callbacks.onSuccess(response, stats, ctx, details);
        },
        onError: function (a, b, c, d) { if (latest()) { done(self); callbacks.onError(a, b, c, d); } },
        onTimeout: function (a, b, c) { if (latest()) { done(self); callbacks.onTimeout(a, b, c); } },
      };
      if (callbacks.onProgress) cbs.onProgress = function (a, b, c, d) { if (latest()) callbacks.onProgress(a, b, c, d); };
      if (callbacks.onAbort) cbs.onAbort = function (a, b, c) { if (latest()) { done(self); callbacks.onAbort(a, b, c); } };
      self.inner.load(self.context, self.loaderConfig, cbs);
      self.stats = self.inner.stats;
    };
    // Still waiting on an old link: drop that request and ask the fresh one.
    Relinked.prototype.again = function () {
      if (playlistLoads.indexOf(this) === -1 || relinked(this.key) === this.context.url) return;
      var old = this.inner;
      this.gen++;
      try { old.abort(); } catch (e) {}
      this.inner = new Base(this.config);
      log("playlist asked again on the fresh link");
      this.start();
    };
    Relinked.prototype.abort = function () { done(this); this.inner.abort(); };
    Relinked.prototype.destroy = function () { done(this); this.inner.destroy(); };
    Relinked.prototype.getCacheAge = function () { return this.inner.getCacheAge ? this.inner.getCacheAge() : null; };
    Relinked.prototype.getResponseHeader = function (n) { return this.inner.getResponseHeader ? this.inner.getResponseHeader(n) : null; };
    return Relinked;
  }

  function hedgedLoader(Base) {
    function Hedged(config) {
      this.config = config;
      this.first = new Base(config);
      this.second = null;
      this.stats = this.first.stats;
      this.context = null;
      this.callbacks = null;
      this.settled = false;
      this.timer = null;
    }
    Hedged.prototype.load = function (context, loaderConfig, callbacks) {
      var self = this;
      var running = 0;
      context.url = relinked(context.url);
      self.context = context;
      self.callbacks = callbacks;
      loading.push(self);
      function start(loader) {
        running++;
        var cb = {
          onSuccess: function (response, stats, ctx, details) {
            if (self.settled) return;
            self.settle(loader);
            // The winner's timings, so the quality logic sees the real speed.
            if (stats !== self.stats) for (var k in stats) self.stats[k] = stats[k];
            if (loader === self.second) log("segment: the second copy won");
            // The stream's own frame rate (see tsFps), until one reads as a
            // standard rate. Here, while the segment is still ours: hls.js hands
            // it to its worker before it reports it loaded.
            if (!(streamFps > 0) && response && response.data) {
              streamFps = tsFps(new Uint8Array(response.data));
              if (streamFps > 0) log("frame rate " + streamFps);
            }
            if (response && response.data) {
              try { noteAudio(new Uint8Array(response.data), ctx && ctx.frag); } catch (e) {}
            }
            callbacks.onSuccess(response, self.stats, ctx, details);
          },
          // A copy failing only counts once the other has too.
          onError: function (error, ctx, details) {
            if (self.settled || --running > 0) return;
            self.settle(null);
            callbacks.onError(error, ctx, details, self.stats);
          },
          onTimeout: function (stats, ctx, details) {
            if (self.settled || --running > 0) return;
            self.settle(null);
            callbacks.onTimeout(self.stats, ctx, details);
          },
        };
        if (callbacks.onProgress) {
          cb.onProgress = function (stats, ctx, data, details) {
            if (!self.settled && loader === self.first) callbacks.onProgress(self.stats, ctx, data, details);
          };
        }
        loader.load(context, loaderConfig, cb);
      }
      start(self.first);
      // Only a download that has gone quiet (nothing new in the last second)
      // gets a second copy. One that's slow but still arriving is just a slow
      // connection, where a second copy would only split the same bandwidth
      // (and use more data on a phone).
      var lastBytes = -1;
      var stuckMs = __STUCK_MS__;
      function check() {
        if (self.settled) return;
        var got = self.first.stats.loaded || 0;
        if (got === lastBytes) {
          log("segment stuck after " + ((performance.now() - self.first.stats.loading.start) / 1000).toFixed(1) + "s: starting a second copy");
          self.second = new Base(self.config);
          self.secondAt = performance.now();
          start(self.second);
          return;
        }
        lastBytes = got;
        self.timer = setTimeout(check, 1000);
      }
      self.timer = setTimeout(function () {
        lastBytes = self.first.stats.loaded || 0;
        self.timer = setTimeout(check, 1000);
      }, stuckMs - 1000);
    };
    // Stop the timer and every copy but the winner.
    Hedged.prototype.settle = function (winner) {
      this.settled = true;
      var at = loading.indexOf(this);
      if (at >= 0) loading.splice(at, 1);
      clearTimeout(this.timer);
      var all = [this.first, this.second];
      for (var i = 0; i < all.length; i++) {
        if (all[i] && all[i] !== winner) { try { all[i].abort(); } catch (e) {} }
      }
    };
    Hedged.prototype.abort = function () {
      if (this.settled) return;
      this.settle(null);
      this.stats.aborted = true;
      var cb = this.callbacks;
      if (cb && cb.onAbort) cb.onAbort(this.stats, this.context, null);
    };
    Hedged.prototype.destroy = function () {
      this.settle(null);
      this.callbacks = null;
      try { this.first.destroy(); } catch (e) {}
      if (this.second) { try { this.second.destroy(); } catch (e) {} }
    };
    Hedged.prototype.getCacheAge = function () {
      return this.first.getCacheAge ? this.first.getCacheAge() : null;
    };
    Hedged.prototype.getResponseHeader = function (name) {
      return this.first.getResponseHeader ? this.first.getResponseHeader(name) : null;
    };
    return Hedged;
  }

  // The Flutter-side cover is composited over a platform view, which lets the
  // page through for about a frame. Blanking it from inside the page as well
  // means the notice is never painted at all.
  function hidePage() {
    try {
      if (document.getElementById("appHide")) return;
      var st = document.createElement("style");
      st.id = "appHide";
      st.textContent = "html{visibility:hidden!important;background:#000!important}";
      (document.head || document.documentElement).appendChild(st);
    } catch (e) {}
  }

  function showPage() {
    try {
      var st = document.getElementById("appHide");
      if (st && st.parentNode) st.parentNode.removeChild(st);
    } catch (e) {}
  }

  // The mouse moving over the video, or a tap on it: the app shows its title
  // bar for a moment. (The page, not the app, gets these over the video.)
  // A tap or click is told apart from the mouse just moving: it also closes the
  // app's streams row.
  var lastPointer = 0;
  function pointer() {
    var now = Date.now();
    if (now - lastPointer < 300) return;
    lastPointer = now;
    post("pointer");
  }
  window.addEventListener("pointermove", function (e) { if (e.pointerType === "mouse") pointer(); }, true);
  window.addEventListener("pointerdown", function (e) {
    if (window.__appOverlay && window.__appOverlay.owns(e)) return;
    post("pointer:down");
  }, true);

  // On desktop the web view keeps keyboard focus once clicked, so the app
  // never sees its shortcuts; pass them on.
  window.addEventListener("keydown", function (e) {
    if (e.repeat || e.ctrlKey || e.altKey || e.metaKey) return;
    var k = e.key.length === 1 ? e.key.toLowerCase() : e.key;
    if (k === "Escape" || k === "m" || k === "f") { e.preventDefault(); post("key:" + k); }
  }, true);

  // A page that's hidden, even for a moment, has its video paused by the
  // browser, and nothing played it again: going fullscreen on desktop hides
  // the page for ~3 ms while the window loses its frame, and the picture froze
  // there. It plays on once the page is back. (Paused while shown, see
  // playOnAfterPause: nobody can pause it in the app either.)
  var pausedHidden = false;
  // When the page was last shown again (performance.now()): see judging().
  var shownAt = 0;
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) {
      shownAt = performance.now();
      lastLinkErrorAt = 0;
    }
    if (document.hidden || !video || !video.paused || !pausedHidden) return;
    pausedHidden = false;
    log("paused while the page was hidden: playing on");
    video.play().catch(function () {});
  });

  // Back online after a dead zone: the app reloads straight away rather than
  // waiting for its next retry.
  window.addEventListener("online", function () {
    relink("back online", true);
    post("online");
  });
  // For the app, which sees the network come back more reliably than the
  // page's "online" event does (it didn't fire on the emulator).
  window.__appPlayer.relink = function () { relink("back online", true); };
  // The game is over (the app's _showEnded): no more loading, and nothing
  // left to play on by itself. A new page builds a new player.
  window.__appPlayer.stop = function () {
    window.__appPlayer.stopped = true;
    if (hls) { try { hls.destroy(); } catch (e) {} }
    hls = null;
    if (video) { video.pause(); video.removeAttribute("src"); video.load(); }
    log("stopped: the game has ended");
  };

  hidePage();
  // The page can replace its own <head>; keep the blanking in place until we
  // decide what to do.
  setInterval(function () { if (!window.__appPlayer.built && !window.__appPlayer.revealed) hidePage(); }, 100);

  // The page requests the playlist itself; we read it back off the resource
  // timeline, which works however late we are injected. The first one: where
  // the page's own player runs (WebView2), it goes on to fetch the quality it
  // picked, and taking that last one pinned us to its choice (see build()).
  function findUrl() {
    try {
      var e = performance.getEntriesByType("resource");
      for (var i = 0; i < e.length; i++) {
        if (e[i].name.indexOf(".m3u8") !== -1) return e[i].name;
      }
    } catch (err) {}
    return null;
  }

  function loadHls() {
    return new Promise(function (res, rej) {
      if (OurHls) return res();
      var el = document.createElement("script");
      el.src = HLS_SRC;
      el.onload = function () { OurHls = window.Hls; res(); };
      el.onerror = function () { rej(new Error("hls.js failed to load")); };
      (document.head || document.documentElement).appendChild(el);
    });
  }

  function isBuffered(t) {
    for (var i = 0; i < video.buffered.length; i++) {
      if (t >= video.buffered.start(i) && t <= video.buffered.end(i)) return true;
    }
    return false;
  }

  // Start of the first buffered stretch after t, or -1.
  function nextBufferedStart(t) {
    for (var i = 0; i < video.buffered.length; i++) {
      if (video.buffered.start(i) > t) return video.buffered.start(i);
    }
    return -1;
  }

  // These are live feeds, so being anywhere but the live edge is a bug. Only
  // ever forward: a jump back replays what was just seen, and a stream stuck at
  // one spot would then play the same seconds over and over. True if it moved.
  function toLiveEdge() {
    if (!video) return false;
    try {
      var now = video.currentTime;
      var b = video.buffered;
      var to = -1;
      // Some feeds carry timestamps that throw hls.js's live position off (it
      // has pointed hours past the buffer, or back into stale data), so only
      // trust it once there is a buffer to check it against.
      if (hls && hls.liveSyncPosition > 0 && (b.length === 0 || isBuffered(hls.liveSyncPosition))) {
        to = hls.liveSyncPosition;
      } else if (b.length) {
        var last = b.length - 1;
        to = Math.max(b.start(last), b.end(last) - 3);
      } else if (video.seekable.length) {
        to = Math.max(0, video.seekable.end(video.seekable.length - 1) - 1);
      }
      if (to > now + 0.5) {
        video.currentTime = to;
        return true;
      }
    } catch (e) {}
    return false;
  }

  // Fallen well behind live while playing on (a network blip it got over by
  // itself, or the app coming back from the background): rejoin live.
  // hls.latency is how far behind the playlist's edge we are; on feeds whose
  // timestamps throw that off it reads absurd values, so only act on a
  // plausible one.
  function catchUp() {
    if (!hls || !hls.targetLatency || Date.now() - caughtUpAt < 10000) return;
    var behind = hls.latency - hls.targetLatency;
    // Only to video that's here: on a slow connection, jumping to where live
    // will be leaves nothing to play, and it jumped again every 10 s.
    if (behind > 12 && behind < 120 && hls.liveSyncPosition > video.currentTime && isBuffered(hls.liveSyncPosition)) {
      caughtUpAt = Date.now();
      log("behind live by " + Math.round(behind) + "s, catching up");
      video.currentTime = hls.liveSyncPosition;
    }
  }

  // For the app, when it comes back from the background.
  window.__appPlayer.toLive = function () {
    if (!video) return false;
    toLiveEdge();
    catchUp();
    video.play().catch(function () {});
    return true;
  };

  // Muted only if the viewer muted it (the app's toggle, kept in
  // __appWantMuted): a new player, as for a switch to another feed, came up
  // with sound whatever they had chosen (2026-10-18).
  // The app has no pause (not on the screen, not in picture-in-picture, not in
  // a notification), so a pause while it's shown is the system's: Android Auto
  // taking the sound as it connects, and again as it shuts down, had WebView
  // pause the stream on the phone and let go of the sound for good, so it
  // stayed paused (2026-10-19, at both ends of a drive, twice). A second on,
  // if it's still paused and still shown, it plays on.
  function playOnAfterPause() {
    setTimeout(function () {
      if (!video || !video.paused || document.hidden || window.__appPlayer.stopped) return;
      log("paused by the system: playing on");
      video.play().catch(function () {});
    }, 1000);
  }

  function play() {
    video.muted = !!window.__appWantMuted;
    // Said as it starts, not only on a change (a new player starting with
    // sound isn't one): the app's icon said muted over a playing game after a
    // switch, the last player having been muted by the browser.
    post(video.muted ? "muted" : "unmuted");
    video.play().catch(function () {
      // Autoplay with sound refused: fall back to muted so something shows.
      video.muted = true;
      video.play().catch(function () {});
    });
  }

  // Where the page's own player did start, it keeps streaming into a detached
  // video after we replace the page, doubling the download. Shut it down.
  function stopPagePlayer() {
    try { if (typeof jwplayer === "function") jwplayer().remove(); } catch (e) {}
  }

  function build(url) {
    stopPagePlayer();
    // No tap highlight, selection or long-press menu: a tap (or the start of
    // Android's back swipe) otherwise flashed a big blue box over the video.
    document.documentElement.innerHTML =
      "<head><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" +
      "<style>*{-webkit-tap-highlight-color:transparent;-webkit-user-select:none;user-select:none;" +
      "-webkit-touch-callout:none;outline:none}</style></head><body></body>";
    // Exactly the screen and no more: the video sat on a line of text, 4 px
    // taller than the screen, and the page could be scrolled by that much.
    document.documentElement.style.cssText = "margin:0;padding:0;height:100%;overflow:hidden;overscroll-behavior:none;background:#000";
    document.body.style.cssText = "margin:0;padding:0;background:#000;overflow:hidden";

    video = document.createElement("video");
    video.id = "appPlayer";
    video.autoplay = true;
    video.playsInline = true;
    video.setAttribute("playsinline", "");
    video.style.cssText = "display:block;width:100vw;height:100vh;object-fit:contain;background:#000";
    // Without a poster, Android's WebView paints a big grey play button until
    // the first frame arrives. A transparent one leaves the black background.
    video.poster = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";
    video.addEventListener("playing", announce);
    // How long each freeze for want of video lasted: only its start was
    // logged (hls.js's stall), so a freeze of 1 s and one of 15 s looked the
    // same, and the TV and desktop couldn't be compared (2026-11-01).
    var frozeAt = 0, frozeSeek = false;
    video.addEventListener("waiting", function () {
      if (!announced || frozeAt) return;
      frozeAt = Date.now();
      frozeSeek = video.seeking;
    });
    video.addEventListener("seeking", function () { if (frozeAt) frozeSeek = true; });
    video.addEventListener("playing", function () {
      if (!frozeAt) return;
      var ms = Date.now() - frozeAt;
      frozeAt = 0;
      if (ms >= 300) log("froze " + (ms / 1000).toFixed(1) + " s" + (frozeSeek ? " (with a jump)" : ""));
    });
    document.body.appendChild(video);
    // A freeze mid-game: the picture dimmed with a spinner over it, as the TV
    // shows one, once it has lasted freezeSpinnerMs (shorter ones pass
    // unnoticed); gone the moment it plays. A frozen frame with nothing on it
    // looked dead ("stuck on a static frame for a long time", 2026-11-12). The
    // app's own spinner, at its size (36 px, scaled with the window as the
    // overlay is), under the overlay. Before it first plays, the app's start
    // screen is up instead.
    var freeze = document.createElement("div");
    freeze.id = "appFreeze";
    freeze.style.cssText = "position:fixed;left:0;top:0;width:100vw;height:100vh;display:none;align-items:center;justify-content:center;" +
      "background:rgba(0,0,0,__FREEZE_DIM__);pointer-events:none;z-index:1";
    var spin = Math.round(36 * Math.max(1, window.innerWidth / 1360));
    freeze.innerHTML = "<style>@keyframes afr{to{transform:rotate(360deg)}}" +
      "@keyframes afd{0%{stroke-dasharray:1,100;stroke-dashoffset:0}50%{stroke-dasharray:70,100;stroke-dashoffset:-15}100%{stroke-dasharray:70,100;stroke-dashoffset:-99}}</style>" +
      "<svg viewBox='0 0 36 36' style='width:" + spin + "px;height:" + spin + "px;animation:afr 1.4s linear infinite'>" +
      "<circle cx='18' cy='18' r='16' fill='none' stroke='#fff' stroke-width='4' stroke-linecap='butt' style='animation:afd 1.4s ease-in-out infinite'/></svg>";
    document.body.appendChild(freeze);
    var freezeTimer = null;
    function unfreeze() {
      clearTimeout(freezeTimer);
      freezeTimer = null;
      freeze.style.display = "none";
    }
    video.addEventListener("waiting", function () {
      if (!announced || freezeTimer || freeze.style.display !== "none") return;
      freezeTimer = setTimeout(function () {
        freezeTimer = null;
        if (video.readyState < 3) freeze.style.display = "flex";
      }, __FREEZE_MS__);
    });
    video.addEventListener("playing", unfreeze);
    // Playing on without a "playing" (a stall that clears by itself can skip it).
    video.addEventListener("timeupdate", function () {
      if (freeze.style.display !== "none" && !video.paused && video.readyState >= 3) unfreeze();
    });
    video.addEventListener("volumechange", function () {
      post(video.muted ? "muted" : "unmuted");
    });
    // Paused while the page was hidden: the browser's doing, not the viewer's
    // (see visibilitychange). Paused while it's shown: see playOnAfterPause.
    video.addEventListener("pause", function () {
      pausedHidden = document.hidden;
      if (!document.hidden) playOnAfterPause();
    });

    if (hls) { try { hls.destroy(); } catch (e) {} }
    hlsSrc = url;
    linkTo = null;
    // Not low-latency HLS, and these feeds carry ad discontinuities, so keep a
    // real buffer rather than hugging the edge.
    hls = new OurHls({
      liveSyncDurationCount: 3,
      backBufferLength: 30,
      // Segments only (playlists are small and refetched anyway).
      fLoader: hedgedLoader(OurHls.DefaultConfig.loader),
      pLoader: relinkedLoader(OurHls.DefaultConfig.loader),
    });
    hls.loadSource(url);
    hls.attachMedia(video);
    hls.on(OurHls.Events.MANIFEST_PARSED, function () { toLiveEdge(); play(); });
    // A playlist that loads but has nothing new for three segments' time (10 s
    // at least): the source's server may have stalled while others carry on,
    // and a fresh link often lands on another. (The TV's spinners on
    // 2026-10-11 were admin's playlist standing still for 20-40 s.)
    lastEndSN = -1;
    lastAdvanceAt = Date.now();
    hls.on(OurHls.Events.LEVEL_LOADED, function (_, d) {
      var ps = d.stats && d.stats.loading;
      if (ps && ps.end - ps.start < 1500) answeredAt = Date.now();
      var det = d.details;
      if (!det || !det.live) return;
      var now = Date.now();
      if (det.endSN > lastEndSN) { lastEndSN = det.endSN; lastAdvanceAt = now; return; }
      if (now - lastAdvanceAt > Math.max(3 * det.targetduration * 1000, 10000)) relink("playlist not moving for " + Math.round((now - lastAdvanceAt) / 1000) + " s", false);
    });
    fragStats = [];
    lastMeasure = 0;
    streamFps = 0;
    hls.on(OurHls.Events.FRAG_LOADED, function (_, d) {
      try {
        var bytes = (d.payload && d.payload.byteLength) || (d.frag.stats && d.frag.stats.loaded) || 0;
        if (bytes > 0 && d.frag.duration > 0) {
          fragStats.push([bytes, d.frag.duration]);
          if (fragStats.length > 5) fragStats.shift();
        }
        // A segment that took longer to fetch than to play: the player is
        // falling behind the feed, and will pause for it.
        var ms = d.frag.stats.loading.end - d.frag.stats.loading.start;
        if (ms > d.frag.duration * 1000) log("slow segment: " + Math.round(ms) + "ms for " + d.frag.duration.toFixed(1) + "s");
        // How fast it came once it was coming (the wait for the first byte
        // swamps a small segment's time), for whether a better feed would keep up.
        var flowMs = d.frag.stats.loading.end - (d.frag.stats.loading.first || d.frag.stats.loading.start);
        // Once it was coming, for networkSuspect(): a server slow to answer
        // makes the wait long; a slow connection makes the bytes slow.
        if (flowMs > 0 && bytes > 0) {
          rates.push(bytes * 8000 / flowMs);
          if (rates.length > 6) rates.shift();
        }
        if (ms > 0 && d.frag.duration > 0) {
          lastRatio = d.frag.duration * 1000 / ms;
          adapt(lastRatio);
        }
      } catch (e) {}
    });
    hls.on(OurHls.Events.ERROR, function (_, d) {
      log((d.fatal ? "fatal " : "") + d.type + " " + d.details);
      if (/^bufferStalledError$|^bufferNudgeOnStall$/.test(d.details) && announced && judging()) stalls.push(Date.now());
      // The playlist stops loading once the stream has played: its link has
      // died (the phone changed networks, or the source's server dropped it).
      if (/^(level|manifest)Load/.test(d.details)) {
        // The server answering, even with an error, is the connection working.
        if (d.response && d.response.code > 0) answeredAt = Date.now(); else lastNetErrAt = Date.now();
      }
      // A playlist with no answer at all (hls.js gives up after 10 s and asks
      // again) gets a fresh link at once: its timeouts come 10 s apart, never
      // two within linkFailing's 6 s, so a server that stopped answering
      // played the cushion down, froze, and reloaded after the 20 s stall.
      // The TV does the same at its first unanswered playlist.
      if (announced && /^(level|manifest)LoadTimeOut$/.test(d.details)) relink("playlist didn't answer (" + d.details + ")", false);
      else if (announced && /^(level|manifest)Load/.test(d.details)) linkFailing(d.details);
      // A segment its server refuses (403, 404) is skipped once the player
      // gets to it, as the TV's player skips one it can't get: hls.js asked
      // for it again every second, forever. Seen 2026-10-21 (admin): the
      // segments' CDN refused some of them to any request from the page (its
      // Origin), and served the rest.
      if (d.details === "fragLoadError" && d.frag && d.response && (d.response.code === 403 || d.response.code === 404)) {
        var n = refused[d.frag.url] = (refused[d.frag.url] || 0) + 1;
        // Played up to it: it's next, and under a second is left or the video
        // has stopped for want of more (it can stop a second or two short of
        // the end of what it has; where hls.js thinks the segment starts can
        // be as far off).
        var t = video.currentTime, b = video.buffered, ahead = 0;
        for (var i = 0; i < b.length; i++) if (b.start(i) <= t + 0.1 && b.end(i) > t) ahead = b.end(i) - t;
        if (n >= 2 && (ahead < 1 || (ahead < 3 && video.readyState < 3)) && d.frag.end > t && d.frag.start < t + ahead + d.frag.duration) {
          log("segment refused (" + d.response.code + "): skipping its " + d.frag.duration.toFixed(1) + " s");
          video.currentTime = Math.max(d.frag.end, t + ahead) + 0.05;
        }
      }
      if (!d.fatal) return;
      // Load again, a second later: straight away, with no network at all,
      // every request failed at once and it went round ~80 times a second
      // (1,560 errors in 20 s on the emulator, 2026-10-11).
      if (d.type === OurHls.ErrorTypes.NETWORK_ERROR) {
        if (!restartTimer) restartTimer = setTimeout(function () { restartTimer = null; try { if (hls) hls.startLoad(); } catch (e) {} }, 1000);
      }
      else if (d.type === OurHls.ErrorTypes.MEDIA_ERROR) {
        // Once, this clears a decoding hiccup. Again soon after, it's the same
        // spot failing each time: recovering reloads from where it was, so it
        // would play the same segment over and over. Have the app start
        // afresh at live instead.
        if (Date.now() - mediaRecoveredAt < 30000) { post("fatal"); return; }
        mediaRecoveredAt = Date.now();
        try { hls.recoverMediaError(); } catch (e) {}
      }
      else { post("fatal"); }
    });
    lastTime = -1;
    refused = {};
    stalledFor = 0;
    lastProgressAt = Date.now();
    startedAt = Date.now();
    slowRun = 0;
    stalls = [];
    upOkSince = 0;
    offering = false;
    slowStartTold = false;
    lastRatio = 0;
    loading = [];
    audioCheck.pending = null;
    audioCheck.misses = 0;
    audioCheck.format = "";
    play();
    tapAudio();
    window.__appPlayer.built = true;
    window.__appOverlay.redraw();
  }

  // A master playlist lists a source's qualities. On some sources they are
  // separate feeds (seen: "1080p" in 5 s segments numbered from 83,350 on one
  // host, "540p" in 3 s segments from 2,367 on another), and letting hls.js
  // switch between those landed on the wrong stretch and replayed it over and
  // over. So: read each feed's playlist once. If they line up (the same
  // segment length and numbering), hls.js gets the master and switches as it
  // likes; if not, we switch, loading the other feed afresh at live (adapt()).
  function readFeeds(url) {
    function get(u) { return fetch(u).then(function (r) { return r.text(); }); }
    function single() { return { feeds: [{ url: url, bw: 0, h: 0 }], aligned: false, master: url }; }
    return get(url).then(function (text) {
      if (text.indexOf("#EXT-X-STREAM-INF") === -1) return single();
      var lines = text.split("\n"), list = [];
      for (var i = 0; i < lines.length - 1; i++) {
        var line = lines[i].trim();
        if (line.indexOf("#EXT-X-STREAM-INF:") !== 0) continue;
        var bw = /BANDWIDTH=(\d+)/.exec(line), res = /RESOLUTION=\d+x(\d+)/.exec(line);
        var uri = lines[i + 1].trim();
        if (uri && uri.charAt(0) !== "#") list.push({ url: new URL(uri, url).href, bw: bw ? parseInt(bw[1], 10) : 0, h: res ? parseInt(res[1], 10) : 0 });
      }
      if (!list.length) return single();
      list.sort(function (a, b) { return b.bw - a.bw; });
      if (list.length < 2) return { feeds: list, aligned: false, master: url };
      return Promise.all(list.map(function (f) { return get(f.url).then(shape, function () { return null; }); })).then(function (shapes) {
        var ok = !!shapes[0];
        for (var k = 1; ok && k < shapes.length; k++) {
          ok = !!shapes[k] && shapes[k].target === shapes[0].target && Math.abs(shapes[k].seq - shapes[0].seq) <= 2;
        }
        return { feeds: list, aligned: ok, master: url };
      });
    }, single);
  }

  function shape(text) {
    var t = /#EXT-X-TARGETDURATION:(\d+)/.exec(text), q = /#EXT-X-MEDIA-SEQUENCE:(\d+)/.exec(text);
    return t && q ? { target: parseInt(t[1], 10), seq: parseInt(q[1], 10) } : null;
  }

  function takeOver(url) {
    window.__appPlayer.url = url;
    lists = {};
    Promise.all([loadHls(), readFeeds(url)]).then(function (r) {
      if (!OurHls || !OurHls.isSupported()) return post("unsupported");
      var f = r[1];
      feeds = f.feeds;
      ownSwitching = !f.aligned && feeds.length > 1;
      // A reconnect starts where it had got to: down a feed on a weak
      // connection stays down, rather than starting over at the best.
      cur = ownSwitching ? Math.min(__START_FEED__, feeds.length - 1) : 0;
      if (feeds.length > 1) log(feeds.length + " feeds (" + feeds.map(function (x) { return (x.h || "?") + "p " + (x.bw / 1e6).toFixed(1) + " Mbps"; }).join(", ") + "), " + (f.aligned ? "lined up: hls.js switches" : "separate: switched here"));
      var src = f.aligned ? f.master : feeds[cur].url;
      window.__appPlayer.url = src;
      build(src);
    }, function () { post("hls-load-failed"); });
  }

  // A segment came `ratio` times faster than it plays. Down a feed after two in a row that barely kept up. Never back up
  // by itself: a switch loads the other feed afresh, a gap in a stream that's
  // playing fine, and on a connection that swings it went up and down over
  // and over (2026-10-14). Instead, once for upHold straight the connection
  // has been well above what the better feed needs, the app offers it (a
  // button, "1080p available"), for as long as that holds. An up that
  // doesn't hold (down again within upHold) doubles the wait.
  function adapt(ratio) {
    if (!judging()) return;
    if (ratio * 100 < __DOWN_PCT__) {
      upOkSince = 0;
      offer(false);
      if (++slowRun >= 2 && canDown() && networkSuspect()) down();
      return;
    }
    slowRun = 0;
    var b = better();
    if (!b) return;
    // The middle of the last few segments' rates once coming, not each
    // one's: 540p's small segments came in at anywhere from 9 to 60 Mbps on a
    // fast line, and the one slow one started the minute over every time
    // (2026-11-01).
    var r = rates.slice().sort(function (x, y) { return x - y; });
    var mid = r.length >= 3 ? r[Math.floor((r.length - 1) / 2)] : 0;
    if (!b.bw || mid * 100 < b.bw * __UP_PCT__) { upOkSince = 0; offer(false); return; }
    if (!upOkSince) upOkSince = Date.now();
    if (Date.now() - upOkSince >= upHold && Date.now() - switchedAt >= upHold) offer(true);
  }

  function offer(on) {
    if (on === offering) return;
    offering = on;
    var b = better();
    post("canup:" + (on && b ? (b.h ? b.h + "p" : "a higher quality") : ""));
  }

  // The app's button.
  window.__appPlayer.up = function () {
    if (!offering) return;
    if (ownSwitching) { if (cur > 0) switchFeed(cur - 1); return; }
    if (better()) { log("quality up: back to the stream stepped down from"); post("upstream"); }
  };

  // Somewhere lower to go: the source's next feed, or the game's SD stream.
  function canDown() {
    return ownSwitching ? cur < feeds.length - 1 : feeds.length < 2 && lowerStream && !askedLower;
  }

  function down() {
    if (ownSwitching) { switchFeed(cur + 1); return; }
    askedLower = true;
    log("quality down: asking for the game's SD stream");
    post("lower:" + Math.round(needBps()) + ":" + (video.videoHeight || 0));
  }

  // The better one to offer: the source's next feed up, or the stream
  // stepped down from.
  function better() {
    if (ownSwitching) return cur > 0 ? feeds[cur - 1] : null;
    return feeds.length < 2 ? upStream : null;
  }

  // Freezing over and over, however briefly: 2 s in every 5 for minutes on a
  // weak phone connection never made one 3 s freeze, and "Weak connection"
  // came four minutes in (2026-11-01, in the car).
  function stuttering() {
    var now = Date.now();
    while (stalls.length && now - stalls[0] > __WEAK_STALL_WINDOW_MS__) stalls.shift();
    return stalls.length >= __WEAK_STALLS__;
  }

  // To the lowest feed, if not there already: ours, or hls.js's where the
  // feeds line up (back to its own choice once something has come in).
  function stepToLowest() {
    if (!ownSwitching && canDown()) {
      log("nothing coming in: the game's SD stream");
      down();
      return true;
    }
    if (ownSwitching) {
      if (cur >= feeds.length - 1) return false;
      log("nothing coming in: lowest feed");
      switchFeed(feeds.length - 1);
      return true;
    }
    if (!hls || !hls.levels || hls.levels.length < 2 || hls.loadLevel === 0) return false;
    log("nothing coming in: lowest level");
    hls.currentLevel = 0;
    hls.once(OurHls.Events.FRAG_LOADED, function () { try { hls.currentLevel = -1; } catch (e) {} });
    return true;
  }

  function switchFeed(i) {
    var dir = i > cur ? "down" : "up";
    if (dir === "down" && lastUpAt && Date.now() - lastUpAt < upHold) upHold = Math.min(upHold * 2, 600000);
    if (dir === "up") lastUpAt = Date.now();
    log("quality " + dir + " to " + (feeds[i].h ? feeds[i].h + "p" : "feed " + i));
    cur = i;
    switchedAt = Date.now();
    post("switching:" + dir + ":" + (feeds[i].h ? feeds[i].h + "p" : ""));
    announced = false;
    window.__appPlayer.url = feeds[i].url;
    build(feeds[i].url);
  }

  // A dead link, swapped for a fresh one without stopping: the page loads
  // again in a hidden frame, which fetches a new link for the same stream
  // (good for the network the phone is on now), and the player's requests go
  // there from then on (relinked()), playing what it has buffered meanwhile. Before this, the phone sat
  // through ~25 s of failed playlist loads and then reconnected (2026-10-11,
  // every switch between Wi-Fi and cellular). Two playlist failures in a row
  // start it; at most once every 20 s. If it doesn't work, the stall watch
  // still reconnects as before.
  var linkErrors = [], lastLinkErrorAt = 0, relinking = false, relinkedAt = 0, relinkGen = 0;
  // For networkSuspect(): the last few segments' rates once coming (bps), when a
  // playlist last came back quickly or the server answered at all, and when a
  // playlist request last got no answer.
  var rates = [], answeredAt = 0, lastNetErrAt = 0;
  function linkFailing(why) {
    var now = Date.now();
    lastLinkErrorAt = now;
    linkErrors.push(now);
    linkErrors = linkErrors.filter(function (t) { return now - t < 6000; });
    if (linkErrors.length < 2) return;
    relink("link failing (" + why + ")", false);
  }

  // force: back online, where an attempt made while offline is no use; start
  // again now, whatever the 20 s limit says.
  function relink(why, force) {
    var now = Date.now();
    if (!hls || !announced) return;
    if (!force && (relinking || now - relinkedAt < 20000)) return;
    var gen = ++relinkGen;
    relinking = true;
    relinkedAt = now;
    lastAdvanceAt = now;
    log(why + ": getting a fresh link");
    freshLink().then(function (u) {
      if (gen !== relinkGen) return;
      // None (offline, most likely): the next playlist failure tries again,
      // rather than waiting out the 20 s.
      if (!u) { relinking = false; relinkedAt = 0; log("no fresh link"); return; }
      return readFeeds(u).then(function (f) {
        if (gen !== relinkGen) return;
        relinking = false;
        if (!hls) return;
        var src;
        if (f.aligned || f.feeds.length < 2) {
          src = f.aligned ? f.master : f.feeds[0].url;
        } else {
          // The same feed as before (the list is best first, as before); the
          // others' fresh links too, for switching later.
          feeds = f.feeds;
          cur = Math.min(cur, feeds.length - 1);
          src = feeds[cur].url;
        }
        log("fresh link after " + (Date.now() - now) + " ms: carrying on");
        linkErrors = [];
        linkTo = src;
        window.__appPlayer.url = src;
        // A playlist request still out on the old link (hls.js asks again
        // at once after a timeout, before the fresh link has come, and would
        // wait out another 10 s): sent again on the fresh one. Restarting
        // hls.js's loading instead stuttered a second.
        playlistLoads.slice().forEach(function (l) { l.again(); });
        try { hls.startLoad(); } catch (e) {}
      });
    }, function () { relinking = false; });
  }

  // The first playlist the page asks for when loaded in a hidden frame, or
  // null after 10 s (it usually takes 2-4).
  function freshLink() {
    return new Promise(function (res) {
      var fr = document.createElement("iframe");
      fr.name = "appRelink";
      // The page's own player may start in there: never with sound.
      fr.setAttribute("allow", "autoplay 'none'");
      fr.style.cssText = "position:fixed;left:-10px;top:-10px;width:1px;height:1px;opacity:0;pointer-events:none;border:0";
      var t0 = Date.now(), done = false, old = window.__appPlayer.url;
      function finish(u) {
        if (done) return;
        done = true;
        clearInterval(iv);
        try { fr.remove(); } catch (e) {}
        res(u);
      }
      var iv = setInterval(function () {
        try {
          var e = fr.contentWindow.performance.getEntriesByType("resource");
          for (var i = 0; i < e.length; i++) {
            if (e[i].name.indexOf(".m3u8") !== -1 && e[i].name !== old) return finish(e[i].name);
          }
        } catch (err) {}
        if (Date.now() - t0 > 10000) finish(null);
      }, 250);
      fr.src = location.href;
      document.body.appendChild(fr);
    });
  }

  // The oldest segment download under way: how long it has run and what has
  // arrived, to tell a slow connection from a source that isn't answering.
  function inflight() {
    var best = null;
    for (var i = 0; i < loading.length; i++) {
      var st = loading[i].first.stats;
      if (!st || !st.loading || !st.loading.start) continue;
      var got = st.loaded || 0;
      if (loading[i].second && loading[i].second.stats) got = Math.max(got, loading[i].second.stats.loaded || 0);
      // (Timed from the page being shown again, if it was hidden meanwhile.)
      var ms = performance.now() - Math.max(st.loading.start, shownAt);
      // And since its first byte, for networkSuspect().
      var flowMs = st.loading.first ? performance.now() - Math.max(st.loading.first, shownAt) : 0;
      // quiet: it went quiet and has a second copy (Hedged): the server, not the line.
      if (!best || ms > best.ms) best = { ms: ms, bytes: got, flowMs: flowMs, quiet: !!loading[i].second, secondMs: loading[i].secondAt ? performance.now() - loading[i].secondAt : 0 };
    }
    return best;
  }

  // What the playing feed needs: its stated bitrate, else what it has measured.
  function needBps() {
    if (feeds[cur] && feeds[cur].bw) return feeds[cur].bw;
    var bytes = 0, secs = 0;
    for (var j = 0; j < fragStats.length; j++) { bytes += fragStats[j][0]; secs += fragStats[j][1]; }
    return secs ? bytes * 8 / secs : 0;
  }

  // Every half second. Slow to start, or stuck while playing, on a download
  // that's coming in slower than the feed needs: the connection. Go down a
  // feed if there is one; otherwise say so (once a minute at most), and at a
  // slow start say which it is. Stuck with nothing coming at all (a dead
  // zone: a segment download that has brought nothing, or the playlist
  // failing to load) says so too, as the freeze starts: going down a feed
  // can't help there. (Before, only a slow download did, so in a dead zone the
  // note came as the signal trickled back, 2026-10-14.)
  // Whether downloads say anything about the connection now. Not while the
  // page is hidden (the app in the background: Android slows or cuts its
  // network, and the timers barely run), nor for 5 s after it's shown again:
  // coming back from Home, "Weak connection" was already up, on Wi-Fi
  // (2026-10-18). Errors from then don't count either (lastLinkErrorAt).
  function judging() {
    return !document.hidden && performance.now() - shownAt > 5000;
  }

  // Whether it's the connection, not the source. A slow or stuck segment by
  // itself doesn't say: RedZone's server took 4-10 s for a 3 s segment over
  // and over while the playlist came back in ~100 ms, and on Wi-Fi the app said
  // "Weak connection" and dropped to 540p, which then stalled anyway
  // (2026-10-18). The connection is suspect when requests get no answer at
  // all, when most recent segments came barely faster than the feed needs
  // once they were coming (a slow one among quick ones, or a long wait for the
  // first byte, is the server), or when nothing has come back quickly for 5 s
  // (a dead zone: the playlist hangs too).
  function networkSuspect() {
    var now = Date.now();
    if (now - lastNetErrAt < 20000) return true;
    var need = needBps();
    // The segment coming in now, slower than the feed needs once coming.
    var f = inflight();
    // (Still arriving, only slowly; one that went quiet is the server: see Hedged.)
    if (f && !f.quiet && need > 0 && f.flowMs > 1500 && f.bytes > 0 && f.bytes * 8000 / f.flowMs < need) return true;
    if (need > 0 && rates.length >= 3) {
      var r = rates.slice().sort(function (a, b) { return a - b; });
      if (r[Math.floor((r.length - 1) / 2)] < need * 1.2) return true;
    }
    return now - answeredAt > 5000;
  }

  function checkConnection() {
    // (Asked the app for the SD stream: this page is on its way out.)
    if (!judging() || askedLower) return;
    var f = inflight(), need = needBps();
    var slow = !!f && f.ms > 2000 && f.bytes > 0 && need > 0 && f.bytes * 8000 / f.ms < need;
    var dead = (!!f && f.ms > 3000 && f.bytes === 0) || Date.now() - lastLinkErrorAt < 20000;
    // Struggling now: no better feed on offer, and the minute it must hold
    // starts over. Only finished segments used to count (adapt), and in a
    // weak zone few finish: "1080p" was offered while 540p was stuck, and
    // taken, it held 5 s (2026-10-18, phone).
    var stutter = announced && stuttering();
    var stuck = announced && Date.now() - lastProgressAt >= 3000 && video.readyState < 3;
    if (slow || dead || stuck || stutter) {
      upOkSince = 0;
      offer(false);
    }
    if (!announced) {
      // A download that stalled has a second copy coming: that one gets its
      // time first. The SD stream would only start over, from the same servers.
      var waiting = !!f && f.quiet && f.secondMs < __SECOND_COPY_MS__;
      if (slow && !waiting && canDown() && Date.now() - startedAt > 6000) { down(); return; }
      if (!slowStartTold && Date.now() - startedAt > __SLOW_START_MS__) {
        slowStartTold = true;
        // (A segment that just came in slowly says so too: checked the moment
        // one finished, there was no download under way to measure.)
        post("slowstart:" + (slow || (lastRatio > 0 && lastRatio < 1) ? "network" : "source"));
      }
      return;
    }
    // Stuck right now (not just resuming: the last progress reading lags a
    // moment behind, and the note came up just as the stream came back).
    // Or stuttering, however short each freeze.
    if (!stutter && (!(slow || dead) || Date.now() - lastProgressAt < 3000 || video.readyState >= 3)) {
      // Playing again: the app lets the note go once it's held a while.
      if (weakTold && video.readyState >= 3) {
        weakTold = false;
        post("weakok");
      }
      return;
    }
    // The source being slow: no lower feed (it was no help) and no note
    // blaming the viewer's connection; the stall watch carries on as before.
    if (!networkSuspect()) return;
    if ((slow || stutter) && canDown()) { down(); return; }
    // Up for as long as it struggles (a 4 s note once a minute was missed on
    // the first pass through a dead zone, 2026-10-25).
    if (!weakTold) {
      weakTold = true;
      post("weak");
    }
  }

  // An MPEG-TS segment's frame rate from its video's own timestamps, as the
  // Roku reads it (roku/app/source/tsinfo.brs): each video frame's PES header
  // is stamped in 90 kHz ticks, and the smallest step between the first few is
  // one frame. Never what this device manages to decode, which measures the
  // device (a slow one read "1080p2"; a burst of catching up after a seek, 70).
  // 0 if it isn't a standard rate. Stops as soon as it has six stamps.
  function tsFps(b) {
    // These segments can start with a fake image header: find the packets.
    var i = 0;
    while (i + 376 < b.length && !(b[i] === 0x47 && b[i + 188] === 0x47 && b[i + 376] === 0x47)) i++;
    var vpid = -1, stamps = [];
    for (var n = 0; i + 188 <= b.length && n < 3000 && stamps.length < 6; i += 188, n++) {
      if (b[i] !== 0x47 || !(b[i + 1] & 0x40)) continue;   // a PES starts here
      var pid = ((b[i + 1] & 0x1f) << 8) | b[i + 2];
      var p = i + 4;
      if (b[i + 3] & 0x20) p += 1 + b[i + 4];              // past the adaptation field
      if (p + 18 >= i + 188 || b[p] !== 0 || b[p + 1] !== 0 || b[p + 2] !== 1) continue;
      // The first PES with a video stream id (0xE0-0xEF) names the video PID.
      if (vpid < 0 && b[p + 3] >= 0xe0 && b[p + 3] <= 0xef) vpid = pid;
      if (pid !== vpid) continue;
      var flags = b[p + 7] >> 6;
      if (flags < 2) continue;
      // DTS if there is one (it steps by one frame even with B-frames), else PTS.
      var at = flags === 3 ? p + 14 : p + 9;
      stamps.push(((b[at] >> 1) & 7) * 1073741824 + b[at + 1] * 4194304 + (b[at + 2] >> 1) * 32768 + b[at + 3] * 128 + (b[at + 4] >> 1));
    }
    var step = 0;
    for (var k = 1; k < stamps.length; k++) {
      var s = stamps[k] - stamps[k - 1];
      if (s > 0 && (step === 0 || s < step)) step = s;
    }
    return step > 0 ? snapFps(90000 / step) : 0;
  }

  // A measured frame rate as the standard one it's nearest, within 10% (the
  // timestamps jitter: a 60 fps feed steps 1530, 1440, 1530 ticks, and the
  // smallest step reads 62.5), or 0 if it's near none: better no frame rate on
  // the label than a wrong one. The same rule as the Roku's qualityText.
  function snapFps(f) {
    var std = [24, 25, 30, 50, 60], best = 0, off = 0.1;
    for (var i = 0; i < std.length; i++) {
      var d = Math.abs(f - std[i]) / std[i];
      if (d < off) { off = d; best = std[i]; }
    }
    return best;
  }

  // An MPEG-TS segment's audio as the ADTS frames it carries (the audio PID is
  // the first PES with an audio stream id, 0xC0-0xDF), and the first frame's
  // format ("AAC-LC 48000 Hz 2 ch"). Null if it has no such audio.
  function tsAudio(b) {
    var i = 0;
    while (i + 376 < b.length && !(b[i] === 0x47 && b[i + 188] === 0x47 && b[i + 376] === 0x47)) i++;
    var apid = -1, parts = [], total = 0;
    for (; i + 188 <= b.length; i += 188) {
      if (b[i] !== 0x47) continue;
      var pid = ((b[i + 1] & 0x1f) << 8) | b[i + 2];
      if (apid >= 0 && pid !== apid) continue;
      var start = b[i + 1] & 0x40;
      var p = i + 4;
      if (b[i + 3] & 0x20) p += 1 + b[i + 4];
      if (!(b[i + 3] & 0x10) || p >= i + 188) continue;     // no payload
      if (start) {
        if (b[p] !== 0 || b[p + 1] !== 0 || b[p + 2] !== 1) continue;
        if (apid < 0) {
          if (b[p + 3] < 0xc0 || b[p + 3] > 0xdf) continue;
          apid = pid;
        }
        p += 9 + b[p + 8];                                  // past the PES header
        if (p >= i + 188) continue;
      } else if (apid < 0) continue;
      parts.push(b.subarray(p, i + 188));
      total += i + 188 - p;
    }
    if (apid < 0 || !total) return null;
    var out = new Uint8Array(total), at = 0;
    parts.forEach(function (x) { out.set(x, at); at += x.length; });
    var s = 0;
    while (s + 7 < out.length && !(out[s] === 0xff && (out[s + 1] & 0xf6) === 0xf0)) s++;
    if (s + 7 >= out.length) return null;
    var rates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];
    var prof = ["AAC-Main", "AAC-LC", "AAC-SSR", "AAC-LTP"][out[s + 2] >> 6];
    var ch = ((out[s + 2] & 1) << 2) | (out[s + 3] >> 6);
    return { adts: out.subarray(s), format: prof + " " + (rates[(out[s + 2] >> 2) & 15] || "?") + " Hz " + ch + " ch" };
  }

  // Deep audio (desktop): twice on dprec11 (2026-10-17, 2026-11-12) the game's
  // sound went deep and stayed so, from a source that was fine, until the
  // browser got a new audio decoder: a seek didn't help, hls.js reattaching
  // the video (recoverMediaError) did. What sets it off is unknown, so it's
  // caught by ear: every audioCheckSecs, one segment's audio is decoded on its
  // own (a fresh decoder, the reference) and its spectrum's centre compared
  // with what the player puts out while that segment plays. Deep sound puts
  // the centre far lower. audioCheckMisses in a row off by more than
  // audioCheckPercent: hls.js reattaches. Off again straight after: it was the
  // measuring, not the decoder, and the check stops for this stream.
  // Listening means the video's sound goes through Web Audio, so it's only
  // hooked up once the audio context runs (a suspended one would silence it).
  var audioCheck = {
    on: __AUDIO_CHECK__, ac: null, an: null, out: null, tapped: null,
    misses: 0, lastAt: 0, pending: null, fixedAt: 0, stopped: false, told: false, format: "",
    // For a look over the debug port: checks compared, and the latest ratio.
    checks: 0, ratio: 0,
  };
  window.__appPlayer.audioCheck = audioCheck;

  function tapAudio() {
    if (!audioCheck.on || audioCheck.stopped || !window.AudioContext) return;
    var a = audioCheck;
    if (!a.ac) {
      try { a.ac = new AudioContext(); } catch (e) { a.on = false; return; }
      a.ac.onstatechange = function () {
        if (a.ac.state === "suspended" && a.tapped) a.ac.resume().catch(function () {});
        connect();
      };
    }
    function connect() {
      if (!video || a.tapped === video || a.ac.state !== "running") return;
      try {
        if (a.src) { try { a.src.disconnect(); } catch (e) {} }
        a.src = a.ac.createMediaElementSource(video);
        if (!a.an) {
          a.an = a.ac.createAnalyser();
          a.an.fftSize = 4096;
          a.an.smoothingTimeConstant = 0;
          a.out = a.ac.createGain();
          a.an.connect(a.out);
          a.out.connect(a.ac.destination);
        }
        a.src.connect(a.an);
        a.tapped = video;
      } catch (e) { log("audio check off: " + e.message); a.on = false; }
    }
    a.ac.resume().then(connect, function () {});
    connect();
  }

  // Power-weighted mean frequency over 100 Hz-16 kHz of a spectrum in dB, or
  // 0 if it's near silent.
  function centroid(db, rate, size) {
    var lo = Math.ceil(100 * size / rate), hi = Math.min(db.length - 1, Math.floor(16000 * size / rate));
    var sum = 0, wsum = 0;
    for (var k = lo; k <= hi; k++) {
      var pw = Math.pow(10, db[k] / 10);
      sum += pw;
      wsum += pw * k;
    }
    if (!(sum > 0) || 10 * Math.log(sum / (hi - lo + 1)) / Math.LN10 < -100) return 0;
    return (wsum / sum) * rate / size;
  }

  // The mean power spectrum (dB) of mono audio, in Hann-windowed blocks of size.
  function spectrum(x, size) {
    var re = new Float64Array(size), im = new Float64Array(size), acc = new Float64Array(size / 2), n = 0;
    var bits = Math.round(Math.log(size) / Math.LN2);
    for (var off = 0; off + size <= x.length; off += size, n++) {
      for (var i = 0; i < size; i++) {
        var j = 0;
        for (var b = 0; b < bits; b++) j |= ((i >> b) & 1) << (bits - 1 - b);
        re[j] = x[off + i] * (0.5 - 0.5 * Math.cos(2 * Math.PI * i / (size - 1)));
        im[j] = 0;
      }
      for (var len = 2; len <= size; len <<= 1) {
        var ang = -2 * Math.PI / len;
        for (var s = 0; s < size; s += len) {
          for (var k = 0; k < len / 2; k++) {
            var c = Math.cos(ang * k), d = Math.sin(ang * k);
            var tr = re[s + k + len / 2] * c - im[s + k + len / 2] * d;
            var ti = re[s + k + len / 2] * d + im[s + k + len / 2] * c;
            re[s + k + len / 2] = re[s + k] - tr;
            im[s + k + len / 2] = im[s + k] - ti;
            re[s + k] += tr;
            im[s + k] += ti;
          }
        }
      }
      for (var q = 0; q < size / 2; q++) acc[q] += re[q] * re[q] + im[q] * im[q];
    }
    var db = new Float32Array(size / 2);
    for (var r = 0; r < size / 2; r++) db[r] = n ? 10 * Math.log(acc[r] / n / size / size + 1e-30) / Math.LN10 : -200;
    return db;
  }

  // Each segment as it arrives: its audio format, logged when it changes (a
  // change mid-stream with nothing marking it is a suspect for the deep sound),
  // and, when a check is due, its audio as the next reference.
  function noteAudio(bytes, frag) {
    var a = audioCheck;
    var t = tsAudio(bytes);
    if (!t) return;
    if (t.format !== a.format) {
      log("audio: " + t.format + (a.format ? " (was " + a.format + ")" : ""));
      a.format = t.format;
    }
    if (!a.an || a.stopped || a.pending || !frag || Date.now() - a.lastAt < __AUDIO_CHECK_MS__) return;
    var pend = a.pending = { frag: frag, at: Date.now(), ref: 0, live: null, frames: 0 };
    a.lastAt = Date.now();
    var copy = new Uint8Array(t.adts);
    a.ac.decodeAudioData(copy.buffer).then(function (buf) {
      var x = new Float32Array(buf.length);
      for (var c = 0; c < buf.numberOfChannels; c++) {
        var d = buf.getChannelData(c);
        for (var i = 0; i < d.length; i++) x[i] += d[i] / buf.numberOfChannels;
      }
      pend.ref = centroid(spectrum(x, a.an.fftSize), buf.sampleRate, a.an.fftSize) || -1;
    }, function () { pend.ref = -1; });
  }

  // While the reference segment plays: the player's own output, every 80 ms
  // (an analyser block is 85 ms at 48 kHz, so all of it is heard: one every
  // 200 ms heard 40% and its centre wandered 0.71-1.42 of the source's).
  setInterval(function () {
    var a = audioCheck, pend = a.pending;
    if (!pend || !video) return;
    var f = pend.frag, t = video.currentTime;
    if (Date.now() - pend.at > 90000 || pend.ref < 0) { a.pending = null; return; }
    var playing = !video.paused && !video.muted && video.volume > 0 && video.readyState >= 3 && a.tapped === video;
    if (playing && t > f.start + 0.3 && t < f.start + f.duration - 0.3) {
      var db = new Float32Array(a.an.frequencyBinCount);
      a.an.getFloatFrequencyData(db);
      if (!pend.live) pend.live = new Float64Array(db.length);
      for (var k = 0; k < db.length; k++) pend.live[k] += Math.pow(10, db[k] / 10);
      pend.frames++;
      return;
    }
    if (t < f.start + f.duration || !pend.ref) return;
    a.pending = null;
    if (pend.frames < 20) return;                           // didn't hear enough of it
    var avg = new Float32Array(pend.live.length);
    for (var q = 0; q < avg.length; q++) avg[q] = 10 * Math.log(pend.live[q] / pend.frames + 1e-30) / Math.LN10;
    var live = centroid(avg, a.ac.sampleRate, a.an.fftSize);
    if (!live) return;                                      // quiet stretch
    var ratio = live / pend.ref;
    a.checks++;
    a.ratio = Math.round(ratio * 100) / 100;
    var off = ratio * 100 < __AUDIO_CHECK_PCT__ || ratio * __AUDIO_CHECK_PCT__ > 100;
    var what = "player " + Math.round(live) + " Hz, source " + Math.round(pend.ref) + " Hz";
    if (!off) {
      if (!a.told) { a.told = true; log("audio check: sounds right (" + what + ")"); }
      a.misses = 0;
      return;
    }
    a.misses++;
    log("audio check: sounds off (" + what + "), " + a.misses + " of " + __AUDIO_CHECK_MISSES__);
    if (a.misses < __AUDIO_CHECK_MISSES__) return;
    a.misses = 0;
    if (a.fixedAt && Date.now() - a.fixedAt < 3 * __AUDIO_CHECK_MS__ * __AUDIO_CHECK_MISSES__) {
      log("audio check: still off after a fresh decoder, so it's the measuring: stopping");
      a.stopped = true;
      return;
    }
    a.fixedAt = Date.now();
    log("audio check: a fresh decoder for the sound");
    try { if (hls) hls.recoverMediaError(); } catch (e) {}
  }, 80);

  // What's actually playing, for the app to show and remember, every ~4 s of
  // playback: resolution from the video, frame rate from the stream itself (see
  // FRAG_PARSING_DATA; 0 if unknown), bitrate from the recent segments' sizes
  // over their lengths. Nothing extra is downloaded.
  function measure() {
    if (!video || video.paused || !video.videoHeight) return;
    // Only while it's actually playing on.
    if (Date.now() - lastProgressAt > 1500) return;
    var t = performance.now();
    if (t - lastMeasure < 4000) return;
    lastMeasure = t;
    var bytes = 0, secs = 0;
    for (var j = 0; j < fragStats.length; j++) { bytes += fragStats[j][0]; secs += fragStats[j][1]; }
    if (!secs) return;
    // Every window, changed or not: the app averages the bitrate over them.
    // Adaptive: the source has more than one quality, so the player may move
    // between them (ours, or hls.js's where they line up).
    post("quality:" + JSON.stringify({ h: video.videoHeight, fps: streamFps, mbps: Math.round(bytes * 8 / secs / 1e5) / 10, adaptive: feeds.length > 1 }));
  }

  function watch() {
    // The page script may still wipe the body; put our player back if so.
    if (!document.getElementById("appPlayer")) { build(window.__appPlayer.url); return; }
    if (video.paused) { lastProgressAt = Date.now(); return; }
    // Progress is the video playing on at normal speed: about half a second
    // per check (more if timers run late). Our own seeks don't count, and
    // since the jump to live below never jumps back with nothing ahead, a
    // stream that has run dry can't replay its last seconds as "progress".
    // Nor do hls.js's nudges at a stall (0.1 s every few seconds): counted,
    // a dead zone never read as stalled, and the picture sat frozen with no
    // word for as long as the network was gone.
    var moved = video.currentTime - lastTime;
    if (lastTime < 0 || moved < 0 || moved >= 3) {
      // A segment played again in a dead zone, 3-4 times (2026-10-04,
      // 10-14, 11-01): never in the log, so say when the picture goes back.
      if (lastTime >= 0 && moved < -0.5) log("picture went back " + (-moved).toFixed(1) + " s, to " + video.currentTime.toFixed(1));
      // Starting, or a seek: measure from here.
      stalledFor = 0;
      lastTime = video.currentTime;
      trail = [];
      return;
    }
    // Progress: half a second of video or more over the last 2 s. hls.js's
    // nudges (0.1 s at a time) stay under that; a slow device decoding at a
    // crawl still plays on (judged per half second, it read as stalled).
    var nowMs = Date.now();
    trail.push([nowMs, video.currentTime]);
    while (trail.length > 1 && nowMs - trail[0][0] > 2000) trail.shift();
    if (video.currentTime - trail[0][1] >= 0.5) {
      lastProgressAt = nowMs;
      // Playing on by itself after the app was told it was stuck (the
      // network came back): lift the spinner, which otherwise stayed up over
      // the stream, sound and all, until the app's next look.
      if (toldStuck && ++goodTicks >= 2) {
        toldStuck = false;
        post("playing");
      }
    } else {
      goodTicks = 0;
    }
    // Any movement at all keeps the hops and restarts below away: stuttering
    // on a weak connection isn't stuck (counting it as stuck, 1.0.104, had the
    // player jumping ahead and starting afresh every few seconds).
    if (moved > 0) {
      stalledFor = 0;
      lastTime = video.currentTime;
      catchUp();
    } else {
      stalledFor += 1;
      // Nothing for 20s, beyond what the retries and hops below fix: the
      // stream link has likely expired, or the network is gone. The app loads
      // the page again for a fresh link, once the network is back.
      // Not while video is still coming in, however slowly: on a weak
      // connection starting again only throws away what was arriving.
      if (announced && Date.now() - lastProgressAt > 20000) {
        lastProgressAt = Date.now();
        var f = inflight();
        if (f && f.bytes > 0) log("stalled on a slow download: waiting rather than reconnecting");
        else post("stalled");
      }
      // Stuck at a hole in the buffer with newer data past it: hop over it.
      var next = nextBufferedStart(video.currentTime);
      if (stalledFor >= 2 && next >= 0) { stalledFor = 0; video.currentTime = next + 0.1; return; }
      // ~4s without progress: skip whatever we are stuck on and rejoin live --
      // if there is newer video to rejoin. With nothing buffered ahead (no
      // network), jumping would only replay the last seconds over and over.
      var b = video.buffered;
      var ahead = b.length ? b.end(b.length - 1) - video.currentTime : 0;
      if (stalledFor >= 8 && ahead > 1) {
        stalledFor = 0;
        // Stuck again soon after the last push: this stretch won't play (a
        // bad segment). Have the app load the stream afresh, at live.
        if (Date.now() - forcedAt < 15000) {
          forcedAt = 0;
          log("stuck again at " + video.currentTime.toFixed(1) + ", starting afresh");
          post("stalled");
          return;
        }
        forcedAt = Date.now();
        log("stuck at " + video.currentTime.toFixed(1) + " with " + ahead.toFixed(1) + "s buffered ahead");
        // Rejoin live if that's ahead, otherwise just step past the spot.
        if (!toLiveEdge()) video.currentTime = Math.min(video.currentTime + 1, b.end(b.length - 1) - 0.5);
        video.play().catch(function () {});
      }
    }
  }

  // Some sources (e.g. golf) put the real player in a nested cross-origin
  // iframe, which we can neither read nor take over. The page's own 1x1
  // /ad.html iframe does not count.
  function hasForeignPlayer() {
    var f = document.querySelectorAll("iframe[src]");
    for (var i = 0; i < f.length; i++) {
      if (f[i].src.indexOf("/ad.html") !== -1) continue;
      if (f[i].clientWidth > 100 && f[i].clientHeight > 100) return true;
    }
    return false;
  }

  // The page replaces itself with this notice when its own player gives up.
  // It can appear before we find the playlist, so it only counts once we have
  // waited a while without one.
  function pageGaveUp() {
    // textContent, not innerText: we blank the page with visibility:hidden,
    // and innerText is layout-aware so it comes back empty.
    var t = (document.body && document.body.textContent) || "";
    return t.indexOf("Remove sandbox") !== -1;
  }

  var tries = 0;
  var settled = false;
  var nestTold = false;
  var deadFor = 0, deadStepped = false;
  setInterval(function () {
    if (window.__appPlayer.stopped) return;
    if (window.__appPlayer.built) {
      watch();
      measure();
      checkConnection();
      // Took over, but the feed never actually started: say so rather than
      // leave a black screen up.
      // (Not while a download is coming in, however slowly: on a weak
      // connection the first segment can take longer than that, and starting
      // again only started the wait over.)
      // Nothing at all for 10 s: the stream's lowest feed first, once, before
      // giving up on the stream (and falling back to another source). A
      // connection too weak for 1080p could leave the first request with
      // nothing, and the fallback then went to another source's SD stream,
      // which has no better feed to offer later (2026-10-14, in the car).
      if (video && video.readyState === 0 && !settled) {
        var f = inflight();
        if (f && f.bytes > 0) deadFor = 0;
        else if (++deadFor === 20 && !deadStepped && stepToLowest()) { deadStepped = true; deadFor = 0; }
        else if (deadFor > 30) { settled = true; post("fatal"); }
      } else {
        deadFor = 0;
      }
      // Frames are loaded but it has not started (e.g. autoplay refused):
      // after ~5s show it anyway rather than spin forever.
      if (!announced && video && video.readyState >= 2 && ++waitingFor > 10) announce();
      return;
    }
    var u = findUrl();
    if (u) { takeOver(u); return; }
    if (settled) return;
    // No playlist after 2 s and the player sits in another site's frame: tell
    // the app, which looks for the real player page inside and plays that
    // (Backend.innerPlayerUrl). Any source, by what the page does.
    if (!nestTold && tries >= 4 && hasForeignPlayer()) { nestTold = true; post("nested"); }
    // Give the page ~10s to produce a playlist before judging it.
    if (++tries < 20) return;
    // Nothing watchable: the Flutter side puts its own message up, so leave
    // the page blanked rather than flashing the notice.
    if (pageGaveUp()) { settled = true; post("blocked"); return; }
    // Still in another site's frame (the app found no player page inside):
    // nothing we can reach, so stay blanked and show our own message.
    if (hasForeignPlayer()) { settled = true; post("blocked"); return; }
    if (tries > 40) { settled = true; post("no-stream"); }
  }, 500);
})();
''';
// Native channel for Android PiP
const MethodChannel _pip = MethodChannel('pip');
// The Windows runner's fullscreen (windows/runner/flutter_window.cpp).
const MethodChannel _window = MethodChannel('sports/window');

class StreamPlayerScreen extends StatefulWidget {
  const StreamPlayerScreen({super.key, required this.stream, required this.match, required this.streams});
  final StreamInfo stream;
  final ApiMatch match;

  /// All of the match's streams, best sources first: the streams row's THIS
  /// GAME, and where a failed stream falls back to.
  final List<StreamInfo> streams;

  @override
  State<StreamPlayerScreen> createState() => _StreamPlayerScreenState();
}

class _StreamPlayerScreenState extends State<StreamPlayerScreen> with WidgetsBindingObserver {
  // What's playing. Switching (the streams row, or falling back) changes these
  // in place: the same player and web view, a new page.
  late StreamInfo _stream;
  // The stream picked (opened, or chosen from the streams row), not one fallen
  // back to: where the round starts again once every stream has failed.
  late StreamInfo _picked;
  late ApiMatch _match;
  late List<StreamInfo> _streams;
  late Uri _allowedUri;
  late final PlayerWebView _web;
  final Backend _api = Backend.current;

  // The streams row (see streams_row.dart): open or not, and what it shows.
  bool _rowOpen = false;
  // The row going by itself: fading out with the title bar (see _peekTitle).
  bool _rowFading = false;
  List<RecentGame> _recent = <RecentGame>[];
  Map<String, StreamQuality> _qualities = <String, StreamQuality>{};
  Set<String>? _currentIds;
  DateTime? _currentIdsAt;

  // Falling back: a stream that fails for good hands over to the next one like
  // it (see _failedForGood). What's been tried since the last pick, what the
  // spinner says meanwhile, and the note once one plays.
  final Set<String> _tried = <String>{};
  // Streams that recently failed (see StreamFailures): last in the streams row
  // and when falling back.
  Map<String, DateTime> _failures = <String, DateTime>{};
  String? _fallbackFrom;
  String? _trying;
  String? _switchedNote;
  IconData _noteIcon = PlayerIcons.switched;
  Timer? _noteTimer;
  // Under the spinner: changing quality ("Weak connection · Switching to
  // 540p…"), or why it's slow to start. Cleared when it plays.
  String? _waitText;
  // The source's better feed, on offer (e.g. "1080p"; see adapt() in the
  // page): a button by the Streams pill while the title bar is up, and by
  // itself over the video (_upNote) until the user brings up the title bar
  // and leaves it; from then on, for that stream (_upLeftFor), only with the
  // title bar.
  String? _upTo;
  bool _upNote = false;
  String? _upLeftFor;
  // Which of the source's feeds the page plays from (0: the best). A step
  // down on a weak connection is kept when the page loads again (a
  // reconnect); another stream starts from the best.
  int _startFeed = 0;
  // Switching streams, until the new one's page starts: the old page still
  // reports its quality meanwhile, which went down as the new stream's.
  bool _leavingPage = false;
  // Stepped down from this stream to the game's SD one, the page having no
  // lower feed of its own (see down() in the page), with what it needed
  // ({bw, h}) for offering it back. Another stream, picked or fallen back
  // to, forgets it.
  StreamInfo? _upFrom;
  String _upFromFeed = 'null';

  bool _inPip = false;
  bool _muted = false;
  // The viewer's own choice (M or the menu), kept for every player this screen
  // starts: _muted also follows the browser's own muting (autoplay refused).
  bool _wantMuted = false;
  // Desktop only: the window itself is fullscreen (no title bar or taskbar).
  bool _fullscreen = false;
  // Whether the page was last told to hide the pointer (_sendOverlay).
  bool _cursorHidden = false;
  // The embed page shows its own broken-player message before we take over,
  // so keep it covered until our player reports back.
  bool _ready = false;
  // Takeover failed and the page has nothing watchable of its own, so it is
  // just showing its red notice. Cover that with something presentable.
  bool _failed = false;
  // The game is over (see _showEnded): said in place of "unavailable", and
  // nothing more tried by itself.
  bool _ended = false;
  // The last refresh of the lists found the game gone from them (not an
  // error: both answered).
  bool _matchGone = false;

  // Healing: once the stream has played, a stall or failure (a dead zone on
  // mobile, an expired link) doesn't end it. While the backend's site can't be
  // reached the app waits, checking every 10s (and at once when the page sees
  // the network return), then loads the page again for a fresh link, which
  // starts at the live edge. With the network fine, three reloads that don't
  // get it playing mean the stream itself is gone: say so, as for a stream
  // that never started.
  // What's playing (from the page), for the title bar.
  StreamQuality? _quality;
  // How many are watching, for the title bar (see _refreshViewers).
  int? _viewers;
  Timer? _viewersTimer;
  // What the streams list keeps: the best resolution and frame rate this
  // viewing reached, with the average bitrate while at it (see _onQuality).
  int _bestHeight = 0;
  int _bestFps = 0;
  bool _adaptive = false;
  double _mbpsSum = 0;
  int _mbpsCount = 0;
  DateTime? _savedAt;
  // The title bar shows from the start until the first quality reading (so
  // what's playing gets seen), while the menu is open, and for a few seconds
  // after the mouse moves or the video is tapped (_peek), fullscreen included.
  bool _holdTitle = true;
  bool _menuOpen = false;
  bool _peek = false;
  Timer? _peekTimer;

  bool _everPlayed = false;
  bool _healing = false;
  // When playing resumed after healing, for the "Weak connection" note.
  DateTime? _healedAt;
  bool _offline = false;
  DateTime? _relinkGraceUntil;
  int _healTries = 0;
  Timer? _healTimer;
  // Every stream failed, nothing left: the round again after a while (see
  // _failedForGood).
  Timer? _outageTimer;
  // The stream site's pages don't answer at all (see _waitForSite).
  bool _siteDown = false;
  // pageLoadSecs after a page starts loading, the site checked if it hasn't
  // played (see _checkPage).
  Timer? _pageTimer;

  // Rotation/PiP resume heuristics
  DateTime? _lastPipExitAt;
  bool _wentBackground = false;

  AppLifecycleState _appState = AppLifecycleState.resumed;
  bool _suppressOrientationMarking = false;

  Orientation? _lastOrientation;
  DateTime? _lastOrientationChangeAt;

  @override
  void initState() {
    super.initState();

    // Do NOT auto-enter PiP when user leaves (Home/Recents, etc.)
    _pip.invokeMethod('setAutoPipOnUserLeave', <String, dynamic>{'enabled': false}).catchError((_) {});

    // PiP state updates
    _pip.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'pipChanged') {
        final Object? args = call.arguments;
        final bool inPip = (args is Map && args['inPip'] is bool) ? args['inPip'] as bool : false;
        if (mounted) setState(() => _inPip = inPip);

        if (inPip) {
          // Do not record orientation changes while in PiP
          _suppressOrientationMarking = true;
        } else {
          _lastPipExitAt = DateTime.now();
          // Re-enable marking on next frame after we’re out of PiP.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _suppressOrientationMarking = false;
          });
        }
      }
      return null;
    });

    // Initial PiP state
    _pip
        .invokeMethod('isInPip')
        .then((dynamic v) {
          if (mounted) setState(() => _inPip = (v == true));
        })
        .catchError((_) {});

    _stream = widget.stream;
    _picked = widget.stream;
    _match = widget.match;
    PlayerLog.add('[app] playing ${_match.title} · ${_stream.name} · ${_stream.embedUrl}');
    _streams = widget.streams;
    _tried.add(_stream.embedUrl);
    _allowedUri = Uri.parse(_stream.embedUrl);
    _loadRecent();
    _loadFailures();
    _checkCurrent();
    _viewers = _match.viewers;
    _refreshViewers();
    _viewersTimer = Timer.periodic(const Duration(milliseconds: PlayerTuning.viewersRefreshMs), (_) => _refreshViewers());

    _web = PlayerWebView(
      url: _allowedUri,
      isAllowed: _isAllowedDestination,
      onMessage: _onPlayerMessage,
      onPageStarted: () {
        _leavingPage = false;
        // Windows: the native window hides until our script has taken the
        // page over (the app's spinner shows meanwhile), then the page draws
        // the overlays (_overlay()).
        _parkNative();
        _overlaySent = null;
        _cover();
        _inject();
      },
      onPageFinished: () {
        _inject();
        if (Platform.isWindows) _pageTakenOver();
      },
    );
    _openPage(_stream, initial: true);
    _watchPage();

    // Always light status bar (icons) over black
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark, // iOS
        systemNavigationBarColor: Colors.black,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );

    // Go edge-to-edge but keep bars visible (fullscreen on a car's screen).
    applySystemUi();

    WidgetsBinding.instance.addObserver(this);
  }

  void _onPlayerMessage(String message) {
    if (!mounted) return;
    if (message.startsWith('key:')) {
      _onKey(message.substring(4));
      return;
    }
    if (message.startsWith('log:')) {
      debugPrint('[player] ${message.substring(4)}');
      // Tagged with the stream: two desktop windows write to one log.
      PlayerLog.add('[player] (${_stream.name}) ${message.substring(4)}');
      return;
    }
    if (message.startsWith('quality:')) {
      if (_leavingPage) return;
      try {
        final Map<String, dynamic> j = jsonDecode(message.substring(8)) as Map<String, dynamic>;
        final StreamQuality q = StreamQuality(height: j['h'] as int, fps: j['fps'] as int, mbps: (j['mbps'] as num).toDouble(), adaptive: j['adaptive'] == true);
        if (q != _quality) setState(() => _quality = q);
        // The title bar has stayed up since the start; now it has what's
        // playing to show, let it go after the usual few seconds.
        if (_holdTitle) {
          _holdTitle = false;
          _peekTitle(byUser: false);
        }
        _onQuality(q);
      } catch (_) {}
      return;
    }
    if (message == 'pointer') {
      _peekTitle();
      return;
    }
    if (message.startsWith('ui:')) {
      _onOverlayClick(message.substring(3));
      return;
    }
    // A tap or click on the video: shows the title bar, or closes the streams
    // row if it's open (tapping away from it, as with any sheet).
    if (message == 'pointer:down') {
      _tapVideo();
      return;
    }
    if (message.startsWith('switching:')) {
      final List<String> part = message.split(':');
      final bool down = part[1] == 'down';
      _startFeed = down ? _startFeed + 1 : (_startFeed > 0 ? _startFeed - 1 : 0);
      final String q = part.length > 2 && part[2].isNotEmpty ? part[2] : (down ? 'a lower quality' : 'a higher quality');
      // A new step down: its offer back stays up again.
      if (down) _upLeftFor = null;
      setState(() {
        _ready = false;
        _upTo = null;
        _upNote = false;
        _waitText = (down ? PlayerText.switchingDown : PlayerText.switchingUp).replaceAll('{quality}', q);
      });
      return;
    }
    if (message.startsWith('lower:')) {
      // No lower feed in this stream: the game's SD stream, loaded afresh
      // like a fallback (a brief spinner saying why), the HD one offered back.
      final StreamInfo? sd = _lowerStream();
      if (sd == null) return;
      final List<String> part = message.split(':');
      final int bw = int.tryParse(part[1]) ?? 0;
      final int h = part.length > 2 ? int.tryParse(part[2]) ?? 0 : 0;
      final int height = h > 0 ? h : _bestHeight;
      PlayerLog.add('[app] weak connection: stepping down to ${sd.name} (SD)');
      _switchTo(sd, upFrom: _stream, upFeed: jsonEncode(<String, int>{'bw': bw, 'h': height}));
      setState(() => _waitText = PlayerText.switchingDown.replaceAll('{quality}', 'SD'));
      return;
    }
    if (message == 'upstream') {
      final StreamInfo? hd = _upFrom;
      if (hd == null) return;
      final int h = (jsonDecode(_upFromFeed) as Map<String, dynamic>)['h'] as int? ?? 0;
      _switchTo(hd);
      setState(() => _waitText = PlayerText.switchingUp.replaceAll('{quality}', h > 0 ? '${h}p' : 'HD'));
      return;
    }
    if (message.startsWith('canup:')) {
      final String q = message.substring(6);
      setState(() {
        _upTo = q.isEmpty ? null : q;
        if (_upTo == null) _upNote = false;
      });
      // Over the video by itself, and it stays: a timed one was easy to miss,
      // and finding it meant bringing up the title bar to look (2026-12-14).
      // Left once for this stream, it's with the title bar only.
      if (_upTo != null && _upLeftFor != _stream.embedUrl && !_upNote) setState(() => _upNote = true);
      return;
    }
    if (message.startsWith('slowstart:')) {
      final bool network = message == 'slowstart:network';
      // Nothing arriving at all may be no connection rather than the source.
      (network ? Future<bool>.value(true) : _siteReachable()).then((bool online) {
        if (!mounted || _ready) return;
        setState(() => _waitText = network ? PlayerText.slowConnection : (online ? PlayerText.slowSource : 'Waiting for connection…'));
      });
      return;
    }
    if (message == 'weak') {
      // Not over the reconnecting spinner, which says so itself, nor in the
      // half minute after it: by then the connection is back, and the note
      // only came as it recovered.
      final DateTime? back = _healedAt;
      if (_healing || (back != null && DateTime.now().difference(back) < const Duration(seconds: 30))) return;
      // Up until it's played steadily a while ('weakok').
      _showNote(PlayerText.weakConnection, PlayerIcons.weakConnection, sticky: true);
      return;
    }
    if (message == 'weakok') {
      // Playing again: the note goes after 10 s of it, so a connection that
      // stutters on doesn't flash it off and on.
      if (_switchedNote != PlayerText.weakConnection) return;
      _noteTimer?.cancel();
      _noteTimer = Timer(const Duration(seconds: 10), () {
        if (mounted && _switchedNote == PlayerText.weakConnection) setState(() => _switchedNote = null);
      });
      return;
    }
    if (message == 'stalled') {
      _heal();
      return;
    }
    if (message == 'online') {
      // The page is getting a fresh link and carrying on (see relink()); it
      // says "playing" when it does. Reload only if it hasn't within 8 s.
      if (_healing) {
        _relinkGraceUntil = DateTime.now().add(const Duration(seconds: 8));
        _healTimer?.cancel();
        _healTimer = Timer(const Duration(seconds: 8), () {
          if (mounted && _healing) _healNow();
        });
      }
      return;
    }
    setState(() {
      // Anything other than success means we cannot do better than
      // showing the page itself, so stop covering it either way.
      if (message == 'playing' || message == 'passthrough') {
        _ready = true;
        _waitText = null;
        _failed = false;
        _ended = false;
        _everPlayed = true;
        if (_healing) _healedAt = DateTime.now();
        // It works after all: no longer "Failed … ago".
        _failures.remove(_stream.embedUrl);
        StreamFailures.clear(_stream.embedUrl);
        _healing = false;
        _offline = false;
        _healTries = 0;
        _healTimer?.cancel();
        // Fell back to this one: say so briefly, then get out of the way.
        if (_trying != null) _showNote(PlayerText.switchedTo.replaceAll('{stream}', _label(_stream)), PlayerIcons.switched, rebuild: false);
        _trying = null;
        _fallbackFrom = null;
        // Stepped down: the stream picked, which opening it again starts on.
        Recents.played(_match, _upFrom ?? _stream).then((_) => _loadRecent());
        // The title bar waits for the first quality reading, but a slow decoder
        // may never give a believable one: let it go 10 s into playback anyway
        // (if it's still this stream).
        final StreamInfo playing = _stream;
        Timer(const Duration(seconds: 10), () {
          if (mounted && _holdTitle && _stream == playing) {
            _holdTitle = false;
            _peekTitle(byUser: false);
          }
        });
      } else if (message == 'nested') {
        _playInner(_stream);
      } else if (message == 'muted') {
        _muted = true;
      } else if (message == 'unmuted') {
        _muted = false;
      } else if (_everPlayed) {
        // Stopped after playing, or a healing reload that didn't get a stream
        // (the next try is already scheduled).
        if (!_healing) WidgetsBinding.instance.addPostFrameCallback((_) => _heal());
      } else {
        // no-stream / fatal / unsupported / hls-load-failed / blocked
        WidgetsBinding.instance.addPostFrameCallback((_) => _failedForGood());
      }
    });
  }

  // The game's SD stream to step down to from an HD one with no lower feed of
  // its own: the same broadcaster's (ppv's 540p copy), else the same
  // language's; never one that failed lately.
  StreamInfo? _lowerStream() {
    if (!_stream.hd) return null;
    final List<StreamInfo> sd = _streams.where((StreamInfo s) => !s.hd && !_failures.containsKey(s.embedUrl)).toList();
    if (sd.isEmpty) return null;
    return sd.firstWhere((StreamInfo s) => s.source == _stream.source, orElse: () => sd.firstWhere((StreamInfo s) => s.language == _stream.language, orElse: () => sd.first));
  }

  // "Delta 1 (HD)"
  String _label(StreamInfo s) => '${s.name} (${s.hd ? 'HD' : 'SD'})';

  // The stream has failed for good (never started, or the reconnects gave up):
  // move on to the next one like it, or say it's unavailable. HD for HD and SD
  // for SD, then the other kind, best sources first, the same language if there
  // is one, never one already tried. No limit: Back leaves any time.
  Future<void> _failedForGood() async {
    if (!mounted) return;
    // The whole site down, not this stream: the others on it are too.
    if (await _streamSiteDown(_stream)) {
      _waitForSite();
      return;
    }
    if (!mounted) return;
    // Back up, with a page from while it was down still saying "no-stream"
    // (desktop's error page does, every ~25 s): this stream again first, not
    // the next one.
    if (_siteDown) {
      PlayerLog.add('[app] the stream site answers again');
      _switchTo(_stream, fallback: true);
      return;
    }
    _failures[_stream.embedUrl] = DateTime.now();
    StreamFailures.mark(_stream.embedUrl);
    // Only what the site lists for the game now: streams get pulled (a game
    // winding down), and the list from when the player opened sent fallbacks
    // after streams that were gone.
    _matchGone = false;
    await _refreshStreams().timeout(const Duration(seconds: 10), onTimeout: () {});
    if (!mounted) return;
    if (_matchGone && _gameOver) {
      _showEnded();
      return;
    }
    // The same kind first; when none of those are left, the other kind (an SD
    // stream beats nothing when every HD one is down).
    // Recently failed ones only after every other.
    final List<StreamInfo> untried = _streams.where((StreamInfo s) => !_tried.contains(s.embedUrl)).toList();
    List<StreamInfo> left = untried.where((StreamInfo s) => s.hd == _stream.hd && !_failures.containsKey(s.embedUrl)).toList();
    if (left.isEmpty) left = untried.where((StreamInfo s) => !_failures.containsKey(s.embedUrl)).toList();
    if (left.isEmpty) left = untried.where((StreamInfo s) => s.hd == _stream.hd).toList();
    if (left.isEmpty) left = untried;
    if (left.isEmpty) {
      setState(() {
        _failed = true;
        _trying = null;
        _fallbackFrom = null;
      });
      // The round again by itself until one plays or Back: a whole site down,
      // or its video host refusing every segment, gave up for good when it
      // came back minutes later.
      _outageTimer?.cancel();
      _outageTimer = Timer(const Duration(seconds: PlayerTuning.outageRetrySecs), () {
        if (!mounted || !_failed) return;
        PlayerLog.add('[app] every stream failed: trying the round again');
        // From the stream picked, not the one that failed last (taken as
        // picked from then on: TNF's feeds came up together and the TV played
        // SD, 2026-12-03).
        _switchTo(_picked);
      });
      return;
    }
    // The language itself, not the label around it: "English" and
    // "English - NBC" are the same language.
    String lang(StreamInfo s) => s.language.trim().split(RegExp(r'[\s\-–(,/]+')).first.toLowerCase();
    final StreamInfo next = left.firstWhere((StreamInfo s) => lang(s) == lang(_stream), orElse: () => left.first);
    final String from = PlayerText.stoppedWorking.replaceAll('{stream}', _label(_stream));
    _switchTo(next, fallback: true);
    setState(() {
      _fallbackFrom = from;
      _trying = PlayerText.trying.replaceAll('{stream}', _label(next));
    });
  }

  // Play [s] in place of what's playing. A pick from the streams row starts a
  // fresh round of falling back; a fallback carries on the current one.
  void _switchTo(StreamInfo s, {bool fallback = false, StreamInfo? upFrom, String upFeed = 'null'}) {
    _saveQuality();
    _upFrom = upFrom;
    _upFromFeed = upFeed;
    _leavingPage = true;
    _healTimer?.cancel();
    _outageTimer?.cancel();
    _siteDown = false;
    _startFeed = 0;
    _waitText = null;
    setState(() {
      if (!fallback) {
        _tried.clear();
        _trying = null;
        _fallbackFrom = null;
        _picked = s;
      }
      _tried.add(s.embedUrl);
      // The title bar waits for the new stream's quality, as at the start.
      _holdTitle = true;
      _stream = s;
      PlayerLog.add('[app] switched to ${_stream.name} · ${_stream.embedUrl}');
      _quality = null;
      _bestHeight = 0;
      _bestFps = 0;
      _adaptive = false;
      _mbpsSum = 0;
      _mbpsCount = 0;
      _savedAt = null;
      _ready = false;
      _failed = false;
      _ended = false;
      _everPlayed = false;
      _healing = false;
      _offline = false;
      _healTries = 0;
      _rowOpen = false;
      _switchedNote = null;
      _upTo = null;
      _upNote = false;
    });
    _openPage(s);
  }

  // Load the page that plays [s], its embed page. `initial`: the web view is
  // already loading it.
  Future<void> _openPage(StreamInfo s, {bool initial = false}) async {
    if (initial) return;
    _loadPage(Uri.parse(s.embedUrl));
  }

  void _loadPage(Uri page) {
    _allowedUri = page;
    _parkNative();
    _web.load(page).catchError((_) {});
    _watchPage();
  }

  // A page whose site doesn't answer took 2.5 min to say "no-stream" (the
  // web view waits out the connection), then fell back to another stream on
  // the same site. pageLoadSecs in without playing, the site is checked;
  // down, the player waits on it (as the TV gives up on the page then).
  void _watchPage() {
    _pageTimer?.cancel();
    _pageTimer = Timer(const Duration(seconds: PlayerTuning.pageLoadSecs), () async {
      if (!mounted || _ready || _siteDown || _failed) return;
      final StreamInfo s = _stream;
      if (await _streamSiteDown(s) && mounted && !_ready && !_siteDown && _stream == s) _waitForSite();
    });
  }

  // The page's player sits in another site's frame, out of the takeover's
  // reach (golf: embed.st -> rockystream.st -> embed.st again): play the real
  // player page inside it, if there is one (Backend.innerPlayerUrl). By
  // what the page does, not by source, so a source that starts nesting is
  // covered. If there's none, the page says "blocked" as before.
  Future<void> _playInner(StreamInfo s) async {
    final String inner = await _api.innerPlayerUrl(s.embedUrl);
    if (!mounted || _stream.embedUrl != s.embedUrl || inner == s.embedUrl) return;
    debugPrint("[player] player in another site's frame: playing $inner");
    PlayerLog.add("[player] player in another site's frame: playing $inner");
    _loadPage(Uri.parse(inner));
  }

  // The title bar's viewer count, asked for when the game opens and every
  // viewersRefreshMs after (shared/app_data.json), so it's never the count
  // from when the stream started. A failed ask keeps the last.
  Future<void> _refreshViewers() async {
    final ApiMatch m = _match;
    try {
      final int? v = await _api.fetchViewers(m);
      if (mounted && identical(m, _match) && v != null && v != _viewers) setState(() => _viewers = v);
    } catch (_) {}
  }

  // A recent game's stream: that game becomes the one playing, and its other
  // streams load for the row and for falling back.
  Future<void> _playRecent(RecentGame r) async {
    setState(() {
      _match = r.match;
      _streams = <StreamInfo>[r.stream];
      _viewers = null;
    });
    _refreshViewers();
    _switchTo(r.stream);
    try {
      await _nowPlaying.invokeMethod('show', <String, dynamic>{'title': r.match.title});
    } catch (_) {}
    // Its streams as the site lists them now: the ones remembered with it may
    // be long gone (a stream played hours ago, since pulled). If the one we're
    // trying isn't listed any more, move on now rather than wait for it to fail.
    await _refreshStreams();
    if (!mounted || _match.id != r.match.id || _stream.embedUrl != r.stream.embedUrl) return;
    if (_streams.isNotEmpty && !_streams.any((StreamInfo s) => s.embedUrl == r.stream.embedUrl)) _failedForGood();
  }

  // Recent games other than this one, for the pill and the row.
  Future<void> _loadRecent() async {
    final List<RecentGame> all = await Recents.all();
    if (mounted) setState(() => _recent = all.where((RecentGame r) => r.match.id != _match.id).toList());
  }

  // This game's other streams for the row: the same HD/SD as what's playing
  // first, then the rest, best sources first within each; recently failed ones
  // last, so they only show when there's room.
  List<StreamInfo> get _rowStreams {
    final List<StreamInfo> others = _streams.where((StreamInfo s) => s.embedUrl != _stream.embedUrl).toList();
    final List<StreamInfo> ok = others.where((StreamInfo s) => !_failures.containsKey(s.embedUrl)).toList();
    final List<StreamInfo> failed = others.where((StreamInfo s) => _failures.containsKey(s.embedUrl)).toList();
    List<StreamInfo> byKind(List<StreamInfo> l) => <StreamInfo>[...l.where((StreamInfo s) => s.hd == _stream.hd), ...l.where((StreamInfo s) => s.hd != _stream.hd)];
    return <StreamInfo>[...byKind(ok), ...byKind(failed)].take(PlayerTuning.rowThisGame).toList();
  }

  Future<void> _loadFailures() async {
    final Map<String, DateTime> f = await StreamFailures.all();
    if (mounted) setState(() => _failures = f);
  }

  bool get _hasRow => _rowStreams.isNotEmpty || _rowRecent.isNotEmpty;

  // ---- TV: the remote, as on the Roku (PlayerScreen.brs, onKeyEvent) ----
  // Any press brings the title bar up; Down with it up opens the streams row,
  // where Left and Right pick a card, OK plays it, and Up or Back closes it.
  // OK takes the better quality while it's offered, and tries again when the
  // stream is unavailable. Nothing in the player takes the focus itself.
  int _rowFocus = 0;

  bool get _chromeUp => kDebugMode || _holdTitle || _menuOpen || _peek || (_rowOpen && !_rowFading);

  KeyEventResult _onRemote(FocusNode _, KeyEvent e) {
    final LogicalKeyboardKey k = e.logicalKey;
    final bool ok = k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.gameButtonA;
    final bool ours =
        ok ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.mediaPlayPause;
    // Back, volume and the rest are the system's.
    if (!ours) return KeyEventResult.ignored;
    if (e is KeyUpEvent) return KeyEventResult.handled;
    final bool held = e is KeyRepeatEvent;
    if (_rowOpen) {
      final int count = _rowStreams.length + _rowRecent.length;
      _peekTitle();
      if (k == LogicalKeyboardKey.arrowUp) {
        _closeRow();
      } else if (k == LogicalKeyboardKey.arrowLeft) {
        setState(() => _rowFocus = (_rowFocus - 1).clamp(0, count - 1));
      } else if (k == LogicalKeyboardKey.arrowRight) {
        setState(() => _rowFocus = (_rowFocus + 1).clamp(0, count - 1));
      } else if (ok && !held && _rowFocus < count) {
        final int i = _rowFocus;
        if (i < _rowStreams.length) {
          _switchTo(_rowStreams[i]);
        } else {
          _playRecent(_rowRecent[i - _rowStreams.length]);
        }
      }
      return KeyEventResult.handled;
    }
    if (held) return KeyEventResult.handled;
    if (ok && _failed) {
      _ended ? _switchTo(_stream) : _refresh();
    } else if (ok && _upTo != null && _switchedNote == null && (_upNote || _chromeUp)) {
      _switchUp();
    } else if (k == LogicalKeyboardKey.arrowDown && _chromeUp && _hasRow) {
      _rowFocus = 0;
      _openRow();
    } else {
      _peekTitle();
    }
    return KeyEventResult.handled;
  }

  Future<void> _openRow() async {
    if (_rowOpen || !_hasRow || _inPip) return;
    // The menu button makes way for the row (it would sit on its last card),
    // so an open menu closes with it rather than holding the title bar up.
    setState(() {
      _rowOpen = true;
      _menuOpen = false;
    });
    _peekTitle();
    final Map<String, StreamQuality> q = await StreamQuality.all();
    if (mounted) setState(() => _qualities = q);
    await _loadFailures();
    await _checkCurrent();
    await _loadRecent();
    // And this game's streams as they are now, so pulled ones aren't offered.
    await _refreshStreams();
  }

  // Finished games drop out of RECENT: keep those on the site's live list, and
  // 24/7 channels (no start time) still on its full list, which they aren't on
  // the live one. The full list alone won't do: it keeps games for hours after
  // they end. Checked when the player opens, so the row rarely changes once
  // it's up, and again at most once a minute.
  Future<void> _checkCurrent() async {
    if (_currentIds != null && DateTime.now().difference(_currentIdsAt!) <= const Duration(minutes: 1)) return;
    try {
      final List<List<ApiMatch>> lists = await Future.wait(<Future<List<ApiMatch>>>[_api.fetchLiveMatches(), _api.fetchAllMatches()]);
      _currentIds = <String>{
        for (final ApiMatch m in lists[0]) m.id,
        // The same game can be listed twice, under different ids: MNF was
        // watched as "Philadelphia Eagles vs Dallas Cowboys" while the live
        // list had "Dallas Cowboys vs Philadelphia Eagles", and RECENT dropped
        // it as finished (2026-10-26, on the TV).
        for (final ApiMatch m in lists[0]) 't:${gameKey(m.title)}',
        for (final ApiMatch m in lists[1])
          if (m.date <= 0) m.id,
      };
      _currentIdsAt = DateTime.now();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  // This game's streams as the site lists them now (its sources change too:
  // a game winding down loses them one by one). Left as they were if the site
  // can't be reached or no longer lists the game. From both of the site's
  // lists (see currentSources): taking the full one alone, Oklahoma-Texas's
  // row lost all four admin streams.
  Future<void> _refreshStreams() async {
    try {
      final String id = _match.id;
      final List<MatchSourceRef>? sources = await _api.currentSources(id);
      if (_match.id == id) _matchGone = sources == null;
      if (sources == null) return;
      final List<StreamInfo> fresh = await _api.fetchSourcesStreams(sources);
      if (mounted && _match.id == id) setState(() => _streams = fresh);
    } catch (_) {}
  }

  // The row's RECENT: still on, started, newest first.
  List<RecentGame> get _rowRecent {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final Set<String>? ids = _currentIds;
    return _recent.where((RecentGame r) => (ids == null || ids.contains(r.match.id) || ids.contains('t:${gameKey(r.match.title)}')) && r.match.date <= now).take(PlayerTuning.rowRecent).toList();
  }

  // A game the same however it's listed: its two sides in either order, "vs"
  // or "at"; anything else, the title as is. (As the TV's gameKey.)
  static String gameKey(String title) {
    final String t = title.toLowerCase().trim().replaceAll(' at ', ' vs ').replaceAll(' v ', ' vs ').replaceAll(' vs. ', ' vs ');
    final List<String> sides = t.split(' vs ');
    if (sides.length != 2) return t;
    final List<String> two = <String>[sides[0].trim(), sides[1].trim()]..sort();
    return two.join('|');
  }

  // The list keeps the best resolution and frame rate this viewing reached (an
  // adaptive player climbs as it measures the connection, and a dip just before
  // leaving shouldn't stick), with the average bitrate while at that level: the
  // stream's typical rate, not whatever the last few seconds happened to be.
  // Each viewing starts afresh, in case the site swaps the feed behind a stream.
  void _onQuality(StreamQuality q) {
    if (q.adaptive) _adaptive = true;
    final bool better = q.height > _bestHeight || (q.height == _bestHeight && q.fps > _bestFps);
    if (better) {
      _bestHeight = q.height;
      _bestFps = q.fps;
      _mbpsSum = 0;
      _mbpsCount = 0;
    }
    if (q.height != _bestHeight || q.fps != _bestFps) return;
    _mbpsSum += q.mbps;
    _mbpsCount++;
    // Readings come every few seconds; save when the level changes and every
    // half minute, and once more on leaving (dispose).
    if (better || _savedAt == null || DateTime.now().difference(_savedAt!) > const Duration(seconds: 30)) _saveQuality();
  }

  void _saveQuality() {
    if (_mbpsCount == 0) return;
    _savedAt = DateTime.now();
    StreamQuality(height: _bestHeight, fps: _bestFps, mbps: (_mbpsSum / _mbpsCount * 10).round() / 10, adaptive: _adaptive).save(_stream.embedUrl);
  }

  // A brief note where the pill sits ("Switched to …", "Weak connection").
  // rebuild: false when already inside a setState.
  // sticky: until it's taken down, not after a few seconds.
  void _showNote(String text, IconData icon, {bool rebuild = true, bool sticky = false}) {
    void apply() {
      _switchedNote = text;
      _noteIcon = icon;
    }

    if (rebuild) {
      setState(apply);
    } else {
      apply();
    }
    _noteTimer?.cancel();
    if (sticky) return;
    _noteTimer = Timer(const Duration(milliseconds: PlayerTuning.switchedNoteMs), () {
      if (mounted) setState(() => _switchedNote = null);
    });
  }

  void _peekTitle({bool byUser = true}) {
    if (!mounted) return;
    if (!_peek) setState(() => _peek = true);
    // Activity while the row was fading out: it stays.
    if (_rowFading) setState(() => _rowFading = false);
    // Any tap or mouse movement: the "Switched to" note has done its job, and
    // would sit where the pill and row go. (Not when the app brings the bar
    // up itself, as when the first quality reading arrives: that wiped a
    // "Weak connection" note a second after it appeared.)
    if (byUser && _switchedNote != null) {
      _noteTimer?.cancel();
      setState(() => _switchedNote = null);
    }
    // The button that stayed up by itself now goes with the title bar.
    if (byUser && _upNote) {
      _upLeftFor = _stream.embedUrl;
      setState(() => _upNote = false);
    }
    _peekTimer?.cancel();
    // Longer with the streams row open, to read the cards; the row goes with
    // the title bar.
    _peekTimer = Timer(Duration(seconds: _rowOpen ? 6 : 3), () {
      if (!mounted) return;
      setState(() {
        _peek = false;
        // Going by itself, the row fades with the title bar (closed by hand,
        // it goes at once, as the pill does).
        if (_rowOpen) _rowFading = true;
      });
      Timer(const Duration(milliseconds: 150), () {
        if (mounted && _rowFading) {
          setState(() {
            _rowOpen = false;
            _rowFading = false;
          });
        }
      });
    });
  }

  // A tap or click on the video, or on the loading / unavailable screen over it.
  void _tapVideo() {
    if (_rowOpen) _closeRow();
    _peekTitle();
  }

  void _closeRow() {
    if (!mounted || !_rowOpen) return;
    setState(() {
      _rowOpen = false;
      _rowFading = false;
    });
    // The title bar stays a moment, with the pill to open the row again.
    _peekTitle();
  }

  void _heal() {
    if (!mounted || _healing) return;
    setState(() {
      _healing = true;
      // The spinner says so itself ("Reconnecting…", "Waiting for
      // connection…"): not the weak note under it too.
      if (_switchedNote == PlayerText.weakConnection) {
        _noteTimer?.cancel();
        _switchedNote = null;
      }
    });
    _healNow();
  }

  Future<void> _healNow() async {
    _healTimer?.cancel();
    final bool online = await _siteReachable();
    if (!mounted || !_healing) return;
    // Back online after being offline: have the page swap in a fresh link and
    // carry on (it says "playing" when it does); reload only if it hasn't
    // within 8 s.
    if (online && _offline) {
      setState(() => _offline = false);
      _relinkGraceUntil = DateTime.now().add(const Duration(seconds: 8));
      _web.runJavaScript('window.__appPlayer && window.__appPlayer.relink && window.__appPlayer.relink()').catchError((_) {});
    }
    // Just back online and the page is swapping in a fresh link: not yet.
    final DateTime? grace = _relinkGraceUntil;
    if (online && grace != null && DateTime.now().isBefore(grace)) {
      _healTimer = Timer(grace.difference(DateTime.now()), () {
        if (mounted && _healing) _healNow();
      });
      return;
    }
    // Online but the stream site itself isn't answering: reloading its page
    // won't help, and three reloads lead to the fallbacks, all on that site.
    if (online && await _streamSiteDown(_stream)) {
      if (mounted && _healing) _waitForSite();
      return;
    }
    if (!mounted || !_healing) return;
    // Long enough after the start that it may be over: whether the site
    // still lists the game, each try (see _showEnded).
    if (online && _gameOver) {
      _matchGone = false;
      await _refreshStreams().timeout(const Duration(seconds: 10), onTimeout: () {});
      if (!mounted || !_healing) return;
      if (_matchGone) {
        _showEnded();
        return;
      }
    }
    if (online && _healTries >= 3) {
      setState(() {
        _healing = false;
        _offline = false;
      });
      _failedForGood();
      return;
    }
    setState(() => _offline = !online);
    if (online) {
      _healTries++;
      _refresh();
    }
    // Offline: look again in 10s. Online: give the reload time to start,
    // longer each time (20s, 40s, 60s).
    final Duration wait = online ? Duration(seconds: 20 * _healTries) : const Duration(seconds: 10);
    _healTimer = Timer(wait, () {
      if (mounted && _healing) _healNow();
    });
  }

  // Started at least endedAfterMinutes ago: old enough that its stream stopping
  // and the game gone from the site's lists means it's over.
  bool get _gameOver =>
      _match.date > 0 && DateTime.now().millisecondsSinceEpoch - _match.date >= PlayerTuning.endedAfterMinutes * 60000;

  // The game is over (_gameOver, its stream stalled or failed, the site no
  // longer listing it): said, and nothing more tried by itself: no reloads,
  // fallbacks or retry round. ppv dropped a game ~3 h after its start and the
  // TV spun through reconnects for a game that was over (2026-11-24). Retry
  // tries the stream once more anyway. As the TV's showEnded.
  void _showEnded() {
    if (!mounted) return;
    PlayerLog.add('[app] the game has ended (the site no longer lists it)');
    _healTimer?.cancel();
    _outageTimer?.cancel();
    _web.runJavaScript('window.__appPlayer && window.__appPlayer.stop && window.__appPlayer.stop()').catchError((_) {});
    setState(() {
      _ended = true;
      _failed = true;
      _healing = false;
      _offline = false;
      _healTries = 0;
      _trying = null;
      _fallbackFrom = null;
    });
  }

  // The stream site itself down, not just this stream: neither its page nor
  // the site's front page answers (no reply in 8 s, or a server error). A
  // stream that's gone still has a page that loads. ppv's pages were all down
  // ~6 min (2026-11-08 12:04). As the TV's pageHostDown.
  Future<bool> _streamSiteDown(StreamInfo s) async {
    Future<bool> answers(Uri u) async {
      try {
        final http.Response r = await http.get(u, headers: <String, String>{'User-Agent': Backend.browserAgent}).timeout(const Duration(seconds: 8));
        return r.statusCode < 500;
      } catch (_) {
        return false;
      }
    }

    final Uri page = Uri.parse(s.embedUrl);
    if (await answers(page)) return false;
    if (await answers(page.replace(path: '/', query: ''))) return false;
    PlayerLog.add("[app] the stream site (${page.host}) isn't answering");
    return true;
  }

  // The stream site down: rather than fall back through its streams (all on
  // it) to "unavailable", wait on this one, looking every outageRetrySecs,
  // and load it again once the site answers. Not a failure of the stream.
  void _waitForSite() {
    if (!mounted) return;
    _healTimer?.cancel();
    _outageTimer?.cancel();
    if (!_siteDown) PlayerLog.add('[app] the stream site is down: trying again every ${PlayerTuning.outageRetrySecs} s');
    setState(() {
      _siteDown = true;
      _healing = false;
      _offline = false;
      _healTries = 0;
      _ready = false;
      _failed = false;
    });
    _outageTimer = Timer(const Duration(seconds: PlayerTuning.outageRetrySecs), () async {
      if (!mounted || !_siteDown) return;
      if (await _streamSiteDown(_stream)) {
        _waitForSite();
        return;
      }
      if (!mounted || !_siteDown) return;
      PlayerLog.add('[app] the stream site answers again');
      _switchTo(_stream, fallback: true);
    });
  }

  // Whether the backend's site answers at all (any status will do).
  Future<bool> _siteReachable() async {
    try {
      await http.head(Uri.parse(BackendConfig.api).replace(path: '/', query: '')).timeout(const Duration(seconds: 6));
      return true;
    } catch (_) {
      return false;
    }
  }

  // Keyboard shortcuts, whether they reach Flutter or come from the page.
  void _onKey(String key) {
    switch (key.toLowerCase()) {
      case 'escape':
        _escape();
      case 'm':
        _toggleMute();
      case 'f':
        _setFullscreen(!_fullscreen);
    }
  }

  // Esc closes the streams row first, then leaves fullscreen, then the player.
  void _escape() {
    if (_rowOpen) {
      _closeRow();
    } else if (_fullscreen) {
      _setFullscreen(false);
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _setFullscreen(bool on) async {
    if (!Platform.isWindows) return;
    try {
      if (on) {
        WindowState.playerFullscreen = true;
        // Done by the runner in one step (see flutter_window.cpp): window_manager
        // leaves the title bar and taskbar up on a maximized window.
        await _window.invokeMethod<void>('setFullScreen', true);
      } else {
        await _leaveFullscreen();
      }
      if (mounted) setState(() => _fullscreen = on);
    } catch (_) {}
  }

  Future<void> _leaveFullscreen() async {
    await _window.invokeMethod<void>('setFullScreen', false);
    // Let the resize events from giving the window back settle first.
    Future<void>.delayed(const Duration(seconds: 1), () => WindowState.playerFullscreen = false);
  }

  void _inject() {
    final String js = _takeoverJs
        .replaceAll('__STUCK_MS__', '${PlayerTuning.stuckDownloadMs}')
        .replaceAll('__SECOND_COPY_MS__', '${PlayerTuning.secondCopyMs}')
        .replaceAll('__UP_HOLD_MS__', '${PlayerTuning.upHoldMs}')
        .replaceAll('__DOWN_PCT__', '${PlayerTuning.downPercent}')
        .replaceAll('__UP_PCT__', '${PlayerTuning.upPercent}')
        .replaceAll('__SLOW_START_MS__', '${PlayerTuning.slowStartMs}')
        .replaceAll('__START_FEED__', '$_startFeed')
        .replaceAll('__LOWER__', '${_lowerStream() != null}')
        .replaceAll('__UP_STREAM__', _upFrom != null ? _upFromFeed : 'null')
        .replaceAll('__WEAK_STALLS__', '${PlayerTuning.weakStalls}')
        .replaceAll('__WEAK_STALL_WINDOW_MS__', '${PlayerTuning.weakStallWindowMs}')
        .replaceAll('__OVERLAY__', '${PlayerTuning.overlayPercent / 100}')
        .replaceAll('__FREEZE_DIM__', '${PlayerTuning.freezeDimPercent / 100}')
        .replaceAll('__FREEZE_MS__', '${PlayerTuning.freezeSpinnerMs}')
        .replaceAll('__AUDIO_CHECK__', '${Platform.isWindows}')
        .replaceAll('__AUDIO_CHECK_MS__', '${PlayerTuning.audioCheckSecs * 1000}')
        .replaceAll('__AUDIO_CHECK_PCT__', '${PlayerTuning.audioCheckPercent}')
        .replaceAll('__AUDIO_CHECK_MISSES__', '${PlayerTuning.audioCheckMisses}');
    // The viewer's mute, for this page's players (see play() in the page).
    _web.runJavaScript('window.__appWantMuted=$_wantMuted;').catchError((_) {});
    _web.runJavaScript(js).catchError((_) {});
  }

  void _cover() {
    if (!mounted) return;
    if (!_ready && !_failed) return;
    setState(() {
      _ready = false;
      _failed = false;
      _ended = false;
    });
  }

  Future<void> _toggleMute() async {
    const String js = '(function(){var v=document.getElementById("appPlayer");if(!v)return "none";v.muted=!v.muted;window.__appWantMuted=v.muted;if(!v.muted)v.play().catch(function(){});return v.muted?"muted":"unmuted";})();';
    try {
      final Object? res = await _web.runJavaScriptReturningResult(js);
      final String r = res.toString().replaceAll('"', '');
      if (mounted && r != 'none') {
        _wantMuted = r == 'muted';
        setState(() => _muted = _wantMuted);
      }
    } catch (_) {}
  }

  Future<void> _enterPip() async {
    try {
      final dynamic ok = await _pip.invokeMethod('enterPip');
      if (mounted && ok == true) {
        setState(() => _inPip = true);
      }
    } catch (_) {
      // Swallow; PiP might not be supported or OS denied it.
    }
  }

  Future<void> _refresh() async {
    _cover();
    try {
      _parkNative();
      await _web.reload();
    } catch (_) {}
  }

  bool _isAllowedDestination(Uri dest) {
    // Allow only the exact same URL (hash changes ok), same origin required.
    if (dest.scheme != _allowedUri.scheme || dest.host != _allowedUri.host || dest.port != _allowedUri.port) {
      return false; // different origin
    }
    final String baseAllowed = _allowedUri.replace(fragment: null).toString();
    final String baseDest = dest.replace(fragment: null).toString();
    return baseDest == baseAllowed;
  }

  @override
  void dispose() {
    // Disable auto-PiP when leaving this screen
    _pip.invokeMethod('setAutoPipOnUserLeave', <String, dynamic>{'enabled': false}).catchError((_) {});
    WidgetsBinding.instance.removeObserver(this);
    _healTimer?.cancel();
    _outageTimer?.cancel();
    _pageTimer?.cancel();
    _peekTimer?.cancel();
    _noteTimer?.cancel();
    _viewersTimer?.cancel();
    _saveQuality();
    // Leaving the player gives the window back its title bar.
    if (_fullscreen) _leaveFullscreen().catchError((_) {});
    _web.dispose();
    super.dispose();
  }

  // ——— Lifecycle: jump-to-live only for true app-resume, not rotation or PiP restore.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appState = state; // track current
    if (state == AppLifecycleState.paused) {
      _wentBackground = true;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      if (!_wentBackground) return; // not a real background-resume
      _wentBackground = false;

      final DateTime now = DateTime.now();

      // Rotation heuristic: only true if we very recently *changed orientation*.
      final bool likelyRotation = _lastOrientationChangeAt != null && now.difference(_lastOrientationChangeAt!).inMilliseconds <= 900;

      // Heuristic: if resume is very close to exiting PiP, it's PiP restore
      final bool justLeftPip = _lastPipExitAt != null && now.difference(_lastPipExitAt!).inMilliseconds <= 1000;

      if (likelyRotation || justLeftPip || _inPip) return;

      _jumpToLive();
    }
  }

  Future<void> _jumpToLive() async {
    // Our player's own way back to live (see toLiveEdge and catchUp in the
    // takeover script), which knows which feeds' live positions to trust.
    const String js = '(function(){var p=window.__appPlayer;return !!(p&&p.built&&p.toLive&&p.toLive());})();';

    try {
      final Object? res = await _web.runJavaScriptReturningResult(js);
      final bool jumped = res == true;
      if (!jumped) {
        // If the page didn't expose seekable ranges, refresh to reattach at live
        _parkNative();
        await _web.reload();
      }
    } catch (_) {
      // If JS failed (cross-origin restrictions, etc.), just reload
      try {
        _parkNative();
        await _web.reload();
      } catch (_) {}
    }
  }

  // ---- The overlays on Windows -------------------------------------------
  // The player's web view is a native window there, which the app can't draw
  // over (see PlayerWebView), so the page draws the overlays: this says what
  // they show, the same as the widgets in build(), and the page sends clicks
  // back (_onOverlayClick). The widgets still build underneath; they show
  // while the native window is hidden (a page loading).

  // What the page was last sent, to send only changes; null after a new page.
  String? _overlaySent;

  // Windows: the native web view sits off-screen while a page loads (the
  // app's spinner shows meanwhile) and moves into place once our script has
  // the page. Off-screen rather than hidden: a hidden WebView2 drops its
  // picture and shows a moment of black when shown again; off-screen it keeps
  // drawing, so its spinner is already there when it arrives.
  bool _nativeShown = false;

  // Windows: off-screen as a page starts to go (a switch, a reload), so the
  // app's spinner shows alone until the new page is ready, as at the start;
  // otherwise the old page's overlay showed, then nothing as it went, then the
  // new one's.
  void _parkNative() {
    _pageReady = false;
    if (Platform.isWindows && _nativeShown && mounted) setState(() => _nativeShown = false);
  }

  // Our script has the current page (see _reveal).
  bool _pageReady = false;


  // Windows, leaving the player: the native window can't take part in the
  // route's animation (it would vanish at once over the sliding list), so
  // the page fades to black, the window moves off-screen, and then the route
  // pops with the app's own black player screen animating out as on a phone.
  bool _leaving = false;


  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    try {
      await _web.runJavaScript(
        "document.documentElement.style.transition='opacity 150ms';document.documentElement.style.opacity='0'",
      );
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 160));
    if (!mounted) return;
    setState(() => _nativeShown = false);
    // Moved before the route starts to animate (the plugin places it a frame later).
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (mounted) Navigator.of(context).pop();
  }

  // The app's fonts for the page, once per run: Barlow Semi Condensed as the
  // app uses it (600 for names, 700 for the HD/SD tags) and Material Icons.
  static Future<String>? _overlayFonts;

  static Future<String> _loadOverlayFonts() async {
    Future<String> face(String family, String asset, String weight) async {
      final ByteData d = await rootBundle.load(asset);
      final String b64 = base64Encode(d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes));
      return "@font-face{font-family:'$family';font-weight:$weight;src:url(data:font/ttf;base64,$b64)}";
    }

    final List<String> faces = await Future.wait(<Future<String>>[
      face(kCondensedFont, 'assets/fonts/BarlowSemiCondensed-SemiBold.ttf', '600'),
      face(kCondensedFont, 'assets/fonts/BarlowSemiCondensed-Bold.ttf', '700'),
      face('MaterialIcons', 'fonts/MaterialIcons-Regular.otf', 'normal'),
    ]);
    return faces.join();
  }

  // Our script has the page: give it the fonts and the overlay, then show it
  // once the stream plays (_reveal).
  Future<void> _pageTakenOver() async {
    try {
      final String css = await (_overlayFonts ??= _loadOverlayFonts());
      await _web.runJavaScript('window.__appOverlay && window.__appOverlay.fonts(${jsonEncode(css)})');
    } catch (_) {}
    if (!mounted) return;
    _overlaySent = null;
    _sendOverlay(kDebugMode || _holdTitle || _menuOpen || _peek || (_rowOpen && !_rowFading));
    _pageReady = true;
    _reveal();
  }

  // Into place once the page is ours and the stream plays: until then, and
  // whenever it waits again, the app's own spinner and text (a fallback's
  // "stopped working / Trying …") show, and the window arrives with the
  // picture. The page never draws a spinner, so nothing hands over.
  bool _revealing = false;
  Future<void> _reveal() async {
    bool playing() => _pageReady && _ready && !_healing && !_failed && !_leaving;
    if (!Platform.isWindows || !playing() || _nativeShown || _revealing) return;
    _revealing = true;
    // A moment for the page to draw its overlay off-screen first.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _revealing = false;
    if (mounted && playing() && !_nativeShown) setState(() => _nativeShown = true);
  }

  void _sendOverlay(bool chrome) {
    if (!mounted) return;
    final String json = jsonEncode(_overlay(chrome));
    if (json == _overlaySent) return;
    _overlaySent = json;
    _web.runJavaScript('window.__appOverlay && window.__appOverlay.render($json)').catchError((_) {});
    // WebView2 changes the pointer only when it moves, unless the web view
    // has keyboard focus, and F (which went fullscreen) leaves that with the
    // app: the arrow stayed on the picture with the page's cursor at none.
    // With focus, the page still hands Esc, M and F back (see keydown). Only
    // while this is the window in front: in a window, focus mustn't be taken
    // from another app the mouse just happens to rest over us beside.
    final bool hide = !chrome;
    if (hide && !_cursorHidden && Platform.isWindows) {
      windowManager.isFocused().then((bool front) {
        if (front && mounted && _cursorHidden) _web.focus().catchError((_) {});
      }).catchError((_) {});
    }
    _cursorHidden = hide;
  }

  String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  Map<String, Object?> _overlay(bool chrome) {
    Map<String, Object?> streamCard(StreamInfo s) {
      final StreamQuality? q = _qualities[s.embedUrl];
      final DateTime? failedAt = _failures[s.embedUrl];
      return <String, Object?>{
        'tag': s.hd ? 'HD' : 'SD',
        'tagColor': _hex(s.hd ? AppPalette.hd : AppPalette.sd),
        'title': s.name,
        'warning': failedAt == null ? null : StreamFailures.note(failedAt),
        'warningColor': _hex(AppPalette.failed),
        'detail': <String>[if (failedAt == null) q?.label ?? PlayerText.notPlayed, if (s.language.isNotEmpty) s.language].join(' · '),
        'detailLines': 2,
      };
    }

    // A game's badges for the page (its poster without two teams, else its
    // sport's icon): the recents cards and the title bar.
    Map<String, Object?> discs(ApiMatch m) {
      final List<TeamInfo>? teams = orderedTeams(m);
      final String poster = Backend.current.posterUrl(m);
      Map<String, Object?>? badge(TeamInfo t) {
        final BadgeImage? b = Backend.current.badgeImage(t.badge);
        return b == null ? null : <String, Object?>{'url': b.url, 'crop': b.crop};
      }

      return <String, Object?>{
        'badges': teams == null ? null : <Map<String, Object?>?>[badge(teams[0]), badge(teams[1])],
        'poster': teams == null && poster.isNotEmpty ? poster : null,
        'sportIcon': sportIcon(m.category).codePoint,
      };
    }

    Map<String, Object?> recentCard(RecentGame r) {
      final StreamQuality? q = _qualities[r.stream.embedUrl];
      return <String, Object?>{
        ...discs(r.match),
        'title': r.match.title,
        'detail': q == null ? r.stream.name : '${q.resolution} · ${r.stream.name}',
        'detailLines': 1,
      };
    }

    return <String, Object?>{
      'chrome': chrome && !_inPip,
      'title': _match.title,
      'subtitle': <String>[if (_quality != null) _quality!.label, sourceLabel(_stream.source), 'Stream ${_stream.streamNo}'].join(' · '),
      'viewers': _viewers == null ? null : formatViewers(_viewers!),
      'discs': discs(_match),
      'pill': _hasRow && !_rowOpen && _switchedNote == null,
      'pillLabel': PlayerText.streamsPill,
      'up': _upTo != null && !_rowOpen && _switchedNote == null
          ? <String, Object?>{'label': _upTo, 'long': PlayerText.upAvailable.replaceAll('{quality}', _upTo!), 'shown': chrome, 'popup': _upNote && !chrome}
          : null,
      'note': _switchedNote != null && !_rowOpen ? <String, Object?>{'text': _switchedNote, 'icon': _noteIcon.codePoint} : null,
      'row': _rowOpen
          ? <String, Object?>{
              'thisLabel': PlayerText.thisGame,
              'recentLabel': PlayerText.recent,
              'streams': <Map<String, Object?>>[for (final StreamInfo s in _rowStreams) streamCard(s)],
              'recent': <Map<String, Object?>>[for (final RecentGame r in _rowRecent) recentCard(r)],
            }
          : null,
      'rowFading': _rowFading,
      'menu': _rowOpen ? null : <String, Object?>{'open': _menuOpen, 'muted': _muted},
      // Over the video once the title bar goes, in a window too (as YouTube).
      'hideCursor': !chrome,
      'icons': <String, int>{
        'pill': PlayerIcons.streamsPill.codePoint,
        'up': PlayerIcons.qualityUp.codePoint,
        'menu': Icons.menu.codePoint,
        'close': Icons.close.codePoint,
        'volumeOn': Icons.volume_up.codePoint,
        'volumeOff': Icons.volume_off.codePoint,
        'refresh': Icons.refresh.codePoint,
        'viewers': Icons.visibility.codePoint,
      },
    };
  }

  // A remote can't press the button itself, so on a TV it says which key does.
  String get _upLabel => <String>[PlayerText.upAvailable.replaceAll('{quality}', _upTo!), if (onTv) PlayerText.tvBackKeys].join(' · ');

  void _switchUp() {
    setState(() => _upNote = false);
    _web.runJavaScript('window.__appPlayer && window.__appPlayer.up && window.__appPlayer.up()').catchError((_) {});
  }

  void _onOverlayClick(String what) {
    final List<String> part = what.split(':');
    final int? i = part.length > 1 ? int.tryParse(part[1]) : null;
    switch (part[0]) {
      case 'pill':
        _openRow();
      case 'up':
        _switchUp();
      case 'stream':
        final List<StreamInfo> l = _rowStreams;
        if (i != null && i < l.length) _switchTo(l[i]);
      case 'recent':
        final List<RecentGame> l = _rowRecent;
        if (i != null && i < l.length) _playRecent(l[i]);
      case 'menu':
        setState(() => _menuOpen = !_menuOpen);
        _peekTitle();
      case 'mute':
        setState(() => _menuOpen = false);
        _toggleMute();
        _peekTitle();
      case 'refresh':
        setState(() => _menuOpen = false);
        _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only record orientation changes when we're truly resumed and not in PiP,
    // and not currently suppressing due to a PiP transition.
    if (_appState == AppLifecycleState.resumed && !_inPip && !_suppressOrientationMarking) {
      final Orientation current = MediaQuery.of(context).orientation;
      if (_lastOrientation == null) {
        _lastOrientation = current;
      } else if (_lastOrientation != current) {
        _lastOrientation = current;
        _lastOrientationChangeAt = DateTime.now();
      }
    }

    // The title bar and the menu: up together, or hidden together. Debug builds
    // keep them up, so the quality can be read and screenshots taken any time.
    final bool chrome = _chromeUp;
    final bool upPopup = _upNote && !chrome && !_rowOpen && _switchedNote == null;
    if (Platform.isWindows) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sendOverlay(chrome);
        // Waiting (loading, a stall, a quality switch, unavailable): the app's
        // own spinner and text, as on the phone and the TV; back on playing.
        if (_failed || !_ready || _healing) {
          if (_nativeShown) setState(() => _nativeShown = false);
        } else {
          _reveal();
        }
      });
    }

    // Desktop has no system back button: Esc leaves the player, M mutes and F
    // goes fullscreen. (The page forwards these too, for when the web view has
    // keyboard focus.)
    // Back (the phone's gesture or button) closes the streams row first, as
    // Back does on the Roku.
    return PopScope(
      canPop: !_rowOpen && (!Platform.isWindows || _leaving),
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (didPop) return;
        if (_rowOpen) {
          _closeRow();
        } else if (Platform.isWindows) {
          _leave();
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): _escape,
          const SingleActivator(LogicalKeyboardKey.keyM): _toggleMute,
          const SingleActivator(LogicalKeyboardKey.keyF): () => _setFullscreen(!_fullscreen),
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: onTv ? _onRemote : null,
          descendantsAreFocusable: !onTv,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              systemNavigationBarColor: Colors.black,
              systemNavigationBarIconBrightness: Brightness.light,
            ),
            child: Scaffold(
              backgroundColor: Colors.black,
              // A TV's margins are for what's over the video, not for the video.
              body: SafeArea(
                top: false,
                bottom: false,
                left: !onTv,
                right: !onTv,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    SizedBox.expand(child: _WebViewHolder(shown: _nativeShown)),
                    if (_failed)
                      ColoredBox(
                        color: Colors.black,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const Icon(Icons.videocam_off, color: Colors.white54, size: 40),
                              const SizedBox(height: 12),
                              if (_ended) ...<Widget>[
                                const Text(PlayerText.gameEnded, style: TextStyle(color: Colors.white)),
                                if (onTv)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 4),
                                    child: Text(PlayerText.tvEndedKeys, style: TextStyle(color: Colors.white54, fontSize: 12)),
                                  ),
                              ] else ...<Widget>[
                                const Text(PlayerText.unavailable, style: TextStyle(color: Colors.white)),
                                const SizedBox(height: 4),
                                Text(onTv ? PlayerText.tvRetryKeys : PlayerText.unavailableHint, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                const SizedBox(height: 4),
                                Text(PlayerText.retryingEvery.replaceAll('{n}', '${PlayerTuning.outageRetrySecs}'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                              ],
                              const SizedBox(height: 16),
                              if (!onTv) TextButton(onPressed: _ended ? () => _switchTo(_stream) : _refresh, child: const Text(PlayerText.retry)),
                            ],
                          ),
                        ),
                      )
                    else if (!_ready || _healing)
                      _Backdrop(
                        url: Backend.current.backdropUrl(_match),
                        child: Center(
                          // The spinner in the true centre whether or not there's
                          // text; the text goes under it without moving it.
                          child: Stack(
                            alignment: Alignment.center,
                            clipBehavior: Clip.none,
                            children: <Widget>[
                              const CircularProgressIndicator(color: Colors.white),
                              if (_siteDown)
                                Transform.translate(
                                  offset: const Offset(0, 52),
                                  child: Text(
                                    '${PlayerText.siteUnreachable}\n${PlayerText.retryingEvery.replaceAll('{n}', '${PlayerTuning.outageRetrySecs}')}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white70),
                                  ),
                                )
                              // Falling back: what stopped, and what's next.
                              else if (_trying != null)
                                Transform.translate(
                                  offset: const Offset(0, 56),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(_fallbackFrom ?? '', style: const TextStyle(color: Colors.white)),
                                      const SizedBox(height: 2),
                                      Text(_trying!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                                    ],
                                  ),
                                )
                              else if (_healing)
                                Transform.translate(
                                  offset: const Offset(0, 44),
                                  child: Text(_offline ? 'Waiting for connection…' : 'Reconnecting…', style: const TextStyle(color: Colors.white70)),
                                )
                              else if (_waitText != null)
                                Transform.translate(
                                  offset: const Offset(0, 44),
                                  child: Text(
                                    _waitText!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: Colors.white70),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    // On Windows the rest is drawn by the page (_overlay()): the
                    // app's own would show only while a page loads, and swapping
                    // between the two looked like the whole UI flickering.
                    if (!Platform.isWindows) ...<Widget>[
                      // Over the loading / unavailable screens the page can't see
                      // taps or the mouse, so the app listens: the title bar (what's
                      // being tried) and the Streams pill come up as over video, so
                      // another stream can be picked without waiting out a fallback.
                      // Translucent: Retry still gets its tap.
                      if (_failed || !_ready || _healing)
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: _tapVideo,
                            child: MouseRegion(onHover: (_) => _peekTitle()),
                          ),
                        ),
                      // Desktop fullscreen: the pointer hides with the title bar, so
                      // it isn't left sitting on the picture. Over the page it's the
                      // page's cursor, and webview_windows shows any it doesn't know
                      // (CSS cursor: none included) as the arrow, so a layer of our
                      // own covers the video meanwhile; moving the mouse over it
                      // brings everything back.
                      if (_fullscreen && !chrome)
                        Positioned.fill(
                          child: MouseRegion(cursor: SystemMouseCursors.none, onHover: (_) => _peekTitle()),
                        ),
                      // The game and what's playing, while the menu is open or for a
                      // moment after the mouse moves or the video is tapped. In
                      // fullscreen too, where it's the only way to see them.
                      if (!_inPip)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            ignoring: !chrome,
                            child: AnimatedOpacity(
                              opacity: chrome ? 1 : 0,
                              duration: const Duration(milliseconds: 150),
                              // The page can't see the mouse over the bar itself, so resting on
                              // it keeps it up.
                              child: MouseRegion(
                                onHover: (_) => _peekTitle(),
                                child: Container(
                                  color: Colors.black.withValues(alpha: PlayerTuning.overlayPercent / 100),
                                  // A TV's bar is the Roku's: its sizes, the same space
                                  // above as below (the screen's own margin on top of
                                  // that left it bottom-heavy).
                                  padding: onTv
                                      ? const EdgeInsets.symmetric(horizontal: kTvOverlaySide, vertical: 14)
                                      : EdgeInsets.fromLTRB(onCarScreen.value ? 4 : 16, MediaQuery.paddingOf(context).top + 10, 16, 10),
                                  child: Row(
                                    children: <Widget>[
                                      // On a car's screen the app is fullscreen, with no
                                      // system back, so the title bar has its own.
                                      if (onCarScreen.value)
                                        IconButton(
                                          tooltip: 'Back',
                                          icon: const Icon(Icons.arrow_back, color: Colors.white),
                                          onPressed: () => Navigator.of(context).maybePop(),
                                        ),
                                      Padding(padding: EdgeInsets.only(right: onTv ? 2 : 12), child: TitleDiscs(match: _match, size: onTv ? 40 : 32)),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Text(
                                              _match.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: condensed(onTv ? 23 : 19, FontWeight.w600, color: Colors.white),
                                            ),
                                            // What you glance for first: quality, then which stream.
                                            Padding(
                                              padding: const EdgeInsets.only(top: 2),
                                              child: Text(
                                                <String>[if (_quality != null) _quality!.label, sourceLabel(_stream.source), 'Stream ${_stream.streamNo}'].join(' · '),
                                                style: TextStyle(fontSize: onTv ? 14 : 12, color: Colors.white70),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_viewers != null) Padding(padding: const EdgeInsets.only(left: 12), child: ViewerCount(_viewers!, size: onTv ? 22 : 19, color: Colors.white)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // The Streams pill, with the title bar; it opens the row. It
                      // steps aside while the "Switched to" note has its spot.
                      // The better feed on offer ("1080p") sits to its left,
                      // where there's room (the menu is to its right), or
                      // centred without one.
                      if (!_inPip && !_rowOpen && _switchedNote == null && (_hasRow || _upTo != null))
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 16 + MediaQuery.paddingOf(context).bottom,
                          child: Builder(
                            builder: (BuildContext context) {
                              Widget fade(Widget child) => IgnorePointer(
                                ignoring: !chrome,
                                child: AnimatedOpacity(opacity: chrome ? 1 : 0, duration: const Duration(milliseconds: 150), child: child),
                              );
                              final Widget? up = _upTo == null ? null : fade(PlayerPill(icon: PlayerIcons.qualityUp, label: onTv ? _upLabel : _upTo!, onTap: _switchUp));
                              if (!_hasRow) return Center(child: up);
                              return Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: up == null ? null : Padding(padding: const EdgeInsets.only(right: 8), child: up),
                                    ),
                                  ),
                                  fade(StreamsPill(onOpen: _openRow)),
                                  const Spacer(),
                                ],
                              );
                            },
                          ),
                        ),
                      // On offer: "1080p available" by itself over the video,
                      // where the notes go, until the user brings up the title
                      // bar (which has the button) and leaves it. It goes at
                      // once when the title bar comes, so the two never
                      // overlap.
                      if (!_inPip && _upTo != null && !chrome)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 16 + MediaQuery.paddingOf(context).bottom,
                          child: IgnorePointer(
                            ignoring: !upPopup,
                            child: AnimatedOpacity(
                              opacity: upPopup ? 1 : 0,
                              duration: const Duration(milliseconds: 250),
                              child: Center(
                                child: PlayerPill(icon: PlayerIcons.qualityUp, label: _upLabel, onTap: _switchUp),
                              ),
                            ),
                          ),
                        ),
                      // The streams row: this game's other streams, recent games.
                      if (!_inPip && _rowOpen)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            ignoring: _rowFading,
                            child: AnimatedOpacity(
                              opacity: _rowFading ? 0 : 1,
                              duration: const Duration(milliseconds: 150),
                              child: StreamsRow(
                                thisGame: _rowStreams,
                                recent: _rowRecent,
                                qualities: _qualities,
                                failures: _failures,
                                onStream: _switchTo,
                                onRecent: _playRecent,
                                onActivity: _peekTitle,
                                focused: onTv ? _rowFocus : null,
                              ),
                            ),
                          ),
                        ),
                      // After falling back: which stream took over, briefly.
                      if (!_inPip)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 24 + MediaQuery.paddingOf(context).bottom,
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: _switchedNote != null && !_rowOpen ? 1 : 0,
                              duration: const Duration(milliseconds: 250),
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: PlayerTuning.overlayPercent / 100),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(_noteIcon, color: Colors.white, size: 16),
                                      const SizedBox(width: 8),
                                      Text(_switchedNote ?? '', style: const TextStyle(color: Colors.white, fontSize: 13)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              // The menu comes and goes with the title bar (a tap or the mouse
              // brings both back), fullscreen included, so nothing sits on the
              // picture meanwhile. None in PiP, or while the streams row is open
              // (it would sit on the row's last card).
              // None on a TV either: the remote's buttons do it (as on the Roku).
              floatingActionButton: Platform.isWindows || onTv || _inPip || _rowOpen
                  ? null
                  : IgnorePointer(
                      ignoring: !chrome,
                      child: AnimatedOpacity(
                        opacity: chrome ? 1 : 0,
                        duration: const Duration(milliseconds: 150),
                        // The page can't see the mouse over the button, so resting
                        // on it keeps it up.
                        child: MouseRegion(
                          onHover: (_) => _peekTitle(),
                          child: SpeedDial(
                            icon: Icons.menu,
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.black,
                            overlayOpacity: 0.0,
                            onOpen: () => setState(() => _menuOpen = true),
                            onClose: () {
                              setState(() => _menuOpen = false);
                              // Linger a moment rather than vanish as it closes.
                              _peekTitle();
                            },
                            // On desktop, the Streams pill's height (the window
                            // scales everything up, and 40 looked big beside it);
                            // phones keep a fingertip's size.
                            buttonSize: isDesktop ? const Size(32, 32) : const Size(40, 40),
                            childrenButtonSize: isDesktop ? const Size(32, 32) : const Size(40, 40),
                            // Larger than the menu's 18 px icons: the three thin lines
                            // fill less of their box and looked small beside them.
                            iconTheme: IconThemeData(size: isDesktop ? 22 : 24),
                            childPadding: const EdgeInsets.all(0),
                            spaceBetweenChildren: 5,
                            children: [
                              SpeedDialChild(
                                shape: const CircleBorder(),
                                child: Center(child: Icon(_muted ? Icons.volume_off : Icons.volume_up, color: Colors.white, size: 18)),
                                backgroundColor: Colors.black,
                                onTap: _toggleMute,
                              ),
                              // Picture-in-picture is Android's; a desktop window can just be resized.
                              // A car's screen (Android Auto) has none.
                              if (Platform.isAndroid && !onCarScreen.value)
                                SpeedDialChild(
                                  shape: const CircleBorder(),
                                  child: const Center(child: Icon(Icons.picture_in_picture, color: Colors.white, size: 15)),
                                  backgroundColor: Colors.black,
                                  onTap: _enterPip,
                                ),
                              SpeedDialChild(
                                shape: const CircleBorder(),
                                child: const Center(child: Icon(Icons.refresh, color: Colors.white, size: 18)),
                                backgroundColor: Colors.black,
                                onTap: () async {
                                  await _refresh();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

// Simple holder so Scaffold rebuilds don’t recreate controller widget unnecessarily
/// While there's no picture (starting, reconnecting): the game's biggest
/// picture, darkened, rather than black (user, 2026-10-28; the TV's backdrop
/// too). Black for a game without one.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url, required this.child});
  final String url;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (url.isNotEmpty)
          Opacity(
            opacity: 0.4,
            // Where the video will be (letterboxed as it is), all of it.
            child: CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.contain,
              fadeInDuration: Duration.zero,
              placeholder: (_, __) => const SizedBox.shrink(),
              errorWidget: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        child,
      ],
    ),
  );
}

class _WebViewHolder extends StatelessWidget {
  // Windows: whether the native web view is in place (see _nativeShown); a
  // field rather than read from the state, so the holder rebuilds when it changes.
  const _WebViewHolder({required this.shown});
  final bool shown;

  @override
  Widget build(BuildContext context) {
    // This widget is intentionally empty; the actual WebView is inserted by the parent state.
    // But WebViewWidget must still be in the tree, so we find the state's controller via context.
    final _StreamPlayerScreenState? s = context.findAncestorStateOfType<_StreamPlayerScreenState>();
    if (s == null) return const SizedBox.shrink();
    // Android: moving between the phone and a car's screen (Android Auto) left
    // the video drawn at the old screen's size, or not at all, so the view is
    // made afresh on the move (see screenMoves). The page, and the stream,
    // carry on underneath.
    if (Platform.isAndroid) {
      return ValueListenableBuilder<int>(
        valueListenable: screenMoves,
        builder: (BuildContext context, int moves, Widget? _) => KeyedSubtree(key: ValueKey<int>(moves), child: s._web.build(context)),
      );
    }
    final Widget view = s._web.build(context);
    if (!Platform.isWindows) return view;
    // Off-screen until shown (see _nativeShown), the same size either way so
    // WebView2 needn't redraw. The plugin places its window only when laid
    // out, so the constraints change with the move (loose off-screen, tight
    // on) to make it lay out again.
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final Size size = c.biggest;
        final bool on = shown;
        // One shape in both states, or the web view's widget would be rebuilt.
        return Transform.translate(
          offset: on ? Offset.zero : Offset(-size.width - 10000, 0),
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: on ? size.width : 0,
            minHeight: on ? size.height : 0,
            maxWidth: size.width,
            maxHeight: size.height,
            // Loose or tight, it fills the same space; the change reaches
            // the plugin's own layout, which is what moves its window.
            child: view,
          ),
        );
      },
    );
  }
}
