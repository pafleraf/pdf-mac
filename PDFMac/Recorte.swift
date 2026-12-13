import CoreGraphics
import Foundation
import PDFKit

/// Errores de Recortar, con el texto que ve el usuario.
enum ErrorRecorte: LocalizedError, Equatable {
    case nadaQueRecortar
    case sinEspacio(pagina: Int)
    case todasEnBlanco
    case noCoincide(pagina: Int)

    var errorDescription: String? {
        switch self {
        case .nadaQueRecortar: "Los cuatro márgenes están a cero: no hay nada que recortar."
        case let .sinEspacio(pagina): "En la página \(pagina) el recorte no deja nada: los márgenes son más grandes que la página."
        case .todasEnBlanco: "Las páginas elegidas están en blanco: no hay contenido al que ajustarse."
        case let .noCoincide(pagina): "Al comprobar el archivo guardado, la página \(pagina) no tiene el recorte pedido. No se ha guardado."
        }
    }
}

/// Lo que se quita de cada borde, en puntos, tal como se ve la página
/// (con su giro aplicado).
struct Margenes: Sendable, Equatable {
    var arriba: CGFloat = 0
    var abajo: CGFloat = 0
    var izquierda: CGFloat = 0
    var derecha: CGFloat = 0

    static let cero = Margenes()
    static let puntosPorMilimetro: CGFloat = 72 / 25.4

    var esCero: Bool { arriba <= 0 && abajo <= 0 && izquierda <= 0 && derecha <= 0 }

    /// Los márgenes que dejan solo `zona`, en una página que se ve de `tamano`.
    /// `zona` va con el origen arriba a la izquierda, como en pantalla.
    init(dejando zona: CGRect, en tamano: CGSize) {
        let z = zona.standardized.intersection(CGRect(origin: .zero, size: tamano))
        arriba = max(0, z.minY)
        abajo = max(0, tamano.height - z.maxY)
        izquierda = max(0, z.minX)
        derecha = max(0, tamano.width - z.maxX)
    }

    init(arriba: CGFloat = 0, abajo: CGFloat = 0, izquierda: CGFloat = 0, derecha: CGFloat = 0) {
        self.arriba = arriba
        self.abajo = abajo
        self.izquierda = izquierda
        self.derecha = derecha
    }

    /// La zona que queda en una página que se ve de `tamano`, con el origen arriba a la izquierda.
    func zona(en tamano: CGSize) -> CGRect {
        CGRect(x: izquierda, y: arriba,
               width: tamano.width - izquierda - derecha, height: tamano.height - arriba - abajo)
    }
}

struct ResultadoRecorte: Sendable, Equatable {
    var recortadas: Int
    /// Páginas en blanco que el recorte automático deja como estaban.
    var enBlanco: Int
}

/// Recorta cambiando la caja de recorte de cada página. No se redibuja nada:
/// el texto sigue siendo texto y lo de fuera se oculta, pero sigue en el archivo.
enum Recorte {
    enum Modo: Sendable, Equatable {
        /// Los mismos márgenes en todas las páginas elegidas.
        case margenes(Margenes)
        /// Cada página se ajusta a lo que tiene dibujado, con `borde` puntos alrededor.
        case automatico(borde: CGFloat)
    }

    /// Lo más pequeña que puede quedar una página: 1 cm.
    static let minimo: CGFloat = 28.35
    /// Resolución a la que se busca el contenido.
    static let pppDeteccion = 72

    /// Tamaño de la página tal como se ve, con el giro aplicado.
    static func tamanoVisible(_ pagina: PDFPage) -> CGSize {
        let caja = pagina.bounds(for: .cropBox)
        return pagina.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
    }

    /// Pasa márgenes de la página como se ve a la caja guardada, que no lleva
    /// el giro. PDF gira en el sentido de las agujas del reloj.
    static func cajaNueva(_ caja: CGRect, rotacion: Int, margenes m: Margenes) -> CGRect {
        let (izquierda, derecha, abajo, arriba): (CGFloat, CGFloat, CGFloat, CGFloat)
        switch ((rotacion % 360) + 360) % 360 {
        case 90: (izquierda, derecha, abajo, arriba) = (m.arriba, m.abajo, m.izquierda, m.derecha)
        case 180: (izquierda, derecha, abajo, arriba) = (m.derecha, m.izquierda, m.arriba, m.abajo)
        case 270: (izquierda, derecha, abajo, arriba) = (m.abajo, m.arriba, m.derecha, m.izquierda)
        default: (izquierda, derecha, abajo, arriba) = (m.izquierda, m.derecha, m.abajo, m.arriba)
        }
        return CGRect(x: caja.minX + izquierda, y: caja.minY + abajo,
                      width: caja.width - izquierda - derecha, height: caja.height - abajo - arriba)
    }

