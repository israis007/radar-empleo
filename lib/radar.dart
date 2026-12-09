import 'dart:convert';
import 'dart:io';

import 'public_sources.dart';
import 'smart_sources.dart';

enum Mode {
  remote('Remoto'),
  hybrid('Híbrido'),
  onsite('Presencial'),
  any('Cualquiera'),
  unknown('No indicado');

  const Mode(this.label);
  final String label;
}

String clean(Object? value) {
  final raw = (value ?? '').toString();
  return raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String norm(String value) {
  var out = value.toLowerCase();
  const map = {
    'á': 'a',
    'é': 'e',
    'í': 'i',
    'ó': 'o',
    'ú': 'u',
    'ü': 'u',
    'ñ': 'n',
    'ç': 'c'
  };
  for (final e in map.entries) {
    out = out.replaceAll(e.key, e.value);
  }
  return out;
}

bool has(String value, String word) =>
    RegExp('(?:^|[^a-z0-9])${RegExp.escape(word)}(?:[^a-z0-9]|\$)')
        .hasMatch(value);

class Job {
  const Job(
      {required this.title,
      required this.company,
      required this.source,
      required this.link,
      required this.description,
      required this.location,
      required this.mode,
      required this.mexico,
      this.posted = '',
      this.expires = '',
      this.cacheUntil = ''});
  final String title,
      company,
      source,
      link,
      description,
      location,
      posted,
      expires,
      cacheUntil;
  final Mode mode;
  // yes=Mexico explicito, worldwide=sin restriccion, regional=verificar, no=excluye, unknown=sin dato.
  final String mexico;
  bool get stale =>
      cacheUntil.isNotEmpty &&
      (DateTime.tryParse(cacheUntil)?.isBefore(DateTime.now()) ?? false);
  bool get open {
    if (stale) return false;
    if (expires.isEmpty) return true;
    final date = DateTime.tryParse(expires);
    return date == null || date.isAfter(DateTime.now());
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'company': company,
        'source': source,
        'link': link,
        'description': description,
        'location': location,
        'mode': mode.name,
        'mexico': mexico,
        'posted': posted,
        'expires': expires,
        'cacheUntil': cacheUntil
      };
  factory Job.fromJson(Map<String, dynamic> j) => Job(
      title: clean(j['title']),
      company: clean(j['company']),
      source: clean(j['source']),
      link: clean(j['link']),
      description: clean(j['description']),
      location: clean(j['location']),
      mode: Mode.values
          .firstWhere((e) => e.name == j['mode'], orElse: () => Mode.unknown),
      mexico: clean(j['mexico']),
      posted: clean(j['posted']),
      expires: clean(j['expires']),
      cacheUntil: clean(j['cacheUntil']));
  String get eligibility => switch (mexico) {
        'yes' => 'México indicado',
        'worldwide' => 'Sin restricción de país indicada',
        'regional' => 'Región indicada · confirma México',
        'no' => 'México no indicado entre países admitidos',
        _ => 'País por verificar',
      };
}

class Hit {
  const Hit(this.job, this.score, this.reasons, {this.queries = const []});
  final List<String> queries;
  final Job job;
  final int score;
  final List<String> reasons;
}

Mode classifyMode(String text, {Mode fallback = Mode.unknown}) {
  final s = norm(text);
  if (RegExp(
          r'(no remote|not remote|no remoto|remote not available|sin teletrabajo)')
      .hasMatch(s)) {
    return Mode.onsite;
  }
  if (RegExp(r'\b(hybrid|hibrid[oa])\b').hasMatch(s)) return Mode.hybrid;
  if (RegExp(r'\b(on[ -]?site|in[ -]office|presencial)\b').hasMatch(s)) {
    return Mode.onsite;
  }
  if (RegExp(r'\b(remote|remot[oa]|teletrabajo|home office|work from home)\b')
      .hasMatch(s)) {
    return Mode.remote;
  }
  return fallback;
}

String eligibility(List<String> countries, {bool emptyMeansWorldwide = false}) {
  final s =
      countries.map((c) => norm(c).trim()).where((c) => c.isNotEmpty).toList();
  if (s.isEmpty) return emptyMeansWorldwide ? 'worldwide' : 'unknown';
  if (s.any((c) => c == 'mx' || has(c, 'mexico'))) return 'yes';
  if (s.any(
      (c) => RegExp(r'\b(worldwide|global|anywhere|mundial)\b').hasMatch(c))) {
    return 'worldwide';
  }
  if (s.any((c) => RegExp(
          r'\b(latam|latin america|latinoamerica|america latina|north america|north america only)\b')
      .hasMatch(c))) {
    return 'regional';
  }
  return 'no';
}

List<String> splitQueries(String input) {
  final result = <String>[], seen = <String>{};
  for (final line in input.split(RegExp(r'[\n;]+'))) {
    final s = line.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (terms(s).isNotEmpty && seen.add(norm(s))) {
      result.add(s);
    }
  }
  return result;
}

const _ignored = {
  'de',
  'del',
  'la',
  'las',
  'el',
  'los',
  'un',
  'una',
  'en',
  'para',
  'por',
  'con',
  'o',
  'y',
  'the',
  'of',
  'for',
  'with',
  'and',
  'or',
  'sr',
  'senior',
  'jr',
  'junior',
  'puesto',
  'empleo',
  'vacante',
  'trabajo',
  'proyecto',
  'proyectos',
  'colocar',
  'busco',
  'remoto',
  'remote',
  'hibrido',
  'hybrid',
  'presencial',
  'onsite',
};

List<String> terms(String query) => norm(query)
    .split(RegExp(r'[^a-z0-9+#]+'))
    .where((w) => w.length > 1 && !_ignored.contains(w))
    .toSet()
    .toList();

const _aliases = [
  [
    'developer',
    'desarrollador',
    'desarrolladora',
    'programador',
    'programadora',
    'programmer'
  ],
  ['engineer', 'ingeniero', 'ingeniera', 'engineering', 'ingenieria'],
  ['android', 'jetpack compose', 'android sdk'],
  ['ios', 'swiftui', 'ios sdk'],
  ['backend', 'back-end', 'back end', 'lado servidor'],
  ['frontend', 'front-end', 'front end'],
  ['aws', 'amazon web services'],
  ['cloud', 'nube'],
  [
    'repartidor',
    'repartidora',
    'delivery driver',
    'mensajero',
    'mensajera',
    'courier',
    'conductor de reparto',
    'chofer repartidor',
    'last mile driver'
  ],
  ['chofer', 'conductor', 'driver'],
  ['antena', 'antenas', 'antenna', 'antennas'],
  [
    'instalador',
    'instaladora',
    'instalacion',
    'instalaciones',
    'installer',
    'installation'
  ],
  ['telecom', 'telecomunicaciones', 'telecommunications'],
  ['ventas', 'sales', 'vendedor', 'vendedora'],
  ['enfermero', 'enfermera', 'nurse', 'enfermeria'],
  ['profesor', 'profesora', 'docente', 'teacher'],
  ['contador', 'contadora', 'accountant', 'contabilidad', 'accounting'],
  ['almacen', 'warehouse', 'almacenista'],
  ['atencion al cliente', 'customer service', 'customer support'],
  ['disenador', 'disenadora', 'designer', 'diseno'],
  ['movil', 'mobile'],
];

bool _present(String field, String word) {
  bool accepts(String w) =>
      has(field, w) ||
      (w.length >= 4 &&
          !{'aws', 'ios', 'devops'}.contains(w) &&
          (has(field, '${w}s') ||
              has(field, '${w}es') ||
              (w.endsWith('s') &&
                  w.length > 4 &&
                  has(field, w.substring(0, w.length - 1)))));
  if (accepts(word)) return true;
  return _aliases
      .where((group) => group.contains(word))
      .any((group) => group.any(accepts));
}

const _generic = {
  'developer',
  'desarrollador',
  'programador',
  'programmer',
  'engineer',
  'ingeniero',
  'tecnico',
  'specialist',
  'especialista'
};
String canonicalJobLink(String link) {
  final u = Uri.tryParse(link);
  if (u == null || !isHttps(link)) return link;
  final params = Map<String, List<String>>.of(u.queryParametersAll)
    ..removeWhere((k, _) =>
        k.toLowerCase().startsWith('utm_') ||
        {'fbclid', 'gclid', 'msclkid'}.contains(k.toLowerCase()));
  final noHash = u.removeFragment();
  if (params.length == u.queryParametersAll.length) return noHash.toString();
  if (params.isEmpty) {
    return noHash.toString().split('?').first;
  }
  return noHash.replace(queryParameters: params).toString();
}

Hit? match(Job job, String query, Mode mode, {bool strictMexico = true}) {
  if (!job.open || (mode != Mode.any && job.mode != mode)) return null;
  if (strictMexico &&
      job.mode == Mode.remote &&
      !{'yes', 'worldwide'}.contains(job.mexico)) {
    return null;
  }
  final employerMatch = RegExp(r'@([^@]+)$').firstMatch(query);
  final company = norm(job.company),
      title = norm(job.title),
      detail = norm(job.description);
  if (employerMatch != null &&
      !has(company, norm(employerMatch.group(1)!.trim()))) {
    return null;
  }
  final q = terms(
      employerMatch == null ? query : query.substring(0, employerMatch.start));
  if (q.isEmpty) return null;
  final explicit = q.where((w) => !_generic.contains(w)).toList();
  final primary = explicit.isEmpty ? q : explicit;
  final anchors =
      primary.where((w) => _present(title, w) || _present(company, w)).toSet();
  final matched =
      primary.where((w) => anchors.contains(w) || _present(detail, w)).toSet();
  if (matched.length < ((primary.length * 2 + 2) ~/ 3)) return null;
  if (anchors.isEmpty && primary.length > 2) return null;
  if (anchors.isEmpty && primary.any((w) => !_present(detail, w))) return null;

  final extra =
      q.where((w) => _generic.contains(w) && _present(title, w)).length;
  var score = (anchors.length / primary.length * 56 +
              matched.length / primary.length * 29)
          .round() +
      (extra > 0 ? 5 : 0) +
      (mode != Mode.any ? 5 : 0) +
      (employerMatch != null ? 5 : 0);
  final reasons = <String>[];
  if (anchors.isNotEmpty) {
    reasons.add('En el título o empresa: ${anchors.join(', ')}');
  }
  final secondary = matched.difference(anchors);
  if (secondary.isNotEmpty) {
    reasons.add('En la descripción: ${secondary.join(', ')}');
  }
  if (mode != Mode.any) {
    reasons.add(mode.label);
  }
  if (job.mode == Mode.remote && {'yes', 'worldwide'}.contains(job.mexico)) {
    score += 5;
    reasons.add(job.eligibility);
  }
  if (RegExp(r'\b(sr|senior|lead)\b').hasMatch(norm(query)) &&
      (!RegExp(r'\b(sr|senior|lead|staff)\b').hasMatch(title) ||
          RegExp(r'\b(semi[ -]?senior|semi[ -]?sr|ssr|junior|mid[ -]?level)\b')
              .hasMatch(title))) {
    score -= 12;
    reasons.add('El título no confirma nivel senior');
  }
  if (primary.any((w) => w == 'android' || w == 'kotlin') &&
      RegExp(r'\b(ai trainer|data annotation|rater|technical writer)\b')
          .hasMatch(title)) {
    return null;
  }
  if (primary.contains('kotlin') &&
      RegExp(r'\b(react native|flutter|capacitor)\b').hasMatch(title)) {
    score -= 15;
    reasons.add('El título prioriza un stack multiplataforma');
  }
  if (score < 27) return null;
  return Hit(job, score.clamp(1, 100).toInt(), reasons, queries: [query]);
}

List<Hit> mergeHits(Iterable<Hit> hits) {
  final map = <String, Hit>{};
  for (final hit in hits) {
    final key = canonicalJobLink(hit.job.link);
    final earlier = map[key];
    if (earlier == null) {
      map[key] = hit;
      continue;
    }
    final best = hit.score > earlier.score ? hit : earlier;
    map[key] = Hit(best.job, best.score, best.reasons, queries: [
      ...{...earlier.queries, ...hit.queries}
    ]);
  }
  return map.values.toList()
    ..sort((a, b) {
      final score = b.score.compareTo(a.score);
      return score == 0 ? b.job.posted.compareTo(a.job.posted) : score;
    });
}

List<Hit> rank(Iterable<Job> jobs, String query, Mode mode,
        {required bool strictMexico}) =>
    mergeHits(jobs
        .map((j) => match(j, query, mode, strictMexico: strictMexico))
        .whereType<Hit>());

class Portal {
  const Portal(
      this.id, this.name, this.url, this.adapter, this.endpoint, this.note,
      [this.template = '', this.region = '', this.audit = '']);
  final String id, name, url, adapter, endpoint, note, template, region, audit;
  String searchUrl(String query, Mode mode) {
    final host = Uri.parse(url).host;
    final text = [query.trim(), if (mode != Mode.any) mode.label]
        .where((s) => s.isNotEmpty)
        .join(' ');
    if (template.isEmpty &&
        !['mx.indeed.com', 'ca.indeed.com'].contains(host)) {
      return url;
    }
    final built = template.isEmpty
        ? Uri.https(host, '/jobs', {'q': text}).toString()
        : template
            .replaceAll('{puesto}', Uri.encodeQueryComponent(query.trim()))
            .replaceAll('{modalidad}',
                Uri.encodeQueryComponent(mode == Mode.any ? '' : mode.label))
            .replaceAll('{pais}', 'MX');
    return isHttps(built) ? built : url;
  }

  bool get automatic => {
        'himalayas',
        'remotive',
        'greenhouse',
        'get-on-board',
        'remote-ok',
        'wwr',
        'jobgether',
        'talentosy',
        'smart-recruiters',
        'dice'
      }.contains(adapter);
  bool supports(Mode mode) =>
      automatic &&
      (mode == Mode.any ||
          mode == Mode.remote ||
          {'get-on-board', 'greenhouse', 'talentosy', 'smart-recruiters'}
              .contains(adapter) ||
          adapter == 'dice' ||
          adapter == 'jobgether' && mode == Mode.hybrid);
  static List<Portal> parse(String raw) {
    final root = jsonDecode(raw);
    if (root is! Map || root['portales'] is! List) {
      throw const FormatException('Falta la lista «portales» en el JSON.');
    }
    final out = <Portal>[], ids = <String>{};
    for (final p in root['portales'] as List) {
      if (p is! Map) {
        throw const FormatException('Cada portal debe ser un objeto.');
      }
      final id = clean(p['id']),
          name = clean(p['nombre']),
          url = clean(p['url']);
      if (id.isEmpty || name.isEmpty || !isHttps(url) || !ids.add(id)) {
        throw const FormatException(
            'Cada portal necesita id único, nombre y URL HTTPS.');
      }
      final integration = p['integracion'];
      final adapter = integration is Map
          ? clean(integration['tipo'])
          : switch (id) {
              'himalayas' => 'himalayas',
              'remotive' => 'remotive',
              'get-on-board' => 'get-on-board',
              'wwr' => 'wwr',
              'remote-ok' => 'remote-ok',
              'jobgether' => 'jobgether',
              'talentosy' => 'talentosy',
              'dice' => 'dice',
              _ => 'enlace'
            };
      out.add(Portal(
          id,
          name,
          url,
          adapter,
          integration is Map ? clean(integration['board']) : '',
          clean(p['nota']),
          clean(p['plantilla_busqueda']),
          integration is Map ? clean(integration['pais']) : '',
          clean(p['consulta_auditada'])));
    }
    return out;
  }
}

bool isHttps(String link) {
  final u = Uri.tryParse(link);
  return u != null &&
      u.scheme == 'https' &&
      u.host.isNotEmpty &&
      u.userInfo.isEmpty;
}

class Batch {
  const Batch(this.jobs, this.failures, this.used);
  final List<Job> jobs;
  final List<String> failures, used;
}

class Fetcher {
  final _cache = <Uri, Future<Map<String, dynamic>>>{};
  Future<Map<String, dynamic>> get(Uri url) =>
      _cache.putIfAbsent(url, () => _get(url));
  Future<Map<String, dynamic>> _get(Uri url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 9);
    try {
      final request =
          await client.getUrl(url).timeout(const Duration(seconds: 10));
      request.headers.set('accept', 'application/json');
      final response =
          await request.close().timeout(const Duration(seconds: 16));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 16));
      return Map<String, dynamic>.from(jsonDecode(body) as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<Batch> search(
      List<Portal> portals, String query, Mode mode, bool strict) async {
    final jobs = <Job>[], failures = <String>[], used = <String>[];
    final selected = portals.where((p) => p.supports(mode));
    await Future.wait(selected.map((p) async {
      try {
        jobs.addAll(await fetch(p, query, strict, mode: mode));
        used.add(p.name);
      } catch (e) {
        failures.add(
            '${p.name}: ${e is HttpException ? e.message : 'no se pudo leer la fuente'}');
      }
    }));
    used.sort();
    failures.sort();
    return Batch(jobs, failures, used);
  }

  Future<List<Job>> fetch(Portal p, String query, bool strict,
      {Mode mode = Mode.any}) async {
    if ({'wwr', 'remote-ok', 'jobgether', 'talentosy', 'dice'}
        .contains(p.adapter)) {
      return fetchPublicSource(p.adapter, p.name, query,
          strictMexico: strict, mode: mode);
    }
    if (p.adapter == 'smart-recruiters') {
      return fetchSmartRecruiters(p, query, mode, strict, get);
    }
    final q = terms(query.replaceAll('@', ' '));
    final mobile = q.any((w) =>
        ['android', 'kotlin', 'ios', 'flutter', 'mobile', 'movil'].contains(w));
    final words = q.isEmpty ? query.trim() : q.join(' ');
    final Uri url;
    switch (p.adapter) {
      case 'himalayas':
        url = Uri.https('himalayas.app', '/jobs/api/search',
            {'q': words, if (strict) 'country': 'MX', 'sort': 'recent'});
      case 'remotive':
        url = Uri.https('remotive.com', '/api/remote-jobs',
            {'search': words, 'limit': '50'});
      case 'get-on-board':
        final category = mobile
            ? 'desarrollo-mobile'
            : q.any((w) => ['devops', 'sysadmin', 'qa', 'aws', 'cloud', 'nube']
                    .contains(w))
                ? 'sysadmin-devops-qa'
                : q.any((w) =>
                        ['analytics', 'analitica', 'datos', 'data'].contains(w))
                    ? 'data-science-analytics'
                    : q.any((w) => ['antenas', 'antena', 'telecom', 'hardware']
                            .contains(w))
                        ? 'hardware-electronics'
                        : q.any((w) => [
                                  'ventas',
                                  'sales',
                                  'vendedor',
                                  'vendedora'
                                ].contains(w))
                            ? 'comercial-ventas'
                            : q.any((w) => [
                                      'repartidor',
                                      'chofer',
                                      'driver',
                                      'courier',
                                      'operaciones',
                                      'logistica'
                                    ].contains(w))
                                ? 'operaciones-management'
                                : 'programacion';
        url = Uri.https('www.getonbrd.com', '/api/v0/categories/$category/jobs',
            {'per_page': '50', 'lang': 'es'});
      case 'greenhouse':
        if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(p.endpoint)) {
          throw const FormatException('Board inválido');
        }
        url = Uri.https('boards-api.greenhouse.io',
            '/v1/boards/${p.endpoint}/jobs', {'content': 'true'});
      default:
        return [];
    }
    final data = await get(url);
    final rows = data[p.adapter == 'get-on-board' ? 'data' : 'jobs'];
    if (rows is! List) {
      throw const FormatException('Respuesta sin lista de vacantes');
    }
    return rows
        .whereType<Map>()
        .map((row) => parseJob(p, row))
        .where((job) => job.title.isNotEmpty && isHttps(job.link) && job.open)
        .toList();
  }
}

