import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Errores de «PDF a Word», con el texto que ve el usuario.
enum ErrorWord: LocalizedError, Equatable {
    case sinContenido(String)
    case noSeEscribe(String)
    case noCoincide(String)
    case demasiadoGrande

    var errorDescription: String? {
        switch self {
        case let .sinContenido(nombre): "No se ha encontrado texto ni imágenes en «\(nombre)»."
        case let .noSeEscribe(nombre): "No se pudo guardar «\(nombre)»."
        case let .noCoincide(que): "Al comprobar el documento guardado no coincide \(que). No se ha guardado."
        case .demasiadoGrande: "Las imágenes ocupan más de 2 GB. Divide el PDF y conviértelo por partes."
        }
    }
}

struct OpcionesWord: Equatable, Sendable {
    /// Quita los encabezados, pies y logotipos que salen en casi todas las páginas.
    var quitarRepetidos = true
    /// Cada página del PDF empieza en una hoja nueva.
    var respetarPaginas = false
}

struct ResultadoWord: Equatable, Sendable {
    var documento: DocumentoWord
    var paginas: Int
    /// Páginas escaneadas, con el texto reconocido.
    var reconocidas = 0
    var quitados = 0
    /// Gráficos hechos con líneas que van como imagen.
    var dibujos = 0
    var omitidos = 0
    var fondos = 0
    var ilegibles = 0

    /// Lo que conviene revisar, o `nil`.
    var aviso: String? {
        var partes: [String] = []
        if reconocidas > 0 {
            partes.append(reconocidas == paginas ? "El texto sale del reconocimiento: revísalo, sobre todo las cifras."
                : "\(reconocidas == 1 ? "1 página está escaneada" : "\(reconocidas) páginas están escaneadas"): revisa su texto, sobre todo las cifras.")
        }
        if omitidos > 0 { partes.append(omitidos == 1 ? "Falta 1 dibujo hecho con líneas; su texto sí está." : "Faltan \(omitidos) dibujos hechos con líneas; su texto sí está.") }
        if fondos > 0 { partes.append(fondos == 1 ? "No se ha copiado la imagen de fondo de 1 página." : "No se han copiado las imágenes de fondo de \(fondos) páginas.") }
        if ilegibles > 0 { partes.append(ilegibles == 1 ? "1 imagen no se puede leer." : "\(ilegibles) imágenes no se pueden leer.") }
        return partes.isEmpty ? nil : partes.joined(separator: " ")
    }
}

