import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Vision

/// Errores de PDF a Markdown, con el texto que ve el usuario.
enum ErrorMarkdown: LocalizedError, Equatable {
    case sinTexto(String)
    case visionFallo(String)
    case noSeEscribe(String)

    var errorDescription: String? {
        switch self {
        case let .sinTexto(nombre): "No se ha encontrado texto en «\(nombre)»."
        case let .visionFallo(detalle): "No se pudo analizar la página: \(detalle)"
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        }
    }
}

struct ResultadoMarkdown: Sendable, Equatable {
    var markdown: String
    var paginas: Int
    /// Páginas sin texto seleccionable, cuyo texto ha salido del reconocimiento.
    var reconocidas: Int
    /// Encabezados y pies de página repetidos que se han quitado.
    var quitados: Int
}

/// Un bloque de una página, en orden de lectura, antes de escribirlo en Markdown.
/// Las posiciones van normalizadas (0…1) en la página tal como se ve, con el
/// origen abajo a la izquierda, como las da Vision.
struct BloqueMD: Sendable, Equatable {
    enum Tipo: Sendable, Equatable {
        case parrafo
        case encabezado(Int)
        case lista(numerada: Bool, elementos: [String])
        case tabla([[String]])
    }

    var tipo: Tipo
    /// Texto ya en Markdown en línea (enlaces, negrita), para párrafos.
    var texto: String = ""
    /// El mismo texto sin marcas, para decidir encabezados y repeticiones.
    var plano: String = ""
    var marco: CGRect = .zero
    /// Tamaño de letra en puntos (o altura de línea en un escaneo); 0 si no se sabe.
    var tamano: CGFloat = 0
    /// Todo el texto en negrita.
    var negrita = false
    var lineas = 1
    /// Vision lo ha marcado como título del documento.
    var esTitulo = false
    /// El texto sale del reconocimiento (página escaneada): el tamaño es una
    /// estimación por la altura de las líneas.
    var reconocido = false
    /// En las tablas, las celdas sin formato de Markdown y con su sitio.
    var tabla: TablaMD?
    /// Las letras del párrafo con su estilo y sus saltos de línea, para «PDF a Word».
    var letras: [CaracterMD] = []
    /// Lo mismo en las listas, uno por elemento.
    var elementos: [ElementoMD] = []
}

/// Un elemento de una lista: su viñeta o número tal como se ve, y su texto.
struct ElementoMD: Sendable, Equatable {
    var marca: String
    var letras: [CaracterMD]
}

struct CeldaMD: Hashable, Sendable {
    var fila: Int
    var columna: Int
}

/// Una tabla de una página, con el texto de sus celdas tal cual.
struct TablaMD: Sendable, Equatable {
    var celdas: [[String]]
    /// Límites entre columnas (x) y entre filas (y), normalizados como `BloqueMD.marco`.
    var cortesX: [CGFloat] = []
    var cortesY: [CGFloat] = []
    /// Celdas de un escaneo con algo escrito que no se ha podido leer, o que se
    /// ha leído en un segundo intento.
    var dudosas: Set<CeldaMD> = []
    /// Casillas vacías porque las cubre una celda combinada, y cuál es esa celda.
    var cubiertas: [CeldaMD: CeldaMD] = [:]
    var combinadas: Set<CeldaMD> { Set(cubiertas.keys) }
    /// Las letras de cada celda con su estilo, si salen del texto del PDF.
    var letras: [[[CaracterMD]]] = []
}

/// Convierte un PDF en Markdown. Vision (`RecognizeDocumentsRequest`) da la
/// estructura de cada página: párrafos en orden de lectura, listas y tablas
/// con sus celdas. Si la página tiene texto seleccionable, el texto de cada
/// bloque se toma del propio PDF, que es exacto y trae el tamaño de letra, la
/// negrita y los enlaces; si es un escaneo, se usa el que reconoce Vision.
enum ConversorMarkdown {
    static let pppAnalisis = 200

