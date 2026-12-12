import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Errores de la censura, con el texto que ve el usuario.
enum ErrorCensura: LocalizedError, Equatable {
    case sinMarcas
    case visionFallo(String)
    case noSeEscribe(String)
    case quedaTexto(String, pagina: Int)
    case quedaDebajo(pagina: Int)

    var errorDescription: String? {
        switch self {
        case .sinMarcas: "No hay nada marcado para tapar."
        case let .visionFallo(detalle): "No se pudo reconocer el texto: \(detalle)"
        case let .noSeEscribe(nombre): "No se pudo preparar «\(nombre)»."
        case let .quedaTexto(texto, pagina):
            "La comprobación ha encontrado «\(texto)» todavía en la página \(pagina). No se ha guardado nada."
        case let .quedaDebajo(pagina):
            "La comprobación ha encontrado texto bajo un rectángulo de la página \(pagina). No se ha guardado nada."
        }
    }
}

/// Datos que se pueden buscar solos.
enum TipoDato: String, CaseIterable, Identifiable, Sendable {
    case correo, dni, telefono, fecha, numero

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .correo: "Correos electrónicos"
        case .dni: "DNI y NIE"
        case .telefono: "Teléfonos"
        case .fecha: "Fechas"
        case .numero: "Números de 6 o más cifras"
        }
    }

    var ejemplo: String {
        switch self {
        case .correo: "nombre@dominio.es"
        case .dni: "12345678Z, X1234567L"
        case .telefono: "612 345 678, +34 912 345 678"
        case .fecha: "03/05/1961, 3 de mayo de 1961"
        case .numero: "historia clínica, NUSS…"
        }
    }

    /// Sin letras ni cifras pegadas a los lados.
    fileprivate var patron: String {
        let antes = #"(?<![\p{L}\p{N}])"#, despues = #"(?![\p{L}\p{N}])"#
        let meses = "enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre"
        let cuerpo = switch self {
        case .correo: #"[\p{L}\p{N}._%+-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.\p{L}{2,}"#
        case .dni: #"(?:\d{2}\.?\d{3}\.?\d{3}[\s.-]?[A-Z]|[XYZ][\s.-]?\d{7}[\s.-]?[A-Z])"#
        case .telefono: #"(?:(?:\+|00)34[\s.-]?)?[6789](?:[\s.-]?\d){8}"#
        case .fecha: #"(?:\d{1,2}[/.-]\d{1,2}[/.-](?:\d{4}|\d{2})|\d{1,2}\s+de\s+(?:"# + meses + #")(?:\s+(?:de|del)\s+\d{4})?)"#
        case .numero: #"\d{6,}"#
        }
        // El «+» del prefijo no es letra ni cifra: el teléfono se mira aparte.
        return antes + cuerpo + despues
    }

    fileprivate var expresion: NSRegularExpression {
        // Los patrones son fijos: si uno no compila es un error de programación.
        try! NSRegularExpression(pattern: patron, options: [.caseInsensitive])
    }
}

enum OrigenMarca: Hashable, Sendable {
    case manual
    case busqueda(String)
    case dato(TipoDato)
}

/// Una zona que se va a tapar. Los rectángulos van en puntos de la página tal
/// como se ve (caja de recorte, con el giro), con origen abajo a la izquierda.
struct MarcaCensura: Identifiable, Equatable, Sendable {
    var id = UUID()
    var pagina: Int
    var rects: [CGRect]
    /// Lo que hay debajo, si se sabe (vacío en las marcas a mano).
    var texto: String
    /// Posición en el texto de la página, para no repetir la misma marca.
    var rango: NSRange?
    var origen: OrigenMarca
    var activa = true
}

/// Palabra reconocida en una página escaneada.
struct PalabraLeida: Sendable, Equatable {
    var rango: NSRange
    var marco: CGRect
    var linea: Int
}

/// Texto de una página para buscar en él.
struct TextoPagina: Sendable, Equatable {
    var texto: String
    /// Solo en las páginas sin texto, que se reconocen con Vision.
    var palabras: [PalabraLeida]?

    var reconocida: Bool { palabras != nil }
}

struct ResultadoCensura: Sendable, Equatable {
    var paginas: Int
    var marcas: Int
    /// Notas, campos o enlaces quitados porque contenían algo de lo tapado.
    var notasQuitadas: Int
}

