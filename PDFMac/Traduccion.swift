import CoreGraphics
import CoreText
import Foundation
import NaturalLanguage
import PDFKit

/// Errores de «Traducir PDF», con el texto que ve el usuario.
enum ErrorTraduccion: LocalizedError, Equatable {
    case sinQpdf
    /// Con el motivo, si es el mismo en todas las páginas.
    case nadaQueTraducir(String, MotivoIntacta?)
    case mismoIdioma
    case sinIdioma(String)
    case faltaDescargar
    case fallo(String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Para traducir hace falta qpdf. Instálalo con Homebrew: brew install qpdf"
        case let .nadaQueTraducir(nombre, motivo):
            switch motivo {
            case .escaneada: "«\(nombre)» es un escaneo con texto reconocido: de momento solo se traducen los PDF con texto propio."
            case .tumbada: "El texto de «\(nombre)» va tumbado. Ponlo derecho con «Rotar páginas» y vuelve a probar."
            case .ilegible: "«\(nombre)» no dice qué letras son las que dibuja, así que no se pueden traducir."
            default: "«\(nombre)» no tiene texto que se pueda traducir en esas páginas. Si es un escaneo, de momento no se puede."
            }
        case .mismoIdioma: "El idioma de origen y el de destino son el mismo."
        case let .sinIdioma(par): "El traductor de Apple no puede pasar de \(par)."
        case .faltaDescargar: "Faltan por descargar los idiomas para este modo de traducción."
        case let .fallo(motivo): "No se ha podido traducir: \(motivo)"
        }
    }
}

/// Un trozo de texto con el mismo estilo.
struct TrozoTexto: Equatable, Hashable, Sendable {
    var texto: String
    var negrita = false
    var cursiva = false
}

enum AlineacionBloque: Equatable, Sendable { case izquierda, centro, derecha }

/// Un texto de la página: un párrafo, un título, un elemento de lista, una celda…
/// Las medidas van en puntos de la página tal como se ve, con el origen abajo a la izquierda.
struct BloqueTexto: Identifiable, Equatable, Sendable {
    var id: Int
    var pagina: Int
    var original: [TrozoTexto]
    /// Lo que se escribe en la página.
    var texto: [TrozoTexto]
    /// Lo que ocupaba.
    var marco: CGRect
    /// Hasta dónde puede crecer sin pisar otra cosa.
    var hueco: CGRect
    /// Altura de la primera línea de base.
    var base: CGFloat
    var tamano: CGFloat
    var interlinea: CGFloat
    var lineas: Int
    var serif: Bool
    var alineacion: AlineacionBloque
    var color = ColorTexto()

    struct ColorTexto: Equatable, Sendable {
        var rojo: CGFloat = 0, verde: CGFloat = 0, azul: CGFloat = 0
        var cg: CGColor { CGColor(srgbRed: rojo, green: verde, blue: azul, alpha: 1) }
    }

    /// Los números, viñetas y signos se vuelven a escribir igual.
    var traducible: Bool { original.contains { $0.texto.contains(where: \.isLetter) } }

    static func plano(_ trozos: [TrozoTexto]) -> String { trozos.map(\.texto).joined() }

    /// Lo escrito a mano va con el estilo que más se usa en el bloque.
    func corregido(_ nuevo: String) -> [TrozoTexto] {
        guard nuevo != Self.plano(texto) else { return texto }
        let letras = max(1, original.reduce(0) { $0 + $1.texto.count })
        func domina(_ rasgo: KeyPath<TrozoTexto, Bool>) -> Bool {
            original.reduce(0) { $0 + ($1[keyPath: rasgo] ? $1.texto.count : 0) } * 2 > letras
        }
        return [TrozoTexto(texto: nuevo, negrita: domina(\.negrita), cursiva: domina(\.cursiva))]
    }
}

/// Por qué una página se deja como está.
enum MotivoIntacta: Equatable, Sendable, CaseIterable {
    case sinTexto, escaneada, tumbada, ilegible, noSePuede

    func explicacion(_ paginas: String, varias: Bool) -> String {
        let quien = varias ? "Las páginas \(paginas)" : "La página \(paginas)"
        return quien + (varias ? " se quedan" : " se queda") + " como \(varias ? "están" : "está"): " + {
            switch self {
            case .sinTexto: "no \(varias ? "tienen" : "tiene") texto que se pueda seleccionar."
            case .escaneada: "\(varias ? "son escaneos" : "es un escaneo") con texto reconocido."
            case .tumbada: "el texto va tumbado."
            case .ilegible: "el PDF no dice qué letras son."
            case .noSePuede: "el texto forma parte del dibujo."
            }
        }()
    }
}

/// Un PDF listo para traducir: su copia sin texto y los textos que llevaba.
struct DocumentoTraducible: Sendable, Equatable {
    var origen: URL
    var sinTexto: URL
    var bloques: [BloqueTexto]
    var intactas: [Int: MotivoIntacta]
}

// MARK: - Leer

