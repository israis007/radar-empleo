import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:radar_empleo/history.dart';
import 'package:radar_empleo/radar.dart';

Job job(String title,
        {String company = 'Empresa',
        String desc = '',
        String link = 'https://example.com/jobs/1',
        Mode mode = Mode.onsite}) =>
    Job(
        title: title,
        company: company,
        source: 'Portal',
        link: link,
        description: desc,
        location: 'México',
        mode: mode,
        mexico: 'yes');

void main() {
  test('roles múltiples: software, instalaciones y repartidores', () {
    final roles = splitQueries(
        'iOS; Backend AWS\nRepartidor @Amazon\n antenas Telmex\n ios');
    expect(roles, hasLength(4));
    expect(match(job('iOS Developer'), 'iOS', Mode.any), isNotNull);
    expect(
        match(job('Backend Engineer', desc: 'Amazon Web Services'),
            'Backend AWS', Mode.any),
        isNotNull);
    expect(
        match(job('Delivery Driver', company: 'Amazon Flex'),
            'Repartidor @Amazon', Mode.any),
        isNotNull);
    expect(
        match(
            job('Delivery Driver', company: 'Otro', desc: 'Experiencia Amazon'),
            'Repartidor @Amazon',
            Mode.any),
        isNull);
    expect(
        match(job('Instalador de antena', company: 'Telmex'),
            'proyectos para colocar antenas de Telmex', Mode.any),
        isNotNull);
    expect(
        match(job('Despachador', company: 'Otro'), 'antenas Telmex', Mode.any),
        isNull);
  });
  test('conserva el enlace real de cada portal y quita duplicados de tracking',
      () {
    final a = Hit(
        job('Backend Developer',
            link: 'https://portal-a.example/job?id=18&utm_source=a'),
        75,
        [],
        queries: ['Backend']);
    final b = Hit(
        job('Backend Developer', link: 'https://portal-a.example/job?id=18'),
        80,
        [],
        queries: ['AWS']);
    final c = Hit(
        job('Backend Developer', link: 'https://portal-b.example/job?id=2'),
        74,
        [],
        queries: ['Backend']);
    final merged = mergeHits([a, b, c]);
    expect(merged, hasLength(2));
    expect(merged.first.queries, containsAll(['Backend', 'AWS']));
    expect(merged.first.job.link, b.job.link);
    expect(
        canonicalJobLink(
            'https://example.com/x?a=1&a=2&utm_campaign=w#fragment'),
        'https://example.com/x?a=1&a=2');
  });
  test(
      'persiste búsquedas, estado, favoritos y enlaces sin cambiar al buscar otra vez',
      () {
    final j = job('Backend AWS');
    final h = History();
    h.record(
        ['Backend'],
        Mode.any,
        false,
        [
          Hit(j, 88, [], queries: ['Backend'])
        ],
        ['Portal'],
        []);
    h.flag(j, favorite: true, status: ApplicationStatus.sent);
    final restored = History.read(jsonEncode(h.toJson()));
    restored.record(
        ['AWS'],
        Mode.any,
        false,
        [
          Hit(j, 90, [], queries: ['AWS'])
        ],
        ['Portal'],
        []);
    expect(restored.forJob(j)?.status, ApplicationStatus.sent);
    expect(restored.forJob(j)?.sentAt, isNotEmpty);
    expect(restored.forJob(j)?.favorite, true);
    expect(restored.searches, hasLength(2));
    expect(restored.filtered(status: ApplicationStatus.pending), isEmpty);
    expect(restored.forJob(j)?.queries, containsAll(['Backend', 'AWS']));
    expect(restored.searches.first.links, [j.link]);
  });
  test('migra la búsqueda y marcadores de la versión anterior', () {
    final a = job('Soporte', link: 'https://example.com/1'),
        b = job('Ventas', link: 'https://example.com/2');
    final h = History()..importLegacy([a], [b]);
    expect(h.entries, hasLength(2));
    expect(h.forJob(b)?.favorite, true);
    expect(h.forJob(a)?.status, ApplicationStatus.pending);
  });
}
