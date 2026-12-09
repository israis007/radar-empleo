import 'radar.dart';

typedef JsonGet = Future<Map<String, dynamic>> Function(Uri);

Future<List<Job>> fetchSmartRecruiters(
    Portal p, String query, Mode mode, bool strictMexico, JsonGet get) async {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(p.endpoint)) {
    throw const FormatException('Identificador de empresa inválido');
  }
  const modeKeys = {
    Mode.remote: 'REMOTE',
    Mode.hybrid: 'HYBRID',
    Mode.onsite: 'ONSITE'
  };
  final country = p.region.isEmpty
      ? (mode == Mode.remote && strictMexico ? 'mx' : '')
      : p.region.toLowerCase();
  final queryWords = terms(query.split('@').first).join(' ');
  final modeKey = modeKeys[mode];
  final path = '/v1/companies/${p.endpoint}/postings';
  final body = await get(Uri.https('api.smartrecruiters.com', path, {
    'destination': 'PUBLIC',
    'limit': '30',
    'q': queryWords,
    if (country.isNotEmpty) 'country': country,
    if (modeKey != null) 'locationType': modeKey,
  }));
  final rows = body['content'];
  if (rows is! List) {
    throw const FormatException('Respuesta SmartRecruiters sin vacantes');
  }
  final results =
      await Future.wait(rows.whereType<Map>().take(8).map((row) async {
    final id = clean(row['id']);
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) return null;
    Map<String, dynamic> detail;
    try {
      detail = await get(Uri.https('api.smartrecruiters.com', '$path/$id'));
    } catch (_) {
      return null;
    }
    final post = clean(detail['postingUrl']);
    if (!isHttps(post) || detail['active'] == false) return null;
    return smartJob(p, row, detail,
        confirmed: modeKey == null ? Mode.unknown : mode);
  }));
  return results.whereType<Job>().toList();
}

Job smartJob(Portal p, Map row, Map detail, {Mode confirmed = Mode.unknown}) {
  final location = row['location'] is Map ? row['location'] as Map : const {};
  final company = row['company'] is Map ? row['company'] as Map : const {};
  final ad = detail['jobAd'] is Map ? detail['jobAd'] as Map : const {};
  final sections = ad['sections'] is Map ? ad['sections'] as Map : const {};
  final description = sections.values
      .whereType<Map>()
      .map((m) => clean(m['text']))
      .where((t) => t.isNotEmpty)
      .join(' ');
  final country = clean(location['country']);
  final mode = confirmed != Mode.unknown
      ? confirmed
      : location['hybrid'] == true
          ? Mode.hybrid
          : location['remote'] == true
              ? Mode.remote
              : location['remote'] == false && location['hybrid'] == false
                  ? Mode.onsite
                  : classifyMode(
                      '${clean(row['name'])} ${clean(location['fullLocation'])}');
  return Job(
      title: clean(row['name']),
      company: clean(company['name']),
      source: p.name,
      link: clean(detail['postingUrl']),
      description: description,
      location: clean(location['fullLocation'] ?? location['city']),
      mode: mode,
      mexico: eligibility([country]),
      posted: clean(row['releasedDate']));
}
