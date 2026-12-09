import 'dart:convert';
import 'dart:io';

import 'radar.dart';

const _feedLifetime = Duration(minutes: 2);
const _talentosyLifetime = Duration(hours: 1);
final _sharedFeeds = <String, ({DateTime until, Future<String> response})>{};

/// Official read sources. Feed-specific credentials are not required.
Future<List<Job>> fetchPublicSource(
  String adapter,
  String source,
  String query, {
  required bool strictMexico,
  Mode mode = Mode.any,
}) async {
  switch (adapter) {
    case 'wwr':
      if (mode == Mode.hybrid || mode == Mode.onsite) return [];
      final uri = Uri.https('weworkremotely.com', '/remote-jobs.rss');
      return parseWwrRss(await _readShared(uri, accept: 'application/rss+xml'));
    case 'remote-ok':
      if (mode == Mode.hybrid || mode == Mode.onsite) return [];
      final uri = Uri.https('remoteok.com', '/api');
      return parseRemoteOkJson(
          await _readShared(uri, accept: 'application/json'));
    case 'jobgether':
      if (mode == Mode.onsite) return [];
      final uri = Uri.https('jobgether.com', '/api/v1/jobs', {
        'keyword': query.trim(),
        'limit': '25',
        'includeHybrid': (mode != Mode.remote).toString(),
        if (strictMexico && mode == Mode.remote) 'locations': 'mexico,anywhere',
      });
      return parseJobgetherJson(await _read(uri, accept: 'application/json'));
    case 'talentosy':
      final filter = switch (mode) {
        Mode.remote => 'remoto',
        Mode.hybrid => 'hibrido',
        Mode.onsite => 'presencial',
        _ => 'all',
      };
      final uri = Uri.https(
          'talentosy.com', '/api/v1/jobs/search/all/all/$filter.json');
      return parseTalentosyJson(await _readShared(uri,
          accept: 'application/json', lifetime: _talentosyLifetime));
    case "dice":
      return _fetchDice(query, mode);
    default:
      throw ArgumentError.value(
          adapter, 'adapter', 'Fuente desconocida: $source');
  }
}

Future<String> _readShared(Uri uri,
    {required String accept, Duration lifetime = _feedLifetime}) async {
  final key = uri.toString();
  final existing = _sharedFeeds[key];
  if (existing != null && DateTime.now().isBefore(existing.until)) {
    return existing.response;
  }
  final response = _read(uri, accept: accept);
  _sharedFeeds[key] = (until: DateTime.now().add(lifetime), response: response);
  try {
    return await response;
  } catch (_) {
    if (identical(_sharedFeeds[key]?.response, response)) {
      _sharedFeeds.remove(key);
    }
    rethrow;
  }
}

Future<String> _read(Uri uri, {required String accept}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request =
        await client.getUrl(uri).timeout(const Duration(seconds: 9));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, accept);
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    const maxBytes = 5 * 1024 * 1024;
    if (response.contentLength > maxBytes) {
      throw const FormatException('Respuesta de la fuente demasiado grande.');
    }
    var size = 0;
    final bounded = response.map((chunk) {
      size += chunk.length;
      if (size > maxBytes) {
        throw const FormatException('Respuesta de la fuente demasiado grande.');
      }
      return chunk;
    });
    return await const Utf8Decoder(allowMalformed: true)
        .bind(bounded)
        .join()
        .timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}

String _listing(Object? value, String domain, String prefix) {
  if (value is! String) return '';
  final raw = value.trim();
  if (!isHttps(raw)) return '';
  final uri = Uri.parse(raw);
  final host = uri.host.toLowerCase();
  if (uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      (host != domain && host != 'www.$domain') ||
      !uri.path.startsWith(prefix) ||
      uri.path.length <= prefix.length) {
    return '';
  }
  return raw;
}

String _flat(List<Object?> parts) =>
    parts.map(clean).where((v) => v.isNotEmpty).join(' · ');

