import 'dart:convert';

import 'radar.dart';

enum ApplicationStatus {
  pending('Pendiente'),
  sent('CV enviado');

  const ApplicationStatus(this.label);
  final String label;
}

bool linkOnly(Job job) =>
    {'we work remotely', 'wwr'}.contains(norm(job.source));

Map<String, dynamic> jobForStorage(Job job) {
  final raw = job.toJson();
  if (linkOnly(job) ||
      {'Get on Board', 'Talentosy', 'Dice'}.contains(job.source)) {
    if (linkOnly(job)) {
      raw['title'] = 'Vacante en ${job.source}';
      raw['company'] = '';
      raw['location'] = '';
    }
    raw['description'] = '';
  }
  return raw;
}

class HistoryEntry {
  const HistoryEntry(this.job,
      {this.status = ApplicationStatus.pending,
      this.favorite = false,
      this.queries = const [],
      this.score = 0,
      required this.firstSeen,
      required this.lastSeen,
      this.sentAt = ''});
  final Job job;
  final ApplicationStatus status;
  final bool favorite;
  final List<String> queries;
  final int score;
  final String firstSeen, lastSeen, sentAt;

  HistoryEntry refresh(Hit hit, String now) => HistoryEntry(hit.job,
      status: status,
      favorite: favorite,
      queries: [
        ...{...queries, ...hit.queries}
      ],
      score: score > hit.score ? score : hit.score,
      firstSeen: firstSeen,
      lastSeen: now,
      sentAt: sentAt);
  HistoryEntry flags({bool? favorite, ApplicationStatus? status}) {
    final next = status ?? this.status;
    return HistoryEntry(job,
        status: next,
        favorite: favorite ?? this.favorite,
        queries: queries,
        score: score,
        firstSeen: firstSeen,
        lastSeen: lastSeen,
        sentAt: next == this.status
            ? sentAt
            : next == ApplicationStatus.sent
                ? DateTime.now().toUtc().toIso8601String()
                : '');
  }

  factory HistoryEntry.fromJson(Map<String, dynamic> j) =>
      HistoryEntry(Job.fromJson(Map<String, dynamic>.from(j['job'] as Map)),
          status: j['status'] == 'sent'
              ? ApplicationStatus.sent
              : ApplicationStatus.pending,
          favorite: j['favorite'] == true,
          queries: (j['queries'] as List? ?? []).whereType<String>().toList(),
          score: (j['score'] as num?)?.toInt() ?? 0,
          firstSeen: clean(j['firstSeen']),
          lastSeen: clean(j['lastSeen']),
          sentAt: clean(j['sentAt']));
  Map<String, dynamic> toJson() => {
        'job': jobForStorage(job),
        'status': status.name,
        'favorite': favorite,
        'queries': queries,
        'score': score,
        'firstSeen': firstSeen,
        'lastSeen': lastSeen,
        if (sentAt.isNotEmpty) 'sentAt': sentAt
      };
}

class SearchRecord {
  const SearchRecord(this.time, this.roles, this.mode, this.strict, this.links,
      this.sources, this.failures);
  final String time;
  final List<String> roles, links, sources, failures;
  final Mode mode;
  final bool strict;
  Map<String, dynamic> toJson() => {
        'fecha': time,
        'puestos': roles,
        'modalidad': mode.name,
        'solo_mexico': strict,
        'enlaces': links,
        'fuentes': sources,
        'incidencias': failures
      };
  factory SearchRecord.fromJson(Map<String, dynamic> j) {
    List<String> strings(String k) =>
        (j[k] as List? ?? []).whereType<String>().toList();
    return SearchRecord(
        clean(j['fecha']),
        strings('puestos'),
        Mode.values.firstWhere((x) => x.name == j['modalidad'],
            orElse: () => Mode.any),
        j['solo_mexico'] == true,
        strings('enlaces'),
        strings('fuentes'),
        strings('incidencias'));
  }
}

class History {
  History();
  final entries = <String, HistoryEntry>{};
  final searches = <SearchRecord>[];
  String _now() => DateTime.now().toUtc().toIso8601String();
  HistoryEntry? forJob(Job j) => entries[canonicalJobLink(j.link)];
  void importLegacy(Iterable<Job> last, Iterable<Job> saved) {
    for (final j in last) {
      if (isHttps(j.link)) {
        add(Hit(j, 0, const []));
      }
    }
    for (final j in saved) {
      if (isHttps(j.link)) {
        add(Hit(j, 0, const []));
        flag(j, favorite: true);
      }
    }
  }

  void add(Hit hit, {String? at}) {
    if (!isHttps(hit.job.link)) return;
    final key = canonicalJobLink(hit.job.link), now = at ?? _now();
    entries[key] = entries[key]?.refresh(hit, now) ??
        HistoryEntry(hit.job,
            queries: hit.queries,
            score: hit.score,
            firstSeen: now,
            lastSeen: now);
  }

  void flag(Job j, {bool? favorite, ApplicationStatus? status}) {
    final key = canonicalJobLink(j.link);
    if (!entries.containsKey(key)) add(Hit(j, 0, const []));
    final old = entries[key];
    if (old != null) {
      entries[key] = old.flags(favorite: favorite, status: status);
    }
  }

  void record(List<String> roles, Mode mode, bool strict, List<Hit> hits,
      List<String> sources, List<String> failures) {
    final now = _now();
    for (final hit in hits) {
      add(hit, at: now);
    }
    searches.insert(
        0,
        SearchRecord(now, roles, mode, strict,
            hits.map((h) => h.job.link).toList(), sources, failures));
  }

  Iterable<HistoryEntry> filtered(
      {ApplicationStatus? status, bool favorites = false}) {
    final values = entries.values
        .where((e) =>
            (status == null || e.status == status) &&
            (!favorites || e.favorite))
        .toList()
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    return values;
  }

  Map<String, dynamic> toJson() => {
        'version': 2,
        'entradas': entries.values.map((e) => e.toJson()).toList(),
        'busquedas': searches.map((r) => r.toJson()).toList()
      };
  factory History.read(String? raw) {
    final history = History();
    if (raw == null) return history;
    try {
      final data = jsonDecode(raw) as Map;
      for (final value in data['entradas'] as List? ?? []) {
        final entry =
            HistoryEntry.fromJson(Map<String, dynamic>.from(value as Map));
        if (isHttps(entry.job.link)) {
          history.entries[canonicalJobLink(entry.job.link)] = entry;
        }
      }
      for (final value in data['busquedas'] as List? ?? []) {
        history.searches.add(
            SearchRecord.fromJson(Map<String, dynamic>.from(value as Map)));
      }
    } catch (_) {
      // Keep every successfully decoded entry.
    }
    return history;
  }
}