enum Traduccion {
    /// Quita el texto de las páginas pedidas en una copia dentro de `carpeta` y
    /// lo devuelve por bloques. El original no se toca.
    static func preparar(_ origen: URL, paginas: [Int], en carpeta: URL, motor: MotorQpdf? = MotorQpdf.localizar(),
                         progreso: @Sendable (_ hechas: Int, _ total: Int) -> Void = { _, _ in }) async throws -> DocumentoTraducible {
        guard let motor else { throw ErrorTraduccion.sinQpdf }
        let documento = try OperacionesPDF.abrir(origen)
        var intactas: [Int: MotivoIntacta] = [:]
        var capas: [Int: CapaTexto] = [:]
        for p in paginas {
            guard let pagina = documento.page(at: p) else { throw ErrorPDF.paginaFueraDeRango(p + 1, total: documento.pageCount) }
            guard let capa = CapaTexto(pagina) else { intactas[p] = .sinTexto; continue }
            if Postura.giro(capa) != 0 { intactas[p] = .tumbada } else if ilegible(capa) { intactas[p] = .ilegible } else { capas[p] = capa }
        }

        let copia = carpeta.appendingPathComponent("sin-texto-\(UUID().uuidString).pdf")
        for (p, estado) in try await QuitarTexto.quitar(origen, paginas: capas.keys.sorted(), en: copia, motor: motor) where estado != .quitado {
            intactas[p] = estado == .escaneada ? .escaneada : estado == .sinTexto ? .sinTexto : .noSePuede
            capas[p] = nil
        }
        // Lo que ha desaparecido tiene que ser justo lo que se va a volver a escribir.
        var colores: [Int: TintaPagina] = [:], perdidas = false
        var limpio = try OperacionesPDF.abrir(copia)
        for p in capas.keys.sorted() {
            try Task.checkCancellation()
            guard let antes = documento.page(at: p), let despues = limpio.page(at: p), let capa = capas[p] else { continue }
            // El texto que sigue en la página (el que va en vertical) no cuenta.
            let quedan = CapaTexto(despues)?.caracteres.filter { !$0.letra.isWhitespace } ?? []
            let usables = capa.caracteres.filter { c in
                c.letra.isWhitespace || !quedan.contains { $0.letra == c.letra && abs($0.centro.x - c.centro.x) < 0.002 && abs($0.centro.y - c.centro.y) < 0.002 }
            }
            let tinta = try TintaPagina(antes: antes, despues: despues, numero: p + 1)
            if tinta.fuera(de: usables.compactMap { Self.caja($0, capa.tamano) }) > 0.03 {
                (intactas[p], capas[p], perdidas) = (.ilegible, nil, true)
            } else {
                capas[p] = CapaTexto(caracteres: usables, tamano: capa.tamano)
                colores[p] = tinta
            }
        }
        if perdidas {
            _ = try await QuitarTexto.quitar(origen, paginas: capas.keys.sorted(), en: copia, motor: motor)
            limpio = try OperacionesPDF.abrir(copia)
        }

        let total = capas.count, contador = Contador()
        let leidas = capas.isEmpty ? [] : try await ConversorMarkdown.leerPaginas(origen, enderezar: false, solo: Set(capas.keys)) { _, _ in
            progreso(contador.uno(), total)
        }.paginas
        var bloques: [BloqueTexto] = []
        for p in capas.keys.sorted() {
            guard let capa = capas[p], let pagina = documento.page(at: p), let tinta = colores[p] else { continue }
            for var b in Bloques.montar(leidas[p], capa: capa, pagina: pagina, numero: p) {
                // Sin tinta es texto que tampoco se veía (blanco sobre blanco).
                guard let color = tinta.color(en: b.marco) else { continue }
                b.color = color
                b.id = bloques.count
                bloques.append(b)
            }
        }
        guard bloques.contains(where: \.traducible) else {
            try? FileManager.default.removeItem(at: copia)
            let motivos = Set(intactas.values)
            throw ErrorTraduccion.nadaQueTraducir(origen.lastPathComponent, intactas.count == paginas.count && motivos.count == 1 ? motivos.first : nil)
        }
        return DocumentoTraducible(origen: origen, sinTexto: copia, bloques: bloques, intactas: intactas)
    }

    private final class Contador: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var n = 0
        func uno() -> Int { cerrojo.withLock { n += 1; return n } }
    }

    /// Hay fuentes que no dicen qué letra es cada dibujo.
    private static func ilegible(_ capa: CapaTexto) -> Bool {
        let visibles = capa.caracteres.filter { !$0.letra.isWhitespace }
        let raras = visibles.count { c in
            c.letra.unicodeScalars.contains { $0.value == 0xFFFD || (0xE000...0xEFFF).contains($0.value) || ($0.value < 32) }
        }
        return raras * 20 > visibles.count
    }

    /// El sitio de una letra, en puntos, con algo de margen para acentos y rabillos.
    static func caja(_ c: CaracterMD, _ pagina: CGSize) -> CGRect? {
        guard !c.letra.isWhitespace, let x = c.extremos, c.centro.x >= 0 else { return nil }
        let y = c.centro.y * pagina.height, alto = max(c.tamano, 4)
        return CGRect(x: x.lowerBound * pagina.width, y: y - alto * 0.65, width: (x.upperBound - x.lowerBound) * pagina.width, height: alto * 1.3)
    }

    /// El idioma del texto, si se reconoce.
    static func idioma(deTexto texto: String) -> Locale.Language? {
        let r = NLLanguageRecognizer()
        r.processString(texto)
        return r.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
    }
}

/// La diferencia entre la página con texto y sin él: dónde había letras y de qué color.
private struct TintaPagina {
    private let ancho: Int, alto: Int, escala: CGFloat
    /// Los puntos que cambian, con el color que tenían y cuánto cambian.
    private var puntos: [Int: (r: UInt8, g: UInt8, b: UInt8, salto: Int)] = [:]

