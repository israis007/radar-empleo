import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'history.dart';
import 'radar.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  final db = await Hive.openBox<String>('radar_v1');
  runApp(RadarApp(db: db));
}

class RadarApp extends StatefulWidget {
  const RadarApp({super.key, required this.db});
  final Box<String> db;
  @override
  State<RadarApp> createState() => _RadarAppState();
}

class _RadarAppState extends State<RadarApp> {
  bool? dark;
  ThemeData theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
        seedColor: const Color(0xff3bbd9c), brightness: brightness);
    return ThemeData(
        useMaterial3: true,
        colorScheme: colors,
        brightness: brightness,
        scaffoldBackgroundColor: brightness == Brightness.dark
            ? const Color(0xff101617)
            : const Color(0xfff5f8f7),
        inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: colors.surfaceContainerLow,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: BorderSide.none)),
        cardTheme: CardThemeData(
            color: colors.surfaceContainerLow,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: .48))),
            elevation: 0));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Radar de Empleo',
        debugShowCheckedModeBanner: false,
        theme: theme(Brightness.light),
        darkTheme: theme(Brightness.dark),
        themeMode: dark == null
            ? ThemeMode.system
            : (dark! ? ThemeMode.dark : ThemeMode.light),
        home: RadarHome(
            db: widget.db,
            onTheme: () => setState(() => dark = !(dark ??
                (WidgetsBinding
                        .instance.platformDispatcher.platformBrightness ==
                    Brightness.dark)))),
      );
}

class RadarHome extends StatefulWidget {
  const RadarHome({super.key, required this.db, required this.onTheme});
  final Box<String> db;
  final VoidCallback onTheme;
  @override
  State<RadarHome> createState() => _RadarHomeState();
}

class _RadarHomeState extends State<RadarHome> {
  static const channel = MethodChannel('mx.irisoft.radar/catalog');
  final query = TextEditingController();
  var mode = Mode.any;
  var strict = false, busy = false;
  var screen = 0;
  var historyView = 0;
  var hits = <Hit>[], portals = <Portal>[];
  var resultChips = <String>[], failures = <String>[];
  var completed = false;
  var catalogStatus = 'Catálogo incluido';
  var status = '';
  late final History history;
  Box<String> get db => widget.db;
  @override
  void initState() {
    super.initState();
    query.text = db.get('query', defaultValue: '')!;
    mode = Mode.values
        .firstWhere((m) => m.name == db.get('mode'), orElse: () => Mode.any);
    strict = db.get('strict', defaultValue: 'false') == 'true';
    history = History.read(db.get('history_v2'));
    if (!db.containsKey('history_v2')) {
      history.importLegacy(readRows('last_search'), readRows('saved'));
      final roles = splitQueries(query.text);
      if (roles.isNotEmpty) {
        hits = mergeHits(roles.expand((role) =>
            rank(readRows('last_search'), role, mode, strictMexico: strict)));
      }
    } else {
      try {
        final keys =
            (jsonDecode(db.get('last_links', defaultValue: '[]')!) as List)
                .whereType<String>();
        hits = keys
            .map((key) => history.entries[canonicalJobLink(key)])
            .whereType<HistoryEntry>()
            .map((entry) =>
                Hit(entry.job, entry.score, const [], queries: entry.queries))
            .toList();
      } catch (_) {
        hits = [];
      }
    }
    completed = history.searches.isNotEmpty || db.containsKey('last_search');
    if (completed) status = 'Última búsqueda guardada en este dispositivo.';
    loadPortals();
  }

