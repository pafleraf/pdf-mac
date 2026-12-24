import AppKit
import PDFKit

/// Errores de «Subrayar y comentar», con el texto que ve el usuario.
enum ErrorAnotaciones: LocalizedError, Equatable {
    case sinCambios
    case noPermite(String)
    case noCoincide(pagina: Int)

    var errorDescription: String? {
        switch self {
        case .sinCambios: "No hay cambios que guardar."
        case let .noPermite(nombre): "«\(nombre)» no permite añadir comentarios. Con «Proteger con contraseña» puedes quitarle los límites, si sabes la contraseña de permisos."
        case let .noCoincide(pagina): "Al comprobar el archivo guardado, las marcas de la página \(pagina) no coinciden. No se ha guardado."
        }
    }
}

/// Un color en sRGB, para guardarlo sin depender de AppKit.
struct Tinta: Equatable, Hashable, Sendable {
    var rojo, verde, azul: Double

    init(_ rojo: Double, _ verde: Double, _ azul: Double) { (self.rojo, self.verde, self.azul) = (rojo, verde, azul) }

    init(_ color: NSColor?) {
        guard let c = color?.usingColorSpace(.sRGB) else { self.init(0.5, 0.5, 0.5); return }
        self.init(c.redComponent, c.greenComponent, c.blueComponent)
    }

    var color: NSColor { NSColor(srgbRed: rojo, green: verde, blue: azul, alpha: 1) }

    /// Iguales a la vista: el PDF guarda los colores redondeados.
    func parecida(a otra: Tinta) -> Bool {
        abs(rojo - otra.rojo) < 0.02 && abs(verde - otra.verde) < 0.02 && abs(azul - otra.azul) < 0.02
    }
}

/// Los cinco colores. Al resaltar van claros, para que se lea el texto de
/// debajo; las líneas y las notas los llevan fuertes.
enum ColorMarca: String, CaseIterable, Identifiable, Sendable {
    case amarillo, verde, azul, rosa, rojo
    var id: Self { self }

    var nombre: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    func tinta(_ tipo: Anotacion.Tipo) -> Tinta {
        let claro = tipo == .resaltado || tipo == .nota
        return switch self {
        case .amarillo: claro ? Tinta(1, 0.87, 0.25) : Tinta(0.85, 0.62, 0)
        case .verde: claro ? Tinta(0.62, 0.90, 0.48) : Tinta(0.13, 0.60, 0.20)
        case .azul: claro ? Tinta(0.55, 0.80, 1) : Tinta(0.05, 0.40, 0.90)
        case .rosa: claro ? Tinta(1, 0.67, 0.84) : Tinta(0.88, 0.20, 0.55)
        case .rojo: claro ? Tinta(1, 0.58, 0.52) : Tinta(0.85, 0.13, 0.11)
        }
    }

    init?(_ tinta: Tinta, tipo: Anotacion.Tipo) {
        guard let c = Self.allCases.first(where: { $0.tinta(tipo).parecida(a: tinta) }) else { return nil }
        self = c
    }
}

/// Una marca del PDF: texto resaltado, subrayado o tachado, o una nota.
struct Anotacion: Identifiable, Equatable, Sendable {
    enum Tipo: Equatable, Hashable, Sendable {
        case resaltado, subrayado, tachado, nota
        /// De otro programa y de otra clase (dibujo, texto libre…): aquí solo se puede borrar.
        case otra(String)

        var nombre: String {
            switch self {
            case .resaltado: "Resaltado"
            case .subrayado: "Subrayado"
            case .tachado: "Tachado"
            case .nota: "Nota"
            case .otra("FreeText"): "Texto añadido"
            case .otra("Ink"): "Dibujo a mano"
            case .otra("Stamp"): "Sello"
            case .otra("Squiggly"): "Subrayado ondulado"
            case .otra("Line"), .otra("PolyLine"): "Línea"
            case .otra("Square"), .otra("Circle"), .otra("Polygon"): "Figura"
            case .otra("FileAttachment"): "Archivo adjunto"
            case .otra: "Otra marca"
            }
        }

        var simbolo: String {
            switch self {
            case .resaltado: "highlighter"
            case .subrayado: "underline"
            case .tachado: "strikethrough"
            case .nota: "note.text"
            case .otra: "scribble"
            }
        }

        /// Se le puede cambiar el color y el comentario.
        var editable: Bool { if case .otra = self { false } else { true } }

        fileprivate var subtipo: PDFAnnotationSubtype? {
            switch self {
            case .resaltado: .highlight
            case .subrayado: .underline
            case .tachado: .strikeOut
            case .nota: .text
            case .otra: nil
            }
        }