    init(antes: PDFPage, despues: PDFPage, numero: Int) throws {
        let ppp = 144
        let a = try Conversiones.renderizar(antes, numero: numero, ppp: ppp), b = try Conversiones.renderizar(despues, numero: numero, ppp: ppp)
        (ancho, alto, escala) = (a.width, a.height, CGFloat(ppp) / 72)
        guard a.width == b.width, a.height == b.height, let da = a.dataProvider?.data as Data?, let db = b.dataProvider?.data as Data? else { return }
        da.withUnsafeBytes { (x: UnsafeRawBufferPointer) in
            db.withUnsafeBytes { (y: UnsafeRawBufferPointer) in
                for f in 0..<alto {
                    for c in 0..<ancho {
                        let i = f * a.bytesPerRow + c * 4
                        let salto = abs(Int(x[i]) - Int(y[i])) + abs(Int(x[i + 1]) - Int(y[i + 1])) + abs(Int(x[i + 2]) - Int(y[i + 2]))
                        if salto > 24 { puntos[f * ancho + c] = (x[i], x[i + 1], x[i + 2], salto) }
                    }
                }
            }
        }
    }

    private func indices(_ r: CGRect) -> (x: Range<Int>, y: Range<Int>) {
        func tope(_ v: CGFloat, _ m: Int) -> Int { min(max(0, Int(v)), m) }
        let x0 = tope(r.minX * escala, ancho), x1 = tope(r.maxX * escala + 1, ancho)
        let y0 = tope(CGFloat(alto) - r.maxY * escala, alto), y1 = tope(CGFloat(alto) - r.minY * escala + 1, alto)
        return (x0..<max(x0, x1), y0..<max(y0, y1))
    }

    /// Qué parte de lo que ha cambiado queda lejos de cualquier letra conocida.
    func fuera(de cajas: [CGRect]) -> Double {
        guard !puntos.isEmpty else { return 0 }
        var cubiertos = [Bool](repeating: false, count: ancho * alto)
        for r in cajas {
            let (x, y) = indices(r.insetBy(dx: -r.height * 0.25, dy: -r.height * 0.1))
            for f in y { for c in x { cubiertos[f * ancho + c] = true } }
        }
        return Double(puntos.keys.count { !cubiertos[$0] }) / Double(puntos.count)
    }

    /// El color de las letras: el de los puntos que más cambian, que son los del
    /// centro del trazo y no los del borde.
    func color(en marco: CGRect) -> BloqueTexto.ColorTexto? {
        let (x, y) = indices(marco)
        var suyos: [(r: UInt8, g: UInt8, b: UInt8, salto: Int)] = []
        for f in y { for c in x { if let p = puntos[f * ancho + c] { suyos.append(p) } } }
        guard !suyos.isEmpty else { return nil }
        suyos.sort { $0.salto > $1.salto }
        let fuertes = suyos.prefix(max(1, suyos.count / 10))
        func medio(_ v: [UInt8]) -> CGFloat { CGFloat(v.sorted()[v.count / 2]) / 255 }
        return .init(rojo: medio(fuertes.map(\.r)), verde: medio(fuertes.map(\.g)), azul: medio(fuertes.map(\.b)))
    }
}

// MARK: - De la página a bloques

enum Bloques {
    private struct Linea {
        var letras: [CaracterMD]
        var x: ClosedRange<CGFloat>
        var y: CGFloat
        var tamano: CGFloat
    }

    /// Lo que mide cada texto antes de saber cuánto puede crecer.
    private struct Previo {
        var bloque: BloqueTexto
        /// Los límites de su celda, si está en una tabla.
        var celda: CGRect?
    }

    /// Reparte todas las letras de la página en bloques: las que ha agrupado
    /// Vision y, línea a línea, las que se ha dejado. No se pierde ninguna.
    static func montar(_ leidos: [BloqueMD], capa: CapaTexto, pagina: PDFPage, numero: Int) -> [BloqueTexto] {
        let t = capa.tamano
        let dibujos = Dibujado(pagina, tamano: t)
        let propias = Dictionary(capa.caracteres.map { ($0.indice, $0) }, uniquingKeysWith: { a, _ in a })
        var usadas: Set<Int> = []
        /// Las letras que siguen en la página y no son ya de otro bloque.
        func reservar(_ letras: [CaracterMD]) -> [CaracterMD] {
            letras.filter { c in
                if c.letra.isWhitespace { return true }
                guard propias[c.indice]?.letra == c.letra else { return false }
                return usadas.insert(c.indice).inserted
            }
        }

        var previos: [Previo] = [], parrafos: [[CaracterMD]] = []
        for b in leidos {
            if let tabla = b.tabla {
                let xs = [b.marco.minX] + tabla.cortesX + [b.marco.maxX], ys = [b.marco.maxY] + tabla.cortesY + [b.marco.minY]
                for (f, fila) in tabla.letras.enumerated() where ys.indices.contains(f + 1) {
                    for (c, letras) in fila.enumerated() where xs.indices.contains(c + 1) {
                        // Una celda combinada llega hasta la última columna que cubre.
                        var fin = c + 1
                        while tabla.cubiertas[CeldaMD(fila: f, columna: fin)] == CeldaMD(fila: f, columna: c), xs.indices.contains(fin + 1) { fin += 1 }
                        let celda = CGRect(x: xs[c] * t.width, y: ys[f + 1] * t.height, width: (xs[fin] - xs[c]) * t.width, height: (ys[f] - ys[f + 1]) * t.height)
                        previos += medir(reservar(letras), t, dibujos, numero).map { Previo(bloque: $0, celda: celda) }
                    }
                }
            } else if !b.elementos.isEmpty {
                for e in b.elementos { previos += medir(reservar(e.letras), t, dibujos, numero).map { Previo(bloque: $0) } }
            } else {
                parrafos.append(reservar(b.letras))
            }
        }
        parrafos += sueltas(capa.caracteres.filter { !usadas.contains($0.indice) }, t)
        for letras in recomponer(parrafos, t, dibujos) { previos += medir(letras, t, dibujos, numero).map { Previo(bloque: $0) } }
        // En el orden en que van en el PDF, que casi siempre es el de lectura.
        return acomodar(previos.sorted { $0.bloque.id < $1.bloque.id }, t, dibujos)
    }