String _region(String location, {String country = ''}) {
  final s = norm(location).trim();
  final c = norm(country).trim();
  if (RegExp(
          r'\b(?:except(?:o)?|exclud(?:e|ing|ed)|sin)\s+(?:new\s+)?(?:mexico|mx)\b')
      .hasMatch('$s $c')) {
    return 'no';
  }
  bool includesMexico(String value) =>
      value == 'mx' ||
      value == 'mex' ||
      value == 'cdmx' ||
      RegExp(r'\b(?:mexico city|ciudad de mexico)\b').hasMatch(value) ||
      RegExp(r'(^|[;,|]\s*)mexico(?=$|[,;|]|\s+only\b)').hasMatch(value);
  if (includesMexico(c) || includesMexico(s)) return 'yes';
  // Do not confuse "anywhere in the US" with worldwide availability.
  if (RegExp(
          r'^(?:worldwide|anywhere(?: in the world)?|global|mundial|todo el mundo)[.!]?$')
      .hasMatch(s)) {
    return 'worldwide';
  }
  if (RegExp(
          r'\b(latam|latin america|latinoamerica|america latina|north america|americas)\b')
      .hasMatch('$s $c')) {
    return 'regional';
  }
  if ((s.isEmpty ||
          s == 'remote' ||
          s == 'remoto' ||
          s == 'other' ||
          s.startsWith('other (')) &&
      c.isEmpty) {
    return 'unknown';
  }
  return 'no';
}

/// Remote OK requires the original posting URL and visible source name.
/// The feed's first row can be the provider's legal or metadata object.
List<Job> parseRemoteOkJson(String raw) {
  final rows = jsonDecode(raw);
  if (rows is! List) {
    throw const FormatException('Respuesta de Remote OK no reconocida.');
  }
  final jobs = <Job>[];
  final seen = <String>{};
  for (final row in rows.whereType<Map>()) {
    final title = clean(row['position']);
    final link = _listing(row['url'], 'remoteok.com', '/remote-jobs/');
    if (title.isEmpty || link.isEmpty || !seen.add(link)) continue;
    final location = clean(row['location']);
    jobs.add(Job(
      title: title,
      company: clean(row['company']),
      source: 'Remote OK',
      link: link,
      description: _flat([
        if (row['tags'] is List) (row['tags'] as List).join(', '),
        row['description'],
      ]),
      location: location,
      mode: Mode.remote,
      mexico: _region(location),
      posted: clean(row['date']),
    ));
  }
  return jobs;
}

/// Jobgether provides the original Jobgether posting, not an ATS apply URL.
List<Job> parseJobgetherJson(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map || decoded['jobs'] is! List) {
    throw const FormatException('Respuesta de Jobgether no reconocida.');
  }
  final jobs = <Job>[];
  final seen = <String>{};
  for (final row in (decoded['jobs'] as List).whereType<Map>()) {
    final title = clean(row['title']);
    final link = _listing(row['url'], 'jobgether.com', '/offer/');
    if (title.isEmpty || link.isEmpty || !seen.add(link)) continue;
    final location = clean(row['location']);
    jobs.add(Job(
      title: title,
      company: clean(row['company']),
      source: 'Jobgether',
      link: link,
      description: _flat([
        if (row['jobFunctions'] is List)
          (row['jobFunctions'] as List).join(', '),
        row['contractType'],
        row['experience'],
        row['description'],
      ]),
      location: location,
      mode: classifyMode(clean(row['remote'])),
      mexico: _region(location),
      posted: clean(row['postedAt']),
    ));
  }
  return jobs;
}

