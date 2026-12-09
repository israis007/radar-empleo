import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private let catalogKey = "RadarCatalogBookmarkV1"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    RegisterGeneratedPlugins(registry: flutterViewController)

    let catalog = FlutterMethodChannel(
      name: "mx.irisoft.radar/catalog",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    catalog.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "chooseCatalog":
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: self) { selection in
          guard selection == .OK, let url = panel.url else { result(nil); return }
          do {
            let data = try Data(contentsOf: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let portals = json["portales"] as? [[String: Any]],
                  let raw = String(data: data, encoding: .utf8) else {
              result(FlutterError(code: "invalid-json", message: "Catálogo inválido", details: nil))
              return
            }
            var ids = Set<String>()
            for portal in portals {
              guard let id = portal["id"] as? String, !id.isEmpty, ids.insert(id).inserted,
                    let name = portal["nombre"] as? String, !name.isEmpty,
                    let link = portal["url"] as? String, let address = URL(string: link),
                    address.scheme == "https", address.host != nil, address.user == nil else {
                result(FlutterError(code: "invalid-json", message: "Portal inválido", details: nil))
                return
              }
            }
            let bookmark = try url.bookmarkData(
              options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
              includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: self.catalogKey)
            result(raw)
          } catch {
            result(FlutterError(code: "catalog-open", message: "No se pudo vincular el catálogo", details: nil))
          }
        }
      case "readCatalog":
        guard let bookmark = UserDefaults.standard.data(forKey: self.catalogKey) else {
          result(nil); return
        }
        do {
          var stale = false
          let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                            relativeTo: nil, bookmarkDataIsStale: &stale)
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          if stale {
            let updated = try url.bookmarkData(
              options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
              includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(updated, forKey: self.catalogKey)
          }
          result(try String(contentsOf: url, encoding: .utf8))
        } catch {
          result(FlutterError(code: "catalog-read", message: "No se pudo releer el catálogo", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