    /// Vision a veces parte un párrafo justificado en trozos. Se vuelven a unir
    /// los que van seguidos en el PDF y, o están en la misma línea, o el segundo
    /// sigue en la siguiente la frase del primero.
    private static func recomponer(_ parrafos: [[CaracterMD]], _ t: CGSize, _ dibujos: Dibujado) -> [[CaracterMD]] {
        func visibles(_ l: [CaracterMD]) -> [CaracterMD] { l.filter { !$0.letra.isWhitespace && $0.extremos != nil } }
        let orden = parrafos.filter { !visibles($0).isEmpty }.sorted { visibles($0)[0].indice < visibles($1)[0].indice }
        var salida: [[CaracterMD]] = []
        for p in orden {
            guard let previo = salida.last, let a = visibles(previo).last, let b = visibles(p).first, let xa = a.extremos, let xb = b.extremos,
                  b.indice > a.indice, b.indice - a.indice <= 4, abs(a.tamano - b.tamano) < 0.1 * a.tamano, a.negrita == b.negrita else { salida.append(p); continue }
            let baja = (a.centro.y - b.centro.y) * t.height, hueco = (xb.lowerBound - xa.upperBound) * t.width
            let misma = abs(baja) < 0.4 * a.tamano && hueco > 0 && hueco < 1.1 * a.tamano && !dibujos.separa(xa.upperBound * t.width, xb.lowerBound * t.width, y: a.centro.y * t.height)
            let sigue = baja > 0.8 * a.tamano && baja < 1.7 * a.tamano && b.letra.isLowercase && hueco < 0
            guard misma || sigue else { salida.append(p); continue }
            var salto = b
            salto.letra = misma ? " " : "\n"
            salida[salida.count - 1] += [salto] + p
        }
        return salida
    }

    /// Las letras que nadie ha reclamado, por líneas y partidas en los huecos grandes.
    private static func sueltas(_ letras: [CaracterMD], _ t: CGSize) -> [[CaracterMD]] {
        var grupos: [[CaracterMD]] = []
        var ultima: CaracterMD?
        for c in letras {
            guard !c.letra.isNewline else { continue }
            guard !c.letra.isWhitespace else { if !grupos.isEmpty { grupos[grupos.count - 1].append(c) }; continue }
            if let u = ultima, let a = u.extremos, let b = c.extremos, abs(u.centro.y - c.centro.y) * t.height < 0.4 * max(u.tamano, 4),
               case let salto = (b.lowerBound - a.upperBound) * t.width, salto < 1.2 * max(c.tamano, 4), salto > -0.5 * max(c.tamano, 4) {
                grupos[grupos.count - 1].append(c)
            } else {
                grupos.append([c])
            }
            ultima = c
        }
        return grupos
    }

    // MARK: Medir

    private static func lineas(_ letras: [CaracterMD], _ t: CGSize) -> [Linea] {
        var salida: [Linea] = []
        for c in letras {
            guard !c.letra.isWhitespace, let x = c.extremos else {
                if !salida.isEmpty { salida[salida.count - 1].letras.append(c) }
                continue
            }
            let y = c.centro.y * t.height, r = (x.lowerBound * t.width)...(x.upperBound * t.width)
            // Los superíndices no cuentan como otra línea.
            if var u = salida.last, abs(u.y - y) < 0.6 * max(u.tamano, c.tamano, 4) {
                u.letras.append(c)
                u.x = min(u.x.lowerBound, r.lowerBound)...max(u.x.upperBound, r.upperBound)
                if c.tamano > u.tamano { (u.tamano, u.y) = (c.tamano, y) }
                salida[salida.count - 1] = u
            } else {
                salida.append(Linea(letras: [c], x: r, y: y, tamano: c.tamano))
            }
        }
        return salida
    }

    /// Una línea partida en trozos: por las columnas de una tabla que Vision no ha
    /// visto (una raya de por medio o un hueco grande) y detrás de una viñeta.
    private static func partir(_ l: Linea, salto: CGFloat, _ t: CGSize, _ dibujos: Dibujado) -> (marca: Linea?, trozos: [Linea]) {
        var trozos: [[CaracterMD]] = [[]], ultima: CGFloat?
        for c in l.letras {
            if let x = c.extremos, !c.letra.isWhitespace {
                let inicio = x.lowerBound * t.width
                if let ultima, inicio - ultima > salto * l.tamano || inicio < ultima - 2 * l.tamano || dibujos.separa(ultima, inicio, y: l.y) { trozos.append([]) }
                ultima = x.upperBound * t.width
            }
            trozos[trozos.count - 1].append(c)
        }
        var marca: Linea?
        if let primero = trozos.first, let resto = trasMarca(primero) {
            marca = lineas(Array(primero[..<resto]), t).first
            trozos[0] = Array(primero[resto...])
        }
        return (marca, trozos.compactMap { lineas($0, t).first })
    }