/// Tapa zonas de un PDF de forma que no quede nada debajo.
///
/// Cada página con marcas se convierte en una imagen con los rectángulos ya
/// pintados, y encima se pone, invisible, el texto que no estaba tapado. Las
/// demás páginas pasan tal cual. El resultado se monta en un documento nuevo:
/// así no arrastra adjuntos, formularios, metadatos XMP ni la estructura de
/// accesibilidad del original, que pueden contener el mismo texto.
enum Censura {
    static let pppPagina = 200
    static let pppReconocimiento = 300
    static let calidadJPEG = 0.85
    /// Margen alrededor de cada coincidencia, en puntos.
    static let holgura: CGFloat = 1.5

    // MARK: Texto de las páginas

    /// Texto de cada página; las que no tienen se reconocen con Vision.
    static func leer(
        _ url: URL, progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> [TextoPagina] {
        let documento = try OperacionesPDF.abrir(url)
        var textos: [TextoPagina] = []
        for indice in 0..<documento.pageCount {
            try Task.checkCancellation()
            guard let pagina = documento.page(at: indice) else {
                textos.append(TextoPagina(texto: ""))
                continue
            }
            let texto = pagina.string ?? ""
            if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let ppp = pppQueCabe(pagina, maximo: pppReconocimiento)
                let imagen = try Conversiones.renderizar(pagina, numero: indice + 1, ppp: ppp)
                textos.append(try await reconocer(imagen, visible: tamanoVisible(pagina)))
            } else {
                textos.append(TextoPagina(texto: texto))
            }
            progreso(indice + 1, documento.pageCount)
        }
        return textos
    }

    /// Reconoce las palabras de una imagen y las coloca en puntos de la página.
    static func reconocer(_ imagen: CGImage, visible: CGSize) async throws -> TextoPagina {
        try await Task.detached(priority: .userInitiated) {
            let peticion = VNRecognizeTextRequest()
            peticion.recognitionLevel = .accurate
            peticion.recognitionLanguages = Reconocedor.idiomas
            peticion.usesLanguageCorrection = true
            do {
                try VNImageRequestHandler(cgImage: imagen).perform([peticion])
            } catch {
                throw ErrorCensura.visionFallo(error.localizedDescription)
            }
            // De arriba abajo y de izquierda a derecha.
            let observaciones = (peticion.results ?? []).sorted {
                abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.005
                    ? $0.boundingBox.midY > $1.boundingBox.midY
                    : $0.boundingBox.minX < $1.boundingBox.minX
            }
            var texto = ""
            var palabras: [PalabraLeida] = []
            for (linea, observacion) in observaciones.enumerated() {
                guard let candidato = observacion.topCandidates(1).first else { continue }
                let cadena = candidato.string
                if !texto.isEmpty { texto += "\n" }
                let base = (texto as NSString).length
                var inicio: String.Index?
                for indice in cadena.indices + [cadena.endIndex] {
                    let blanco = indice == cadena.endIndex || cadena[indice].isWhitespace
                    if !blanco, inicio == nil { inicio = indice }
                    guard blanco, let desde = inicio else { continue }
                    inicio = nil
                    let rango = desde..<indice
                    guard let caja = try? candidato.boundingBox(for: rango)?.boundingBox else { continue }
                    let marco = CGRect(x: caja.minX * visible.width, y: caja.minY * visible.height,
                                       width: caja.width * visible.width, height: caja.height * visible.height)
                    let local = NSRange(rango, in: cadena)
                    palabras.append(PalabraLeida(rango: NSRange(location: base + local.location, length: local.length),
                                                 marco: marco, linea: linea))
                }
                texto += cadena
            }
            return TextoPagina(texto: texto, palabras: palabras)
        }.value
    }

    // MARK: Buscar

