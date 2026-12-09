import 'dart:io';
import 'package:radar_empleo/radar.dart';

Future<void> main() async {
  final portals =
      Portal.parse(await File('assets/portales_empleo_ti.json').readAsString());
  final roles = <String, Mode>{
    'iOS': Mode.any,
    'Backend AWS': Mode.any,
    'Instalador antenas Telmex': Mode.any,
    'Repartidor @Amazon': Mode.any,
    'Ventas': Mode.onsite
  };
  final fetcher = Fetcher();
  for (final entry in roles.entries) {
    final batch = await fetcher.search(portals, entry.key, entry.value, false);
    final hits = rank(batch.jobs, entry.key, entry.value, strictMexico: false);
    stdout.writeln(
        '${entry.key} [${entry.value.label}]: ${batch.used.length} fuentes · ${batch.jobs.length} recibidas · ${hits.length} coincidencias');
    if (batch.used.isNotEmpty) stdout.writeln('  OK: ${batch.used.join(', ')}');
    for (final fail in batch.failures) {
      stderr.writeln('  $fail');
    }
    if (batch.used.isEmpty) exitCode = 1;
    if (hits.any((hit) => !isHttps(hit.job.link))) exitCode = 1;
  }
}
