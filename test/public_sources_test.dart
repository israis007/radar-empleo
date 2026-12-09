import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:radar_empleo/public_sources.dart';
import 'package:radar_empleo/radar.dart';

void main() {
  test('Remote OK preserves its own listing link and avoids assuming a country',
      () {
    final jobs = parseRemoteOkJson(jsonEncode([
      {'legal': 'required attribution'},
      {
        'position': 'Accountant',
        'company': 'A',
        'location': 'Anywhere in the USA',
        'url': 'https://remoteOK.com/remote-jobs/abc',
        'apply_url': 'https://example.test/apply'
      },
      {
        'position': 'Operaciones',
        'company': 'B',
        'location': 'Mexico',
        'url': 'https://remoteok.com/remote-jobs/def'
      },
      {
        'position': 'Técnico',
        'company': 'C',
        'location': 'New Mexico',
        'url': 'https://remoteok.com/remote-jobs/new-mexico'
      },
      {
        'position': 'Rejected',
        'url': 'https://remoteok.com.example.test/remote-jobs/def'
      },
    ]));
    expect(jobs, hasLength(3));
    expect(jobs.first.link, 'https://remoteOK.com/remote-jobs/abc');
    expect(jobs.first.source, 'Remote OK');
    expect(jobs.map((job) => job.mexico), ['no', 'yes', 'no']);
  });
  test('Jobgether keeps original results for different professions and mode',
      () {
    final jobs = parseJobgetherJson(jsonEncode({
      'jobs': [
        {
          'title': 'Restaurant Manager',
          'location': 'Anywhere',
          'remote': 'Full Remote',
          'url': 'https://jobgether.com/offer/food'
        },
        {
          'title': 'Asistente dental',
          'location': 'Ciudad de México',
          'remote': 'Hybrid',
          'url': 'https://jobgether.com/offer/dental'
        },
        {
          'title': 'Especialista',
          'location': 'LATAM',
          'url': 'https://jobgether.com/offer/other'
        },
      ],
    }));
    expect(jobs.map((j) => j.mode), [Mode.remote, Mode.hybrid, Mode.unknown]);
    expect(jobs.map((j) => j.mexico), ['worldwide', 'yes', 'regional']);
  });
  test('WWR parses entities and dates, skips duplicates and expired results',
      () {
    const item = '<item><title>Puma &amp; Co: Soporte &#233;</title>'
        '<description>&lt;b&gt;Atención&lt;/b&gt; y ventas</description>'
        '<region>Anywhere in the World</region>'
        '<guid>https://weworkremotely.com/remote-jobs/soporte</guid>'
        '<link>https://weworkremotely.com/remote-jobs/soporte?utm_source=rss&amp;utm_medium=feed</link>'
        '<pubDate>Wed, 09 Dec 2026 22:20:18 +0000</pubDate>'
        '<expires_at>Fri, 08 Jan 2099 22:20:14 +0000</expires_at></item>';
    final expired = item
        .replaceAll('/soporte', '/expired')
        .replaceAll('08 Jan 2099', '08 Jan 2001');
    final jobs =
        parseWwrRss('<rss><channel>$item$item$expired</channel></rss>');
    expect(jobs, hasLength(1));
    final j = jobs.single;
    expect(j.company, 'Puma & Co');
    expect(j.title, 'Soporte é');
    expect(j.description, 'Atención y ventas');
    expect(j.posted, '2026-12-09T22:20:18.000Z');
    expect(j.mexico, 'worldwide');
    expect(j.link, endsWith('rss&utm_medium=feed'));
    expect(() => parseWwrRss('<!DOCTYPE rss><rss><channel/></rss>'),
        throwsFormatException);
  });
  test('Talentosy preserves Mexican onsite jobs, title and original listing',
      () {
    final jobs = parseTalentosyJson(jsonEncode({
      'items': [
        {
          'title': 'Supervisor de almacén',
          'company': 'Logística',
          'city': {'name': 'Tijuana'},
          'modality': {'slug': 'presencial'},
          'family': {'name': 'Almacén'},
          'url': 'https://talentosy.com/jobs/supervisor-logistica/'
        },
      ],
    }));
    expect(jobs.single.mode, Mode.onsite);
    expect(jobs.single.mexico, 'yes');
    expect(jobs.single.location, 'Tijuana');
    expect(
        jobs.single.link, 'https://talentosy.com/jobs/supervisor-logistica/');
  });

  test(
      'Dice unwraps MCP JSON text and keeps hybrid and remote eligibility separate',
      () {
    final docs = [
      {
        'title': 'Ingeniera iOS',
        'companyName': 'Example',
        'detailsPageUrl': 'https://www.dice.com/job-detail/a1?utm_medium=mcp',
        'jobLocation': {'displayName': 'Palo Alto, California, USA'},
        'workplaceTypes': ['Hybrid'],
        'summary': 'iOS product development',
      },
      {
        'title': 'Backend engineer',
        'detailsPageUrl': 'https://www.dice.com/job-detail/a2',
        'jobLocation': {'displayName': 'Remote'},
        'workplaceTypes': ['Remote'],
      },
    ];
    final jobs = parseDiceJobReply({
      'result': {
        'content': [
          {
            'type': 'text',
            'text': jsonEncode({'data': docs})
          },
        ],
      }
    });
    expect(jobs, hasLength(2));
    expect(jobs.first.mode, Mode.hybrid);
    expect(jobs.first.mexico, 'no');
    expect(jobs.first.link, endsWith('a1?utm_medium=mcp'));
    expect(jobs.last.mode, Mode.remote);
    expect(jobs.last.mexico, 'unknown');
  });
}
