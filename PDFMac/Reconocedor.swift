import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Vision

/// Errores del OCR, con el texto que ve el usuario.
enum ErrorOCR: LocalizedError, Equatable {
    case yaTieneTexto
    case visionFallo(String)
    case capaPerdida

    var errorDescription: String? {
        switch self {
        case .yaTieneTexto: "Todas las páginas tienen ya texto seleccionable: no hay nada que reconocer."
        case let .visionFallo(detalle): "No se pudo reconocer el texto: \(detalle)"
        case .capaPerdida: "El texto reconocido no se ha guardado bien. No se ha creado la copia."
        }
    }
}

/// Una línea reconocida, en el espacio de pantalla de la caja de recorte
/// (puntos, origen abajo a la izquierda, ya con el giro de la página aplicado).
struct LineaOCR: Sendable, Equatable {
    var texto: String
    /// Esquina inferior izquierda de la línea.
    var origen: CGPoint
    /// Inclinación en radianes (los escaneos suelen venir algo torcidos).
    var angulo: CGFloat
    var ancho: CGFloat
    var alto: CGFloat
}

struct ResultadoOCR: Sendable, Equatable {
    var reconocidas: Int
    /// Páginas que ya tenían texto y se dejaron como estaban.
    var conTexto: Int
    var lineas: Int
}

/// Hace buscable y copiable el texto de un escaneo: reconoce cada página con
/// Vision y le añade el texto como capa invisible encima de la imagen, sin
/// tocar el contenido original. Así se conservan las imágenes tal cual
/// (incluidos los JPEG), los marcadores, el título y las anotaciones.
///
/// La capa se añade con `DocumentoConCapas`.
enum Reconocedor {
    static let idiomas = ["es-ES", "en-US"]
    static let pppReconocimiento = 300

    @discardableResult
    static func reconocer(
        _ origen: URL, en destino: URL,
        progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> ResultadoOCR {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let conCapa = try DocumentoConCapas(origen)
        let total = conCapa.numeroDePaginas
        var pendientes: [Int] = []
        for indice in 0..<total {
            let texto = conCapa.pagina(indice)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if texto.isEmpty { pendientes.append(indice) }
        }
        guard !pendientes.isEmpty else { throw ErrorOCR.yaTieneTexto }

        var lineas = 0
        var conLineas: [Int] = []
        for (hechas, indice) in pendientes.enumerated() {
            try Task.checkCancellation()
            guard let pagina = conCapa.pagina(indice) else { continue }
            let imagen = try imagenParaReconocer(pagina, numero: indice + 1)
            let tamano = Conversiones.pixeles(de: pagina, ppp: 72)
            let reconocidas = try await reconocer(imagen, pantalla: CGSize(width: tamano.ancho, height: tamano.alto))
            if !reconocidas.isEmpty {
                pagina.anadir { contexto in
                    contexto.setTextDrawingMode(.invisible)
                    for linea in reconocidas { dibujar(linea, en: contexto) }
                }
            }
            lineas += reconocidas.count
            if !reconocidas.isEmpty { conLineas.append(indice) }
            progreso(hechas + 1, pendientes.count)
        }
        try Task.checkCancellation()
        try conCapa.guardar(en: destino)
        // La capa depende de cómo guarda PDFKit: se comprueba que esté.
        let guardado = PDFDocument(url: destino)
        let falta = conLineas.contains { indice in
            (guardado?.page(at: indice)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if falta {
            try? FileManager.default.removeItem(at: destino)
            throw ErrorOCR.capaPerdida
        }
        return ResultadoOCR(reconocidas: pendientes.count, conTexto: total - pendientes.count, lineas: lineas)
    }

    /// Imagen de la página tal como se ve, a 300 ppp o menos si no cabe.
    private static func imagenParaReconocer(_ pagina: PDFPage, numero: Int) throws -> CGImage {
        let base = Conversiones.pixeles(de: pagina, ppp: 72)
        let puntos = Double(max(1, base.ancho * base.alto))
        let maximo = Int((Double(Conversiones.maximoPixeles) / puntos).squareRoot() * 72)
        return try Conversiones.renderizar(pagina, numero: numero, ppp: max(36, min(pppReconocimiento, maximo)))
    }

    /// Reconoce una imagen y devuelve las líneas en puntos de pantalla.
    /// Cancelar la tarea cancela la petición a Vision (que la primera vez puede
    /// tardar casi un minuto mientras el sistema prepara el modelo).
    static func reconocer(_ imagen: CGImage, pantalla: CGSize) async throws -> [LineaOCR] {
        let peticion = PeticionCompartida()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try peticion.ejecutar(imagen, pantalla: pantalla)
            }.value
        } onCancel: {
            peticion.cancelar()
        }
    }

    /// Pasa una observación de Vision (coordenadas normalizadas) a una línea en puntos.
    static func linea(texto: String, abajoIzquierda bl: CGPoint, abajoDerecha br: CGPoint, arribaIzquierda tl: CGPoint,
                      pantalla: CGSize) -> LineaOCR {
        func puntos(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * pantalla.width, y: p.y * pantalla.height) }
        let a = puntos(bl), b = puntos(br), c = puntos(tl)
        return LineaOCR(texto: texto, origen: a, angulo: atan2(b.y - a.y, b.x - a.x),
                        ancho: hypot(b.x - a.x, b.y - a.y), alto: hypot(c.x - a.x, c.y - a.y))
    }
}

