import CoreGraphics
import Foundation
import PDFKit

/// Errores de la firma, con el texto que ve el usuario.
enum ErrorFirma: LocalizedError, Equatable {
    case sinFirma
    case paginaFueraDeRango(Int, total: Int)
    case noSeGuarda

    var errorDescription: String? {
        switch self {
        case .sinFirma: "Dibuja antes tu firma."
        case let .paginaFueraDeRango(pagina, total): "La página \(pagina) no existe: el documento tiene \(total)."
        case .noSeGuarda: "No se ha podido guardar la firma en este Mac."
        }
    }
}

// MARK: - Firma dibujada

/// Firma hecha a mano con el trackpad o el ratón.
///
/// Los trazos se guardan ya ajustados a su propia caja: x va de 0 a 1 y la y,
/// hacia abajo como en pantalla, de 0 a `proporcion`. El grosor va en la
/// misma unidad, así que crece y mengua con la firma.
struct Firma: Codable, Equatable, Sendable {
    let trazos: [[CGPoint]]
    let grosor: CGFloat
    /// Alto entre ancho.
    let proporcion: CGFloat

    /// Grosor del trazo en el lienzo, en puntos.
    static let grosorLienzo: CGFloat = 3

    /// A partir de los trazos tal como se dibujaron (puntos, y hacia abajo).
    /// Devuelve nil si no hay nada o es poco más que un punto.
    init?(dibujo: [[CGPoint]], grosor: CGFloat = Firma.grosorLienzo) {
        let trazos = dibujo.filter { !$0.isEmpty }
        let puntos = trazos.flatMap { $0 }
        guard grosor > 0, let primero = puntos.first else { return nil }
        var caja = CGRect(origin: primero, size: .zero)
        for punto in puntos { caja = caja.union(CGRect(origin: punto, size: .zero)) }
        guard max(caja.width, caja.height) >= 8 else { return nil }
        // Medio grosor de margen para que el trazo no quede cortado por la caja.
        caja = caja.insetBy(dx: -grosor / 2, dy: -grosor / 2)
        let escala = 1 / caja.width
        self.trazos = trazos.map { trazo in
            trazo.map { CGPoint(x: ($0.x - caja.minX) * escala, y: ($0.y - caja.minY) * escala) }
        }
        self.grosor = grosor * escala
        proporcion = caja.height / caja.width
    }

    /// Contorno relleno de la firma dentro de `marco` (y hacia abajo). Se usa
    /// igual en la vista previa y en el PDF, para que coincidan.
    func camino(en marco: CGRect) -> CGPath {
        let escala = marco.width
        func punto(_ p: CGPoint) -> CGPoint {
            CGPoint(x: marco.minX + p.x * escala, y: marco.minY + p.y * escala)
        }
        let ancho = grosor * escala
        let lineas = CGMutablePath()
        let resultado = CGMutablePath()
        for trazo in trazos {
            let puntos = trazo.map(punto)
            guard let inicio = puntos.first else { continue }
            if puntos.count == 1 || puntos.allSatisfy({ $0 == inicio }) {
                // Un toque suelto (el punto de una i): un círculo.
                resultado.addEllipse(in: CGRect(x: inicio.x - ancho / 2, y: inicio.y - ancho / 2, width: ancho, height: ancho))
                continue
            }
            // Curvas por los puntos medios: suaviza los picos del ratón.
            lineas.move(to: inicio)
            for i in 1..<puntos.count {
                let medio = CGPoint(x: (puntos[i - 1].x + puntos[i].x) / 2, y: (puntos[i - 1].y + puntos[i].y) / 2)
                if i == 1 { lineas.addLine(to: medio) } else { lineas.addQuadCurve(to: medio, control: puntos[i - 1]) }
            }
            lineas.addLine(to: puntos[puntos.count - 1])
        }
        resultado.addPath(lineas.copy(strokingWithWidth: ancho, lineCap: .round, lineJoin: .round, miterLimit: 10))
        return resultado
    }
}

// MARK: - Opciones y colocación