    /// Dónde empieza el texto si delante hay una viñeta o un número de lista.
    private static func trasMarca(_ letras: [CaracterMD]) -> Int? {
        guard let inicio = letras.firstIndex(where: { !$0.letra.isWhitespace }) else { return nil }
        let palabra = String(letras[inicio...].prefix { !$0.letra.isWhitespace }.map(\.letra)), fin = inicio + palabra.count
        guard let texto = letras[fin...].firstIndex(where: { !$0.letra.isWhitespace }) else { return nil }
        let vineta = palabra.count == 1 && (("•◦▪‣·●○■□–—-*").contains(palabra) || palabra.unicodeScalars.allSatisfy { (0xE000...0xF8FF).contains($0.value) })
        return vineta || palabra.wholeMatch(of: /\(?(\d{1,2}|[a-zA-Z])[.)]/) != nil ? texto : nil
    }

    private static func medir(_ letras: [CaracterMD], _ t: CGSize, _ dibujos: Dibujado, _ numero: Int) -> [BloqueTexto] {
        var salida: [BloqueTexto] = []
        // Cada columna, con sus líneas; `corta` si la línea empieza algo nuevo.
        var columnas: [(x: ClosedRange<CGFloat>, lineas: [(linea: Linea, corta: Bool)])] = []
        let todas = lineas(letras, t)
        var filaAnterior = false
        for linea in todas {
            // En un párrafo justificado hay huecos anchos que no son columnas.
            let (marca, trozos) = partir(linea, salto: todas.count == 1 ? 1.1 : 1.8, t, dibujos)
            // Dos líneas seguidas con varias columnas son dos filas, no un texto que sigue.
            let fila = trozos.count > 1
            defer { filaAnterior = fila }
            if let marca, let b = bloque([marca], alineacion: .izquierda, t, dibujos, numero) { salida.append(b) }
            for (n, trozo) in trozos.enumerated() {
                let nueva = (linea: trozo, corta: (n == 0 && marca != nil) || (fila && filaAnterior))
                if let i = columnas.indices.first(where: { columnas[$0].x.overlaps(trozo.x) }) {
                    columnas[i].x = min(columnas[i].x.lowerBound, trozo.x.lowerBound)...max(columnas[i].x.upperBound, trozo.x.upperBound)
                    columnas[i].lineas.append(nueva)
                } else {
                    columnas.append((trozo.x, [nueva]))
                }
            }
        }
        for c in columnas { salida += parrafos(c.lineas, t, dibujos, numero) }
        return salida
    }

    private static func parrafos(_ marcadas: [(linea: Linea, corta: Bool)], _ t: CGSize, _ dibujos: Dibujado, _ numero: Int) -> [BloqueTexto] {
        let todas = marcadas.map(\.linea)
        let izquierda = todas.map(\.x.lowerBound).min()!, derecha = todas.map(\.x.upperBound).max()!
        let tamano = max(4, Texto.mediana(todas.map(\.tamano)))
        let alineacion = alineacion(todas, tamano)
        // Una columna estrecha en la que todas las líneas empiezan con mayúscula o
        // cifra es una lista de celdas, no un párrafo.
        let celdas = derecha - izquierda < 15 * tamano && todas.dropFirst().allSatisfy { l in
            l.letras.first { !$0.letra.isWhitespace }.map { $0.letra.isUppercase || $0.letra.isNumber } ?? false
        }
        // Si la primera palabra de una línea cabía en la anterior, el salto es
        // adrede (una dirección, unos versos): cada una por su lado.
        var grupos: [[Linea]] = [[todas[0]]]
        for (a, siguiente) in zip(todas, marcadas.dropFirst()) {
            let b = siguiente.linea
            let palabra = b.letras.drop { $0.letra.isWhitespace }.prefix { !$0.letra.isWhitespace }.compactMap(\.extremos)
            let largo = ((palabra.map(\.upperBound).max() ?? 0) - (palabra.map(\.lowerBound).min() ?? 0)) * t.width
            let libre = (derecha - izquierda) - (a.x.upperBound - a.x.lowerBound) - (alineacion == .izquierda ? a.x.lowerBound - izquierda : 0)
            let aparte = celdas || siguiente.corta || libre > largo + tamano || abs(a.tamano - b.tamano) > 0.2 * tamano || dibujos.separa(a.y, b.y, x: b.x)
            if aparte { grupos.append([b]) } else { grupos[grupos.count - 1].append(b) }
        }
        return grupos.compactMap { bloque($0, alineacion: todas.count > 1 ? alineacion : nil, t, dibujos, numero) }
    }

    /// Con varias líneas se ve qué borde coincide.
    private static func alineacion(_ l: [Linea], _ tamano: CGFloat) -> AlineacionBloque {
        guard l.count > 1 else { return .izquierda }
        func baile(_ v: [CGFloat]) -> CGFloat { v.max()! - v.min()! }
        let margen = 0.35 * tamano
        // La primera línea puede ir sangrada.
        if baile(l.map(\.x.lowerBound)) < margen || (l.count > 2 && baile(l.dropFirst().map(\.x.lowerBound)) < margen) { return .izquierda }
        if baile(l.map(\.x.upperBound)) < margen { return .derecha }
        if baile(l.map { ($0.x.lowerBound + $0.x.upperBound) / 2 }) < margen { return .centro }
        return .izquierda
    }