String _xmlText(String value) {
  final raw = value.trim();
  if (raw.startsWith('<![CDATA[') && raw.endsWith(']]>')) {
    return raw.substring(9, raw.length - 3);
  }
  const entities = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};
  return raw.replaceAllMapped(
    RegExp(r'&(amp|lt|gt|quot|apos|#[0-9]+|#x[0-9A-Fa-f]+);'),
    (m) {
      final e = m.group(1)!;
      final known = entities[e];
      if (known != null) return known;
      final hex = e.startsWith('#x');
      final cp = int.tryParse(e.substring(hex ? 2 : 1), radix: hex ? 16 : 10);
      if (cp == null ||
          cp < 1 ||
          cp > 0x10ffff ||
          (cp >= 0xd800 && cp <= 0xdfff)) {
        return '';
      }
      return String.fromCharCode(cp);
    },
  );
}

String _element(String item, String key) => _xmlText(
      RegExp('<$key(?:\\s+[^>]*)?>(.*?)</$key\\s*>',
                  dotAll: true, caseSensitive: false)
              .firstMatch(item)
              ?.group(1) ??
          '',
    );

String _rssDate(String raw) {
  if (raw.trim().isEmpty) return '';
  try {
    // The official feed uses RFC 822 with numeric offsets, commonly +0000.
    final zone = RegExp(r' ([+-])(\d{2})(\d{2})$').firstMatch(raw);
    if (zone == null) return HttpDate.parse(raw).toUtc().toIso8601String();
    final hours = int.parse(zone.group(2)!);
    final minutes = int.parse(zone.group(3)!);
    if (hours > 23 || minutes > 59) return '';
    final offset = Duration(minutes: hours * 60 + minutes);
    final base = HttpDate.parse('${raw.substring(0, zone.start)} GMT').toUtc();
    return (zone.group(1) == '+' ? base.subtract(offset) : base.add(offset))
        .toIso8601String();
  } on FormatException {
    return '';
  } on HttpException {
    return '';
  }
}

/// Narrow parser for WWR's fixed first-party RSS; no DTD or external entities.
List<Job> parseWwrRss(String raw) {
  if (!RegExp(r'<rss(?:\s|>)', caseSensitive: false).hasMatch(raw) ||
      !RegExp(r'<channel(?:\s|>)', caseSensitive: false).hasMatch(raw) ||
      RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(raw)) {
    throw const FormatException('RSS de We Work Remotely no reconocido.');
  }
  final jobs = <Job>[];
  final seen = <String>{};
  for (final m in RegExp(r'<item(?:\s+[^>]*)?>(.*?)</item\s*>',
          dotAll: true, caseSensitive: false)
      .allMatches(raw)) {
    final item = m.group(1)!;
    final titleField = clean(_element(item, 'title'));
    final separator = titleField.indexOf(': ');
    final company = separator < 1 ? '' : titleField.substring(0, separator);
    final title =
        separator < 1 ? titleField : titleField.substring(separator + 2);
    final guid =
        _listing(_element(item, 'guid'), 'weworkremotely.com', '/remote-jobs/');
    final link =
        _listing(_element(item, 'link'), 'weworkremotely.com', '/remote-jobs/');
    if (title.isEmpty ||
        link.isEmpty ||
        !seen.add(guid.isEmpty ? link : guid)) {
      continue;
    }
    final region = clean(_element(item, 'region'));
    final country = clean(_element(item, 'country'));
    final location = _flat([region, country, _element(item, 'state')]);
    final expires = _rssDate(_element(item, 'expires_at'));
    final date = DateTime.tryParse(expires);
    if (date != null && !date.isAfter(DateTime.now())) continue;
    jobs.add(Job(
      title: title,
      company: company,
      source: 'We Work Remotely',
      link: link,
      description:
          _flat([_element(item, 'skills'), _element(item, 'description')]),
      location: location,
      mode: Mode.remote,
      mexico: _region(region, country: country),
      posted: _rssDate(_element(item, 'pubDate')),
      expires: expires,
    ));
  }
  return jobs;
}

Object? _field(Object? value, String key) => value is Map ? value[key] : null;

