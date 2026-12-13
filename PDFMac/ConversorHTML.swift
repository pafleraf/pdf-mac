import AppKit
import Foundation
import PDFKit
import WebKit

/// Errores de HTML a PDF, con el texto que ve el usuario.
enum ErrorHTML: LocalizedError, Equatable {
    case direccionNoValida(String)
    case noCarga(String)
    case respuesta(Int)
    case tiempoAgotado
    case sinPaginas
    case noSeEscribe(String)

    var errorDescription: String? {
        switch self {
        case let .direccionNoValida(texto): "«\(texto)» no parece una dirección web."
        case let .noCarga(detalle): "No se ha podido cargar la página: \(detalle)"
        case let .respuesta(codigo): "La web ha respondido con un error (\(codigo)). Comprueba la dirección."
        case .tiempoAgotado: "La página tarda demasiado en cargar. Prueba otra vez o con otra dirección."
        case .sinPaginas: "El resultado no tiene ninguna página. No se ha guardado nada."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        }
    }
}

struct OpcionesHTML: Sendable, Equatable {
    enum Papel: String, CaseIterable, Identifiable, Sendable {
        case a4, carta
        var id: Self { self }
        var nombre: String { self == .a4 ? "A4" : "Carta" }
        var tamano: CGSize { self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792) }
    }

    enum Margen: Int, CaseIterable, Identifiable, Sendable {
        case ninguno = 0, estrecho = 18, normal = 42
        var id: Self { self }
        var nombre: String {
            switch self {
            case .ninguno: "Ninguno"
            case .estrecho: "Estrecho"
            case .normal: "Normal"
            }
        }
    }

    var papel = Papel.a4
    var horizontal = false
    var margen = Margen.normal
    /// Colores e imágenes de fondo, que al imprimir se suelen quitar.
    var fondos = false
}

struct ResultadoHTML: Sendable, Equatable {
    var paginas: Int
    var titulo: String
}

/// Convierte una página web o un archivo HTML en PDF con WebKit, por páginas,
/// como «Exportar como PDF» de Safari: el texto se puede seleccionar y los
/// enlaces siguen funcionando.
@MainActor
enum ConversorHTML {
    static let anchoVentana: CGFloat = 1000
    static let esperaMaxima: Duration = .seconds(45)

    /// Convierte lo que escribe el usuario en una dirección: sin esquema se
    /// supone https.
    nonisolated static func direccion(_ texto: String) -> URL? {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpio.isEmpty, !limpio.contains(" ") else { return nil }
        let conEsquema = limpio.contains("://") ? limpio : "https://" + limpio
        guard let url = URL(string: conEsquema), let esquema = url.scheme?.lowercased(),
              esquema == "http" || esquema == "https",
              let host = url.host(), host.contains(".") || host == "localhost"
        else { return nil }
        return url
    }

    /// Nombre de archivo a partir del título de la página.
    nonisolated static func nombre(desde titulo: String, reserva: String) -> String {
        let prohibidos = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.newlines).union(.controlCharacters)
        let limpio = titulo.components(separatedBy: prohibidos).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let corto = String(limpio.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return corto.isEmpty ? reserva : corto
    }

    /// `origen` es un archivo .html del Mac o una dirección http(s).
    @discardableResult
    static func convertir(
        _ origen: URL, opciones: OpcionesHTML, en destino: URL, espera: Duration = esperaMaxima
    ) async throws -> ResultadoHTML {
        if origen.isFileURL { try OperacionesPDF.comprobarDestino(destino, origenes: [origen]) }
        let configuracion = WKWebViewConfiguration()
        configuracion.preferences.shouldPrintBackgrounds = opciones.fondos
        // Sin datos guardados: cada conversión empieza sin cookies ni sesiones.
        configuracion.websiteDataStore = .nonPersistent()
        let marco = NSRect(x: 0, y: 0, width: anchoVentana, height: 1200)
        let web = WKWebView(frame: marco, configuration: configuracion)
        // La impresión necesita una ventana, aunque no se muestre nunca.
        let ventana = NSWindow(contentRect: marco, styleMask: [.borderless], backing: .buffered, defer: true)
        ventana.isReleasedWhenClosed = false
        ventana.contentView = web
        defer {
            web.stopLoading()
            ventana.contentView = nil
        }

        try await cargar(origen, en: web, espera: espera)
        try Task.checkCancellation()
        let titulo = (web.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        try await imprimir(web, ventana: ventana, opciones: opciones, en: temporal)
        try Task.checkCancellation()

        guard let documento = PDFDocument(url: temporal), documento.pageCount > 0 else { throw ErrorHTML.sinPaginas }
        let paginas = documento.pageCount
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorHTML.noSeEscribe(destino.lastPathComponent)
        }
        return ResultadoHTML(paginas: paginas, titulo: titulo)
    }