    private static func bloque(_ l: [Linea], alineacion: AlineacionBloque?, _ t: CGSize, _ dibujos: Dibujado, _ numero: Int) -> BloqueTexto? {
        // Entre línea y línea, un salto, para que se recompongan las palabras partidas.
        var letras: [CaracterMD] = []
        for linea in l {
            if var salto = linea.letras.first, !letras.isEmpty {
                salto.letra = "\n"
                letras.append(salto)
            }
            letras += linea.letras
        }
        var trozos: [TrozoTexto] = []
        for c in Texto.unirLineas(letras) {
            // Las viñetas de Word van en la zona privada de la fuente Symbol.
            let privada = c.letra.unicodeScalars.contains { (0xF000...0xF0FF).contains($0.value) }
            let letra = privada ? "•" : String(c.letra)
            if let u = trozos.last, c.letra == " " || (u.negrita, u.cursiva) == (c.negrita, c.cursiva) {
                trozos[trozos.count - 1].texto += letra
            } else {
                trozos.append(TrozoTexto(texto: letra, negrita: c.negrita, cursiva: c.cursiva))
            }
        }
        guard !trozos.isEmpty else { return nil }
        let tamano = max(4, Texto.mediana(l.flatMap(\.letras).filter { !$0.letra.isWhitespace }.map(\.tamano)))
        let x0 = l.map(\.x.lowerBound).min()!, x1 = l.map(\.x.upperBound).max()!
        let marco = CGRect(x: x0, y: l.last!.y - tamano * 0.65, width: x1 - x0, height: l[0].y - l.last!.y + tamano * 1.3)
        let pasos = zip(l, l.dropFirst()).map { $0.y - $1.y }
        let serifas = l.flatMap(\.letras).filter { !$0.letra.isWhitespace }
        return BloqueTexto(id: serifas[0].indice, pagina: numero, original: trozos, texto: trozos, marco: marco, hueco: marco,
                           base: dibujos.base(x: l[0].x.lowerBound, y: l[0].y, tamano: tamano) ?? l[0].y - 0.27 * tamano,
                           tamano: tamano, interlinea: pasos.isEmpty ? tamano * 1.2 : max(tamano, Texto.mediana(pasos)), lineas: l.count,
                           serif: serifas.count(where: \.serif) * 2 > serifas.count, alineacion: alineacion ?? .izquierda)
    }

    // MARK: Hasta dónde puede crecer

    private static func acomodar(_ previos: [Previo], _ t: CGSize, _ dibujos: Dibujado) -> [BloqueTexto] {
        let marcos = previos.map(\.bloque.marco)
        let margenIzquierdo = marcos.map(\.minX).min() ?? 0, margenDerecho = max(marcos.map(\.maxX).max() ?? t.width, t.width - margenIzquierdo)
        return previos.enumerated().map { n, previo in
            var b = previo.bloque
            let m = b.marco, aire = 0.4 * b.tamano
            var zona = CGRect(x: min(margenIzquierdo, m.minX), y: 0, width: 0, height: m.maxY)
            zona.size.width = max(m.maxX, min(margenDerecho, t.width)) - zona.minX
            if let celda = previo.celda { zona = zona.intersection(celda.union(m)) }
            if let recuadro = dibujos.recuadro(de: m) { zona = zona.intersection(recuadro.insetBy(dx: min(aire, (recuadro.width - m.width) / 2), dy: 0).union(m)) }
            var (x0, x1, y0) = (zona.minX, zona.maxX, max(zona.minY, 0))
            for (k, o) in marcos.enumerated() where k != n {
                // Otro texto a su altura le corta los lados; uno debajo, el fondo.
                if o.minY < m.maxY - aire, o.maxY > m.minY + aire {
                    if o.minX >= m.maxX - aire { x1 = min(x1, max(m.maxX, o.minX - aire)) } else if o.maxX <= m.minX + aire { x0 = max(x0, min(m.minX, o.maxX + aire)) }
                }
            }
            for v in dibujos.verticales where v.minY < m.maxY - aire && v.maxY > m.minY + aire {
                if v.midX > m.maxX - aire { x1 = min(x1, max(m.maxX, v.minX - aire)) } else if v.midX < m.minX + aire { x0 = max(x0, min(m.minX, v.maxX + aire)) }
            }
            let pegado = dibujos.sitio(de: m, en: previo.celda, pagina: t, columna: margenIzquierdo...(marcos.map(\.maxX).max() ?? t.width))
            if b.lineas == 1, b.alineacion == .izquierda, let pegado { b.alineacion = pegado }
            // Pegada al margen derecho y sin nada debajo ni encima que empiece donde ella.
            let borde = marcos.map(\.maxX).max() ?? 0
            if b.lineas == 1, b.alineacion == .izquierda, previo.celda == nil, abs(m.maxX - borde) < 2, m.minX > margenIzquierdo + 0.3 * (borde - margenIzquierdo),
               marcos.count(where: { abs($0.maxX - borde) < 2 }) > 1, !marcos.enumerated().contains(where: { $0 != n && abs($1.minX - m.minX) < 2 }) { b.alineacion = .derecha }
            switch b.alineacion {
            case .izquierda:
                x0 = m.minX
                // Un párrafo se queda en su columna.
                if b.lineas > 1 { x1 = min(x1, m.maxX + 1) }
            case .derecha: x1 = m.maxX
            case .centro:
                let mitad = min(m.midX - x0, x1 - m.midX)
                (x0, x1) = (m.midX - mitad, m.midX + mitad)
            }
            for (k, o) in marcos.enumerated() where k != n && o.maxY <= m.minY + aire && o.minX < x1 && o.maxX > x0 { y0 = max(y0, min(m.minY, o.maxY)) }
            for h in dibujos.horizontales where h.midY <= m.minY + aire && h.minX < x1 && h.maxX > x0 { y0 = max(y0, min(m.minY, h.maxY)) }
            b.hueco = CGRect(x: x0, y: y0, width: max(x1 - x0, m.width), height: m.maxY - y0)
            return b
        }
    }
}