    static func convertir(
        _ origen: URL, quitarRepetidos: Bool = true,
        progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> ResultadoMarkdown {
        var (paginas, reconocidas, _) = try await leerPaginas(origen, progreso: progreso)
        var quitados = 0
        if quitarRepetidos { quitados = Escritor.quitarRepetidos(&paginas) }
        let markdown = Escritor.markdown(paginas)
        guard !markdown.isEmpty else { throw ErrorMarkdown.sinTexto(origen.lastPathComponent) }
        return ResultadoMarkdown(markdown: markdown, paginas: paginas.count, reconocidas: reconocidas, quitados: quitados)
    }

    /// Los bloques de cada página, en orden de lectura, y cuántas eran escaneos.
    /// Con `enderezar`, las páginas con el texto tumbado se analizan derechas:
    /// los marcos van en la página girada los grados que dice `giros`.
    /// Con `solo`, las demás páginas salen vacías y sin analizar.
    static func leerPaginas(
        _ origen: URL, enderezar: Bool = true, solo: Set<Int>? = nil, progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> (paginas: [[BloqueMD]], reconocidas: Int, giros: [Int]) {
        let documento = try OperacionesPDF.abrir(origen)
        let total = documento.pageCount
        var paginas: [[BloqueMD]] = []
        var reconocidas = 0
        var giros = [Int](repeating: 0, count: total)
        for indice in 0..<total {
            try Task.checkCancellation()
            guard solo?.contains(indice) ?? true, let pagina = documento.page(at: indice) else { paginas.append([]); continue }
            var capa = CapaTexto(pagina)
            if capa == nil { reconocidas += 1 }
            if enderezar, let leida = capa, case let giro = Postura.giro(leida), giro != 0 {
                giros[indice] = giro
                pagina.rotation += giro
                capa = CapaTexto(pagina)
            }
            var imagen = try imagenParaAnalizar(pagina, numero: indice + 1, ppp: pppAnalisis)
            var observaciones = try await analizar(imagen)
            if enderezar, capa == nil, case let giro = Postura.giro(observaciones, imagen: imagen), giro != 0 {
                giros[indice] = giro
                pagina.rotation += giro
                imagen = try imagenParaAnalizar(pagina, numero: indice + 1, ppp: pppAnalisis)
                observaciones = try await analizar(imagen)
            }
            // En un escaneo con tablas, Vision a veces pierde los textos cortos de
            // las celdas («T1»): una pasada de reconocimiento de texto normal da
            // cada palabra con su posición para rellenar la rejilla.
            var palabras: CapaTexto?
            if capa == nil, observaciones.contains(where: { !$0.document.tables.isEmpty }) {
                palabras = try await palabrasReconocidas(imagen)
            }
            var bloques = Montador.bloques(observaciones, capa: capa, palabras: palabras,
                                           alturaPagina: capa?.tamano.height ?? altoEnPuntos(pagina))
            if capa == nil { try await Rescate.completar(&bloques, imagen: imagen) }
            paginas.append(bloques)
            progreso(indice + 1, total)
        }
        return (paginas, reconocidas, giros)
    }

    /// Guarda el Markdown junto al original (`informe.md`, o `informe (2).md` si ya existe).
    static func guardar(_ markdown: String, junto origen: URL) throws -> URL {
        let destino = Conversiones.libre(en: origen.deletingLastPathComponent(), base: origen.nombreSinExtension, extension: "md")
        do {
            try markdown.write(to: destino, atomically: true, encoding: .utf8)
        } catch {
            throw ErrorMarkdown.noSeEscribe(destino.lastPathComponent)
        }
        return destino
    }

    private static func altoEnPuntos(_ pagina: PDFPage) -> CGFloat {
        CGFloat(Conversiones.pixeles(de: pagina, ppp: 72).alto)
    }

    private static func imagenParaAnalizar(_ pagina: PDFPage, numero: Int, ppp: Int) throws -> CGImage {
        let base = Conversiones.pixeles(de: pagina, ppp: 72)
        let puntos = Double(max(1, base.ancho * base.alto))
        let maximo = Int((Double(Conversiones.maximoPixeles) / puntos).squareRoot() * 72)
        return try Conversiones.renderizar(pagina, numero: numero, ppp: max(36, min(ppp, maximo)))
    }

    /// Cada palabra reconocida, con las letras en el centro de la palabra.
    private static func palabrasReconocidas(_ imagen: CGImage) async throws -> CapaTexto? {
        var peticion = RecognizeTextRequest()
        peticion.recognitionLevel = .accurate
        peticion.recognitionLanguages = Reconocedor.idiomas.map { Locale.Language(identifier: $0) }
        // Sin corrección: en las tablas abundan códigos y cifras que no son palabras.
        peticion.usesLanguageCorrection = false
        let observaciones: [RecognizedTextObservation]
        do {
            observaciones = try await peticion.perform(on: imagen)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
        var caracteres: [CaracterMD] = []
        for observacion in observaciones {
            guard let candidato = observacion.topCandidates(1).first else { continue }
            let texto = candidato.string
            var inicio = texto.startIndex
            while inicio < texto.endIndex {
                guard let comienzo = texto[inicio...].firstIndex(where: { !$0.isWhitespace }) else { break }
                let fin = texto[comienzo...].firstIndex(where: \.isWhitespace) ?? texto.endIndex
                let caja = (candidato.boundingBox(for: comienzo..<fin)?.boundingBox) ?? observacion.boundingBox
                let centro = CGPoint(x: caja.origin.x + caja.width / 2, y: caja.origin.y + caja.height / 2)
                for letra in texto[comienzo..<fin] + " " {
                    caracteres.append(CaracterMD(letra: letra, indice: caracteres.count, centro: centro, tamano: 0,
                                                 negrita: false, cursiva: false, enlace: nil, extremos: caja.origin.x...(caja.origin.x + caja.width)))
                }
                inicio = fin
            }
        }
        return caracteres.isEmpty ? nil : CapaTexto(caracteres: caracteres)
    }

    /// La primera vez en un Mac puede tardar casi un minuto (el sistema prepara el modelo).
    private static func analizar(_ imagen: CGImage) async throws -> [DocumentObservation] {
        var peticion = RecognizeDocumentsRequest()
        peticion.textRecognitionOptions.recognitionLanguages = Reconocedor.idiomas.map { Locale.Language(identifier: $0) }
        peticion.textRecognitionOptions.useLanguageCorrection = true
        peticion.barcodeDetectionOptions.enabled = false
        do {
            return try await peticion.perform(on: imagen)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw ErrorMarkdown.visionFallo(error.localizedDescription)
        }
    }
}

// MARK: - Páginas tumbadas

/// Hacia dónde se lee el texto de una página y cuánto hay que girarla, en el
/// sentido de las agujas del reloj, para que quede derecha.
enum Postura {
    static func giro(_ capa: CapaTexto) -> Int {
        var votos: [Int: Int] = [:]
        // Solo letras latinas y cifras: el árabe y el hebreo van al revés.
        func vale(_ c: CaracterMD) -> Bool { c.extremos != nil && c.letra.unicodeScalars.allSatisfy { $0.value < 0x250 && $0.properties.isAlphabetic || (48...57).contains($0.value) } }
        for (a, b) in zip(capa.caracteres, capa.caracteres.dropFirst()) where vale(a) && vale(b) {
            let dx = (b.centro.x - a.centro.x) * capa.tamano.width, dy = (b.centro.y - a.centro.y) * capa.tamano.height
            guard hypot(dx, dy) < 3 * max(a.tamano, 4) else { continue }
            if let g = giro(dx, dy) { votos[g, default: 0] += 1 }
        }
        return ganador(votos)
    }

    /// En un escaneo, por la inclinación de las líneas que ha leído Vision.
    static func giro(_ observaciones: [DocumentObservation], imagen: CGImage) -> Int {
        var votos: [Int: Int] = [:]
        for linea in observaciones.flatMap(\.document.text.lines) {
            let dx = (linea.topRight.x - linea.topLeft.x) * CGFloat(imagen.width), dy = (linea.topRight.y - linea.topLeft.y) * CGFloat(imagen.height)
            let letras = linea.topCandidates(1).first?.string.count ?? 0
            if letras > 2, let g = giro(dx, dy) { votos[g, default: 0] += letras }
        }
        return ganador(votos)
    }

    /// Con el origen abajo. `nil` si no va claramente en una dirección.
    static func giro(_ dx: CGFloat, _ dy: CGFloat) -> Int? {
        if abs(dx) > 2 * abs(dy) { return dx > 0 ? 0 : 180 }
        if abs(dy) > 2 * abs(dx) { return dy > 0 ? 90 : 270 }
        return nil
    }

    /// Hace falta una mayoría clara: un sello o un margen en vertical no la tumban.
    private static func ganador(_ votos: [Int: Int]) -> Int {
        let total = votos.values.reduce(0, +)
        guard let mas = votos.max(by: { $0.value < $1.value }), mas.value >= 10, mas.value * 4 >= total * 3 else { return 0 }
        return mas.key
    }
}

// MARK: - Texto del PDF

/// Un carácter del texto seleccionable de la página, con su estilo y su posición.
struct CaracterMD: Sendable, Equatable {
    var letra: Character
    var indice: Int
    /// Centro normalizado en la página tal como se ve (origen abajo a la izquierda).
    var centro: CGPoint
    var tamano: CGFloat
    var negrita: Bool
    var cursiva: Bool
    var enlace: URL?
    /// Lo que ocupa a lo ancho: el carácter, o su palabra si viene de Vision.
    var extremos: ClosedRange<CGFloat>?
    /// Con remates, como Times.
    var serif = false
}

/// El texto seleccionable de una página, carácter a carácter, para tomar el de
/// cada bloque que encuentra Vision.
struct CapaTexto: Sendable {
    let caracteres: [CaracterMD]
    /// Tamaño de la página tal como se ve, en puntos.
    let tamano: CGSize

    init(caracteres: [CaracterMD], tamano: CGSize = CGSize(width: 1, height: 1)) {
        self.caracteres = caracteres
        self.tamano = tamano
    }

    /// `nil` si la página no tiene texto (un escaneo).
    init?(_ pagina: PDFPage) {
        guard let texto = pagina.string, !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let cadena = texto as NSString
        let atributos = pagina.attributedString
        let transformacion = pagina.transform(for: .cropBox)
        let vista = pagina.bounds(for: .cropBox).applying(transformacion).standardized
        guard vista.width > 0, vista.height > 0 else { return nil }
        tamano = vista.size

        func normalizado(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - vista.minX) / vista.width, y: (p.y - vista.minY) / vista.height)
        }
        let enlaces: [(CGRect, URL)] = pagina.annotations.compactMap { anotacion in
            guard let url = anotacion.url else { return nil }
            let r = anotacion.bounds.applying(transformacion).standardized
            let a = normalizado(CGPoint(x: r.minX, y: r.minY)), b = normalizado(CGPoint(x: r.maxX, y: r.maxY))
            return (CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).insetBy(dx: -0.002, dy: -0.002), url)
        }

        var buscador = BuscadorFuentes(pagina)
        var lista: [CaracterMD] = []
        lista.reserveCapacity(cadena.length)
        var ultimo = CGPoint(x: -1, y: -1)
        var ultimoTamano: CGFloat = 0
        var i = 0
        while i < cadena.length {
            let rango = cadena.rangeOfComposedCharacterSequence(at: i)
            let letra = Character(cadena.substring(with: rango))
            // `characterBounds(at:)` no cuenta los saltos de línea y se desfasa un
            // carácter por línea; la selección del rango sí casa con el texto.
            let esSalto = letra.isNewline
            let caja = esSalto ? .zero : (pagina.selection(for: rango)?.bounds(for: pagina) ?? .zero)
            var centro = ultimo, extremos: ClosedRange<CGFloat>?
            if caja.width > 0 || caja.height > 0 {
                let r = caja.applying(transformacion).standardized
                centro = normalizado(CGPoint(x: r.midX, y: r.midY))
                extremos = normalizado(CGPoint(x: r.minX, y: r.midY)).x...normalizado(CGPoint(x: r.maxX, y: r.midY)).x
            }
            var tamanoLetra = ultimoTamano, negrita = false, cursiva = false, serif = false
            if let atributos, i < atributos.length, let fuente = atributos.attribute(.font, at: i, effectiveRange: nil) as? NSFont {
                tamanoLetra = fuente.pointSize
                let rasgos = fuente.fontDescriptor.symbolicTraits
                let nombre = fuente.fontName.lowercased()
                negrita = rasgos.contains(.bold) || ["bold", "black", "heavy", "semibold"].contains { nombre.contains($0) }
                cursiva = rasgos.contains(.italic) || nombre.contains("italic") || nombre.contains("oblique")
            }
            if caja.width > 0 || caja.height > 0, let propia = buscador.fuente(en: CGPoint(x: caja.midX, y: caja.midY)) {
                (negrita, cursiva, serif) = (propia.negrita, propia.cursiva, propia.serif)
            }
            let enlace = enlaces.first { $0.0.contains(centro) }?.1
            lista.append(CaracterMD(letra: letra, indice: i, centro: centro, tamano: tamanoLetra,
                                    negrita: negrita, cursiva: cursiva, enlace: enlace, extremos: extremos, serif: serif))
            ultimo = centro
            ultimoTamano = tamanoLetra
            i = NSMaxRange(rango)
        }
        caracteres = lista
    }