struct OpcionesFirma: Equatable, Sendable {
    enum Color: String, CaseIterable, Identifiable, Sendable {
        case negro, azul
        var id: Self { self }
        var nombre: String { rawValue.capitalized }
        var cg: CGColor {
            switch self {
            case .negro: CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)
            case .azul: CGColor(srgbRed: 0.05, green: 0.2, blue: 0.6, alpha: 1)
            }
        }
    }

    static let anchos: ClosedRange<CGFloat> = 0.1...0.8

    /// Página, desde 0.
    var pagina = 0
    /// Centro de la firma en la página tal como se ve, de 0 a 1, y hacia abajo.
    var centro = CGPoint(x: 0.7, y: 0.85)
    /// Ancho de la firma como parte del ancho de la página.
    var ancho: CGFloat = 0.3
    var color = Color.negro
}

enum Firmar {
    /// Rectángulo de la firma en la página tal como se ve (puntos, y hacia
    /// abajo). Siempre dentro de la página, por pequeño que sea el lado.
    static func marco(_ firma: Firma, opciones: OpcionesFirma, en visible: CGSize) -> CGRect {
        marco(proporcion: firma.proporcion, opciones: opciones, en: visible)
    }

    static func marco(proporcion: CGFloat, opciones: OpcionesFirma, en visible: CGSize) -> CGRect {
        var ancho = visible.width * min(max(opciones.ancho, anchos.lowerBound), anchos.upperBound)
        // Una firma muy alta no puede pasar del 90 % del alto.
        ancho = min(ancho, visible.height * 0.9 / proporcion)
        let alto = ancho * proporcion
        let x = min(max(opciones.centro.x * visible.width - ancho / 2, 0), visible.width - ancho)
        let y = min(max(opciones.centro.y * visible.height - alto / 2, 0), visible.height - alto)
        return CGRect(x: x, y: y, width: ancho, height: alto)
    }

    private static var anchos: ClosedRange<CGFloat> { OpcionesFirma.anchos }

    static func firmar(_ origen: URL, firma: Firma, opciones: OpcionesFirma, en destino: URL) throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try DocumentoConCapas(origen)
        let marcadas = try preparar(documento, firma: firma, opciones: opciones)
        try Sellos.guardarYComprobar(documento, origen: origen, en: destino, marcadas: marcadas)
    }

    static func preparar(_ documento: DocumentoConCapas, firma: Firma, opciones: OpcionesFirma) throws -> [Int] {
        let total = documento.numeroDePaginas
        guard (0..<total).contains(opciones.pagina), let pagina = documento.pagina(opciones.pagina) else {
            throw ErrorFirma.paginaFueraDeRango(opciones.pagina + 1, total: total)
        }
        let visible = pagina.tamanoVisible
        let camino = firma.camino(en: marco(firma, opciones: opciones, en: visible))
        let color = opciones.color.cg
        pagina.anadir { contexto in
            // La capa tiene la y hacia arriba; el camino, hacia abajo.
            contexto.translateBy(x: 0, y: visible.height)
            contexto.scaleBy(x: 1, y: -1)
            contexto.setFillColor(color)
            contexto.addPath(camino)
            contexto.fillPath()
        }
        return [opciones.pagina]
    }
}

// MARK: - Guardado en este Mac

/// La firma guardada, en la carpeta de datos de la app. Solo hay una: dibujar
/// otra la sustituye. El archivo solo lo puede leer este usuario.
struct AlmacenFirma: Sendable {
    let carpeta: URL

    static let predeterminado: AlmacenFirma = {
        let soporte = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let id = Bundle.main.bundleIdentifier ?? "local.pdfmac.app"
        return AlmacenFirma(carpeta: soporte.appendingPathComponent(id).appendingPathComponent("Firma"))
    }()

    var archivo: URL { carpeta.appendingPathComponent("firma.json") }

    func cargar() -> Firma? {
        guard let datos = try? Data(contentsOf: archivo) else { return nil }
        return try? JSONDecoder().decode(Firma.self, from: datos)
    }

    func guardar(_ firma: Firma) throws {
        do {
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let datos = try JSONEncoder().encode(firma)
            try datos.write(to: archivo, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archivo.path)
        } catch {
            throw ErrorFirma.noSeGuarda
        }
    }

    func borrar() throws {
        guard FileManager.default.fileExists(atPath: archivo.path) else { return }
        try FileManager.default.removeItem(at: archivo)
    }
}