        fileprivate init(_ nombre: String) {
            self = switch nombre {
            case "Highlight": .resaltado
            case "Underline": .subrayado
            case "StrikeOut": .tachado
            case "Text": .nota
            default: .otra(nombre)
            }
        }
    }

    /// Una línea de texto marcada: sus cuatro esquinas en la página, en el orden
    /// en que se lee (arriba izquierda, arriba derecha, abajo izquierda, abajo
    /// derecha). En una página girada no coincide con el de sus coordenadas.
    struct Linea: Equatable, Hashable, Sendable {
        var esquinas: [CGPoint]

        init(esquinas: [CGPoint]) { self.esquinas = esquinas }

        /// Hacia dónde se lee el texto en la página tal como se ve.
        enum Sentido { case normal, arriba, abajo }

        init(_ marco: CGRect, en pagina: PDFPage, sentido: Sentido = .normal) {
            let t = pagina.transform(for: .cropBox), v = marco.applying(t).standardized, vuelta = t.inverted()
            let ai = CGPoint(x: v.minX, y: v.maxY), ad = CGPoint(x: v.maxX, y: v.maxY)
            let bi = CGPoint(x: v.minX, y: v.minY), bd = CGPoint(x: v.maxX, y: v.minY)
            let orden = switch sentido {
            case .normal: [ai, ad, bi, bd]
            case .arriba: [bi, ai, bd, ad]
            case .abajo: [ad, bd, ai, bi]
            }
            esquinas = orden.map { $0.applying(vuelta) }
        }

        /// Un renglón tumbado (una página girada a mano, una cabecera en vertical)
        /// se subraya por el lado de abajo de sus letras.
        fileprivate static func sentido(_ linea: PDFSelection, en pagina: PDFPage) -> Sentido {
            let t = pagina.transform(for: .cropBox), v = linea.bounds(for: pagina).applying(t).standardized
            guard v.height > v.width * 1.5, linea.numberOfTextRanges(on: pagina) > 0 else { return .normal }
            let rango = linea.range(at: 0, on: pagina)
            guard rango.length > 1,
                  let a = pagina.selection(for: NSRange(location: rango.location, length: 1))?.bounds(for: pagina).applying(t).standardized,
                  let b = pagina.selection(for: NSRange(location: NSMaxRange(rango) - 1, length: 1))?.bounds(for: pagina).applying(t).standardized,
                  abs(b.midY - a.midY) > abs(b.midX - a.midX) else { return .normal }
            return b.midY > a.midY ? .arriba : .abajo
        }

        var marco: CGRect {
            let x = esquinas.map(\.x), y = esquinas.map(\.y)
            guard let a = x.min(), let b = x.max(), let c = y.min(), let d = y.max() else { return .zero }
            return CGRect(x: a, y: c, width: b - a, height: d - c)
        }

        /// Solo la franja central, para no coger letras de las líneas vecinas. Va por
        /// el rectángulo: cada programa pone las esquinas en un orden.
        fileprivate func centro(en pagina: PDFPage) -> CGRect {
            let t = pagina.transform(for: .cropBox), v = marco.applying(t).standardized
            let franja = v.height > v.width * 1.5 ? v.insetBy(dx: v.width * 0.4, dy: 0) : v.insetBy(dx: 0, dy: v.height * 0.4)
            return franja.applying(t.inverted()).standardized
        }
    }

    /// «p0-3» si ya estaba en el PDF (página y puesto); si es nueva, un UUID.
    let id: String
    /// Desde 0.
    var pagina: Int
    var tipo: Tipo
    var lineas: [Linea] = []
    var marco: CGRect
    var tinta: Tinta
    /// El texto que tiene debajo.
    var texto = ""
    var comentario = ""
    var autor = ""
    var fecha: Date?
    /// La marca a la que contesta, si es una respuesta de otro programa.
    var respondeA: String?

    static let ladoNota: CGFloat = 24

    func contiene(_ punto: CGPoint) -> Bool {
        lineas.isEmpty ? marco.contains(punto) : lineas.contains { $0.marco.insetBy(dx: -1, dy: -1).contains(punto) }
    }

    /// Una nota con la esquina de arriba en el punto elegido, sin salirse de la página.
    static func nota(en punto: CGPoint, de pagina: PDFPage, numero: Int, tinta: Tinta, autor: String) -> Anotacion {
        let caja = pagina.bounds(for: .cropBox), l = ladoNota
        let x = min(max(punto.x - l / 2, caja.minX), max(caja.minX, caja.maxX - l))
        let y = min(max(punto.y - l / 2, caja.minY), max(caja.minY, caja.maxY - l))
        return Anotacion(id: UUID().uuidString, pagina: numero, tipo: .nota, marco: CGRect(x: x, y: y, width: l, height: l),
                         tinta: tinta, autor: autor, fecha: Date())
    }