/// Talentosy's public index lists professional payroll jobs located in Mexico.
List<Job> parseTalentosyJson(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map || decoded['items'] is! List) {
    throw const FormatException('Respuesta de Talentosy no reconocida.');
  }
  final jobs = <Job>[];
  final seen = <String>{};
  for (final row in (decoded['items'] as List).whereType<Map>()) {
    final title = clean(row['title']);
    final link = _listing(row['url'], 'talentosy.com', '/jobs/');
    if (title.isEmpty || link.isEmpty || !seen.add(link)) continue;
    final mode = classifyMode(clean(_field(row['modality'], 'slug')));
    final location = clean(_field(row['city'], 'name'));
    final recordedExpiry = clean(row['validThrough']);
    final date = DateTime.tryParse(recordedExpiry);
    final expires = date != null && recordedExpiry.length == 10
        ? date.toUtc().add(const Duration(days: 1)).toIso8601String()
        : recordedExpiry;
    final job = Job(
      title: title,
      company: clean(row['company']),
      source: 'Talentosy',
      link: link,
      description: _flat([
        _field(row['area'], 'name'),
        _field(row['family'], 'name'),
        row['industry'],
        row['seniority'],
        row['employmentType'],
        row['description'],
      ]),
      location: location.isEmpty ? 'México' : location,
      mode: mode,
      mexico: 'yes',
      posted: clean(row['postedAt']),
      expires: expires,
    );
    if (job.open) jobs.add(job);
  }
  return jobs;
}

typedef _DiceSession = ({String version, String? id});
Future<_DiceSession>? _diceSession;

Future<List<Job>> _fetchDice(String keyword, Mode mode) async {
  keyword = keyword.trim();
  if (keyword.isEmpty) return [];
  Future<_DiceSession> ready() async {
    final initialize = await _dicePost(
        'initialize',
        {
          'protocolVersion': '2025-06-18',
          'capabilities': <String, Object>{},
          'clientInfo': {'name': 'Radar de Empleo', 'version': '0.2'},
        },
        requestId: 1);
    if (initialize.reply['error'] != null) {
      throw const FormatException('Dice no pudo iniciar una sesión.');
    }
    final protocol =
        clean(_field(initialize.reply['result'], 'protocolVersion'));
    if (protocol.isEmpty) {
      throw const FormatException('Versión de Dice no reconocida.');
    }
    final session = (version: protocol, id: initialize.session);
    await _dicePost('notifications/initialized', null, session: session);
    return session;
  }

  final pending = _diceSession ??= ready();
  final _DiceSession session;
  try {
    session = await pending;
  } catch (_) {
    if (identical(_diceSession, pending)) _diceSession = null;
    rethrow;
  }
  final workplace = switch (mode) {
    Mode.remote => 'Remote',
    Mode.hybrid => 'Hybrid',
    Mode.onsite => 'On-Site',
    _ => '',
  };
  final response = await _dicePost(
    'tools/call',
    {
      'name': 'search_jobs',
      'arguments': {
        'keyword': keyword,
        'jobs_per_page': 15,
        if (workplace.isNotEmpty) 'workplace_types': [workplace],
      },
    },
    session: session,
    requestId: 2,
  );
  return parseDiceJobReply(response.reply);
}

