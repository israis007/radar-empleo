import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:radar_empleo/main.dart';
import 'package:radar_empleo/radar.dart';

Job example(
        {String title = 'Senior Android Engineer',
        String description = 'Kotlin · Android SDK',
        Mode mode = Mode.remote,
        String mexico = 'yes',
        String expires = ''}) =>
    Job(
        title: title,
        company: 'Example',
        source: 'Himalayas',
        link: 'https://example.com/jobs/42',
        description: description,
        location: 'Mexico',
        mode: mode,
        mexico: mexico,
        expires: expires);

void main() {
  test('ranking: Android/Kotlin remoto y permitido desde México', () {
    final value = match(example(), 'Senior Android Kotlin', Mode.remote);
    expect(value?.score, greaterThanOrEqualTo(65));
    expect(value?.reasons.join(' ').toLowerCase(), contains('kotlin'));
    expect(match(example(mexico: 'no'), 'Android', Mode.remote), isNull);
    expect(match(example(mexico: 'regional'), 'Android', Mode.remote), isNull);
    expect(
        match(example(mexico: 'regional'), 'Android', Mode.remote,
            strictMexico: false),
        isNotNull);
    expect(match(example(mode: Mode.hybrid), 'Android', Mode.remote), isNull);
    expect(
        match(example(mode: Mode.hybrid), 'Android', Mode.hybrid), isNotNull);
    expect(
        match(example(title: 'iOS Developer', description: 'Swift'),
            'Senior Android Kotlin', Mode.remote),
        isNull);
    expect(
        match(example(expires: '2000-01-01'), 'Android', Mode.remote), isNull);
    expect(
        rank([example(), example()], 'Android', Mode.remote,
            strictMexico: true),
        hasLength(1));
  });
  test('Android nativo gana frente a React Native, IA y semi senior', () {
    final native = match(example(title: 'Senior Android Kotlin Engineer'),
        'Senior Android Kotlin', Mode.remote);
    final cross = match(
        example(
            title: 'Senior React Native | Android',
            description: 'Kotlin opcional'),
        'Senior Android Kotlin',
        Mode.remote);
    final mid = match(example(title: 'Android Kotlin Developer Semi Senior'),
        'Senior Android Kotlin', Mode.remote);
    expect(native!.score, greaterThan(cross!.score));
    expect(native.score, greaterThan(mid!.score));
    expect(
        match(example(title: 'Android Developer - AI Trainer'),
            'Senior Android Kotlin', Mode.remote),
        isNull);
  });
  test('modalidad y país: remoto no equivale a remoto desde México', () {
    expect(classifyMode('Remote / Hybrid'), Mode.hybrid);
    expect(classifyMode('No remoto'), Mode.onsite);
    expect(eligibility(['Puerto Rico', 'United States']), 'no');
    expect(eligibility(['MX']), 'yes');
    expect(eligibility(['LATAM']), 'regional');
    expect(eligibility([], emptyMeansWorldwide: true), 'worldwide');
  });
  test(
      'el catálogo admite portales nuevos sin código para adaptadores existentes',
      () {
    final values = Portal.parse(
        '{"portales":[{"id":"portal","nombre":"Mi portal","url":"https://example.com","integracion":{"tipo":"greenhouse","board":"mycompany"}}]}');
    expect(values.single.automatic, true);
    expect(values.single.endpoint, 'mycompany');
    expect(
        () => Portal.parse(
            '{"portales":[{"id":"portal","nombre":"Mi portal","url":"file:///etc/passwd"}]}'),
        throwsFormatException);
  });
  test('normaliza fuentes y preserva enlaces originales para aplicar', () {
    const p = Portal(
        'himalayas', 'Himalayas', 'https://himalayas.app', 'himalayas', '', '');
    final job = parseJob(p, {
      'title': 'Android',
      'companyName': 'A',
      'locationRestrictions': ['Mexico'],
      'pubDate': 1710000000,
      'applicationLink': 'https://himalayas.app/jobs/ejemplo'
    });
    expect(job.link, 'https://himalayas.app/jobs/ejemplo');
    expect(job.mexico, 'yes');
    expect(job.posted, startsWith('2024'));
  });
  test('Get on Board separa remoto global, remoto local e híbrido', () {
    const p = Portal('get-on-board', 'Get on Board', 'https://www.getonbrd.com',
        'get-on-board', '', '');
    Job parse(String modality, List<String> countries) => parseJob(p, {
          'attributes': {
            'title': 'Android Kotlin',
            'remote_modality': modality,
            'countries': countries
          },
          'links': {'public_url': 'https://www.getonbrd.com/jobs/demo'}
        });
    expect(parse('hybrid', ['Chile']).mode, Mode.hybrid);
    expect(parse('remote_local', ['Remoto']).mexico, 'regional');
    expect(parse('remote_local', ['México']).mexico, 'yes');
    expect(parse('fully_remote', ['Remoto']).mexico, 'worldwide');
    expect(parse('fully_remote', ['Remoto']).cacheUntil, isNotEmpty);
  });
  test('una URL de búsqueda recibe los filtros sin romper caracteres', () {
    const p = Portal('portal', 'Portal', 'https://example.com', 'enlace', '',
        '', 'https://example.com/jobs?q={puesto}&modo={modalidad}');
    final url = Uri.parse(p.searchUrl('Android & Kotlin', Mode.hybrid));
    expect(url.queryParameters, {'q': 'Android & Kotlin', 'modo': 'Híbrido'});
  });
  test('adapta experiencia existente, sin inventar historial', () {
    final cv = cvDraft(example(),
        name: 'Israel',
        evidence: 'Soporte a usuarios\nMigré Java a Kotlin y Android',
        portfolio: 'https://irisoft.com.mx',
        english: true);
    expect(cv.indexOf('Migré'), lessThan(cv.indexOf('Soporte')));
    expect(cv, contains('https://irisoft.com.mx'));
    expect(cv, contains('Relevant experience'));
  });
  testWidgets('interfaz principal: puesto, modalidades y navegación',
      (tester) async {
    final tmp = Directory.systemTemp.createTempSync('radar_test');
    Hive.init(tmp.path);
    final box = (await tester.runAsync(() => Hive.openBox<String>('test_ui')))!;
    try {
      await tester.pumpWidget(RadarApp(db: box));
      await tester.pump();
      expect(find.text('Radar de Empleo'), findsOneWidget);
      expect(find.text('Remoto'), findsOneWidget);
      expect(find.text('Híbrido'), findsOneWidget);
      expect(find.text('Presencial'), findsOneWidget);
      await tester.tap(find.text('Historial'));
      await tester.pumpAndSettle();
      expect(find.text('Historial de vacantes'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      await tester.runAsync(() => box.close());
      tmp.deleteSync(recursive: true);
    }
  });
}
