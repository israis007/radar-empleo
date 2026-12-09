import 'package:flutter_test/flutter_test.dart';
import 'package:radar_empleo/radar.dart';
import 'package:radar_empleo/smart_sources.dart';

void main() {
  test(
      'busca la bolsa pública, respeta país/modalidad y conserva el enlace verificado',
      () async {
    const p = Portal('shop', 'Tienda', 'https://jobs.smartrecruiters.com/Shop',
        'smart-recruiters', 'Shop', '', '', 'mx');
    final urls = <Uri>[];
    final jobs = await fetchSmartRecruiters(
        p, 'Ventas @Tienda', Mode.onsite, false, (u) async {
      urls.add(u);
      if (u.path.endsWith('/postings')) {
        return {
          'content': [
            {
              'id': '1',
              'name': 'Asociado de ventas',
              'company': {'name': 'Tienda Mexico'},
              'location': {'country': 'mx'}
            }
          ]
        };
      }
      return {
        'postingUrl': 'https://jobs.smartrecruiters.com/Shop/1-ventas',
        'active': true
      };
    });
    expect(urls.first.queryParameters, containsPair('destination', 'PUBLIC'));
    expect(urls.first.queryParameters, containsPair('locationType', 'ONSITE'));
    expect(urls.first.queryParameters, containsPair('country', 'mx'));
    expect(urls.first.queryParameters, containsPair('q', 'ventas'));
    expect(jobs.single.link, 'https://jobs.smartrecruiters.com/Shop/1-ventas');
    expect(jobs.single.mode, Mode.onsite);
  });
}