    /// Los caracteres cuyo centro cae dentro de `marco`, en el orden del texto.
    /// Donde se salta texto de por medio se pone un salto de línea.
    func dentro(de marco: CGRect, margen: CGFloat = 0.004) -> [CaracterMD] {
        let zona = marco.insetBy(dx: -margen, dy: -margen)
        var salida: [CaracterMD] = []
        var anterior: Int?
        for c in caracteres where zona.contains(c.centro) {
            if let anterior, c.indice != anterior + 1, let previo = salida.last, previo.letra != "\n" {
                salida.append(CaracterMD(letra: "\n", indice: c.indice, centro: c.centro, tamano: c.tamano,
                                         negrita: false, cursiva: false, enlace: nil))
            }
            salida.append(c)
            anterior = c.indice + max(1, c.letra.utf16.count) - 1
        }
        return salida
    }
}

// MARK: - De Vision a bloques

enum Montador {
    static func marco(_ region: NormalizedRegion) -> CGRect {
        let caja = region.boundingBox
        return CGRect(x: caja.origin.x, y: caja.origin.y, width: caja.width, height: caja.height)
    }

    static func bloques(_ observaciones: [DocumentObservation], capa: CapaTexto?, palabras: CapaTexto? = nil,
                        alturaPagina: CGFloat) -> [BloqueMD] {
        var salida: [BloqueMD] = []
        for observacion in observaciones {
            salida += bloques(observacion.document, capa: capa, palabras: palabras, alturaPagina: alturaPagina)
        }
        return salida
    }