/// Petición de Vision que se puede cancelar desde otro hilo.
private final class PeticionCompartida: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var peticion: VNRecognizeTextRequest?
    private var cancelada = false

    func cancelar() {
        cerrojo.lock()
        cancelada = true
        let actual = peticion
        cerrojo.unlock()
        actual?.cancel()
    }

    func ejecutar(_ imagen: CGImage, pantalla: CGSize) throws -> [LineaOCR] {
        let nueva = VNRecognizeTextRequest()
        nueva.recognitionLevel = .accurate
        nueva.recognitionLanguages = Reconocedor.idiomas
        nueva.usesLanguageCorrection = true
        cerrojo.lock()
        if cancelada { cerrojo.unlock(); throw CancellationError() }
        peticion = nueva
        cerrojo.unlock()
        do {
            try VNImageRequestHandler(cgImage: imagen).perform([nueva])
        } catch {
            if cancelada { throw CancellationError() }
            throw ErrorOCR.visionFallo(error.localizedDescription)
        }
        if cancelada { throw CancellationError() }
        return (nueva.results ?? []).compactMap { observacion in
            guard let candidato = observacion.topCandidates(1).first,
                  !candidato.string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return Reconocedor.linea(texto: candidato.string, abajoIzquierda: observacion.bottomLeft,
                                     abajoDerecha: observacion.bottomRight, arribaIzquierda: observacion.topLeft,
                                     pantalla: pantalla)
        }
    }
}

// MARK: - Dibujo de la capa

extension Reconocedor {
    /// Dibuja una línea en el espacio de pantalla, ajustada a su ancho e inclinación.
    static func dibujar(_ linea: LineaOCR, en context: CGContext) {
        guard linea.alto > 0, linea.ancho > 0 else { return }
        let fuente = CTFontCreateWithName("Helvetica" as CFString, linea.alto * 0.8, nil)
        let texto = NSAttributedString(string: linea.texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ])
        let ctLinea = CTLineCreateWithAttributedString(texto)
        let anchoTexto = CTLineGetTypographicBounds(ctLinea, nil, nil, nil)
        guard anchoTexto > 0 else { return }
        context.saveGState()
        context.translateBy(x: linea.origen.x, y: linea.origen.y)
        context.rotate(by: linea.angulo)
        // El texto ocupa justo el ancho de la línea, para que al seleccionar coincida.
        context.scaleBy(x: linea.ancho / anchoTexto, y: 1)
        context.textPosition = CGPoint(x: 0, y: CTFontGetDescent(fuente))
        CTLineDraw(ctLinea, context)
        context.restoreGState()
    }
}