    /// Una marca por cada página de la selección, con todas sus líneas.
    static func marcar(_ seleccion: PDFSelection, en documento: PDFDocument, tipo: Tipo, tinta: Tinta, autor: String) -> [Anotacion] {
        var salida: [Anotacion] = []
        for linea in seleccion.selectionsByLine() {
            let texto = (linea.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pagina = linea.pages.first, !texto.isEmpty else { continue }
            let marco = linea.bounds(for: pagina)
            guard marco.width > 0, marco.height > 0 else { continue }
            let nueva = Linea(marco, en: pagina, sentido: Linea.sentido(linea, en: pagina)), numero = documento.index(for: pagina)
            if let i = salida.firstIndex(where: { $0.pagina == numero }) {
                salida[i].lineas.append(nueva)
                salida[i].marco = salida[i].marco.union(nueva.marco)
                salida[i].texto += " " + texto
            } else {
                salida.append(Anotacion(id: UUID().uuidString, pagina: numero, tipo: tipo, lineas: [nueva], marco: nueva.marco,
                                        tinta: tinta, texto: texto, autor: autor, fecha: Date()))
            }
        }
        return salida
    }
}

extension [Anotacion] {
    /// Quita una marca y las respuestas que cuelgan de ella: si se quedaran, el
    /// comentario borrado seguiría dentro del archivo.
    mutating func quitar(_ ids: Set<String>) {
        var fuera = ids
        while true {
            let mas = filter { $0.respondeA.map(fuera.contains) == true && !fuera.contains($0.id) }.map(\.id)
            if mas.isEmpty { break }
            fuera.formUnion(mas)
        }
        removeAll { fuera.contains($0.id) }
    }