Future<({Map reply, String? session})> _dicePost(
  String method,
  Map<String, dynamic>? params, {
  _DiceSession? session,
  int? requestId,
}) async {
  final uri = Uri.https('mcp.dice.com', '/mcp');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
  try {
    final request =
        await client.postUrl(uri).timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers
        .set(HttpHeaders.acceptHeader, 'application/json, text/event-stream');
    request.headers.set(HttpHeaders.userAgentHeader, 'Radar-de-Empleo/0.2');
    if (session != null) {
      request.headers.set('MCP-Protocol-Version', session.version);
      if (session.id != null) {
        request.headers.set('Mcp-Session-Id', session.id!);
      }
    }
    request.write(jsonEncode({
      'jsonrpc': '2.0',
      'method': method,
      if (requestId != null) 'id': requestId,
      if (params != null) 'params': params,
    }));
    final response = await request.close().timeout(const Duration(seconds: 23));
    if (response.statusCode == 404 && session != null) _diceSession = null;
    if (response.statusCode == 202 && requestId == null) {
      return (reply: const {}, session: session?.id);
    }
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    final contentType = response.headers.contentType?.mimeType;
    var size = 0;
    final chunks = response.map((chunk) {
      size += chunk.length;
      if (size > 2 * 1024 * 1024) {
        throw const FormatException('Respuesta de Dice demasiado grande.');
      }
      return chunk;
    });
    final decoded = const Utf8Decoder().bind(chunks);
    final returnedSession =
        response.headers.value('Mcp-Session-Id') ?? session?.id;
    if (contentType == 'text/event-stream') {
      // A stream may stay open after its reply; stop at the matching RPC id.
      final data = <String>[];
      await for (final line in decoded
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 15))) {
        if (line.startsWith('data:')) {
          data.add(line.substring(5).trimLeft());
        } else if (line.isEmpty && data.isNotEmpty) {
          final parsed = jsonDecode(data.join('\n'));
          data.clear();
          if (parsed is Map && parsed['id'] == requestId) {
            return (reply: parsed, session: returnedSession);
          }
        }
      }
      throw const FormatException('Dice no devolvió el resultado solicitado.');
    }
    final parsed =
        jsonDecode(await decoded.join().timeout(const Duration(seconds: 14)));
    if (parsed is! Map || (requestId != null && parsed['id'] != requestId)) {
      throw const FormatException('Respuesta de Dice no reconocida.');
    }
    return (reply: parsed, session: returnedSession);
  } finally {
    client.close(force: true);
  }
}

/// Adapts Dice's documented search_jobs tool response, never a scraped page.
List<Job> parseDiceJobReply(Map reply) {
  final result = reply['result'];
  if (result is! Map || result['isError'] == true || reply['error'] != null) {
    throw const FormatException('Dice no pudo completar la consulta.');
  }
  var payload = result['structuredContent'];
  if (payload == null && result['content'] is List) {
    for (final block in (result['content'] as List).whereType<Map>()) {
      if (block['type'] == 'text' && block['text'] is String) {
        try {
          final decoded = jsonDecode(block['text'] as String);
          if (decoded is Map && decoded['data'] is List) {
            payload = decoded;
            break;
          }
        } on FormatException {
          continue;
        }
      }
    }
  }
  if (payload is! Map || payload['data'] is! List) {
    throw const FormatException('Resultados de Dice no reconocidos.');
  }
  final jobs = <Job>[];
  final seen = <String>{};
  for (final row in (payload['data'] as List).whereType<Map>()) {
    final title = clean(row['title']);
    final link = _listing(row['detailsPageUrl'], 'dice.com', '/job-detail/');
    if (title.isEmpty || link.isEmpty || !seen.add(link)) continue;
    final locationInfo = row['jobLocation'];
    final location = clean(_field(locationInfo, 'displayName') ??
        (locationInfo is String ? locationInfo : null));
    final types = row['workplaceTypes'];
    final declared = types is List
        ? types
            .map((item) => classifyMode(clean(item)))
            .where((m) => m != Mode.unknown)
            .toSet()
        : <Mode>{};
    final mode = declared.contains(Mode.hybrid) || declared.length > 1
        ? Mode.hybrid
        : declared.firstOrNull ??
            (row['isRemote'] == true ? Mode.remote : Mode.unknown);
    jobs.add(Job(
      title: title,
      company: clean(row['companyName']),
      source: 'Dice',
      link: link,
      description: _flat([row['summary'], row['employmentType']]),
      location: location,
      mode: mode,
      mexico: _region(location),
      posted: clean(row['postedDate']),
    ));
  }
  return jobs;
}