    private enum Pendiente {
        case lista(DocumentObservation.Container.List)
        case tabla(DocumentObservation.Container.Table)
        var marco: CGRect {
            switch self {
            case let .lista(l): Montador.marco(l.boundingRegion)
            case let .tabla(t): Montador.marco(t.boundingRegion)
            }
        }
    }

    private static func bloques(_ documento: DocumentObservation.Container, capa: CapaTexto?, palabras: CapaTexto?,
                                alturaPagina: CGFloat) -> [BloqueMD] {
        let pendientes: [Pendiente] = documento.tables.map { .tabla($0) } + documento.lists.map { .lista($0) }
        let titulo = documento.title.map { marco($0.boundingRegion) }
        var salida: [BloqueMD] = []
        for pendiente in pendientes {
            switch pendiente {
            case let .lista(lista): salida.append(bloque(lista, capa: capa))
            case let .tabla(tabla): salida.append(bloque(tabla, capa: capa, palabras: palabras))
            }
        }
        // Los párrafos que caen dentro de una lista o una tabla ya van en ella.
        for parrafo in documento.paragraphs {
            let m = marco(parrafo.boundingRegion)
            let centro = CGPoint(x: m.midX, y: m.midY)
            if pendientes.contains(where: { $0.marco.insetBy(dx: -0.005, dy: -0.005).contains(centro) }) { continue }
            var b = bloque(parrafo, capa: capa, alturaPagina: alturaPagina)
            if let titulo, abs(titulo.midY - m.midY) < 0.005, abs(titulo.midX - m.midX) < 0.02 { b.esTitulo = true }
            if !b.plano.isEmpty { salida.append(b) }
        }
        return Orden.lectura(salida)
    }

    private static func bloque(_ texto: DocumentObservation.Container.Text, capa: CapaTexto?, alturaPagina: CGFloat) -> BloqueMD {
        let m = marco(texto.boundingRegion)
        var b = BloqueMD(tipo: .parrafo, marco: m)
        if let capa, case let caracteres = capa.dentro(de: m), caracteres.contains(where: { !$0.letra.isWhitespace }) {
            let limpios = Texto.unirLineas(caracteres)
            b.texto = Texto.enLinea(limpios)
            b.plano = Texto.plano(limpios)
            let visibles = caracteres.filter { !$0.letra.isWhitespace }
            b.tamano = Texto.mediana(visibles.map(\.tamano))
            b.negrita = visibles.allSatisfy(\.negrita)
            b.lineas = caracteres.filter { $0.letra == "\n" }.count + 1
            b.letras = caracteres
        } else {
            let lineas = texto.lines.map { $0.topCandidates(1).first?.string ?? "" }
            let fuente = lineas.isEmpty ? texto.transcript : lineas.joined(separator: "\n")
            b.letras = Texto.caracteres(fuente)
            let limpios = Texto.unirLineas(b.letras)
            b.texto = Texto.enLinea(limpios)
            b.plano = Texto.plano(limpios)
            b.tamano = Texto.mediana(texto.lines.map { $0.boundingBox.height * alturaPagina })
            b.lineas = max(1, texto.lines.count)
            b.reconocido = true
        }
        return b
    }

    private static func bloque(_ lista: DocumentObservation.Container.List, capa: CapaTexto?) -> BloqueMD {
        let numerada = lista.items.contains { item in
            switch item.markerType {
            case .decimal, .decorativeDecimal, .compositeDecimal, .lowercaseLatin, .uppercaseLatin: true
            default: false
            }
        }
        let leidos = lista.items.map { item -> ElementoMD in
            if let capa, case let caracteres = capa.dentro(de: marco(item.content.boundingRegion)),
               caracteres.contains(where: { !$0.letra.isWhitespace }) {
                let limpios = Texto.sinMarcador(Texto.unirLineas(caracteres), marcador: item.markerString)
                return ElementoMD(marca: item.markerString, letras: limpios)
            } else {
                let limpios = Texto.sinMarcador(Texto.unirLineas(Texto.caracteres(item.itemString)), marcador: item.markerString)
                return ElementoMD(marca: item.markerString, letras: limpios)
            }
        }.filter { !$0.letras.isEmpty }
        let elementos = leidos.map { Texto.enLinea($0.letras, inicioDeBloque: false) }
        let plano = elementos.joined(separator: " ")
        return BloqueMD(tipo: .lista(numerada: numerada, elementos: elementos), texto: plano, plano: plano,
                        marco: marco(lista.boundingRegion), reconocido: capa == nil, elementos: leidos)
    }

    private static func bloque(_ tabla: DocumentObservation.Container.Table, capa: CapaTexto?, palabras: CapaTexto?) -> BloqueMD {
        let celdas = tabla.rows.flatMap { $0 }
        let filas = (celdas.map(\.rowRange.upperBound).max() ?? -1) + 1
        let columnas = (celdas.map(\.columnRange.upperBound).max() ?? -1) + 1
        let m = marco(tabla.boundingRegion)
        guard filas > 0, columnas > 0 else { return BloqueMD(tipo: .tabla([]), marco: m) }
        var leida = TablaMD(celdas: Array(repeating: Array(repeating: "", count: columnas), count: filas))
        var reconocida = capa == nil
        if let capa, let desdeCapa = Tablas.desdeCapa(celdas: celdas, filas: filas, columnas: columnas, marco: m, capa: capa) {
            leida = desdeCapa
        } else if capa == nil, let palabras = palabras ?? Tablas.palabras(celdas),
                  let desdeVision = Tablas.desdeCapa(celdas: celdas, filas: filas, columnas: columnas, marco: m, capa: palabras) {
            // En un escaneo Vision a veces junta la cabecera en una celda: con
            // la posición de cada palabra, cada una va a su columna.
            leida = desdeVision
        } else {
            reconocida = true
            for celda in celdas {
                let texto = celda.content.text.transcript
                leida.celdas[celda.rowRange.lowerBound][celda.columnRange.lowerBound] =
                    Texto.plano(Texto.unirLineas(Texto.caracteres(texto)))
            }
        }
        return bloque(leida, marco: m, reconocida: reconocida)
    }