/// Pasa un PDF a un documento de Word cómodo de editar. La lectura de las
/// páginas es la de «PDF a Markdown» y la unión de tablas, la de «Extraer tablas».
enum ConversorWord {
    static func convertir(_ origen: URL, opciones: OpcionesWord = OpcionesWord(),
                          progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> ResultadoWord {
        let (bloques, reconocidas, giros) = try await ConversorMarkdown.leerPaginas(origen, progreso: progreso)
        let documento = try OperacionesPDF.abrir(origen)
        let piezas = ExtractorTablas.piezas(bloques)
        var paginas = bloques, quitados = 0
        if opciones.quitarRepetidos { quitados = Escritor.quitarRepetidos(&paginas) }
        Escritor.asignarEncabezados(&paginas)
        // En un escaneo el tamaño es una estimación: una frase acabada en punto no es un título.
        for p in paginas.indices {
            for i in paginas[p].indices where paginas[p][i].reconocido && paginas[p][i].plano.hasSuffix(".") {
                if case .encabezado = paginas[p][i].tipo { paginas[p][i].tipo = .parrafo }
            }
        }

        var leidas: [PaginaWord] = []
        for i in paginas.indices {
            try Task.checkCancellation()
            autoreleasepool {
                guard let pagina = documento.page(at: i) else { return leidas.append(PaginaWord(tamano: CGSize(width: 595, height: 842), bloques: [])) }
                pagina.rotation += giros[i]
                let caja = pagina.bounds(for: .cropBox).applying(pagina.transform(for: .cropBox)).standardized
                let conTexto = !(pagina.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                leidas.append(PaginaWord(tamano: caja.size, bloques: paginas[i],
                                         dibujos: Dibujos.leer(pagina, numero: i + 1, bloques: paginas[i], conTexto: conTexto)))
            }
        }
        if opciones.quitarRepetidos { quitados += quitarImagenesRepetidas(&leidas) }

        let salida = Compositor.componer(leidas, piezas: piezas, titulo: origen.nombreSinExtension, respetarPaginas: opciones.respetarPaginas)
        guard salida.secciones.contains(where: { $0.bloques.contains { $0 != .salto } }) else { throw ErrorWord.sinContenido(origen.lastPathComponent) }
        let dibujos = leidas.map(\.dibujos)
        return ResultadoWord(documento: salida, paginas: leidas.count,
                             reconocidas: min(reconocidas, bloques.count { $0.contains(where: \.reconocido) }), quitados: quitados,
                             dibujos: dibujos.reduce(0) { $0 + $1.imagenes.count { $0.dibujo } }, omitidos: dibujos.reduce(0) { $0 + $1.omitidos },
                             fondos: dibujos.reduce(0) { $0 + $1.fondos }, ilegibles: dibujos.reduce(0) { $0 + $1.ilegibles })
    }

    /// El logotipo que sale arriba o abajo en casi todas las páginas.
    static func quitarImagenesRepetidas(_ paginas: inout [PaginaWord]) -> Int {
        guard paginas.count >= 3 else { return 0 }
        func clave(_ i: ImagenWord) -> String? {
            guard i.marco.minY >= 0.8 || i.marco.maxY <= 0.2 else { return nil }
            return "\(i.huella.base64EncodedString()) \(Int(i.marco.midX * 50)) \(Int(i.marco.midY * 50))"
        }
        let claves = paginas.map { $0.dibujos.imagenes.map(clave) }
        var cuenta: [String: Int] = [:]
        for p in claves { for c in Set(p.compactMap { $0 }) { cuenta[c, default: 0] += 1 } }
        let minimo = max(3, (paginas.count + 1) / 2)
        var quitadas = 0
        for p in paginas.indices {
            let quedan = zip(paginas[p].dibujos.imagenes, claves[p]).filter { _, c in c.map { cuenta[$0]! < minimo } ?? true }.map(\.0)
            quitadas += paginas[p].dibujos.imagenes.count - quedan.count
            paginas[p].dibujos.imagenes = quedan
        }
        return quitadas
    }

    /// Lo guarda junto al original (`informe.docx`, o `informe (2).docx` si ya existe).
    static func guardar(_ d: DocumentoWord, junto origen: URL) throws -> URL {
        let carpeta = origen.deletingLastPathComponent()
        let destino = Conversiones.libre(en: carpeta, base: origen.nombreSinExtension, extension: "docx")
        // Se escribe y se comprueba aparte: si algo no coincide, no queda nada.
        let temporal = carpeta.appendingPathComponent(".\(UUID().uuidString).docx")
        defer { try? FileManager.default.removeItem(at: temporal) }
        do {
            try ArchivoWord.escribir(d, en: temporal)
            try FileManager.default.moveItem(at: temporal, to: destino)
        } catch let error as ErrorWord {
            throw error
        } catch {
            throw ErrorWord.noSeEscribe(destino.lastPathComponent)
        }
        return destino
    }
}

/// Una página ya derecha, con sus bloques en orden de lectura.
struct PaginaWord: Sendable, Equatable {
    var tamano: CGSize
    var bloques: [BloqueMD]
    var dibujos = DibujosPagina()
}

// MARK: - De páginas a documento

struct Compositor {
    private var documento: DocumentoWord
    /// Tamaño del texto normal en el PDF.
    private var normal: CGFloat
    private var listas: [ListaWord] = []
    /// Por cuánto se multiplican las medidas (los PDF con páginas enormes se reducen).
    private var escala: CGFloat = 1

    static func componer(_ paginas: [PaginaWord], piezas: [PiezaTabla], titulo: String, respetarPaginas: Bool) -> DocumentoWord {
        var c = Compositor(paginas, titulo: titulo)
        c.montar(paginas, piezas: piezas, respetarPaginas: respetarPaginas)
        c.documento.listas = c.listas
        return c.documento
    }

    private init(_ paginas: [PaginaWord], titulo: String) {
        documento = DocumentoWord(titulo: titulo, secciones: [])
        // En los escaneos el tamaño es una estimación: no se usa.
        let fiables = paginas.map { $0.bloques.filter { !$0.reconocido } }
        normal = Escritor.tamanoNormal(fiables)
        if !(5...40).contains(normal) { normal = 0 }
        let ampliada = paginas.map { Self.escala($0.tamano) }.min() ?? 1
        if normal > 0 { documento.tamano = Self.medio(max(6, normal * ampliada)) }
        let letras = fiables.flatMap { $0 }.flatMap(\.letras).filter { !$0.letra.isWhitespace }
        if letras.count(where: \.serif) * 2 > letras.count { documento.fuente = "Times New Roman" }
        for nivel in 1...3 {
            let suyos = fiables.flatMap { $0 }.filter { $0.tipo == .encabezado(nivel) }
            let medida = Texto.mediana(suyos.map(\.tamano))
            let porDefecto = documento.tamano * [1.6, 1.3, 1.1][nivel - 1]
            documento.titulos[nivel - 1] = .init(tamano: Self.medio((6...96).contains(medida) ? medida * ampliada : porDefecto),
                                                 negrita: suyos.isEmpty || suyos.count(where: \.negrita) * 2 >= suyos.count)
        }
    }

    private static func medio(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }

    /// Word no admite papeles de más de 55,87 cm: se reducen a un A4.
    private static func escala(_ t: CGSize) -> CGFloat {
        let lado = max(t.width, t.height)
        return lado > 1584 ? 842 / lado : 1
    }

    // MARK: Páginas

    private mutating func montar(_ paginas: [PaginaWord], piezas: [PiezaTabla], respetarPaginas: Bool) {
        let tablas = ExtractorTablas.tablas(piezas, unir: !respetarPaginas)
        var grupos: [[Int]] = []
        for i in paginas.indices {
            if let ultimo = grupos.last?.last {
                let a = paginas[ultimo].tamano, b = paginas[i].tamano
                if abs(a.width - b.width) < 3, abs(a.height - b.height) < 3 {
                    grupos[grupos.count - 1].append(i)
                    continue
                }
            }
            grupos.append([i])
        }
        for grupo in grupos {
            escala = Self.escala(paginas[grupo[0]].tamano)
            var seccion = Self.margenes(grupo.map { paginas[$0] }, escala: escala)
            for i in grupo {
                var nuevos = bloques(paginas[i], numero: i, piezas: piezas, tablas: tablas, hueco: seccion.hueco)
                if respetarPaginas, i != grupo[0] {
                    seccion.bloques.append(.salto)
                } else if case let .parrafo(a)? = seccion.bloques.last, case let .parrafo(b)? = nuevos.first, let junto = Self.unir(a, b) {
                    // Una frase partida entre dos páginas.
                    seccion.bloques[seccion.bloques.count - 1] = .parrafo(junto)
                    nuevos.removeFirst()
                }
                seccion.bloques += nuevos
            }
            while seccion.bloques.last == .salto { seccion.bloques.removeLast() }
            documento.secciones.append(seccion)
        }
    }

    /// Los márgenes del PDF, sin pasarse de estrechos ni de anchos.
    static func margenes(_ paginas: [PaginaWord], escala: CGFloat) -> SeccionWord {
        let tamano = paginas[0].tamano
        let marcos = paginas.flatMap { p in p.bloques.map(\.marco) + p.dibujos.imagenes.map(\.marco) }
        var s = SeccionWord(papel: CGSize(width: tamano.width * escala, height: tamano.height * escala))
        let tope = min(s.papel.width, s.papel.height) * 0.14
        func margen(_ fraccion: CGFloat, _ lado: CGFloat) -> CGFloat { min(max(fraccion * lado, min(36, tope)), min(85, tope)) }
        if !marcos.isEmpty {
            s.izquierda = margen(marcos.map(\.minX).min()!, s.papel.width)
            s.derecha = margen(1 - marcos.map(\.maxX).max()!, s.papel.width)
            s.arriba = margen(1 - marcos.map(\.maxY).max()!, s.papel.height)
            s.abajo = margen(marcos.map(\.minY).min()!, s.papel.height)
        } else {
            (s.izquierda, s.derecha, s.arriba, s.abajo) = (tope, tope, tope, tope)
        }
        return s
    }

    static func unir(_ a: ParrafoWord, _ b: ParrafoWord) -> ParrafoWord? {
        guard a.estilo == .normal, b.estilo == .normal, a.alineacion == .izquierda, b.alineacion == .izquierda,
              let fin = a.texto.last, fin.isLetter || fin == "," || fin == "-" || fin.isNumber, b.texto.first?.isLowercase == true,
              let ultimo = a.trozos.last, let primero = b.trozos.first, ultimo.tamano == primero.tamano else { return nil }
        var junto = a
        if fin == "-", a.texto.dropLast().last?.isLetter == true {
            junto.trozos[junto.trozos.count - 1].texto.removeLast()
        } else {
            junto.trozos[junto.trozos.count - 1].texto += " "
        }
        for t in b.trozos { Self.anadir(t, a: &junto.trozos) }
        return junto
    }

    private mutating func bloques(_ p: PaginaWord, numero: Int, piezas: [PiezaTabla], tablas: [TablaExtraida], hueco: CGSize) -> [BloqueWord] {
        // Las imágenes entran en el orden de lectura como un bloque más.
        let quedan = p.bloques.enumerated().filter { !p.dibujos.tapados.contains($0.offset) }.map(\.element)
        var todos = quedan
        for i in p.dibujos.imagenes.indices { todos.append(BloqueMD(tipo: .parrafo, texto: "\u{FFFC}\(i)", marco: p.dibujos.imagenes[i].marco)) }
        var salida: [BloqueWord] = [], vistas = 0
        var anterior: BloqueMD?
        for b in p.dibujos.imagenes.isEmpty ? quedan : Orden.lectura(todos) {
            if b.texto.hasPrefix("\u{FFFC}"), b.plano.isEmpty, let i = Int(b.texto.dropFirst()) {
                let imagen = p.dibujos.imagenes[i]
                vistas += 1
                let ancho = imagen.tamano.width * escala, alto = imagen.tamano.height * escala
                let ajuste = min(1, hueco.width / ancho, (hueco.height - 24) / alto)
                let lado: ParrafoWord.Alineacion = abs(imagen.marco.midX - 0.5) < 0.06 ? .centro : imagen.marco.minX > 0.5 ? .derecha : .izquierda
                salida.append(.imagen(imagen, tamano: CGSize(width: ancho * ajuste, height: alto * ajuste), alineacion: lado,
                                      descripcion: "\(imagen.dibujo ? "Gráfico" : "Imagen") \(vistas) de la página \(numero + 1) del PDF"))
                anterior = nil
                continue
            }
            switch b.tipo {
            case .tabla:
                guard let n = piezas.firstIndex(where: { $0.pagina == numero && $0.marco == b.marco }),
                      let t = tablas.first(where: { $0.piezas.first == n }) else { continue }
                salida.append(.tabla(tabla(t, piezas: piezas, pagina: p.tamano, hueco: hueco)))
            case .lista:
                salida += lista(b)
            case .parrafo, .encabezado:
                guard let nuevo = parrafo(b, en: quedan) else { continue }
                if let a = anterior, case let .parrafo(previo)? = salida.last, Self.sigue(a, b, en: quedan), let junto = Self.unir(previo, nuevo) {
                    salida[salida.count - 1] = .parrafo(junto)
                } else {
                    salida.append(.parrafo(nuevo))
                }
                anterior = b
                continue
            }
            anterior = nil
        }
        return salida
    }

    /// Vision a veces parte un párrafo en líneas sueltas: es el mismo si van una
    /// debajo de otra, sin hueco, y la de arriba no se corta antes de tiempo.
    static func sigue(_ a: BloqueMD, _ b: BloqueMD, en vecinos: [BloqueMD]) -> Bool {
        let linea = min(a.marco.height / CGFloat(max(1, lineas(a.letras).count)), b.marco.height / CGFloat(max(1, lineas(b.letras).count)))
        let borde = vecinos.filter { $0.tabla == nil && abs($0.marco.minX - a.marco.minX) < 0.02 }.map(\.marco.maxX).max() ?? a.marco.maxX
        let hueco = a.marco.minY - b.marco.maxY
        // Si la primera palabra de abajo cabía arriba, el salto es del autor.
        let palabra = b.letras.prefix { !$0.letra.isWhitespace }.compactMap(\.extremos)
        let fin = lineas(a.letras).last.flatMap { $0.medida ? $0.maxX : nil } ?? a.marco.maxX
        var necesita = 0.15 * (borde - a.marco.minX)
        if let x = palabra.map(\.lowerBound).min(), let y = palabra.map(\.upperBound).max() { necesita = y - x + 0.015 }
        return abs(a.marco.minX - b.marco.minX) < 0.01 && hueco < 1.2 * linea && hueco > -linea
            && fin + necesita > borde && abs(a.tamano - b.tamano) < max(0.75, 0.2 * a.tamano)
    }

    // MARK: Texto

    /// La dirección de un enlace si Word la admite; una dirección rara impediría abrir el archivo.
    static func enlace(_ url: URL?) -> String? {
        guard let url, let esquema = url.scheme?.lowercased(), ["http", "https", "mailto", "tel", "ftp"].contains(esquema) else { return nil }
        let t = url.absoluteString
        guard t.count <= 2000, t.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) && !"\"<>\\^`{|}".unicodeScalars.contains($0) }) else { return nil }
        if ["http", "https", "ftp"].contains(esquema), url.host()?.isEmpty ?? true { return nil }
        return t
    }

    static func anadir(_ t: TrozoWord, a trozos: inout [TrozoWord]) {
        guard !t.texto.isEmpty else { return }
        if let u = trozos.last, u.negrita == t.negrita, u.cursiva == t.cursiva, u.enlace == t.enlace, u.tamano == t.tamano {
            trozos[trozos.count - 1].texto += t.texto
        } else {
            trozos.append(t)
        }
    }

    private func trozos(_ letras: [CaracterMD], titulo: Bool = false) -> [TrozoWord] {
        var salida: [TrozoWord] = []
        for c in letras {
            // Un espacio no cambia de estilo: va con lo anterior.
            if c.letra.isWhitespace, let u = salida.last {
                salida[salida.count - 1] = { var v = u; v.texto.append(c.letra); return v }()
                continue
            }
            var t = TrozoWord(texto: String(c.letra), cursiva: c.cursiva, enlace: Self.enlace(c.enlace))
            if !titulo {
                t.negrita = c.negrita
                if normal > 0, (4...96).contains(c.tamano), abs(c.tamano - normal) >= 0.75 { t.tamano = Self.medio(c.tamano * escala) }
            }
            Self.anadir(t, a: &salida)
        }
        // El espacio de detrás de un enlace no es parte de él.
        var limpios: [TrozoWord] = []
        for var t in salida {
            if t.enlace != nil, t.texto.last == " " {
                t.texto.removeLast()
                Self.anadir(t, a: &limpios)
                Self.anadir(TrozoWord(texto: " "), a: &limpios)
            } else {
                Self.anadir(t, a: &limpios)
            }
        }
        return limpios
    }

    /// Una línea del párrafo tal como estaba en la página.
    private struct Linea {
        var letras: [CaracterMD]
        var minX: CGFloat = 0, maxX: CGFloat = 0
        var y: CGFloat = 0
        var medida = false
    }

    private static func lineas(_ letras: [CaracterMD]) -> [Linea] {
        var salida: [Linea] = []
        for trozo in letras.split(whereSeparator: { $0.letra.isNewline }) where trozo.contains(where: { !$0.letra.isWhitespace }) {
            var l = Linea(letras: Array(trozo))
            let visibles = trozo.filter { !$0.letra.isWhitespace && $0.extremos != nil }
            if !visibles.isEmpty {
                l.medida = true
                l.minX = visibles.map { $0.extremos!.lowerBound }.min()!
                l.maxX = visibles.map { $0.extremos!.upperBound }.max()!
                l.y = Texto.mediana(visibles.map(\.centro.y))
            }
            if l.medida, let u = salida.last, u.medida, abs(u.y - l.y) < 0.003, l.minX >= u.maxX - 0.002 {
                // La misma línea, con texto de otro sitio por medio.
                var j = u
                j.letras.append(CaracterMD(letra: " ", indice: 0, centro: .zero, tamano: 0, negrita: false, cursiva: false, enlace: nil))
                j.letras += l.letras
                j.maxX = l.maxX
                salida[salida.count - 1] = j
            } else {
                salida.append(l)
            }
        }
        return salida
    }

    private func parrafo(_ b: BloqueMD, en vecinos: [BloqueMD]) -> ParrafoWord? {
        let lineas = Self.lineas(b.letras)
        guard !lineas.isEmpty else { return nil }
        var titulo: Int?
        if case let .encabezado(n) = b.tipo { titulo = n }
        // Un salto es del autor si la primera palabra de la línea siguiente cabía en esta.
        var borde = b.marco.maxX
        if lineas.count <= 3 {
            borde = vecinos.filter { $0.tabla == nil && abs($0.marco.minX - b.marco.minX) < 0.02 }.map(\.marco.maxX).max() ?? borde
        }
        let salto = CaracterMD(letra: "\n", indice: 0, centro: .zero, tamano: 0, negrita: false, cursiva: false, enlace: nil)
        var trozos: [TrozoWord] = [], tramo: [CaracterMD] = []
        func pasar() {
            for t in self.trozos(Texto.unirLineas(tramo), titulo: titulo != nil) { Self.anadir(t, a: &trozos) }
            tramo = []
        }
        for (n, l) in lineas.enumerated() {
            tramo += l.letras
            guard n + 1 < lineas.count else { break }
            let siguiente = lineas[n + 1]
            let palabra = siguiente.letras.drop { $0.letra.isWhitespace }.prefix { !$0.letra.isWhitespace }.compactMap(\.extremos)
            if titulo == nil, l.medida, let a = palabra.map(\.lowerBound).min(), let z = palabra.map(\.upperBound).max(),
               l.maxX + (z - a) + 0.02 < borde, l.letras.last(where: { !$0.letra.isWhitespace })?.letra != "-" {
                pasar()
                if !trozos.isEmpty { trozos[trozos.count - 1].texto += "\n" }
            } else {
                tramo.append(salto)
            }
        }
        pasar()
        guard trozos.contains(where: { !$0.texto.isEmpty }) else { return nil }
        return ParrafoWord(estilo: titulo.map { .titulo($0) } ?? .normal, trozos: trozos, alineacion: Self.alineacion(b, lineas, vecinos))
    }

    private static func alineacion(_ b: BloqueMD, _ lineas: [Linea], _ vecinos: [BloqueMD]) -> ParrafoWord.Alineacion {
        let izquierda = min(0.15, vecinos.map(\.marco.minX).min() ?? 0.15), derecha = max(0.85, vecinos.map(\.marco.maxX).max() ?? 0.85)
        let medidas = lineas.filter(\.medida)
        guard medidas.count == lineas.count || lineas.count == 1 else { return .izquierda }
        let tramos = medidas.isEmpty ? [(b.marco.minX, b.marco.maxX)] : medidas.map { ($0.minX, $0.maxX) }
        let minX = tramos.map(\.0).min()!, maxX = tramos.map(\.1).max()!
        let variadas = tramos.count == 1 || tramos.map(\.0).max()! - minX > 0.01
        let centros = tramos.map { ($0.0 + $0.1) / 2 }
        if variadas, minX > izquierda + 0.04, centros.allSatisfy({ abs($0 - 0.5) < 0.012 || abs($0 - (izquierda + derecha) / 2) < 0.012 }) { return .centro }
        // En una página a dos columnas, la de la derecha no está alineada a la derecha.
        let enColumna = vecinos.contains { $0.marco != b.marco && $0.marco.minX > 0.4 && abs($0.marco.minX - b.marco.minX) < 0.02 }
        if variadas, !enColumna, minX > 0.5, lineas.count <= 4, tramos.allSatisfy({ abs($0.1 - maxX) < 0.01 }), derecha - maxX < 0.02 { return .derecha }
        return .izquierda
    }

    // MARK: Listas

    private mutating func lista(_ b: BloqueMD) -> [BloqueWord] {
        func escrito(_ estilo: ParrafoWord.Estilo) -> [BloqueWord] {
            b.elementos.map { .parrafo(ParrafoWord(estilo: estilo, trozos: trozos($0.letras))) }
        }
        let marcas = b.elementos.map { $0.marca.trimmingCharacters(in: .whitespaces) }
        if marcas.allSatisfy({ !$0.contains { $0.isLetter || $0.isNumber } }) {
            if let n = listas.firstIndex(of: .vinetas) { return escrito(.lista(n)) }
            listas.append(.vinetas)
            return escrito(.lista(listas.count - 1))
        }
        if let l = Self.numeracion(marcas) {
            listas.append(l)
            return escrito(.lista(listas.count - 1))
        }
        // Una numeración que Word no contaría igual («1.2», «b» y luego «d») se deja escrita.
        return b.elementos.map { e in
            var t = trozos(e.letras)
            t.insert(TrozoWord(texto: e.marca.trimmingCharacters(in: .whitespaces) + "\t"), at: 0)
            return .parrafo(ParrafoWord(estilo: .marcado, trozos: t))
        }
    }

    static func numeracion(_ marcas: [String]) -> ListaWord? {
        var primera: (antes: String, despues: String, formato: String, valor: Int)?
        for (n, marca) in marcas.enumerated() {
            guard let m = marca.wholeMatch(of: /(\(?)(\d{1,4}|[a-z]|[A-Z])([.)ºª]?-?)/) else { return nil }
            let cuerpo = String(m.2)
            let formato = Int(cuerpo) != nil ? "decimal" : cuerpo.first!.isLowercase ? "lowerLetter" : "upperLetter"
            let valor = Int(cuerpo) ?? Int(cuerpo.lowercased().unicodeScalars.first!.value) - 96
            if let p = primera {
                guard p.antes == m.1, p.despues == m.3, p.formato == formato, valor == p.valor + n else { return nil }
            } else {
                primera = (String(m.1), String(m.3), formato, valor)
            }
        }
        return primera.map { ListaWord(formato: $0.formato, texto: "\($0.antes)%1\($0.despues)", inicio: $0.valor) }
    }

    // MARK: Tablas

    private func tabla(_ t: TablaExtraida, piezas: [PiezaTabla], pagina: CGSize, hueco: CGSize) -> TablaWord {
        let columnas = piezas[t.piezas[0]].celdas[0].count
        let valores = ConversorValores.convertir(t.filas.map { piezas[$0.pieza].celdas[$0.fila] })
        let lados = (0..<columnas).map { c in Self.lado(t.filas.dropFirst(valores.cabecera ? 1 : 0).compactMap { f in piezas[f.pieza].letras.isEmpty ? nil : piezas[f.pieza].letras[f.fila][c] }) }
        var filas: [[CeldaWord]] = []
        // Por columna, la celda combinada que sigue abierta hacia abajo.
        var abiertas = [CeldaMD?](repeating: nil, count: columnas), piezaAnterior = -1
        for (n, f) in t.filas.enumerated() {
            let p = piezas[f.pieza]
            if f.pieza != piezaAnterior { abiertas = Array(repeating: nil, count: columnas) }
            piezaAnterior = f.pieza
            var fila: [CeldaWord] = [], c = 0
            while c < columnas {
                let esta = CeldaMD(fila: f.fila, columna: c)
                var celda = CeldaWord()
                if let abierta = abiertas[c], p.cubiertas[esta] == abierta, p.celdas[f.fila][c].isEmpty {
                    celda.vertical = .sigue
                } else {
                    abiertas[c] = nil
                    // Hasta la última columna que cubre, si por medio no hay nada escrito.
                    var fin = c
                    for k in (c + 1)..<max(c + 1, columnas) {
                        if !p.celdas[f.fila][k].isEmpty { break }
                        if p.cubiertas[CeldaMD(fila: f.fila, columna: k)] == esta { fin = k }
                    }
                    celda.columnas = fin - c + 1
                    if celda.columnas == 1, n + 1 < t.filas.count, t.filas[n + 1].pieza == f.pieza, p.cubiertas[CeldaMD(fila: t.filas[n + 1].fila, columna: c)] == esta {
                        celda.vertical = .empieza
                        abiertas[c] = esta
                    }
                    for k in c...fin where k != c { abiertas[k] = nil }
                    let texto = p.celdas[f.fila][c]
                    let letras = p.letras.isEmpty ? [] : p.letras[f.fila][c]
                    let titulo = n == 0 && valores.cabecera
                    celda.trozos = Texto.plano(letras) == texto ? trozos(letras) : texto.isEmpty ? [] : [TrozoWord(texto: texto, negrita: titulo)]
                    if celda.columnas > 1 { celda.alineacion = .centro } else if let lado = lados[c] { celda.alineacion = lado } else if case .numero = valores.valores[n][c] { celda.alineacion = .derecha }
                }
                c += celda.columnas
                fila.append(celda)
            }
            filas.append(fila)
        }
        let p = piezas[t.piezas[0]]
        let partes = p.anchos.count == columnas ? p.anchos : Array(repeating: p.marco.width / CGFloat(columnas), count: columnas)
        let total = partes.reduce(0, +)
        let originales = partes.map { $0 / total * min(hueco.width, max(total * pagina.width * escala, CGFloat(columnas) * 24)) }
        return TablaWord(filas: filas, anchos: anchos(originales, filas, hueco: hueco.width), cabecera: valores.cabecera)
    }

    /// Hacia dónde está alineada una columna, por los bordes de sus celdas. `nil` si no se nota.
    static func lado(_ celdas: [[CaracterMD]]) -> ParrafoWord.Alineacion? {
        let tramos = celdas.compactMap { letras -> (CGFloat, CGFloat)? in
            let e = letras.filter { !$0.letra.isWhitespace }.compactMap(\.extremos)
            guard let a = e.map(\.lowerBound).min(), let b = e.map(\.upperBound).max() else { return nil }
            return (a, b)
        }
        func vaiven(_ v: [CGFloat]) -> CGFloat { (v.max() ?? 0) - (v.min() ?? 0) }
        guard tramos.count > 1, vaiven(tramos.map { $0.1 - $0.0 }) > 0.006 else { return nil }
        let izquierda = vaiven(tramos.map(\.0)), derecha = vaiven(tramos.map(\.1)), centro = vaiven(tramos.map { ($0.0 + $0.1) / 2 })
        if izquierda <= 0.004 { return .izquierda }
        if derecha <= 0.004 { return .derecha }
        return centro <= 0.004 ? .centro : nil
    }

    /// La letra del documento no ocupa lo mismo que la del PDF: las columnas se
    /// ensanchan para que no se parta lo que cabía en una línea, si hay sitio.
    private func anchos(_ originales: [CGFloat], _ filas: [[CeldaWord]], hueco: CGFloat) -> [CGFloat] {
        let normal = CTFontCreateWithName(documento.fuente as CFString, documento.tamano, nil)
        let gorda = CTFontCreateCopyWithSymbolicTraits(normal, documento.tamano, nil, .traitBold, .traitBold) ?? normal
        func medir(_ t: String, _ f: CTFont) -> CGFloat {
            let linea = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f]))
            return CTLineGetTypographicBounds(linea, nil, nil, nil)
        }
        var entero = originales, minimo = originales.map { _ in CGFloat(0) }
        for fila in filas {
            var c = 0
            for celda in fila {
                if celda.columnas == 1, !celda.texto.isEmpty {
                    let f = celda.trozos.contains(where: \.negrita) ? gorda : normal
                    let relativo = (celda.trozos.compactMap(\.tamano).max() ?? documento.tamano) / documento.tamano
                    // 10,8 puntos de márgenes de la celda y algo de holgura.
                    entero[c] = max(entero[c], medir(celda.texto, f) * relativo + 13)
                    let larga = celda.texto.split(separator: " ").max { $0.count < $1.count } ?? ""
                    minimo[c] = max(minimo[c], medir(String(larga), f) * relativo + 13)
                }
                c += celda.columnas
            }
        }
        // Lo que ya iba en varias líneas en el PDF puede seguir así.
        let suma = entero.reduce(0, +)
        if suma <= hueco { return entero }
        let base = zip(originales, minimo).map { max($0, $1) }, sumaBase = base.reduce(0, +)
        guard sumaBase < hueco else { return base.map { $0 / sumaBase * hueco } }
        // El sitio que sobra se reparte entre las que lo necesitan.
        let falta = zip(entero, base).map { $0 - $1 }, sumaFalta = falta.reduce(0, +)
        return zip(base, falta).map { $0 + $1 / max(1, sumaFalta) * (hueco - sumaBase) }
    }
}