    // MARK: Carga

    private static func cargar(_ origen: URL, en web: WKWebView, espera: Duration) async throws {
        let delegado = DelegadoCarga()
        web.navigationDelegate = delegado
        defer { web.navigationDelegate = nil }
        let limite = Task { @MainActor in
            try? await Task.sleep(for: espera)
            if !Task.isCancelled { delegado.terminar(.failure(ErrorHTML.tiempoAgotado)) }
        }
        defer { limite.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuacion: CheckedContinuation<Void, Error>) in
                delegado.continuacion = continuacion
                if origen.isFileURL {
                    web.loadFileURL(origen, allowingReadAccessTo: origen.deletingLastPathComponent())
                } else {
                    web.load(URLRequest(url: origen))
                }
            }
        } onCancel: {
            Task { @MainActor in delegado.terminar(.failure(CancellationError())) }
        }
        // Lo que llega después del «load»: fuentes web y lo que pinta JavaScript.
        _ = try? await web.callAsyncJavaScript("await document.fonts.ready; return true;", contentWorld: .page)
        try await Task.sleep(for: .milliseconds(600))
    }

    // MARK: Impresión

    private static func imprimir(_ web: WKWebView, ventana: NSWindow, opciones: OpcionesHTML, en url: URL) async throws {
        let info = NSPrintInfo(dictionary: [.jobSavingURL: url])
        info.jobDisposition = .save
        let papel = opciones.papel.tamano
        info.paperSize = opciones.horizontal ? CGSize(width: papel.height, height: papel.width) : papel
        info.orientation = opciones.horizontal ? .landscape : .portrait
        let margen = CGFloat(opciones.margen.rawValue)
        info.topMargin = margen
        info.bottomMargin = margen
        info.leftMargin = margen
        info.rightMargin = margen
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false

        let operacion = web.printOperation(with: info)
        operacion.showsPrintPanel = false
        operacion.showsProgressPanel = false
        operacion.view?.frame = web.bounds
        // `run()` se queda colgado con WKWebView: hay que lanzarla como modal.
        let fin = FinImpresion()
        let exito = await withCheckedContinuation { (continuacion: CheckedContinuation<Bool, Never>) in
            fin.continuacion = continuacion
            operacion.runModal(for: ventana, delegate: fin,
                               didRun: #selector(FinImpresion.hecho(_:exito:contexto:)), contextInfo: nil)
        }
        guard exito else { throw ErrorHTML.noSeEscribe(url.lastPathComponent) }
    }
}

/// Recibe el final de la carga. Comprueba también el código de respuesta:
/// una página de error 404 también «termina de cargar».
private final class DelegadoCarga: NSObject, WKNavigationDelegate {
    var continuacion: CheckedContinuation<Void, Error>?

    func terminar(_ resultado: Result<Void, Error>) {
        guard let continuacion else { return }
        self.continuacion = nil
        continuacion.resume(with: resultado)
    }

    func webView(_ webView: WKWebView, decidePolicyFor respuesta: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if respuesta.isForMainFrame, let http = respuesta.response as? HTTPURLResponse, http.statusCode >= 400 {
            terminar(.failure(ErrorHTML.respuesta(http.statusCode)))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navegacion: WKNavigation!) {
        terminar(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navegacion: WKNavigation!, withError error: Error) {
        terminar(.failure(ErrorHTML.noCarga(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navegacion: WKNavigation!, withError error: Error) {
        terminar(.failure(ErrorHTML.noCarga(error.localizedDescription)))
    }
}

private final class FinImpresion: NSObject {
    var continuacion: CheckedContinuation<Bool, Never>?

    @objc func hecho(_ operacion: NSPrintOperation, exito: Bool, contexto: UnsafeMutableRawPointer?) {
        continuacion?.resume(returning: exito)
        continuacion = nil
    }
}