    static func bloque(_ tabla: TablaMD, marco: CGRect, reconocida: Bool) -> BloqueMD {
        let rejilla = tabla.celdas.map { $0.map(Texto.celda) }
        let plano = rejilla.flatMap { $0 }.joined(separator: " ")
        return BloqueMD(tipo: .tabla(rejilla), texto: plano, plano: plano, marco: marco, reconocido: reconocida, tabla: tabla)
    }
}

/// Orden de lectura de los bloques de una página. Vision no siempre los da
/// en orden (a veces pone un título detrás de la tabla que lo sigue), así que
/// se ordenan por posición: de arriba abajo y, en los tramos a dos columnas,
/// primero la de la izquierda entera y luego la de la derecha.
enum Orden {
    static func lectura(_ bloques: [BloqueMD]) -> [BloqueMD] {
        let porAltura = bloques.sorted { a, b in
            abs(a.marco.maxY - b.marco.maxY) > 0.004 ? a.marco.maxY > b.marco.maxY : a.marco.minX < b.marco.minX
        }
        // Tramos separados por los bloques que ocupan todo el ancho.
        var salida: [BloqueMD] = []
        var tramo: [BloqueMD] = []
        func cerrar() {
            salida += columnas(tramo)
            tramo = []
        }
        for b in porAltura {
            if b.marco.minX < 0.45 && b.marco.maxX > 0.55 {
                cerrar()
                salida.append(b)
            } else {
                tramo.append(b)
            }
        }
        cerrar()
        return salida
    }

    /// Si el tramo tiene dos columnas claras (al menos dos bloques a cada lado
    /// que se solapan en altura), la izquierda va antes; si no, de arriba abajo.
    private static func columnas(_ tramo: [BloqueMD]) -> [BloqueMD] {
        let izquierda = tramo.filter { $0.marco.maxX <= 0.55 }
        let derecha = tramo.filter { $0.marco.minX >= 0.45 && $0.marco.maxX > 0.55 }
        guard izquierda.count >= 2, derecha.count >= 2, izquierda.count + derecha.count == tramo.count else { return tramo }
        let altoIzquierda = (izquierda.map(\.marco.minY).min()!, izquierda.map(\.marco.maxY).max()!)
        let altoDerecha = (derecha.map(\.marco.minY).min()!, derecha.map(\.marco.maxY).max()!)
        let solape = min(altoIzquierda.1, altoDerecha.1) - max(altoIzquierda.0, altoDerecha.0)
        return solape > 0 ? izquierda + derecha : tramo
    }
}

/// Reparte el texto del PDF en la rejilla de una tabla. Vision a veces junta
/// varias celdas de la cabecera en una; con los límites de filas y columnas
/// que salen del resto de celdas, cada palabra va a su sitio.
enum Tablas {
    struct Celda: Sendable {
        var filas: ClosedRange<Int>
        var columnas: ClosedRange<Int>
        var marco: CGRect
    }

    static func desdeCapa(celdas: [DocumentObservation.Container.Table.Cell], filas: Int, columnas: Int,
                          marco: CGRect, capa: CapaTexto) -> TablaMD? {
        let simples = celdas.map { Celda(filas: $0.rowRange, columnas: $0.columnRange, marco: Montador.marco($0.content.boundingRegion)) }
        return repartir(simples, filas: filas, columnas: columnas, marco: marco, capa: capa)
    }

    /// Las palabras reconocidas en las celdas, como si fueran texto del PDF
    /// (cada letra con el centro de su palabra).
    static func palabras(_ celdas: [DocumentObservation.Container.Table.Cell]) -> CapaTexto? {
        var caracteres: [CaracterMD] = []
        for celda in celdas {
            let texto = celda.content.text
            let piezas = texto.words ?? texto.lines
            for pieza in piezas {
                guard let cadena = pieza.topCandidates(1).first?.string, !cadena.isEmpty else { continue }
                let caja = pieza.boundingBox
                let centro = CGPoint(x: caja.origin.x + caja.width / 2, y: caja.origin.y + caja.height / 2)
                for letra in cadena + " " {
                    caracteres.append(CaracterMD(letra: letra, indice: caracteres.count, centro: centro, tamano: 0,
                                                 negrita: false, cursiva: false, enlace: nil, extremos: caja.origin.x...(caja.origin.x + caja.width)))
                }
            }
        }
        return caracteres.isEmpty ? nil : CapaTexto(caracteres: caracteres)
    }

    static func repartir(_ celdas: [Celda], filas: Int, columnas: Int, marco: CGRect, capa: CapaTexto) -> TablaMD? {
        // Límites de cada columna (x) y fila (y) con las celdas que ocupan solo una.
        var izquierda = [CGFloat?](repeating: nil, count: columnas), derecha = izquierda
        var arriba = [CGFloat?](repeating: nil, count: filas), abajo = arriba
        for c in 0..<columnas {
            let suyas = celdas.filter { $0.columnas == c...c && $0.marco.width > 0 }
            guard !suyas.isEmpty else { return nil }
            izquierda[c] = Texto.mediana(suyas.map(\.marco.minX))
            derecha[c] = Texto.mediana(suyas.map(\.marco.maxX))
        }
        for f in 0..<filas {
            let suyas = celdas.filter { $0.filas == f...f && $0.marco.height > 0 }
            guard !suyas.isEmpty else { return nil }
            arriba[f] = suyas.map(\.marco.maxY).max()
            abajo[f] = suyas.map(\.marco.minY).min()
        }
        // Cortes entre columnas y entre filas: a medio camino entre una y la siguiente.
        var cortesX: [CGFloat] = []
        for c in 0..<(columnas - 1) { cortesX.append((derecha[c]! + izquierda[c + 1]!) / 2) }
        var cortesY: [CGFloat] = []
        for f in 0..<(filas - 1) { cortesY.append((abajo[f]! + arriba[f + 1]!) / 2) }

        var porCelda = Array(repeating: Array(repeating: [CaracterMD](), count: columnas), count: filas)
        for c in capa.dentro(de: marco) where c.letra != "\n" {
            let columna = cortesX.firstIndex { c.centro.x < $0 } ?? (columnas - 1)
            let fila = cortesY.firstIndex { c.centro.y > $0 } ?? (filas - 1)
            porCelda[fila][columna].append(c)
        }
        var cubiertas: [CeldaMD: CeldaMD] = [:]
        juntarPalabrasPartidas(&porCelda, cubiertas: &cubiertas)
        for celda in celdas { juntar(celda, en: &porCelda, cubiertas: &cubiertas) }
        let letras = porCelda.map { fila in fila.map(limpias) }
        let rejilla = letras.map { $0.map(Texto.plano) }
        guard rejilla.contains(where: { $0.contains { !$0.isEmpty } }) else { return nil }
        return TablaMD(celdas: rejilla, cortesX: cortesX, cortesY: cortesY, cubiertas: cubiertas, letras: letras)
    }