    /// Dónde hay algo dibujado, en puntos de la página como se ve y con el
    /// origen arriba a la izquierda; `nil` si está en blanco.
    static func contenido(_ pagina: PDFPage, numero: Int) throws -> CGRect? {
        let imagen = try Conversiones.renderizar(pagina, numero: numero, ppp: pppDeteccion)
        let ancho = imagen.width, alto = imagen.height
        guard let espacio = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                  space: espacio, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let datos = ctx.data
        else { return nil }
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: ancho, height: alto))
        let pixeles = datos.bindMemory(to: UInt8.self, capacity: ancho * alto * 4)
        // En la memoria del contexto la primera fila es la de arriba.
        var minX = ancho, minY = alto, maxX = -1, maxY = -1
        for y in 0..<alto {
            let fila = y * ancho * 4
            for x in 0..<ancho {
                let i = fila + x * 4
                if pixeles[i] < 245 || pixeles[i + 1] < 245 || pixeles[i + 2] < 245 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= 0 else { return nil }
        let escala = 72 / CGFloat(pppDeteccion)
        let tamano = tamanoVisible(pagina)
        let zona = CGRect(x: CGFloat(minX) * escala, y: CGFloat(minY) * escala,
                          width: CGFloat(maxX - minX + 1) * escala, height: CGFloat(maxY - minY + 1) * escala)
        return zona.intersection(CGRect(origin: .zero, size: tamano))
    }

    /// Los márgenes que pondría el recorte automático en esta página, o `nil` si está en blanco.
    static func margenesAutomaticos(_ pagina: PDFPage, numero: Int, borde: CGFloat) throws -> Margenes? {
        guard let zona = try contenido(pagina, numero: numero) else { return nil }
        var ampliada = zona.insetBy(dx: -borde, dy: -borde)
        // Si queda por debajo del mínimo, se agranda alrededor del centro.
        if ampliada.width < minimo { ampliada = ampliada.insetBy(dx: (ampliada.width - minimo) / 2, dy: 0) }
        if ampliada.height < minimo { ampliada = ampliada.insetBy(dx: 0, dy: (ampliada.height - minimo) / 2) }
        return Margenes(dejando: ampliada, en: tamanoVisible(pagina))
    }

    /// `paginas` empieza en 0; `nil` son todas.
    @discardableResult
    static func recortar(_ origen: URL, modo: Modo, paginas elegidas: [Int]? = nil, en destino: URL) throws -> ResultadoRecorte {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        if case let .margenes(m) = modo, m.esCero { throw ErrorRecorte.nadaQueRecortar }
        let documento = try OperacionesPDF.abrir(origen)
        let total = documento.pageCount
        let indices = elegidas ?? Array(0..<total)
        for i in indices where !(0..<total).contains(i) {
            throw ErrorPDF.paginaFueraDeRango(i + 1, total: total)
        }

        var cajas: [Int: CGRect] = [:]
        var enBlanco = 0
        for i in Set(indices).sorted() {
            try Task.checkCancellation()
            guard let pagina = documento.page(at: i) else { continue }
            let margenes: Margenes
            switch modo {
            case let .margenes(m):
                margenes = m
            case let .automatico(borde):
                guard let m = try margenesAutomaticos(pagina, numero: i + 1, borde: borde) else {
                    enBlanco += 1
                    continue
                }
                margenes = m
            }
            let caja = pagina.bounds(for: .cropBox)
            let nueva = cajaNueva(caja, rotacion: pagina.rotation, margenes: margenes)
            guard nueva.width >= minimo - 0.5, nueva.height >= minimo - 0.5 else {
                throw ErrorRecorte.sinEspacio(pagina: i + 1)
            }
            cajas[i] = nueva
        }
        guard !cajas.isEmpty else {
            if case .automatico = modo { throw ErrorRecorte.todasEnBlanco }
            throw ErrorPDF.sinPaginas
        }
        for (i, caja) in cajas {
            documento.page(at: i)?.setBounds(caja, for: .cropBox)
        }
        try OperacionesPDF.guardar(documento, en: destino)

        // Se comprueba en el archivo guardado que cada página quedó como se pidió.
        guard let guardado = PDFDocument(url: destino) else { throw ErrorPDF.noSeAbre(destino.lastPathComponent) }
        for (i, caja) in cajas {
            let leida = guardado.page(at: i)?.bounds(for: .cropBox) ?? .null
            if abs(leida.minX - caja.minX) > 0.5 || abs(leida.minY - caja.minY) > 0.5
                || abs(leida.width - caja.width) > 0.5 || abs(leida.height - caja.height) > 0.5 {
                try? FileManager.default.removeItem(at: destino)
                throw ErrorRecorte.noCoincide(pagina: i + 1)
            }
        }
        return ResultadoRecorte(recortadas: cajas.count, enBlanco: enBlanco)
    }
}