Job parseJob(Portal p, Map row) {
  if (p.adapter == 'get-on-board') {
    final a = row['attributes'];
    final links = row['links'];
    final fields = a is Map ? a : const <String, dynamic>{};
    final places = fields['countries'] is List
        ? (fields['countries'] as List)
            .map(clean)
            .where((s) => !{'remote', 'remoto'}.contains(norm(s)))
            .toList()
        : <String>[];
    final modality = clean(fields['remote_modality']);
    final mode = switch (modality) {
      'hybrid' => Mode.hybrid,
      'no_remote' => Mode.onsite,
      'remote_local' || 'fully_remote' => Mode.remote,
      _ => fields['remote'] == true ? Mode.remote : Mode.unknown,
    };
    final published = fields['published_at'];
    final posted = published is int
        ? DateTime.fromMillisecondsSinceEpoch(published * 1000, isUtc: true)
            .toIso8601String()
        : '';
    final allowed =
        eligibility(places, emptyMeansWorldwide: modality == 'fully_remote');
    final country =
        mode == Mode.remote && modality == 'remote_local' && places.isEmpty
            ? 'regional'
            : allowed;
    return Job(
        title: clean(fields['title']),
        company: clean(fields['company_name']),
        source: p.name,
        link: clean(links is Map ? links['public_url'] : null),
        description: clean(fields['description']),
        location: places.join(', '),
        mode: mode,
        mexico: country,
        posted: posted,
        cacheUntil: DateTime.now()
            .toUtc()
            .add(const Duration(hours: 24))
            .toIso8601String());
  }
  final loc = clean(row['candidate_required_location'] ??
      (row['location'] is Map
          ? (row['location'] as Map)['name']
          : row['location']));
  final countries = row['locationRestrictions'];
  final restrictions =
      countries is List ? countries.map(clean).toList() : <String>[];
  final date =
      clean(row['pubDate'] ?? row['publication_date'] ?? row['updated_at']);
  String convertDate(String raw) {
    final n = int.tryParse(raw);
    return n == null
        ? raw
        : DateTime.fromMillisecondsSinceEpoch(n < 100000000000 ? n * 1000 : n,
                isUtc: true)
            .toIso8601String();
  }

  final title = clean(row['title']),
      description = clean(row['description'] ?? row['content']);
  final tz = row['timezoneRestrictions'];
  final timezones = tz is List && tz.isNotEmpty
      ? ' · Horario: ${tz.map(clean).join(', ')}'
      : '';
  final mode = p.adapter == 'greenhouse'
      ? classifyMode('$loc $title', fallback: Mode.unknown)
      : Mode.remote;
  return Job(
      title: title,
      company: clean(row['companyName'] ?? row['company_name'] ?? p.name),
      source: p.name,
      link: clean(row['applicationLink'] ?? row['url'] ?? row['absolute_url']),
      description: description,
      location:
          '${restrictions.isNotEmpty ? restrictions.join(', ') : loc}$timezones'
              .trim(),
      mode: mode,
      mexico: p.adapter == 'himalayas'
          ? eligibility(restrictions, emptyMeansWorldwide: countries is List)
          : loc.isEmpty
              ? 'unknown'
              : eligibility(loc.split(RegExp(r'[,;/]'))),
      posted: convertDate(date),
      expires: convertDate(clean(row['expiryDate'] ?? row['expirationDate'])));
}

String cvDraft(Job job,
    {required String name,
    required String evidence,
    required String portfolio,
    required bool english}) {
  final signals = terms('${job.title} ${job.description}').toSet();
  final lines = evidence
      .split('\n')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  int relevance(String v) => terms(v).toSet().intersection(signals).length;
  final ranked = lines.indexed.toList()
    ..sort((a, b) {
      final score = relevance(b.$2).compareTo(relevance(a.$2));
      return score == 0 ? a.$1.compareTo(b.$1) : score;
    });
  final selected = ranked.take(8).map((e) => '- ${e.$2}').join('\n');
  return '# ${name.trim().isEmpty ? (english ? 'Your name' : 'Tu nombre') : name.trim()}\n\n'
      '**${english ? 'Target role' : 'Puesto objetivo'}:** ${job.title} | ${job.company}\n\n'
      '## ${english ? 'Relevant experience' : 'Experiencia relevante'}\n\n'
      '$selected\n\n'
      '${isHttps(portfolio.trim()) ? '## ${english ? 'Portfolio' : 'Portafolio'}\n\n${portfolio.trim()}\n\n' : ''}'
      '## ${english ? 'Job posting' : 'Vacante'}\n\n${job.link}\n';
}