    /// Una celda combinada va entera en su primera casilla. Vision también da
    /// como combinadas cabeceras que no lo son, así que solo se juntan los trozos
    /// que van seguidos, sin un hueco de columna entre ellos.
    private static func juntar(_ celda: Celda, en porCelda: inout [[[CaracterMD]]], cubiertas: inout [CeldaMD: CeldaMD]) {
        let filas = celda.filas.clamped(to: 0...(porCelda.count - 1))
        for f in filas where celda.columnas.count > 1 {
            var inicio = celda.columnas.lowerBound
            for c in celda.columnas.dropFirst() where porCelda[f].indices.contains(c) {
                let antes = porCelda[f][inicio].filter { !$0.letra.isWhitespace }
                let despues = porCelda[f][c].filter { !$0.letra.isWhitespace }
                guard !antes.isEmpty, !despues.isEmpty else {
                    if !despues.isEmpty { inicio = c }
                    continue
                }
                if seguidos(antes, despues) {
                    porCelda[f][inicio] += porCelda[f][c]
                    porCelda[f][c] = []
                    cubiertas[CeldaMD(fila: f, columna: c)] = CeldaMD(fila: f, columna: inicio)
                } else {
                    inicio = c
                }
            }
        }
        // Una sola línea centrada entre varias filas: a la primera.
        let c = celda.columnas.lowerBound
        if filas.count > 1, porCelda[0].indices.contains(c) {
            let llenas = filas.filter { !porCelda[$0][c].isEmpty }
            guard llenas.count == 1 else { return }
            if llenas[0] != filas.lowerBound { porCelda.swapAt((filas.lowerBound, c), (llenas[0], c)) }
            for f in filas.dropFirst() { cubiertas[CeldaMD(fila: f, columna: c)] = CeldaMD(fila: filas.lowerBound, columna: c) }
        }
    }

    /// Si el corte entre dos columnas parte una palabra, es una sola celda aunque
    /// Vision no la dé como combinada.
    private static func juntarPalabrasPartidas(_ porCelda: inout [[[CaracterMD]]], cubiertas: inout [CeldaMD: CeldaMD]) {
        for f in porCelda.indices {
            var inicio = 0
            for c in porCelda[f].indices.dropFirst() {
                let partida = porCelda[f][inicio].contains { a in
                    !a.letra.isWhitespace && porCelda[f][c].contains { b in
                        guard b.indice == a.indice + a.letra.utf16.count, !b.letra.isWhitespace, let x = a.extremos, let y = b.extremos else { return false }
                        return y.lowerBound - x.upperBound < 0.5 * max(x.upperBound - x.lowerBound, y.upperBound - y.lowerBound)
                            && abs(a.centro.y - b.centro.y) < 0.004
                    }
                }
                if partida {
                    porCelda[f][inicio] += porCelda[f][c]
                    porCelda[f][c] = []
                    cubiertas[CeldaMD(fila: f, columna: c)] = CeldaMD(fila: f, columna: inicio)
                } else {
                    inicio = c
                }
            }
        }
    }

    private static func seguidos(_ antes: [CaracterMD], _ despues: [CaracterMD]) -> Bool {
        guard let fin = antes.compactMap(\.extremos?.upperBound).max(), let inicio = despues.compactMap(\.extremos?.lowerBound).min() else { return false }
        // Con varias líneas en la celda los extremos se pisan: no se sabe.
        guard abs(antes.last!.centro.y - despues.first!.centro.y) < 0.004 else { return false }
        let letras = antes + despues
        let anchos = Set(letras.compactMap(\.extremos)).reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return inicio - fin < 1.2 * anchos / CGFloat(letras.count)
    }

    private static func limpias(_ caracteres: [CaracterMD]) -> [CaracterMD] {
        var salida: [CaracterMD] = []
        for c in caracteres {
            if let ultimo = salida.last, c.indice != ultimo.indice + ultimo.letra.utf16.count, ultimo.letra != " " {
                salida.append(CaracterMD(letra: " ", indice: c.indice - 1, centro: c.centro, tamano: c.tamano,
                                         negrita: false, cursiva: false, enlace: nil))
            }
            salida.append(c)
        }
        return Texto.unirLineas(salida)
    }
}

private extension Array where Element == [[CaracterMD]] {
    mutating func swapAt(_ a: (Int, Int), _ b: (Int, Int)) {
        let guardado = self[a.0][a.1]
        self[a.0][a.1] = self[b.0][b.1]
        self[b.0][b.1] = guardado
    }
}

// MARK: - Texto en línea

