# Radar de Empleo · IRIsoft

Flutter + Material 3 adaptable y modo oscuro. Hive CE conserva el historial y los borradores en el equipo. No usa aplicaciones externas para buscar en fuentes integradas, ni llama a ChatGPT o a una API de IA al buscar.

## Buscar

Escribe un puesto por línea o sepáralos con punto y coma. Ejemplo:

```
iOS; Backend AWS
Instalador de antenas Telmex
Repartidor @Amazon
```

Selecciona la modalidad. Cualquiera incluye anuncios con modalidad no indicada; si eliges una modalidad concreta, Radar exige evidencia de ella. El filtro México es opcional y solo restringe anuncios remotos. Usa `@Empresa` al final de un puesto si quieres que el nombre aparezca como empleador, no sólo como texto en el anuncio.

Radar consulta las fuentes integradas detrás de la interfaz y muestra el puesto que está procesando. Busca cada puesto de forma independiente y ordena por coincidencias en título, empresa y descripción. Una vacante puede coincidir con varios puestos. El porcentaje es afinidad, no probabilidad de contratación.

## Historial y CV

Se registran todas las coincidencias recuperadas, la búsqueda y el enlace original. Distintos enlaces de portales se conservan por separado. Los parámetros de seguimiento no generan duplicados del mismo enlace. El historial filtra Todas, Pendientes, CV enviado y Favoritas. Después de postularte, usa **Marcar CV enviado** para conservar fecha y estado. Abrir un enlace o preparar un CV no cambia el estado ni envía nada.

En **Preparar CV** puedes pegar logros reales, reordenarlos según la vacante y añadir tu portafolio. Radar no traduce ni inventa experiencia. Los borradores, favoritos, datos anteriores y estados se conservan localmente. Hay exportación a JSON de resultados y del historial. Algunos proveedores se guardan sólo como enlace y estado, sin copiar su anuncio.

## Portales

En **Portales → Vincular JSON**, elige tu catálogo JSON (puedes usar [el catálogo incluido](assets/portales_empleo_ti.json) como punto de partida). macOS lo relee en cada búsqueda; en iOS se importa una copia. Si no se puede leer el original, Radar avisa y conserva la última copia válida.

La auditoría de cada portal está en [PORTALES_API.md](PORTALES_API.md). Sólo se automatizan fuentes públicas verificadas. En API de empleador se consulta su propia bolsa y no un índice universal. Los portales restringidos o sin acceso verificado permanecen en el catálogo, pero no se consultan a escondidas. No es un escaneo exhaustivo: cada API pagina o limita los resultados y puede no cubrir un oficio o empresa.

- Un portal manual requiere `id`, `nombre` y `url` HTTPS.
- Para un proveedor conocido, usa `integracion.tipo`: `himalayas`, `remotive`, `get-on-board`, `wwr`, `remote-ok`, `jobgether`, `talentosy` o `dice`.
- Para `smart-recruiters` o `greenhouse`, añade `integracion.board` con el identificador oficial de la empresa; SmartRecruiters acepta `integracion.pais` ISO, por ejemplo `mx`. Sólo se solicitan vacantes públicas.
- El uso de llaves comerciales o conectores pagos no se habilitó. No se enviaron CVs ni postulaciones.

## Desarrollar y compilar

Probado con Flutter 3.50 y Dart 3.14. Ejecuta `flutter pub get`, `flutter analyze` y `flutter test`. Para comprobar proveedores reales: `dart run tool/smoke_live.dart`.

En macOS: `flutter build macos --release` y `bash tool/package_macos.sh`. El segundo paso vuelve a sellar el framework y firma la copia local ad hoc; no desactiva controles del equipo. La distribución pública y TestFlight requieren firma de desarrollador. La instalación y las notificaciones en iPhone no forman parte de esta revisión.

Referencias visuales: [Flutter adaptativo](https://docs.flutter.dev/ui/adaptive-responsive/general), [tablero de Huntr](https://help.huntr.co/en/articles/13413245-the-job-board), [materiales de Apple](https://developer.apple.com/design/human-interface-guidelines/materials).

## Empezar

```sh
git clone https://github.com/israis007/radar-empleo.git
cd radar-empleo
flutter pub get
flutter devices
flutter run -d <id-del-dispositivo>
```

Necesitas Flutter y el SDK de la plataforma elegida. Para Android, inicia un emulador o conecta un dispositivo. Para macOS o iOS, instala Xcode. Esta versión no incluye publicación en tiendas ni notificaciones push.

## Contribuciones y licencia

Consulta la [guía de contribución](CONTRIBUTING.md), la [arquitectura y cómo agregar conectores](docs/ARQUITECTURA.md) y la [licencia Apache 2.0](LICENSE). La licencia cubre el código del proyecto; las vacantes, marcas y datos de terceros siguen bajo sus propias condiciones.

## Créditos de IA

La implementación inicial y parte de la documentación se generaron con asistencia de IA de OpenAI (Ikaros y Codex), a partir de la idea y los requisitos de Israel / IRIsoft. Radar no necesita una suscripción ni una clave de IA para buscar vacantes.