/// Las líneas y recuadros de la página y dónde empieza cada tramo de texto, tal como se ven.
private struct Dibujado {
    var verticales: [CGRect] = []
    var horizontales: [CGRect] = []
    private var recuadros: [CGRect] = []
    private var bases: [CGPoint] = []

    init(_ pagina: PDFPage, tamano: CGSize) {
        guard let ref = pagina.pageRef else { return }
        let lector = LectorDibujos(ref), m = pagina.transform(for: .cropBox)
        let vista = pagina.bounds(for: .cropBox).applying(m).standardized
        let mover = m.concatenating(CGAffineTransform(translationX: -vista.minX, y: -vista.minY))
        bases = lector.tramos.map { $0.inicio.applying(mover) }
        for trazo in lector.trazos where !trazo.libre {
            let r = trazo.marco.applying(mover).standardized
            if r.width < 3, r.height > 5 { verticales.append(r) } else if r.height < 3, r.width > 5 { horizontales.append(r) } else if r.width > 8, r.height > 8 { recuadros.append(r) }
        }
    }

    /// La línea de base del tramo más cercano, si hay alguno a esa altura.
    func base(x: CGFloat, y: CGFloat, tamano: CGFloat) -> CGFloat? {
        bases.filter { $0.y < y + 0.05 * tamano && $0.y > y - 0.6 * tamano && $0.x < x + tamano }.min { abs($0.x - x) < abs($1.x - x) }?.y
    }

    /// Hay una raya, o el borde de un recuadro, entre dos letras de la misma línea.
    func separa(_ a: CGFloat, _ b: CGFloat, y: CGFloat) -> Bool {
        b > a && (verticales.contains { $0.minY < y && $0.maxY > y && $0.midX > a - 1 && $0.midX < b + 1 }
            || recuadros.contains { $0.minY < y && $0.maxY > y && [$0.minX, $0.maxX].contains { $0 > a - 1 && $0 < b + 1 } })
    }

    /// Lo mismo entre dos líneas seguidas.
    func separa(_ arriba: CGFloat, _ abajo: CGFloat, x: ClosedRange<CGFloat>) -> Bool {
        let mitad = (x.lowerBound + x.upperBound) / 2
        return horizontales.contains { $0.minX < mitad && $0.maxX > mitad && $0.midY < arriba && $0.midY > abajo && $0.width > (x.upperBound - x.lowerBound) * 1.05 }
            || recuadros.contains { $0.minX < mitad && $0.maxX > mitad && [$0.minY, $0.maxY].contains { $0 < arriba && $0 > abajo } }
    }

    /// El recuadro más pequeño que lo contiene entero.
    func recuadro(de m: CGRect) -> CGRect? {
        recuadros.filter { $0.insetBy(dx: -1, dy: -m.height * 0.25).contains(m) }.min { $0.width * $0.height < $1.width * $1.height }
    }

    /// Cómo está colocada una línea suelta dentro de su celda, de su recuadro o de la página.
    func sitio(de m: CGRect, en celda: CGRect?, pagina: CGSize, columna: ClosedRange<CGFloat>) -> AlineacionBloque? {
        var zona = recuadro(de: m)
        let bordes = verticales.filter { $0.minY < m.midY && $0.maxY > m.midY }
        if zona == nil, let a = bordes.filter({ $0.midX <= m.minX + 1 }).map(\.maxX).max(), let b = bordes.filter({ $0.midX >= m.maxX - 1 }).map(\.minX).min() {
            zona = CGRect(x: a, y: m.minY, width: b - a, height: m.height)
        }
        if let zona, zona.width < pagina.width * 0.98 {
            let a = m.minX - zona.minX, b = zona.maxX - m.maxX
            if a > 6, abs(a - b) < 0.15 * max(a, b) { return .centro }
            return b < 0.5 * a ? .derecha : .izquierda
        }
        // En una tabla sin líneas, los cortes solo son aproximados: una cifra pegada a la derecha.
        if let celda { return celda.maxX - m.maxX < 0.3 * (m.minX - celda.minX) ? .derecha : .izquierda }
        // Centrada en el papel o entre los márgenes del texto.
        let mitades = [pagina.width / 2, (columna.lowerBound + columna.upperBound) / 2]
        if m.minX > columna.lowerBound + 12, mitades.contains(where: { abs(m.midX - $0) < 0.01 * pagina.width }) { return .centro }
        return nil
    }
}

// MARK: - Escribir