enum Texto {
    static func mediana(_ valores: [CGFloat]) -> CGFloat {
        let v = valores.filter { $0 > 0 }.sorted()
        guard !v.isEmpty else { return 0 }
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    /// Caracteres sin estilo, para el texto que viene de Vision.
    static func caracteres(_ texto: String) -> [CaracterMD] {
        texto.enumerated().map { i, letra in
            CaracterMD(letra: letra, indice: i, centro: .zero, tamano: 0, negrita: false, cursiva: false, enlace: nil)
        }
    }

    /// Une las líneas de un párrafo: recompone las palabras cortadas con guion
    /// al final de línea y quita los espacios repetidos.
    static func unirLineas(_ entrada: [CaracterMD]) -> [CaracterMD] {
        var salida: [CaracterMD] = []
        var i = 0
        while i < entrada.count {
            var c = entrada[i]
            if c.letra == "\n" || c.letra == "\r" || c.letra == "\r\n" || c.letra == "\u{2028}" {
                // ¿Palabra partida? «trata-⏎miento» → «tratamiento».
                let siguiente = entrada[(i + 1)...].first { !$0.letra.isWhitespace }
                if let guion = salida.last, guion.letra == "-" || guion.letra == "\u{00AD}",
                   salida.count >= 2, salida[salida.count - 2].letra.isLetter,
                   let siguiente, siguiente.letra.isLowercase {
                    salida.removeLast()
                    i += 1
                    while i < entrada.count, entrada[i].letra.isWhitespace { i += 1 }
                    continue
                }
                c.letra = " "
            } else if c.letra == "\u{00AD}" {
                i += 1
                continue
            } else if c.letra.isWhitespace {
                c.letra = " "
            }
            if c.letra == " ", salida.last?.letra == " " || salida.isEmpty {
                i += 1
                continue
            }
            salida.append(c)
            i += 1
        }
        while salida.last?.letra == " " { salida.removeLast() }
        return salida
    }

    static func plano(_ caracteres: [CaracterMD]) -> String {
        String(caracteres.map(\.letra))
    }

    /// Quita la viñeta o el número del principio de un elemento de lista.
    static func sinMarcador(_ caracteres: [CaracterMD], marcador: String) -> [CaracterMD] {
        var resto = caracteres[...]
        let texto = String(resto.map(\.letra))
        let marca = marcador.trimmingCharacters(in: .whitespaces)
        if !marca.isEmpty, texto.hasPrefix(marca) {
            resto = resto.dropFirst(marca.count)
        } else if let r = texto.range(of: #"^(?:[•·▪‣◦●○■□–—\-*]|\(?(?:\d{1,3}|[a-zA-Z])[.)])(?=\s)"#, options: .regularExpression) {
            resto = resto.dropFirst(texto.distance(from: texto.startIndex, to: r.upperBound))
        }
        while resto.first?.letra.isWhitespace == true { resto = resto.dropFirst() }
        return Array(resto)
    }

    /// Texto de una celda: en una línea, sin estilos y con «|» escapado.
    static func celda(_ caracteres: [CaracterMD]) -> String { celda(plano(unirLineas(caracteres))) }

    static func celda(_ texto: String) -> String {
        escapar(texto).replacingOccurrences(of: "|", with: "\\|")
    }

    /// Escapa lo que Markdown tomaría por formato: asteriscos, acentos graves y
    /// barras invertidas. Los guiones bajos y corchetes se dejan, para que el
    /// texto siga leyéndose bien tal cual.
    static func escapar(_ texto: String) -> String {
        var salida = ""
        for letra in texto {
            if letra == "\\" || letra == "*" || letra == "`" { salida.append("\\") }
            salida.append(letra)
        }
        return salida
    }

    /// Un párrafo que empieza como si fuera otra cosa («# », «- », «1. ») se escapa.
    static func escaparInicio(_ texto: String) -> String {
        if texto.range(of: #"^(?:#{1,6}(?:\s|$)|>|[-+](?:\s|$)|\d{1,9}[.)](?:\s|$))"#, options: .regularExpression) != nil {
            if let r = texto.range(of: #"^\d{1,9}"#, options: .regularExpression) {
                // «2026. Informe» → «2026\. Informe»
                return texto[r] + "\\" + texto[r.upperBound...]
            }
            return "\\" + texto
        }
        return texto
    }

    /// Markdown en línea: enlaces del PDF como `[texto](url)` y negrita o
    /// cursiva donde la fuente lo dice.
    static func enLinea(_ caracteres: [CaracterMD], estilos: Bool = true, inicioDeBloque: Bool = true) -> String {
        struct Tramo { var texto: String; var negrita: Bool; var cursiva: Bool; var enlace: URL? }
        var tramos: [Tramo] = []
        // Un bloque entero en negrita no se marca: se decide aparte (encabezado).
        let todoNegrita = !caracteres.isEmpty && caracteres.filter { !$0.letra.isWhitespace }.allSatisfy(\.negrita)
        let todoCursiva = !caracteres.isEmpty && caracteres.filter { !$0.letra.isWhitespace }.allSatisfy(\.cursiva)
        for c in caracteres {
            let negrita = estilos && c.negrita && !todoNegrita
            let cursiva = estilos && c.cursiva && !todoCursiva
            if c.letra == " ", var ultimo = tramos.popLast() {
                // Los espacios van con el tramo anterior, sin partirlo.
                ultimo.texto.append(" ")
                tramos.append(ultimo)
                continue
            }
            if var ultimo = tramos.last, ultimo.negrita == negrita, ultimo.cursiva == cursiva, ultimo.enlace == c.enlace {
                ultimo.texto.append(c.letra)
                tramos[tramos.count - 1] = ultimo
            } else {
                tramos.append(Tramo(texto: String(c.letra), negrita: negrita, cursiva: cursiva, enlace: c.enlace))
            }
        }
        var salida = ""
        for tramo in tramos {
            let contenido = tramo.texto.trimmingCharacters(in: .whitespaces)
            let antes = tramo.texto.prefix { $0 == " " }
            let despues = contenido.isEmpty ? "" : String(tramo.texto.reversed().prefix { $0 == " " })
            guard !contenido.isEmpty else { salida += tramo.texto; continue }
            var texto = escapar(contenido)
            if let url = tramo.enlace {
                let direccion = url.absoluteString
                if contenido == direccion || contenido == direccion.replacingOccurrences(of: "mailto:", with: "") {
                    texto = "<\(direccion)>"
                } else {
                    let visible = texto.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
                    let destino = direccion.replacingOccurrences(of: " ", with: "%20")
                        .replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                    texto = "[\(visible)](\(destino))"
                }
            }
            let marca = (tramo.negrita ? "**" : "") + (tramo.cursiva ? "*" : "")
            salida += antes + marca + texto + String(marca.reversed()) + despues
        }
        salida = salida.trimmingCharacters(in: .whitespaces)
        return inicioDeBloque ? escaparInicio(salida) : salida
    }
}

// MARK: - Escritura

enum Escritor {
    /// Tamaño de letra del texto normal: el más frecuente, contando caracteres.
    static func tamanoNormal(_ paginas: [[BloqueMD]]) -> CGFloat {
        var cuenta: [Int: Int] = [:]
        for b in paginas.flatMap({ $0 }) where b.tipo == .parrafo && b.tamano > 0 {
            cuenta[Int((b.tamano * 2).rounded()), default: 0] += b.plano.count
        }
        guard let mas = cuenta.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) else { return 0 }
        return CGFloat(mas.key) / 2
    }

