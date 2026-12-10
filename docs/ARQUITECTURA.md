# Arquitectura y conectores

Radar es una app Flutter que reúne resultados de fuentes compatibles y registra el seguimiento de postulaciones en el equipo.

- `lib/main.dart`: interfaz, búsqueda y navegación.
- `lib/radar.dart`: catálogo, consultas, modalidad, puntuación y preparación local de borradores de CV.
- `lib/public_sources.dart` y `lib/smart_sources.dart`: consultas a bolsas y bolsas de empleadores; convierten las respuestas al modelo de Radar.
- `lib/history.dart`: historial local con Hive CE y exportación.
- `assets/portales_empleo_ti.json`: catálogo incluido; puedes vincular un catálogo externo desde la app.
- `test/`: pruebas automatizadas, sin depender de la red. `dart run tool/smoke_live.dart` ejecuta una comprobación manual con proveedores reales.

## Ampliar el catálogo

Para una fuente ya integrada, crea una entrada con un `id` único, `nombre`, `url` HTTPS e `integracion.tipo`. Para ciertos sistemas de contratación también se necesita `integracion.board`, que identifica la bolsa pública de una empresa. Usa como ejemplo el catálogo incluido y revisa la [auditoría de portales](../PORTALES_API.md). Un portal sin integración puede permanecer como enlace; añadir su URL no crea automáticamente un conector.

Para una integración nueva, documenta el acceso permitido, añade el adaptador al archivo adecuado, normaliza título, empresa, enlace original y modalidad cuando esté acreditada, y prueba respuestas vacías, errores y cambios de formato. No copies anuncios más allá de lo permitido por el proveedor ni ignores sus límites. Ninguna búsqueda envía postulaciones, CVs o borradores automáticamente.