/// Un bloque ya repartido en líneas, a un tamaño que cabe en su hueco.
struct BloqueCompuesto {
    var lineas: [(linea: CTLine, x: CGFloat, y: CGFloat)]
    var escala: CGFloat
    /// Ni al tamaño mínimo cabe.
    var desborda: Bool
}

enum Escritura {
    static let escalaMinima: CGFloat = 0.6

    private static func fuente(_ b: BloqueTexto, _ t: TrozoTexto, _ tamano: CGFloat) -> CTFont {
        let nombre = switch (b.serif, t.negrita, t.cursiva) {
        case (true, false, false): "TimesNewRomanPSMT"
        case (true, true, false): "TimesNewRomanPS-BoldMT"
        case (true, false, true): "TimesNewRomanPS-ItalicMT"
        case (true, true, true): "TimesNewRomanPS-BoldItalicMT"
        case (false, false, false): "Helvetica"
        case (false, true, false): "Helvetica-Bold"
        case (false, false, true): "Helvetica-Oblique"
        case (false, true, true): "Helvetica-BoldOblique"
        }
        return CTFontCreateWithName(nombre as CFString, tamano, nil)
    }

    private static func atributos(_ b: BloqueTexto, _ escala: CGFloat) -> NSAttributedString {
        let salida = NSMutableAttributedString()
        for t in b.texto {
            salida.append(NSAttributedString(string: t.texto, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): fuente(b, t, b.tamano * escala),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): b.color.cg,
            ]))
        }
        return salida
    }

    /// Reparte el texto en líneas. Si no cabe, baja la letra poco a poco hasta el 60 %.
    static func componer(_ b: BloqueTexto) -> BloqueCompuesto {
        var escala: CGFloat = 1
        while true {
            let ultimo = escala <= escalaMinima + 0.001
            let (lineas, cabe) = repartir(b, escala)
            if cabe || ultimo { return BloqueCompuesto(lineas: lineas, escala: escala, desborda: !cabe) }
            escala -= 0.05
        }
    }

    private static func repartir(_ b: BloqueTexto, _ escala: CGFloat) -> (lineas: [(linea: CTLine, x: CGFloat, y: CGFloat)], cabe: Bool) {
        let texto = atributos(b, escala)
        guard texto.length > 0 else { return ([], true) }
        let corte = CTTypesetterCreateWithAttributedString(texto), cadena = texto.string as NSString
        // Las fuentes que se ponen en lugar de las del PDF pueden ser algo más anchas.
        let ancho = b.hueco.width + 0.02 * b.marco.width + 0.5
        var lineas: [(linea: CTLine, x: CGFloat, y: CGFloat)] = [], inicio = 0, entera = true
        // El primer renglón baja con la letra para no separarse de los de arriba.
        while inicio < texto.length {
            var cuantas = CTTypesetterSuggestLineBreak(corte, inicio, Double(ancho))
            if cuantas <= 0 { cuantas = texto.length - inicio }
            let fin = inicio + cuantas
            // Cortar por mitad de una palabra es no caber.
            if fin < texto.length, let a = cadena.substring(with: NSRange(location: fin - 1, length: 1)).first,
               let z = cadena.substring(with: NSRange(location: fin, length: 1)).first, a.isLetter || a.isNumber, z.isLetter || z.isNumber, a.isASCII || z.isASCII { entera = false }
            let linea = CTTypesetterCreateLine(corte, CFRange(location: inicio, length: cuantas))
            let largo = CGFloat(CTLineGetTypographicBounds(linea, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(linea))
            let x = switch b.alineacion {
            case .izquierda: b.hueco.minX
            case .derecha: b.hueco.maxX - largo
            case .centro: b.hueco.midX - largo / 2
            }
            lineas.append((linea, x, b.base - CGFloat(lineas.count) * b.interlinea * escala))
            inicio = fin
        }
        let fondo = (lineas.last?.y ?? 0) - 0.25 * b.tamano * escala
        // Las mismas líneas que el original siempre valen: ya estaban ahí.
        return (lineas, entera && (lineas.count <= b.lineas || fondo >= b.hueco.minY - 0.1 * b.tamano))
    }

    static func dibujar(_ compuesto: BloqueCompuesto, en contexto: CGContext) {
        contexto.textMatrix = .identity
        for l in compuesto.lineas {
            contexto.textPosition = CGPoint(x: l.x, y: l.y)
            CTLineDraw(l.linea, contexto)
        }
    }

    /// Pone los textos sobre la copia sin texto y la guarda en `destino`.
    static func guardar(_ d: DocumentoTraducible, bloques: [BloqueTexto], en destino: URL) throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [d.origen])
        let documento = try DocumentoConCapas(d.sinTexto)
        let marcadas = preparar(documento, bloques: bloques)
        try Sellos.guardarYComprobar(documento, origen: d.sinTexto, en: destino, marcadas: marcadas)
    }

    @discardableResult
    static func preparar(_ documento: DocumentoConCapas, bloques: [BloqueTexto]) -> [Int] {
        let porPagina = Dictionary(grouping: bloques.filter { !BloqueTexto.plano($0.texto).allSatisfy(\.isWhitespace) }, by: \.pagina)
        for (indice, suyos) in porPagina {
            guard let pagina = documento.pagina(indice) else { continue }
            let compuestos = suyos.map(componer)
            pagina.anadir { contexto in for c in compuestos { dibujar(c, en: contexto) } }
        }
        return porPagina.keys.sorted()
    }
}