    /// Expresión que encuentra el término como palabra completa, sin
    /// distinguir mayúsculas ni tildes, y con cualquier espacio o salto de
    /// línea entre sus palabras.
    static func expresion(_ termino: String) -> NSRegularExpression? {
        let partes = termino.split(whereSeparator: \.isWhitespace)
        guard !partes.isEmpty else { return nil }
        let variantes: [Character: String] = [
            "a": "aáàâäã", "e": "eéèêë", "i": "iíìîï", "o": "oóòôöõ", "u": "uúùûü", "n": "nñ", "c": "cç",
        ]
        let palabras = partes.map { parte in
            parte.map { letra -> String in
                let base = Character(String(letra).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil))
                if let grupo = variantes[base] { return "[\(grupo)]" }
                return NSRegularExpression.escapedPattern(for: String(letra))
            }.joined()
        }
        let patron = #"(?<![\p{L}\p{N}])"# + palabras.joined(separator: #"\s+"#) + #"(?![\p{L}\p{N}])"#
        return try? NSRegularExpression(pattern: patron, options: [.caseInsensitive])
    }

    /// Todas las veces que aparece el término.
    static func buscar(_ termino: String, en textos: [TextoPagina], documento: PDFDocument) -> [MarcaCensura] {
        guard let expresion = expresion(termino) else { return [] }
        let limpio = termino.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return coincidencias(expresion, en: textos, documento: documento, origen: .busqueda(limpio))
    }

    /// Los datos de los tipos pedidos. Un trozo de texto solo se marca una vez
    /// (un teléfono no vuelve a salir como «número largo»).
    static func detectar(_ tipos: Set<TipoDato>, en textos: [TextoPagina], documento: PDFDocument) -> [MarcaCensura] {
        var marcas: [MarcaCensura] = []
        for tipo in TipoDato.allCases where tipos.contains(tipo) {
            for marca in coincidencias(tipo.expresion, en: textos, documento: documento, origen: .dato(tipo)) {
                let solapa = marcas.contains { otra in
                    otra.pagina == marca.pagina && NSIntersectionRange(otra.rango ?? NSRange(), marca.rango ?? NSRange()).length > 0
                }
                if !solapa { marcas.append(marca) }
            }
        }
        return marcas.sorted { ($0.pagina, $0.rango?.location ?? 0) < ($1.pagina, $1.rango?.location ?? 0) }
    }

    private static func coincidencias(_ expresion: NSRegularExpression, en textos: [TextoPagina],
                                      documento: PDFDocument, origen: OrigenMarca) -> [MarcaCensura] {
        var marcas: [MarcaCensura] = []
        for (indice, texto) in textos.enumerated() {
            let cadena = texto.texto as NSString
            for resultado in expresion.matches(in: texto.texto, range: NSRange(location: 0, length: cadena.length)) {
                let rects = marcos(resultado.range, en: texto, pagina: indice < documento.pageCount ? documento.page(at: indice) : nil)
                let encontrado = cadena.substring(with: resultado.range)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                marcas.append(MarcaCensura(pagina: indice, rects: rects, texto: encontrado,
                                           rango: resultado.range, origen: origen))
            }
        }
        return marcas
    }

    /// Rectángulos (uno por línea) que ocupa un trozo del texto de la página.
    static func marcos(_ rango: NSRange, en texto: TextoPagina, pagina: PDFPage?) -> [CGRect] {
        if let palabras = texto.palabras {
            // Palabras enteras: si la coincidencia es parte de una, se tapa entera.
            let tocadas = palabras.filter { NSIntersectionRange($0.rango, rango).length > 0 }
            let porLinea = Dictionary(grouping: tocadas, by: \.linea)
            return porLinea.keys.sorted().compactMap { linea in
                porLinea[linea]?.map(\.marco).reduce(CGRect.null) { $0.union($1) }
            }.map { $0.insetBy(dx: -holgura - 1, dy: -holgura - 1) }
        }
        guard let pagina, let seleccion = pagina.selection(for: rango) else { return [] }
        let aVisible = pagina.transform(for: .cropBox)
        return seleccion.selectionsByLine().compactMap { linea in
            let marco = linea.bounds(for: pagina).applying(aVisible).standardized
            return marco.isEmpty || marco.isNull ? nil : marco.insetBy(dx: -holgura, dy: -holgura)
        }
    }

    // MARK: Tapar

    @discardableResult
    static func censurar(
        _ origen: URL, marcas: [MarcaCensura], quitarMetadatos: Bool, en destino: URL,
        progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> ResultadoCensura {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let original = try OperacionesPDF.abrir(origen)
        let activas = marcas.filter { $0.activa && !$0.rects.isEmpty }
        guard !activas.isEmpty else { throw ErrorCensura.sinMarcas }
        let porPagina = Dictionary(grouping: activas, by: \.pagina).mapValues { $0.flatMap(\.rects) }
        let vigilados = terminosVigilados(marcas)

        let nuevo = PDFDocument()
        // Las páginas nuevas viven en su propio documento hasta que se guarda.
        var auxiliares: [PDFDocument] = []
        var sustituidas: [ObjectIdentifier: (pagina: PDFPage, aVisible: CGAffineTransform)] = [:]
        let paginas = (0..<original.pageCount).compactMap { original.page(at: $0) }
        let conMarcas = porPagina.keys.filter { $0 < paginas.count }.count
        var hechas = 0
        for (indice, pagina) in paginas.enumerated() {
            if let rects = porPagina[indice] {
                let (documento, nueva) = try autoreleasepool { try paginaTapada(pagina, numero: indice + 1, rects: rects) }
                auxiliares.append(documento)
                sustituidas[ObjectIdentifier(pagina)] = (nueva, pagina.transform(for: .cropBox))
                nuevo.insert(nueva, at: nuevo.pageCount)
                hechas += 1
                progreso(hechas, conMarcas)
            } else {
                nuevo.insert(pagina, at: nuevo.pageCount)
            }
        }

        // Notas, campos y enlaces que repiten lo tapado, en cualquier página.
        var quitadas = 0
        for indice in 0..<nuevo.pageCount {
            guard let pagina = nuevo.page(at: indice) else { continue }
            for nota in pagina.annotations where textos(de: nota).contains(where: { aparece(vigilados, en: $0) }) {
                pagina.removeAnnotation(nota)
                quitadas += 1
            }
        }

        if !quitarMetadatos {
            var atributos: [AnyHashable: Any] = [:]
            let claves: [PDFDocumentAttribute] = [.titleAttribute, .authorAttribute, .subjectAttribute,
                                                  .creatorAttribute, .keywordsAttribute]
            for clave in claves {
                guard let valor = original.documentAttributes?[clave.rawValue] else { continue }
                let texto = (valor as? [Any])?.map { "\($0)" }.joined(separator: " ") ?? "\(valor)"
                if !aparece(vigilados, en: texto) { atributos[clave.rawValue] = valor }
            }
            nuevo.documentAttributes = atributos
            if let raiz = original.outlineRoot {
                let copia = PDFOutline()
                copiarIndice(raiz, en: copia, sustituidas: sustituidas, vigilados: vigilados)
                if copia.numberOfChildren > 0 { nuevo.outlineRoot = copia }
            }
        }

        try OperacionesPDF.guardar(nuevo, en: destino)
        withExtendedLifetime(auxiliares) {}
        do {
            try comprobar(destino, tapado: porPagina, vigilados: vigilados)
        } catch {
            try? FileManager.default.removeItem(at: destino)
            throw error
        }
        return ResultadoCensura(paginas: conMarcas, marcas: activas.count, notasQuitadas: quitadas)
    }

    /// Página nueva: la imagen con los rectángulos y, encima, el texto no tapado.
    private static func paginaTapada(_ pagina: PDFPage, numero: Int, rects: [CGRect]) throws -> (PDFDocument, PDFPage) {
        let visible = tamanoVisible(pagina)
        let ppp = pppQueCabe(pagina, maximo: pppPagina)
        let escala = CGFloat(ppp) / 72
        let imagen = try Conversiones.renderizar(pagina, numero: numero, ppp: ppp) { contexto in
            contexto.setShouldAntialias(false)
            contexto.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            for rect in rects {
                // Ajustado hacia fuera a píxeles enteros.
                let x0 = (rect.minX * escala).rounded(.down) - 1, y0 = (rect.minY * escala).rounded(.down) - 1
                let x1 = (rect.maxX * escala).rounded(.up) + 1, y1 = (rect.maxY * escala).rounded(.up) + 1
                contexto.fill(CGRect(x: x0 / escala, y: y0 / escala, width: (x1 - x0) / escala, height: (y1 - y0) / escala))
            }
        }
        let jpeg = try comprimir(imagen, nombre: "página \(numero)")
        let lineas = lineasNoTapadas(pagina, rects: rects)

        let datos = NSMutableData()
        var caja = CGRect(origin: .zero, size: visible)
        guard let consumidor = CGDataConsumer(data: datos),
              let contexto = CGContext(consumer: consumidor, mediaBox: &caja, nil)
        else { throw ErrorCensura.noSeEscribe("página \(numero)") }
        contexto.beginPDFPage(nil)
        contexto.interpolationQuality = .high
        contexto.draw(jpeg, in: caja)
        contexto.setTextDrawingMode(.invisible)
        for linea in lineas { Reconocedor.dibujar(linea, en: contexto) }
        contexto.endPDFPage()
        contexto.closePDF()
        guard let documento = PDFDocument(data: datos as Data), let nueva = documento.page(at: 0) else {
            throw ErrorCensura.noSeEscribe("página \(numero)")
        }
        return (documento, nueva)
    }

    /// JPEG leído de nuevo, para que Quartz lo copie al PDF sin volver a comprimirlo.
    private static func comprimir(_ imagen: CGImage, nombre: String) throws -> CGImage {
        let datos = NSMutableData()
        guard let destino = CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ErrorCensura.noSeEscribe(nombre)
        }
        CGImageDestinationAddImage(destino, imagen, [kCGImageDestinationLossyCompressionQuality: calidadJPEG] as CFDictionary)
        guard CGImageDestinationFinalize(destino),
              let fuente = CGImageSourceCreateWithData(datos, nil),
              let jpeg = CGImageSourceCreateImageAtIndex(fuente, 0, nil)
        else { throw ErrorCensura.noSeEscribe(nombre) }
        return jpeg
    }

    /// El texto de la página que no toca ningún rectángulo, por tramos de
    /// palabras seguidas en la misma línea. Una palabra que roza un
    /// rectángulo se descarta entera.
    static func lineasNoTapadas(_ pagina: PDFPage, rects: [CGRect]) -> [LineaOCR] {
        guard let texto = pagina.string, !texto.isEmpty else { return [] }
        let aVisible = pagina.transform(for: .cropBox)
        let angulo = atan2(aVisible.b, aVisible.a)
        let tapados = rects.map { $0.insetBy(dx: -1, dy: -1) }

        // Palabras con su marco en el espacio de la página (donde el texto va en horizontal).
        struct Palabra { var texto: String; var marco: CGRect; var linea: Int }
        var palabras: [Palabra] = []
        var actual = "", marco = CGRect.null, linea = 0, sinMarco = false
        func cerrar() {
            if !actual.isEmpty, !sinMarco, !marco.isNull { palabras.append(Palabra(texto: actual, marco: marco, linea: linea)) }
            actual = ""; marco = .null; sinMarco = false
        }
        let cadena = texto as NSString
        cadena.enumerateSubstrings(in: NSRange(location: 0, length: cadena.length),
                                   options: .byComposedCharacterSequences) { letra, rango, _, _ in
            guard let letra else { return }
            if letra.allSatisfy(\.isWhitespace) {
                cerrar()
                if letra.contains(where: \.isNewline) { linea += 1 }
                return
            }
            let caja = pagina.selection(for: rango)?.bounds(for: pagina).standardized ?? .null
            if caja.isNull || caja.isEmpty {
                // Sin posición no se sabe si estaba tapada: la palabra no se conserva.
                sinMarco = true
            } else if !marco.isNull, abs(caja.midY - marco.midY) > max(caja.height, marco.height) * 0.6 {
                // Salto de línea sin espacio en el texto.
                cerrar()
                linea += 1
            }
            actual += letra
            if !caja.isNull { marco = marco.union(caja) }
        }
        cerrar()

        var lineas: [LineaOCR] = []
        var tramo: [Palabra] = []
        func soltar() {
            guard let primera = tramo.first else { return }
            let union = tramo.map(\.marco).reduce(CGRect.null) { $0.union($1) }
            lineas.append(LineaOCR(texto: tramo.map(\.texto).joined(separator: " "),
                                   origen: CGPoint(x: union.minX, y: union.minY).applying(aVisible),
                                   angulo: angulo, ancho: union.width, alto: union.height))
            _ = primera
            tramo = []
        }
        for palabra in palabras {
            let enPantalla = palabra.marco.applying(aVisible)
            if tapados.contains(where: { $0.intersects(enPantalla) }) {
                soltar()
                continue
            }
            if let ultima = tramo.last, ultima.linea != palabra.linea { soltar() }
            tramo.append(palabra)
        }
        soltar()
        return lineas
    }

    // MARK: Índice

    private static func copiarIndice(_ origen: PDFOutline, en destino: PDFOutline,
                                     sustituidas: [ObjectIdentifier: (pagina: PDFPage, aVisible: CGAffineTransform)],
                                     vigilados: [NSRegularExpression]) {
        for indice in 0..<origen.numberOfChildren {
            guard let hijo = origen.child(at: indice) else { continue }
            if aparece(vigilados, en: hijo.label ?? "") {
                // Se quita el título; lo que cuelga de él sube un nivel.
                copiarIndice(hijo, en: destino, sustituidas: sustituidas, vigilados: vigilados)
                continue
            }
            let copia = PDFOutline()
            copia.label = hijo.label
            copia.isOpen = hijo.isOpen
            let destinoOriginal = hijo.destination ?? (hijo.action as? PDFActionGoTo)?.destination
            if let destinoOriginal, let pagina = destinoOriginal.page {
                if let nueva = sustituidas[ObjectIdentifier(pagina)] {
                    var punto = destinoOriginal.point
                    if punto.x == kPDFDestinationUnspecifiedValue || punto.y == kPDFDestinationUnspecifiedValue {
                        punto = CGPoint(x: 0, y: nueva.pagina.bounds(for: .mediaBox).height)
                    } else {
                        punto = punto.applying(nueva.aVisible)
                    }
                    copia.destination = PDFDestination(page: nueva.pagina, at: punto)
                } else {
                    copia.destination = PDFDestination(page: pagina, at: destinoOriginal.point)
                }
            } else if let enlace = hijo.action as? PDFActionURL, let url = enlace.url, !aparece(vigilados, en: url.absoluteString) {
                copia.action = PDFActionURL(url: url)
            }
            destino.insertChild(copia, at: destino.numberOfChildren)
            copiarIndice(hijo, en: copia, sustituidas: sustituidas, vigilados: vigilados)
        }
    }

    // MARK: Comprobación

    /// Textos tapados que no deben quedar en ningún sitio: los de las marcas
    /// activas, salvo los que el usuario ha dejado sin tapar en otro sitio.
    static func terminosVigilados(_ marcas: [MarcaCensura]) -> [NSRegularExpression] {
        func clave(_ texto: String) -> String {
            texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let conTexto = marcas.filter { $0.origen != .manual && !$0.texto.isEmpty }
        let dejados = Set(conTexto.filter { !$0.activa }.map { clave($0.texto) })
        var vistos = Set<String>()
        var expresiones: [NSRegularExpression] = []
        for marca in conTexto where marca.activa {
            let k = clave(marca.texto)
            guard !dejados.contains(k), vistos.insert(k).inserted, let expresion = expresion(marca.texto) else { continue }
            expresiones.append(expresion)
        }
        return expresiones
    }

    private static func aparece(_ expresiones: [NSRegularExpression], en texto: String) -> Bool {
        guard !texto.isEmpty else { return false }
        let rango = NSRange(location: 0, length: (texto as NSString).length)
        return expresiones.contains { $0.firstMatch(in: texto, range: rango) != nil }
    }

    private static func primera(_ expresiones: [NSRegularExpression], en texto: String) -> String? {
        let rango = NSRange(location: 0, length: (texto as NSString).length)
        for expresion in expresiones {
            if let resultado = expresion.firstMatch(in: texto, range: rango) {
                return (texto as NSString).substring(with: resultado.range)
            }
        }
        return nil
    }

    private static func textos(de nota: PDFAnnotation) -> [String] {
        [nota.contents, nota.widgetStringValue, nota.url?.absoluteString,
         (nota.action as? PDFActionURL)?.url?.absoluteString, nota.userName].compactMap { $0 }
    }

    /// Vuelve a abrir lo guardado y comprueba que no queda texto bajo los
    /// rectángulos, que estos son negros y que lo tapado no sale en ningún sitio.
    private static func comprobar(_ url: URL, tapado: [Int: [CGRect]], vigilados: [NSRegularExpression]) throws {
        guard let documento = PDFDocument(url: url) else { throw ErrorCensura.noSeEscribe(url.lastPathComponent) }
        for (indice, rects) in tapado {
            guard let pagina = documento.page(at: indice) else { throw ErrorCensura.quedaDebajo(pagina: indice + 1) }
            // La página nueva no está girada ni desplazada: su espacio es el visible.
            let interiores = rects.map { $0.insetBy(dx: 1, dy: 1) }.filter { !$0.isEmpty }
            if let texto = pagina.string {
                let cadena = texto as NSString
                var debajo = false
                cadena.enumerateSubstrings(in: NSRange(location: 0, length: cadena.length),
                                           options: .byComposedCharacterSequences) { letra, rango, _, parar in
                    guard let letra, !letra.allSatisfy(\.isWhitespace),
                          let caja = pagina.selection(for: rango)?.bounds(for: pagina), !caja.isEmpty else { return }
                    let centro = CGPoint(x: caja.midX, y: caja.midY)
                    if interiores.contains(where: { $0.contains(centro) }) { debajo = true; parar.pointee = true }
                }
                if debajo { throw ErrorCensura.quedaDebajo(pagina: indice + 1) }
            }
            if !pagina.annotations.isEmpty { throw ErrorCensura.quedaDebajo(pagina: indice + 1) }
            try comprobarNegro(pagina, numero: indice + 1, rects: interiores)
        }
        for indice in 0..<documento.pageCount {
            guard let pagina = documento.page(at: indice) else { continue }
            for texto in [pagina.string ?? ""] + pagina.annotations.flatMap(textos(de:)) {
                if let encontrado = primera(vigilados, en: texto) {
                    throw ErrorCensura.quedaTexto(encontrado, pagina: indice + 1)
                }
            }
        }
        var otros = (documento.documentAttributes ?? [:]).values.map { "\($0)" }
        var pendientes = documento.outlineRoot.map { [$0] } ?? []
        while let item = pendientes.popLast() {
            otros.append(item.label ?? "")
            pendientes += (0..<item.numberOfChildren).compactMap { item.child(at: $0) }
        }
        for texto in otros {
            if let encontrado = primera(vigilados, en: texto) { throw ErrorCensura.quedaTexto(encontrado, pagina: 0) }
        }
    }

    /// El centro de cada rectángulo tiene que salir negro.
    private static func comprobarNegro(_ pagina: PDFPage, numero: Int, rects: [CGRect]) throws {
        let ppp = 36
        let escala = CGFloat(ppp) / 72
        let imagen = try Conversiones.renderizar(pagina, numero: numero, ppp: ppp)
        guard let espacio = CGColorSpace(name: CGColorSpace.sRGB),
              let contexto = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8,
                                       bytesPerRow: imagen.width * 4, space: espacio,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let datos = contexto.data
        else { throw ErrorCensura.noSeEscribe("página \(numero)") }
        contexto.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
        let pixeles = datos.bindMemory(to: UInt8.self, capacity: imagen.width * imagen.height * 4)
        for rect in rects {
            let x = min(imagen.width - 1, max(0, Int(rect.midX * escala)))
            // Las filas van de arriba abajo.
            let y = min(imagen.height - 1, max(0, imagen.height - 1 - Int(rect.midY * escala)))
            let i = (y * imagen.width + x) * 4
            let brillo = (Int(pixeles[i]) + Int(pixeles[i + 1]) + Int(pixeles[i + 2])) / 3
            if brillo > 60 { throw ErrorCensura.quedaDebajo(pagina: numero) }
        }
    }

    // MARK: Utilidades

    /// Tamaño de la página tal como se ve (caja de recorte, con el giro).
    static func tamanoVisible(_ pagina: PDFPage) -> CGSize {
        let caja = pagina.bounds(for: .cropBox)
        return pagina.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
    }

    /// La resolución pedida, o menos si la página es tan grande que no cabe.
    static func pppQueCabe(_ pagina: PDFPage, maximo: Int) -> Int {
        let base = Conversiones.pixeles(de: pagina, ppp: 72)
        let puntos = Double(max(1, base.ancho * base.alto))
        let limite = Int((Double(Conversiones.maximoPixeles) / puntos).squareRoot() * 72)
        return max(36, min(maximo, limite))
    }
}