  List<Job> readRows(String key) {
    try {
      return (jsonDecode(db.get(key, defaultValue: '[]')!) as List)
          .map((j) => Job.fromJson(Map<String, dynamic>.from(j as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  void toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<List<Portal>> loadPortals() async {
    final baseline =
        await rootBundle.loadString('assets/portales_empleo_ti.json');
    final savedRaw = db.get('catalog_raw');
    String? raw;
    var label = 'Catálogo incluido';
    try {
      if (Platform.isMacOS) {
        raw = await channel.invokeMethod<String>('readCatalog');
        if (raw != null) label = 'Archivo vinculado · se relee al buscar';
      } else {
        final path = db.get('catalog_path');
        if (path != null && await File(path).exists()) {
          raw = await File(path).readAsString();
          label = 'Archivo seleccionado';
        }
      }
    } catch (_) {
      label = 'No se pudo releer el archivo · usando copia local';
    }
    var data = Portal.parse(baseline);
    try {
      if (raw != null || savedRaw != null) {
        data = Portal.parse(raw ?? savedRaw!);
        if (raw != null) await db.put('catalog_raw', raw);
        if (raw == null && label == 'Catálogo incluido') {
          label = 'Copia importada · vuelve a importar para actualizar';
        }
      }
    } catch (_) {
      label = 'JSON inválido · usando el último válido';
      if (savedRaw != null) {
        try {
          data = Portal.parse(savedRaw);
        } catch (_) {}
      }
    }
    if (mounted) {
      setState(() {
        portals = data;
        catalogStatus = label;
      });
    }
    return data;
  }

  Future<void> importCatalog() async {
    try {
      final String? raw;
      if (Platform.isMacOS) {
        raw = await channel.invokeMethod<String>('chooseCatalog');
      } else {
        final file = await openFile(acceptedTypeGroups: const [
          XTypeGroup(
              label: 'Catálogo JSON',
              extensions: ['json'],
              uniformTypeIdentifiers: ['public.json'])
        ]);
        if (file == null) return;
        raw = await file.readAsString();
        Portal.parse(raw);
        if (!Platform.isIOS) await db.put('catalog_path', file.path);
      }
      if (raw == null) return;
      final parsed = Portal.parse(raw);
      await db.put('catalog_raw', raw);
      await loadPortals();
      toast('${parsed.length} portales cargados.');
    } catch (_) {
      toast('No pude abrir el catálogo. Verifica que sea un JSON válido.');
    }
  }

  Future<void> search() async {
    if (busy) return;
    final requests = splitQueries(query.text);
    if (requests.isEmpty) {
      toast('Escribe al menos un puesto.');
      return;
    }
    final selection = mode, locationFilter = strict;
    setState(() {
      busy = true;
      failures = [];
      status = 'Cargando el catálogo…';
    });
    try {
      final sources = await loadPortals(), started = DateTime.now();
      final union = <Hit>[], used = <String>{}, problems = <String>{};
      final fetcher = Fetcher();
      for (final (i, role) in requests.indexed) {
        if (!mounted) return;
        setState(
            () => status = 'Consultando ${i + 1} de ${requests.length}: $role');
        final batch =
            await fetcher.search(sources, role, selection, locationFilter);
        used.addAll(batch.used);
        problems.addAll(batch.failures.map((p) => '$role · $p'));
        union.addAll(
            rank(batch.jobs, role, selection, strictMexico: locationFilter));
      }
      if (!mounted) return;
      if (used.isEmpty) {
        setState(() {
          failures = problems.toList();
          status =
              'No hubo fuentes accesibles para esta modalidad. Se conservó tu historial.';
        });
        return;
      }
      final found = mergeHits(union);
      history.record(requests, selection, locationFilter, found, used.toList(),
          problems.toList());
      await db.putAll({
        'query': requests.join('\n'),
        'mode': selection.name,
        'strict': locationFilter.toString(),
        'last_links': jsonEncode(found.map((h) => h.job.link).toList()),
        'history_v2': jsonEncode(history.toJson())
      });
      if (!mounted) return;
      setState(() {
        hits = found;
        completed = true;
        resultChips = used.toList();
        failures = problems.toList();
        status =
            '${requests.length} puestos · ${used.length} fuentes consultadas · ${DateTime.now().difference(started).inSeconds} s';
      });
      try {
        final dir = await getApplicationDocumentsDirectory();
        final tmp = File('${dir.path}/.resultados_vacantes.json.tmp');
        final content = const JsonEncoder.withIndent('  ').convert({
          'version': 2,
          'puestos': requests,
          'modalidad': selection.name,
          'exportado_en': DateTime.now().toUtc().toIso8601String(),
          'vacantes': found
              .map((h) => history.forJob(h.job)?.toJson())
              .whereType<Map<String, dynamic>>()
              .toList()
        });
        await tmp.writeAsString(content, flush: true);
        await tmp.rename('${dir.path}/resultados_vacantes.json');
      } catch (_) {
        toast(
            'El historial quedó en Hive; no pude actualizar el archivo JSON.');
      }
    } catch (_) {
      toast('No se pudo completar la búsqueda. Vuelve a intentar.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool contains(Job j) => history.forJob(j)?.favorite ?? false;
  Future<void> persistHistory() async {
    await db.put('history_v2', jsonEncode(history.toJson()));
    if (mounted) setState(() {});
  }

  Future<void> toggle(Job j) async {
    history.flag(j, favorite: !contains(j));
    await persistHistory();
  }

  Future<void> application(Job j) async {
    final sent = history.forJob(j)?.status == ApplicationStatus.sent;
    history.flag(j,
        status: sent ? ApplicationStatus.pending : ApplicationStatus.sent);
    await persistHistory();
    toast(sent
        ? 'Vacante marcada como pendiente.'
        : 'Marcada como CV enviado. La app no envió ningún archivo.');
  }

  Future<void> external(String url) async {
    if (!isHttps(url)) return;
    try {
      if (!await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication)) {
        toast('No pude abrir el enlace.');
      }
    } catch (_) {
      toast('No pude abrir el enlace.');
    }
  }

  Future<void> exportJobs({required bool bookmarks}) async {
    final List<HistoryEntry> values = bookmarks
        ? history.filtered().toList()
        : hits
            .map((h) => history.forJob(h.job))
            .whereType<HistoryEntry>()
            .toList();
    if (values.isEmpty) {
      toast('No hay vacantes para exportar.');
      return;
    }
    final payload = {
      'version': 2,
      'exportado_en': DateTime.now().toUtc().toIso8601String(),
      'vacantes': values.map((e) => e.toJson()).toList(),
      if (bookmarks)
        'busquedas': history.searches.map((s) => s.toJson()).toList()
    };
    await exportFile(
        bookmarks ? 'historial_vacantes.json' : 'resultados_vacantes.json',
        '${const JsonEncoder.withIndent('  ').convert(payload)}\n');
  }

  Future<void> exportFile(String name, String content) async {
    try {
      if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
        final loc = await getSaveLocation(suggestedName: name);
        if (loc == null) return;
        await XFile.fromData(utf8.encode(content), name: name).saveTo(loc.path);
        toast('Guardado: ${loc.path}');
        return;
      }
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsString(content);
      toast('Guardado en Documentos de la app: $name');
    } catch (_) {
      toast('No se pudo guardar el archivo.');
    }
  }

  void disposeLater(List<TextEditingController> controllers) {
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      for (final c in controllers) {
        c.dispose();
      }
    });
  }

  Future<void> cv(Job job) async {
    final profile =
        TextEditingController(text: db.get('cv_evidence', defaultValue: ''));
    final name =
        TextEditingController(text: db.get('cv_name', defaultValue: ''));
    final portfolio = TextEditingController(
        text: db.get('cv_portfolio', defaultValue: 'https://irisoft.com.mx'));
    var english = db.get('cv_english', defaultValue: 'false') == 'true';
    final form = GlobalKey<FormState>();
    final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, set) => AlertDialog(
                  title: const Text('Preparar CV para esta vacante'),
                  content: SizedBox(
                      width: 550,
                      child: Form(
                          key: form,
                          child: SingleChildScrollView(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                Text('${job.title} · ${job.company}'),
                                const SizedBox(height: 12),
                                TextFormField(
                                    controller: name,
                                    decoration: const InputDecoration(
                                        labelText: 'Nombre')),
                                const SizedBox(height: 12),
                                TextFormField(
                                    controller: profile,
                                    minLines: 5,
                                    maxLines: 9,
                                    decoration: const InputDecoration(
                                        labelText:
                                            'Pega tu CV o logros verificados',
                                        helperText:
                                            'Un logro por línea. Se guarda solo en este dispositivo.'),
                                    validator: (v) => v == null ||
                                            v.trim().isEmpty
                                        ? 'Agrega al menos un logro de tu CV.'
                                        : null),
                                const SizedBox(height: 12),
                                TextFormField(
                                    controller: portfolio,
                                    decoration: const InputDecoration(
                                        labelText:
                                            'Enlace al portafolio (opcional)'),
                                    validator: (v) => v != null &&
                                            v.isNotEmpty &&
                                            !isHttps(v.trim())
                                        ? 'Usa un enlace HTTPS.'
                                        : null),
                                SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('Encabezados en inglés'),
                                    subtitle: const Text(
                                        'Los logros quedan en el idioma original.'),
                                    value: english,
                                    onChanged: (v) => set(() => english = v)),
                              ])))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancelar')),
                    FilledButton(
                        onPressed: () {
                          if (form.currentState!.validate()) {
                            Navigator.pop(ctx, true);
                          }
                        },
                        child: const Text('Generar borrador'))
                  ],
                )));
    final nom = name.text, evidence = profile.text, site = portfolio.text;
    if (result != true || !mounted) {
      disposeLater([name, profile, portfolio]);
      return;
    }
    await db.putAll({
      'cv_name': nom,
      'cv_evidence': evidence,
      'cv_portfolio': site,
      'cv_english': english.toString()
    });
    final draft = TextEditingController(
        text: db.get('draft:${job.link}') ??
            cvDraft(job,
                name: nom,
                evidence: evidence,
                portfolio: site,
                english: english));
    if (mounted) {
      await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
                title: const Text('Borrador editable'),
                content: SizedBox(
                    width: 620,
                    child: TextField(
                        controller: draft, minLines: 8, maxLines: 16)),
                actions: [
                  TextButton(
                      onPressed: () => draft.text = cvDraft(job,
                          name: nom,
                          evidence: evidence,
                          portfolio: site,
                          english: english),
                      child: const Text('Regenerar')),
                  TextButton(
                      onPressed: () async {
                        await Clipboard.setData(
                            ClipboardData(text: draft.text));
                        toast('CV copiado.');
                      },
                      child: const Text('Copiar')),
                  TextButton(
                      onPressed: () => exportFile('cv_vacante.md', draft.text),
                      child: const Text('Exportar Markdown')),
                  FilledButton(
                      onPressed: () async {
                        await db.put('draft:${job.link}', draft.text);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: const Text('Guardar borrador'))
                ],
              ));
    }
    disposeLater([draft, name, profile, portfolio]);
  }

  Future<void> manualJob() async {
    final fields = List.generate(5, (_) => TextEditingController());
    var entryMode = Mode.unknown, mexico = 'unknown';
    final form = GlobalKey<FormState>();
    final done = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, set) => AlertDialog(
                  title: const Text('Agregar una vacante'),
                  content: SizedBox(
                      width: 530,
                      child: Form(
                          key: form,
                          child: SingleChildScrollView(
                              child: Column(children: [
                            for (final (i, label) in [
                              'Puesto',
                              'Empresa',
                              'Enlace original HTTPS',
                              'Ubicación indicada',
                              'Descripción'
                            ].indexed)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: TextFormField(
                                      controller: fields[i],
                                      maxLines: i == 4 ? 3 : 1,
                                      decoration:
                                          InputDecoration(labelText: label),
                                      validator: (v) =>
                                          i < 3 && (v ?? '').trim().isEmpty
                                              ? 'Campo requerido'
                                              : i == 2 && !isHttps(v!.trim())
                                                  ? 'URL inválida'
                                                  : null)),
                            DropdownButtonFormField<Mode>(
                                initialValue: entryMode,
                                decoration: const InputDecoration(
                                    labelText: 'Modalidad'),
                                items: [
                                  for (final m in Mode.values
                                      .where((e) => e != Mode.any))
                                    DropdownMenuItem(
                                        value: m, child: Text(m.label))
                                ],
                                onChanged: (v) => set(() => entryMode = v!)),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                                initialValue: mexico,
                                decoration: const InputDecoration(
                                    labelText: '¿Acepta desde México?'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'unknown',
                                      child: Text('Sin confirmar')),
                                  DropdownMenuItem(
                                      value: 'yes',
                                      child: Text('México explícito')),
                                  DropdownMenuItem(
                                      value: 'worldwide',
                                      child: Text('Sin restricciones')),
                                  DropdownMenuItem(
                                      value: 'no', child: Text('No'))
                                ],
                                onChanged: (v) => set(() => mexico = v!)),
                          ])))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancelar')),
                    FilledButton(
                        onPressed: () {
                          if (form.currentState!.validate()) {
                            Navigator.pop(ctx, true);
                          }
                        },
                        child: const Text('Agregar'))
                  ],
                )));
    final v = fields.map((c) => c.text.trim()).toList();
    disposeLater(fields);
    if (done != true || !mounted) return;
    final j = Job(
        title: v[0],
        company: v[1],
        source: 'Agregada manualmente',
        link: v[2],
        location: v[3],
        description: v[4],
        mode: entryMode,
        mexico: mexico);
    history.add(Hit(j, 0, const []));
    history.flag(j, favorite: true);
    await persistHistory();
    toast('Vacante guardada.');
  }

  Widget pill(String s, {IconData? icon}) {
    final c = Theme.of(context).colorScheme;
    return DecoratedBox(
        decoration: BoxDecoration(
            color: c.secondaryContainer.withValues(alpha: .62),
            borderRadius: BorderRadius.circular(18)),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: c.onSecondaryContainer),
                const SizedBox(width: 5)
              ],
              Text(s,
                  style: TextStyle(
                      color: c.onSecondaryContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ])));
  }

  Widget panel(Widget child) =>
      Card(child: Padding(padding: const EdgeInsets.all(18), child: child));
  Widget empty(String title, String body, IconData icon) => panel(Padding(
      padding: const EdgeInsets.symmetric(vertical: 23),
      child: Center(
          child: Column(children: [
        Icon(icon, size: 33, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 12),
        Text(title,
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center),
        const SizedBox(height: 5),
        Text(body, textAlign: TextAlign.center)
      ]))));
  Widget jobCard(Job j, {Hit? hit}) {
    final sent = history.forJob(j)?.status == ApplicationStatus.sent;
    if (j.stale) {
      return panel(ListTile(
        leading: const Icon(Icons.history),
        title: const Text('Vacante guardada · vigencia por verificar'),
        subtitle:
            Text('Fuente: ${j.source} · ${sent ? 'CV enviado' : 'Pendiente'}'),
        onTap: () => external(j.link),
        trailing: IconButton(
            tooltip: sent ? 'Marcar pendiente' : 'Marcar CV enviado',
            onPressed: () => application(j),
            icon: Icon(sent
                ? Icons.mark_email_read
                : Icons.mark_email_unread_outlined)),
      ));
    }
    final c = Theme.of(context).colorScheme;
    return panel(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(j.company.isEmpty ? 'Empresa no indicada' : j.company,
              style: TextStyle(color: c.primary, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(j.title, style: Theme.of(context).textTheme.titleLarge),
        ])),
        if (hit != null)
          Tooltip(
              message: 'Afinidad estimada, no probabilidad de contratación',
              child: pill('${hit.score}% match', icon: Icons.auto_awesome)),
        IconButton(
            tooltip: contains(j) ? 'Quitar de guardadas' : 'Guardar vacante',
            onPressed: () => toggle(j),
            icon: Icon(contains(j) ? Icons.bookmark : Icons.bookmark_border)),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        pill(j.mode.label),
        if (j.mode == Mode.remote) pill(j.eligibility),
        pill(j.source),
        pill(sent ? 'CV enviado' : 'Pendiente')
      ]),
      if (j.location.isNotEmpty) ...[
        const SizedBox(height: 8),
        Tooltip(
            message: j.location,
            child: Text(j.location,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall))
      ],
      if (hit != null && hit.queries.isNotEmpty)
        Text('Coincide con: ${hit.queries.join(' · ')}'),
      if (hit != null && hit.reasons.isNotEmpty) ...[
        const SizedBox(height: 7),
        Text(hit.reasons.join(' · '),
            style: Theme.of(context).textTheme.bodySmall)
      ],
      if (j.description.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(j.description, maxLines: 3, overflow: TextOverflow.ellipsis)
      ],
      const SizedBox(height: 9),
      Wrap(spacing: 8, runSpacing: 5, children: [
        FilledButton.tonalIcon(
            onPressed: () => external(j.link),
            icon: const Icon(Icons.open_in_new, size: 17),
            label: const Text('Ver original')),
        TextButton.icon(
            onPressed: () => cv(j),
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('Preparar CV')),
        TextButton.icon(
            onPressed: () => application(j),
            icon: Icon(sent ? Icons.undo : Icons.mark_email_read_outlined),
            label: Text(sent ? 'Volver a pendiente' : 'Marcar CV enviado')),
      ]),
    ]));
  }

  Widget section(String kicker, String title, String subtitle) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(kicker,
            style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.6,
                fontSize: 11)),
        const SizedBox(height: 6),
        Text(title,
            style: Theme.of(context)
                .textTheme
                .headlineMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(subtitle, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 18)
      ]);
  List<Widget> searchScreen() => [
        section('TU RADAR PROFESIONAL', 'Encuentra tu siguiente reto',
            'Busca uno o varios puestos de cualquier oficio en una sola consulta.'),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
              controller: query,
              enabled: !busy,
              minLines: 1,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Puestos o palabras clave',
                  hintText: 'Ej. Backend AWS; Repartidor @Amazon',
                  helperText:
                      'Un puesto por línea o sepáralos con punto y coma. @Empresa restringe al empleador.')),
          const SizedBox(height: 13),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final m in [Mode.remote, Mode.hybrid, Mode.onsite, Mode.any])
              ChoiceChip(
                  label: Text(m.label),
                  selected: mode == m,
                  onSelected: busy ? null : (_) => setState(() => mode = m))
          ]),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Remoto elegible desde México'),
              subtitle: const Text(
                  'Oculta los remotos sin país confirmado o sin alcance global.'),
              value: strict,
              onChanged: busy ? null : (v) => setState(() => strict = v)),
          Wrap(spacing: 8, runSpacing: 6, children: [
            FilledButton.icon(
                onPressed: busy ? null : search,
                icon: const Icon(Icons.radar),
                label: const Text('Buscar vacantes')),
            OutlinedButton.icon(
                onPressed: !busy && hits.isNotEmpty
                    ? () => exportJobs(bookmarks: false)
                    : null,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Exportar JSON')),
          ]),
        ])),
        if (busy)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator()),
        if (status.isNotEmpty || failures.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  [status, ...failures].where((s) => s.isNotEmpty).join('\n'))),
        if (resultChips.isNotEmpty)
          Wrap(spacing: 6, children: [
            for (final p in portals.where((p) => resultChips.contains(p.name)))
              TextButton(
                  onPressed: () => external(p.url),
                  child: Text('Fuente: ${p.name}'))
          ]),
        if (hits.isEmpty && !busy)
          empty(
              completed ? 'Sin coincidencias' : 'Listo para buscar',
              completed
                  ? 'Cambia las palabras, la modalidad o revisa Portales.'
                  : 'El ranking te dirá por qué coincide cada vacante.',
              Icons.travel_explore)
        else ...[
          if (hits.isNotEmpty)
            Text('${hits.length} coincidencias',
                style: Theme.of(context).textTheme.titleMedium),
          ...hits.map((h) => jobCard(h.job, hit: h))
        ],
      ];
  List<Widget> savedScreen() {
    final counts = history.entries.values;
    final pending =
        counts.where((e) => e.status == ApplicationStatus.pending).length;
    final sent = counts.where((e) => e.status == ApplicationStatus.sent).length;
    final visible = history
        .filtered(
            status: switch (historyView) {
              1 => ApplicationStatus.pending,
              2 => ApplicationStatus.sent,
              _ => null,
            },
            favorites: historyView == 3)
        .toList();
    return [
      section('SEGUIMIENTO', 'Historial de vacantes',
          'Radar conserva el enlace original de cada coincidencia y el estado de tu postulación.'),
      Wrap(spacing: 8, runSpacing: 6, children: [
        for (final (i, label) in [
          'Todas (${counts.length})',
          'Pendientes ($pending)',
          'CV enviado ($sent)',
          'Favoritas'
        ].indexed)
          ChoiceChip(
              label: Text(label),
              selected: historyView == i,
              onSelected: (_) => setState(() => historyView = i)),
        FilledButton.tonalIcon(
            onPressed: manualJob,
            icon: const Icon(Icons.add),
            label: const Text('Agregar vacante')),
        OutlinedButton.icon(
            onPressed:
                counts.isEmpty ? null : () => exportJobs(bookmarks: true),
            icon: const Icon(Icons.download),
            label: const Text('Exportar historial')),
      ]),
      if (history.searches.isNotEmpty)
        ExpansionTile(
            title: Text('Búsquedas realizadas (${history.searches.length})'),
            children: [
              for (final s in history.searches.take(8))
                ListTile(
                    title: Text(s.roles.join(' · ')),
                    subtitle: Text(
                        '${s.mode.label} · ${s.links.length} enlaces · ${s.time.split('T').first}'))
            ]),
      if (visible.isEmpty)
        empty(
            'Sin vacantes en esta vista',
            'Realiza una búsqueda o elige otro filtro.',
            Icons.bookmark_outline),
      ...visible.map((e) => jobCard(e.job,
          hit: e.score > 0
              ? Hit(e.job, e.score, const [], queries: e.queries)
              : null)),
    ];
  }

  List<Widget> sourceScreen() => [
        section('TU CATÁLOGO', 'Portales de empleo',
            'Radar consulta automáticamente las fuentes con acceso oficial. No necesitas abrir cada portal para buscar.'),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(catalogStatus, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Text(
              '${portals.length} portales · ${portals.where((p) => p.automatic).length} integraciones automáticas'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, children: [
            FilledButton.tonalIcon(
                onPressed: busy ? null : importCatalog,
                icon: const Icon(Icons.folder_open),
                label: const Text('Vincular JSON')),
            TextButton.icon(
                onPressed: busy ? null : loadPortals,
                icon: const Icon(Icons.sync),
                label: const Text('Recargar')),
          ]),
        ])),
        ...([...portals]..sort((a, b) => a.automatic == b.automatic
                ? 0
                : a.automatic
                    ? -1
                    : 1))
            .map((p) => panel(ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading:
                      Icon(p.automatic ? Icons.hub_outlined : Icons.language),
                  title: Text(p.name),
                  subtitle: Text(
                      '${p.automatic ? 'Consulta automática' : p.audit.isNotEmpty ? p.audit : 'Sin API pública verificada'}${p.note.isEmpty ? '' : ' · ${p.note}'}'),
                  trailing: IconButton(
                      tooltip: 'Ver portal',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => external(p.url)),
                ))),
      ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 780,
        c = Theme.of(context).colorScheme;
    final sections = switch (screen) {
      1 => savedScreen(),
      2 => sourceScreen(),
      _ => searchScreen()
    };
    final body = ListView.builder(
        key: PageStorageKey(screen),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
        itemCount: sections.length,
        itemBuilder: (context, index) => Center(
                child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: SizedBox(
                  width: 840,
                  child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: sections[index])),
            )));
    return Scaffold(
      appBar: AppBar(
          backgroundColor: Colors.transparent,
          scrolledUnderElevation: 0,
          flexibleSpace: ClipRect(
              child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: ColoredBox(color: c.surface.withValues(alpha: .85)))),
          title: Row(children: [
            Icon(Icons.radar, color: c.primary),
            const SizedBox(width: 9),
            const Text('Radar de Empleo')
          ]),
          actions: [
            IconButton(
                tooltip: 'Cambiar tema claro/oscuro',
                onPressed: widget.onTheme,
                icon: const Icon(Icons.contrast))
          ]),
      body: wide
          ? Row(children: [
              NavigationRail(
                  selectedIndex: screen,
                  onDestinationSelected: (i) => setState(() => screen = i),
                  labelType: NavigationRailLabelType.all,
                  destinations: const [
                    NavigationRailDestination(
                        icon: Icon(Icons.travel_explore),
                        label: Text('Buscar')),
                    NavigationRailDestination(
                        icon: Icon(Icons.bookmarks_outlined),
                        label: Text('Historial')),
                    NavigationRailDestination(
                        icon: Icon(Icons.language), label: Text('Portales')),
                  ]),
              const VerticalDivider(width: 1),
              Expanded(child: body)
            ])
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: screen,
              onDestinationSelected: (i) => setState(() => screen = i),
              destinations: const [
                  NavigationDestination(
                      icon: Icon(Icons.travel_explore), label: 'Buscar'),
                  NavigationDestination(
                      icon: Icon(Icons.bookmarks_outlined), label: 'Historial'),
                  NavigationDestination(
                      icon: Icon(Icons.language), label: 'Portales'),
                ]),
    );
  }
}