    /// Por página y de arriba abajo, tal como se ven. Cada respuesta, detrás de su marca.
    func enOrden(_ documento: PDFDocument) -> [Anotacion] {
        func sitio(_ a: Anotacion) -> (Int, CGFloat, CGFloat) {
            guard let p = documento.page(at: a.pagina) else { return (a.pagina, 0, 0) }
            let v = (a.lineas.first?.marco ?? a.marco).applying(p.transform(for: .cropBox)).standardized
            return (a.pagina, -v.maxY, v.minX)
        }
        let ids = Set(map(\.id))
        let raices = filter { $0.respondeA.map(ids.contains) != true }.map { ($0, sitio($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
        var salida: [Anotacion] = [], vistas: Set<String> = []
        func poner(_ a: Anotacion) {
            guard vistas.insert(a.id).inserted else { return }
            salida.append(a)
            for r in self where r.respondeA == a.id { poner(r) }
        }
        raices.forEach(poner)
        // Respuestas que se contestan en círculo: no deberían existir, pero no se pierden.
        forEach(poner)
        return salida
    }
}

/// Un PDF abierto y las marcas que tiene puestas. Sirve igual para la pantalla
/// que para guardar: se le da la lista entera y cambia solo lo que haga falta.
final class LienzoAnotaciones {
    let documento: PDFDocument
    private(set) var puestas: [Anotacion]
    /// Las de PDFKit, también las quitadas: así deshacer devuelve la misma.
    private var vivas: [String: PDFAnnotation] = [:]

    /// El de la pantalla no lleva los comentarios, que están en el panel. Si los
    /// llevara, PDFKit pondría sus ventanitas y se podría escribir en ellas sin
    /// que la lista se enterase. Tampoco deja rellenar los campos de un formulario.
    private let enPantalla: Bool

    init(_ documento: PDFDocument, enPantalla: Bool = false) {
        self.documento = documento
        self.enPantalla = enPantalla
        puestas = []
        for i in 0..<documento.pageCount {
            guard let pagina = documento.page(at: i) else { continue }
            let respuestas = Self.respuestas(pagina)
            for (n, a) in pagina.annotations.enumerated() {
                let clase = a.type ?? ""
                guard !["Link", "Widget", "Popup", ""].contains(clase) else { continue }
                let id = "p\(i)-\(n)", tipo = Anotacion.Tipo(clase)
                let lineas = Self.lineas(a)
                let texto = lineas.compactMap { pagina.selection(for: $0.centro(en: pagina))?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }
                puestas.append(Anotacion(
                    id: id, pagina: i, tipo: tipo, lineas: lineas, marco: a.bounds, tinta: Tinta(a.color as NSColor?),
                    texto: texto.filter { !$0.isEmpty }.joined(separator: " "),
                    comentario: a.contents ?? "", autor: a.userName ?? "", fecha: a.modificationDate,
                    respondeA: respuestas[n].map { "p\(i)-\($0)" }))
                vivas[id] = a
            }
            guard enPantalla else { continue }
            for a in pagina.annotations {
                switch a.type {
                case "Widget": a.isReadOnly = true
                case "Popup": pagina.removeAnnotation(a)
                case "Link", "FreeText": break
                default:
                    a.popup = nil
                    a.contents = nil
                }
            }
        }
    }

    convenience init(_ url: URL, enPantalla: Bool = false) throws {
        let documento = try OperacionesPDF.abrir(url)
        // Si su dueño no deja comentar, PDFKit no pone las marcas y no avisa.
        guard documento.allowsCommenting else { throw ErrorAnotaciones.noPermite(url.lastPathComponent) }
        self.init(documento, enPantalla: enPantalla)
    }

    /// Deja el documento con estas marcas. Devuelve las páginas que cambian.
    @discardableResult
    func mostrar(_ nuevas: [Anotacion]) -> Set<Int> {
        let antes = Dictionary(uniqueKeysWithValues: puestas.map { ($0.id, $0) })
        let ahora = Set(nuevas.map(\.id))
        var paginas: Set<Int> = []
        for vieja in puestas where !ahora.contains(vieja.id) {
            guard let a = vivas[vieja.id], let p = documento.page(at: vieja.pagina) else { continue }
            if let ventana = a.popup { p.removeAnnotation(ventana) }
            p.removeAnnotation(a)
            paginas.insert(vieja.pagina)
        }
        for n in nuevas where antes[n.id] != n {
            guard let p = documento.page(at: n.pagina) else { continue }
            let a = vivas[n.id] ?? Self.crear(n)
            vivas[n.id] = a
            let vieja = antes[n.id]
            if n.tipo.editable {
                if Tinta(a.color as NSColor?) != n.tinta, vieja?.tinta != n.tinta { a.color = n.tinta.color }
                if !enPantalla, (a.contents ?? "") != n.comentario {
                    a.contents = n.comentario.isEmpty ? nil : n.comentario
                    // El mismo comentario con formato: se quedaría el texto de antes.
                    a.removeValue(forAnnotationKey: PDFAnnotationKey(rawValue: "/RC"))
                }
                if a.modificationDate != n.fecha { a.modificationDate = n.fecha }
            }
            if vieja == nil { p.addAnnotation(a) }
            paginas.insert(n.pagina)
        }
        puestas = nuevas
        return paginas
    }

    private static func crear(_ n: Anotacion) -> PDFAnnotation {
        // Con margen, para que las esquinas redondeadas y el trazo no se corten.
        let marco = n.lineas.isEmpty ? n.marco : n.marco.insetBy(dx: -3, dy: -3)
        let a = PDFAnnotation(bounds: marco, forType: n.tipo.subtipo ?? .text, withProperties: nil)
        a.color = n.tinta.color
        a.userName = n.autor.isEmpty ? nil : n.autor
        a.modificationDate = n.fecha
        if n.lineas.isEmpty {
            a.iconType = .note
        } else {
            a.quadrilateralPoints = n.lineas.flatMap(\.esquinas).map { NSValue(point: NSPoint(x: $0.x - marco.minX, y: $0.y - marco.minY)) }
        }
        return a
    }

    private static func lineas(_ a: PDFAnnotation) -> [Anotacion.Linea] {
        let puntos = (a.quadrilateralPoints ?? []).map { CGPoint(x: $0.pointValue.x + a.bounds.minX, y: $0.pointValue.y + a.bounds.minY) }
        return stride(from: 0, to: puntos.count - puntos.count % 4, by: 4).map { Anotacion.Linea(esquinas: Array(puntos[$0..<$0 + 4])) }
    }

    /// De cada marca que contesta a otra, a cuál. PDFKit no lo dice: se mira en
    /// la lista de la página, que va en el mismo orden.
    private static func respuestas(_ pagina: PDFPage) -> [Int: Int] {
        var lista: CGPDFArrayRef?
        guard let d = pagina.pageRef?.dictionary, CGPDFDictionaryGetArray(d, "Annots", &lista), let lista,
              CGPDFArrayGetCount(lista) == pagina.annotations.count else { return [:] }
        let marcas = (0..<CGPDFArrayGetCount(lista)).map { i -> CGPDFDictionaryRef? in
            var m: CGPDFDictionaryRef?
            return CGPDFArrayGetDictionary(lista, i, &m) ? m : nil
        }
        var salida: [Int: Int] = [:]
        for (i, m) in marcas.enumerated() {
            var a: CGPDFDictionaryRef?
            if let m, CGPDFDictionaryGetDictionary(m, "IRT", &a), let a, let j = marcas.firstIndex(of: a), j != i { salida[i] = j }
        }
        return salida
    }
}

enum Anotaciones {
    struct Resultado: Equatable, Sendable {
        var destino: URL
        var marcas: Int
        /// Lo que se ha perdido al guardar, si se ha perdido algo.
        var avisos: [String]
    }

    /// Guarda una copia del original con estas marcas, y la vuelve a leer para comprobarla.
    static func guardar(_ marcas: [Anotacion], de origen: URL, en destino: URL) throws -> Resultado {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let lienzo = try LienzoAnotaciones(origen)
        guard lienzo.puestas.sorted(by: { $0.id < $1.id }) != marcas.sorted(by: { $0.id < $1.id }) else { throw ErrorAnotaciones.sinCambios }
        let antes = try Perdidas.Ficha(origen)
        lienzo.mostrar(marcas)

        // Aparte hasta comprobarla: si algo no cuadra, no queda nada en la carpeta.
        let carpeta = try Compresor.carpetaTemporal(junto: destino)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let temporal = carpeta.appendingPathComponent("anotado.pdf")
        try OperacionesPDF.guardar(lienzo.documento, en: temporal)
        try comprobar(temporal, marcas: marcas)
        let avisos = Perdidas.avisos(antes, try Perdidas.Ficha(temporal), texto: antes.texto, notas: false)
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return Resultado(destino: destino, marcas: marcas.count, avisos: avisos)
    }

    private static func comprobar(_ url: URL, marcas: [Anotacion]) throws {
        let guardadas = try LienzoAnotaciones(url).puestas
        for pagina in Set((marcas + guardadas).map(\.pagina)).sorted() {
            // El orden dentro de la página no importa.
            func clave(_ a: Anotacion) -> String { "\(a.tipo.nombre)|\(a.comentario)|\(a.lineas.count)" }
            guard marcas.filter({ $0.pagina == pagina }).map(clave).sorted() == guardadas.filter({ $0.pagina == pagina }).map(clave).sorted() else {
                throw ErrorAnotaciones.noCoincide(pagina: pagina + 1)
            }
        }
    }

    /// Las páginas en las que no hay texto que marcar (escaneos sin OCR).
    static func paginasSinTexto(_ documento: PDFDocument) -> Int {
        (0..<documento.pageCount).count { (documento.page(at: $0)?.numberOfCharacters ?? 0) == 0 }
    }

    // MARK: Lista

    static func markdown(_ marcas: [Anotacion], titulo: String) -> String {
        var salida = "# Marcas de \(titulo)\n", pagina = -1
        for m in marcas {
            if m.pagina != pagina {
                pagina = m.pagina
                salida += "\n## Página \(pagina + 1)\n\n"
            }
            let sangria = m.respondeA == nil ? "" : "  "
            var linea = "\(sangria)- **\(m.respondeA == nil ? m.tipo.nombre : "Respuesta")**"
            if !m.autor.isEmpty { linea += " (\(Texto.escapar(m.autor.enUnaLinea)))" }
            if !m.texto.isEmpty { linea += ": «\(Texto.escapar(m.texto.enUnaLinea))»" }
            salida += linea + "\n"
            let parrafos = m.comentario.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !parrafos.isEmpty { salida += "\n" + parrafos.map { "\(sangria)  \(Texto.escaparInicio(Texto.escapar($0)))" }.joined(separator: "\n\n") + "\n\n" }
        }
        return salida.replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }

    static func csv(_ marcas: [Anotacion]) -> Data {
        let fecha = Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian))
        let cabecera = ["Página", "Tipo", "Texto marcado", "Comentario", "Autor", "Fecha"]
        return GuardarTablas.csv([cabecera.map(ValorCelda.texto)] + marcas.map { m in
            [.numero(Decimal(m.pagina + 1), FormatoNumero()), .texto(m.respondeA == nil ? m.tipo.nombre : "Respuesta"),
             .texto(m.texto), .texto(m.comentario), .texto(m.autor), .texto(m.fecha.map { $0.formatted(fecha) } ?? "")]
        })
    }
}

private extension String {
    var enUnaLinea: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