    /// Decide qué párrafos son encabezados y de qué nivel: los cortos con la
    /// letra más grande que el texto normal, ordenados por tamaño (`#`, `##`,
    /// `###`), y después los cortos enteros en negrita.
    static func asignarEncabezados(_ paginas: inout [[BloqueMD]]) {
        let normal = tamanoNormal(paginas)
        func corto(_ b: BloqueMD) -> Bool {
            // Una frase que empieza en minúscula es la continuación de otra, no un título.
            b.plano.count <= 150 && b.lineas <= 3 && !(b.plano.first?.isLowercase ?? true)
        }
        // El «título» de Vision solo ayuda en los escaneos, donde el tamaño es
        // una estimación; con texto del PDF manda el tamaño de letra.
        func titulo(_ b: BloqueMD) -> Bool { b.esTitulo && b.reconocido }
        func grande(_ b: BloqueMD) -> Bool { normal > 0 && b.tamano >= normal * 1.15 }
        func enNegrita(_ b: BloqueMD) -> Bool {
            b.negrita && b.plano.count <= 100 && !b.plano.hasSuffix(".") && !b.plano.hasSuffix(",")
                && b.tamano >= normal * 0.95
        }
        var tamanos = Set<Int>()
        for b in paginas.flatMap({ $0 }) where b.tipo == .parrafo && corto(b) && (grande(b) || titulo(b)) {
            tamanos.insert(Int((b.tamano * 2).rounded()))
        }
        let orden = tamanos.sorted(by: >)
        let nivelNegrita = min(3, orden.count + 1)
        for p in paginas.indices {
            for i in paginas[p].indices where paginas[p][i].tipo == .parrafo && corto(paginas[p][i]) {
                let b = paginas[p][i]
                if grande(b) || titulo(b), let posicion = orden.firstIndex(of: Int((b.tamano * 2).rounded())) {
                    paginas[p][i].tipo = .encabezado(min(3, posicion + 1))
                } else if enNegrita(b) {
                    paginas[p][i].tipo = .encabezado(nivelNegrita)
                }
            }
        }
    }

    /// Quita los encabezados y pies de página que se repiten (título del
    /// documento, «Página 3 de 12»…). Cuenta como repetido un bloque corto
    /// del 10 % de arriba o de abajo cuyo texto, con los números cambiados
    /// por «#», sale en al menos la mitad de las páginas (y en tres o más).
    @discardableResult
    static func quitarRepetidos(_ paginas: inout [[BloqueMD]]) -> Int {
        guard paginas.count >= 3 else { return 0 }
        func clave(_ b: BloqueMD) -> String? {
            guard b.plano.count <= 120 else { return nil }
            let zona: String
            if b.marco.minY >= 0.88 { zona = "arriba" } else if b.marco.maxY <= 0.12 { zona = "abajo" } else { return nil }
            let normal = b.plano.lowercased().replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            return zona + "|" + normal
        }
        var cuenta: [String: Int] = [:]
        for pagina in paginas {
            for c in Set(pagina.compactMap(clave)) { cuenta[c, default: 0] += 1 }
        }
        let minimo = max(3, (paginas.count + 1) / 2)
        let repetidas = Set(cuenta.filter { $0.value >= minimo }.keys)
        guard !repetidas.isEmpty else { return 0 }
        var quitados = 0
        for p in paginas.indices {
            let antes = paginas[p].count
            paginas[p].removeAll { clave($0).map(repetidas.contains) ?? false }
            quitados += antes - paginas[p].count
        }
        return quitados
    }

    static func markdown(_ paginas: [[BloqueMD]]) -> String {
        var paginas = paginas
        asignarEncabezados(&paginas)
        var partes: [String] = []
        for b in paginas.flatMap({ $0 }) {
            switch b.tipo {
            case .parrafo:
                if !b.texto.isEmpty { partes.append(b.texto) }
            case let .encabezado(nivel):
                let texto = b.texto.replacingOccurrences(of: "**", with: "")
                partes.append(String(repeating: "#", count: nivel) + " " + texto)
            case let .lista(numerada, elementos):
                guard !elementos.isEmpty else { continue }
                partes.append(elementos.enumerated().map { i, e in (numerada ? "\(i + 1). " : "- ") + e }.joined(separator: "\n"))
            case let .tabla(filas):
                if let tabla = tabla(filas) { partes.append(tabla) }
            }
        }
        return partes.isEmpty ? "" : partes.joined(separator: "\n\n") + "\n"
    }

    /// Tabla en Markdown con la primera fila como cabecera. Se quitan las
    /// filas y columnas vacías.
    static func tabla(_ filas: [[String]]) -> String? {
        var filas = filas.filter { $0.contains { !$0.isEmpty } }
        guard let columnas = filas.map(\.count).max(), columnas > 0, !filas.isEmpty else { return nil }
        filas = filas.map { $0 + Array(repeating: "", count: columnas - $0.count) }
        let usadas = (0..<columnas).filter { c in filas.contains { !$0[c].isEmpty } }
        filas = filas.map { fila in usadas.map { fila[$0] } }
        guard !usadas.isEmpty else { return nil }
        func linea(_ celdas: [String]) -> String { "| " + celdas.joined(separator: " | ") + " |" }
        var lineas = [linea(filas[0]), linea(Array(repeating: "---", count: usadas.count))]
        lineas += filas.dropFirst().map(linea)
        return lineas.joined(separator: "\n")
    }
}
