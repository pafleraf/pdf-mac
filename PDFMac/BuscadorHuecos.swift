import CoreGraphics
import Foundation
import PDFKit

/// Busca en la página los sitios preparados para escribir a mano: líneas,
/// tiras de «____» o «.....», recuadros vacíos y cuadraditos para marcar. A cada uno
/// le pone de nombre el texto que tiene al lado.
///
/// Las medidas van como en `CampoNuevo`: sobre la página tal como se ve y con la y hacia abajo.
enum BuscadorHuecos {
    struct Resultado: Equatable, Sendable {
        var campos: [CampoNuevo] = []
        /// Páginas sin texto (escaneos): ahí no se puede buscar.
        var sinTexto: [Int] = []
    }

    struct Palabra: Equatable, Sendable {
        var texto: String
        var marco: CGRect
        /// Lugar que ocupa en el texto de la página.
        var orden: Int
    }

    private struct Hueco {
        var clase: CampoNuevo.Clase
        var marco: CGRect
        var nombre = ""
        /// Las líneas y las tiras de guiones pueden seguir en la de abajo.
        var esLinea = false
    }

    static func buscar(_ url: URL, paginas: [Int]? = nil, ocupados: [Int: [CGRect]] = [:]) throws -> Resultado {
        let documento = try OperacionesPDF.abrir(url)
        var salida = Resultado()
        for i in paginas ?? Array(0..<documento.pageCount) {
            guard let pagina = documento.page(at: i) else { continue }
            let palabras = palabras(pagina)
            if palabras.isEmpty { salida.sinTexto.append(i); continue }
            salida.campos += huecos(pagina, cuadros: try cuadros(pagina, numero: i + 1), palabras: palabras, ocupados: ocupados[i] ?? []).map { h in
                CampoNuevo(clase: h.clase, pagina: i, marco: h.marco, nombre: h.nombre, tamano: h.clase.esBoton ? 11 : min(11, max(7, (h.clase == .parrafo ? 11 : h.marco.height * 0.85).rounded(.down))), borde: false)
            }
        }
        return salida
    }

    // MARK: Texto

    /// Guiones y puntos seguidos y cuadraditos escritos, aparte de las palabras.
    /// Los de Word van en una fuente de símbolos y salen como letras de uso privado.
    /// Aquí solo se apartan de las palabras; su sitio lo da `cuadros`.
    private static let cuadraditos = "☐□❏❐❑❒▢\u{F0A8}\u{F06F}\u{F071}\u{F072}"
    private static let raya = #"_{3,}|[.]{5,}|…{2,}"#
    private static let trozos = try! NSRegularExpression(pattern: "\(raya)|[\(cuadraditos)]|(?:(?!\(raya))[^\\s\(cuadraditos)])+")

    static func palabras(_ pagina: PDFPage) -> [Palabra] {
        guard let texto = pagina.string, !texto.isEmpty else { return [] }
        let giro = pagina.transform(for: .cropBox), alto = Recorte.tamanoVisible(pagina).height
        return trozos.matches(in: texto, range: NSRange(location: 0, length: (texto as NSString).length)).compactMap { m in
            guard let r = pagina.selection(for: m.range)?.bounds(for: pagina).applying(giro).standardized, r.width > 0, r.height > 0 else { return nil }
            return Palabra(texto: (texto as NSString).substring(with: m.range), marco: CGRect(x: r.minX, y: alto - r.maxY, width: r.width, height: r.height), orden: m.range.location)
        }
    }

    // MARK: Huecos

    private static func huecos(_ pagina: PDFPage, cuadros: [CGRect], palabras todas: [Palabra], ocupados: [CGRect]) -> [Hueco] {
        let visible = Recorte.tamanoVisible(pagina), giro = pagina.transform(for: .cropBox)
        func esRaya(_ p: Palabra) -> Bool { p.texto.hasPrefix("___") || p.texto.hasPrefix(".....") || p.texto.hasPrefix("……") }
        func esCuadro(_ p: Palabra) -> Bool { p.texto.count == 1 && cuadraditos.contains(p.texto) }
        let palabras = todas.filter { !esRaya($0) && !esCuadro($0) }, letras = todas.filter { !esCuadro($0) }
        var salida: [Hueco] = []

        for p in todas where esRaya(p) {
            let alto = max(p.marco.height, 12)
            salida.append(Hueco(clase: .texto, marco: CGRect(x: p.marco.minX, y: p.marco.maxY - alto, width: p.marco.width, height: alto), esLinea: true))
        }
        for c in cuadros { salida.append(Hueco(clase: .casilla, marco: c)) }

        let trazos: [LectorDibujos.Trazo] = (pagina.pageRef.map { LectorDibujos($0).trazos } ?? []).filter { !$0.libre }.map { t in
            let r = t.marco.applying(giro).standardized
            var t = t
            t.marco = CGRect(x: r.minX, y: visible.height - r.maxY, width: r.width, height: r.height)
            return t
        }
        let horizontales = unicas(trazos.map(\.marco).filter { $0.height <= 2.5 && $0.width >= 5 })
        let verticales = trazos.map(\.marco).filter { $0.width <= 2.5 && $0.height >= 5 }
        let cajas = unicas(trazos.filter { !$0.relleno && $0.marco.width >= 6 && $0.marco.height >= 6 }.map(\.marco))
        func vacia(_ r: CGRect) -> Bool { !letras.contains { $0.marco.intersects(r.insetBy(dx: 1.5, dy: 1.5)) } }

        for c in cajas where vacia(c) {
            if c.width >= 40, c.height >= 12, c.height <= visible.height * 0.5 {
                salida.append(Hueco(clase: c.height >= 32 ? .parrafo : .texto, marco: c.insetBy(dx: 1, dy: 1)))
            }
        }
        for l in horizontales where l.width >= 30 {
            // Las rayas de una tabla o el lado de una caja no son para escribir encima.
            let toca = verticales.contains { $0.insetBy(dx: -2, dy: -2).intersects(l) } || cajas.contains { $0.insetBy(dx: -2, dy: -2).intersects(l) }
            guard !toca else { continue }
            let encima = palabras.filter { $0.marco.maxX > l.minX + 2 && $0.marco.minX < l.maxX - 2 && $0.marco.midY < l.midY }.map(\.marco.maxY).max() ?? 0
            let sitio = min(16, l.midY - max(encima, 0))
            // Con texto pegado encima es un subrayado.
            guard sitio >= 9 else { continue }
            salida.append(Hueco(clase: .texto, marco: CGRect(x: l.minX, y: l.midY - sitio, width: l.width, height: sitio), esLinea: true))
        }
        // Lo que ya tiene un campo encima, y lo encontrado dos veces.
        salida = salida.filter { h in !ocupados.contains { solapan($0, h.marco) } }
        salida = salida.reduce(into: []) { lista, h in if !lista.contains(where: { solapan($0.marco, h.marco) }) { lista.append(h) } }
        return conNombre(salida, palabras: palabras)
    }

    private static func solapan(_ a: CGRect, _ b: CGRect) -> Bool {
        let c = a.intersection(b)
        return !c.isNull && c.width * c.height > 0.3 * min(a.width * a.height, b.width * b.height)
    }

    /// La misma raya dibujada dos veces cuenta una.
    private static func unicas(_ lista: [CGRect]) -> [CGRect] {
        lista.reduce(into: []) { salida, r in
            if !salida.contains(where: { abs($0.minX - r.minX) + abs($0.minY - r.minY) + abs($0.maxX - r.maxX) + abs($0.maxY - r.maxY) < 4 }) { salida.append(r) }
        }
    }

    /// Los cuadraditos vacíos que se ven en la página, sean un dibujo, cuatro rayas
    /// o una letra. Se buscan en la imagen porque PDFKit da mal el sitio de los «☐»
    /// cuando están escritos con otra fuente que el resto del renglón.
    private static func cuadros(_ pagina: PDFPage, numero: Int) throws -> [CGRect] {
        let imagen = try Conversiones.renderizar(pagina, numero: numero, ppp: 144), an = imagen.width, al = imagen.height
        var puntos = [UInt8](repeating: 255, count: an * al)
        let dibujado = puntos.withUnsafeMutableBytes { m -> Bool in
            guard let c = CGContext(data: m.baseAddress, width: an, height: al, bitsPerComponent: 8, bytesPerRow: an,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.draw(imagen, in: CGRect(x: 0, y: 0, width: an, height: al))
            return true
        }
        guard dibujado else { return [] }
        let escala = CGFloat(an) / Recorte.tamanoVisible(pagina).width
        return puntos.withUnsafeBufferPointer { p in
            func oscuro(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < an && y < al && p[y * an + x] < 170 }
            /// Una recta de tinta de punta a punta, aunque no caiga justa en el píxel. Una «o» no la tiene.
            func lado(_ n: Int, _ prueba: (_ i: Int, _ d: Int) -> Bool) -> Bool {
                (-1...2).contains { d in (0..<n).count { prueba($0, d) } * 10 >= n * 9 }
            }
            var salida: [CGRect] = []
            for y in 0..<al {
                var x = 0
                while x < an {
                    guard p[y * an + x] < 170 else { x += 1; continue }
                    let inicio = x
                    while x < an, p[y * an + x] < 170 { x += 1 }
                    let ancho = x - inicio
                    // De 6 a 20 puntos.
                    guard (12...40).contains(ancho) else { continue }
                    var alto = 0
                    while alto <= ancho + 5, (-1...2).contains(where: { oscuro(inicio + $0, y + alto) }) { alto += 1 }
                    guard abs(alto - ancho) <= 4, lado(alto, { oscuro(inicio + $1, y + $0) }), lado(alto, { oscuro(inicio + ancho - 1 - $1, y + $0) }),
                          lado(ancho, { oscuro(inicio + $0, y + alto - 1 - $1) }) else { continue }
                    // Una letra redonda y gruesa sigue por encima y por debajo de donde es más ancha.
                    let fuera = (0..<ancho).count { oscuro(inicio + $0, y - 1) || oscuro(inicio + $0, y + alto + 1) }
                    guard fuera * 5 < ancho else { continue }
                    let borde = max(4, ancho / 4)
                    let dentro = (y + borde..<y + alto - borde).contains { f in (inicio + borde..<inicio + ancho - borde).contains { oscuro($0, f) } }
                    guard !dentro else { continue }
                    let r = CGRect(x: CGFloat(inicio) / escala, y: CGFloat(y) / escala, width: CGFloat(ancho) / escala, height: CGFloat(alto) / escala)
                    if !salida.contains(where: { solapan($0, r) }) { salida.append(r) }
                }
            }
            return salida
        }
    }

    // MARK: Nombres

    private static func conNombre(_ huecos: [Hueco], palabras: [Palabra]) -> [Hueco] {
        let huecos = huecos.sorted { abs($0.marco.midY - $1.marco.midY) > 6 ? $0.marco.midY < $1.marco.midY : $0.marco.minX < $1.marco.minX }
        let casillas = huecos.filter { $0.clase == .casilla }
        // «☐ Sí ☐ No» o «Sí ☐ No ☐»: manda lo que más se repita en la página.
        let aLaDerecha = casillas.filter { distancia($0.marco, palabras, derecha: true) <= distancia($0.marco, palabras, derecha: false) }.count * 2 >= casillas.count
        var salida: [Hueco] = [], lineaSeguida: CGRect?
        for h in huecos {
            var nuevo = h
            if h.clase == .casilla {
                nuevo.nombre = alLado(h.marco, palabras, huecos, derecha: aLaDerecha) ?? alLado(h.marco, palabras, huecos, derecha: !aLaDerecha) ?? ""
                salida.append(nuevo)
                continue
            }
            let nombre = alLado(h.marco, palabras, huecos, derecha: false)
            if h.esLinea, nombre == nil, let antes = lineaSeguida, let i = salida.indices.last(where: { salida[$0].clase != .casilla }),
               h.marco.maxY - antes.maxY < 34, h.marco.minX < antes.maxX, h.marco.maxX > antes.minX {
                // Otro renglón para lo mismo.
                lineaSeguida = h.marco
                if abs(salida[i].marco.minX - h.marco.minX) < 4, abs(salida[i].marco.maxX - h.marco.maxX) < 6 {
                    salida[i].clase = .parrafo
                    salida[i].marco = salida[i].marco.union(h.marco)
                } else {
                    nuevo.nombre = salida[i].nombre + " (sigue)"
                    salida.append(nuevo)
                }
                continue
            }
            lineaSeguida = nil
            // Una raya sin nada al lado ni debajo es un adorno.
            guard let nombre = nombre ?? (h.esLinea ? encima(h.marco, palabras, hasta: 30, conDosPuntos: true) ?? debajo(h.marco, palabras) : encima(h.marco, palabras)), !nombre.isEmpty else { continue }
            // El sitio de la firma no se rellena escribiendo.
            guard nombre.range(of: #"^(la |el )?(firma|fdo\b)"#, options: [.regularExpression, .caseInsensitive]) == nil else { continue }
            nuevo.nombre = nombre
            salida.append(nuevo)
            if h.esLinea { lineaSeguida = h.marco }
        }
        // Dos huecos distintos no pueden llamarse igual.
        var usados: Set<String> = []
        return salida.map { h in
            var h = h
            let base = h.nombre.isEmpty ? h.clase.nombre : h.nombre
            var n = 2
            h.nombre = base
            while !usados.insert(h.nombre).inserted { h.nombre = "\(base) \(n)"; n += 1 }
            return h
        }
    }

    private static func mismoRenglon(_ p: CGRect, _ r: CGRect) -> Bool {
        let comun = min(p.maxY, r.maxY) - max(p.minY, r.minY)
        return comun > 0.45 * min(p.height, r.height)
    }

    private static func distancia(_ r: CGRect, _ palabras: [Palabra], derecha: Bool) -> CGFloat {
        palabras.filter { mismoRenglon($0.marco, r) }.map { derecha ? $0.marco.minX - r.maxX : r.minX - $0.marco.maxX }.filter { $0 > -3 }.min() ?? .infinity
    }

    /// Las palabras seguidas que hay al lado, hasta otro hueco o un espacio grande.
    private static func alLado(_ r: CGRect, _ palabras: [Palabra], _ huecos: [Hueco], derecha: Bool) -> String? {
        let renglon = palabras.filter { mismoRenglon($0.marco, r) && (derecha ? $0.marco.minX > r.maxX - 3 : $0.marco.maxX < r.minX + 3) }
            .sorted { derecha ? $0.marco.minX < $1.marco.minX : $0.marco.maxX > $1.marco.maxX }
        var borde = derecha ? r.maxX : r.minX, elegidas: [Palabra] = []
        for p in renglon {
            let hueco = derecha ? p.marco.minX - borde : borde - p.marco.maxX
            guard hueco <= (elegidas.isEmpty ? 90 : p.marco.height * 1.1) else { break }
            let (x0, x1) = derecha ? (borde, p.marco.minX) : (p.marco.maxX, borde)
            let otro = huecos.contains { $0.marco != r && mismoRenglon($0.marco, r) && $0.marco.midX > x0 && $0.marco.midX < x1 }
            // «Nombre: … Edad: …»: los dos puntos cierran la etiqueta anterior.
            if otro || (!elegidas.isEmpty && !derecha && p.texto.hasSuffix(":")) { break }
            elegidas.append(p)
            borde = derecha ? p.marco.maxX : p.marco.minX
        }
        return limpio(elegidas.sorted { $0.orden < $1.orden }.map(\.texto).joined(separator: " "))
    }

    private static func debajo(_ r: CGRect, _ palabras: [Palabra]) -> String? {
        let cerca = palabras.filter { $0.marco.minY > r.maxY - 3 && $0.marco.minY < r.maxY + 12 && $0.marco.maxX > r.minX - 40 && $0.marco.minX < r.maxX + 40 }
        guard let primera = cerca.map(\.marco.minY).min() else { return nil }
        let renglon = cerca.filter { $0.marco.minY < primera + 5 }.sorted { $0.marco.minX < $1.marco.minX }
        // El pie de una raya no es más ancho que ella; si lo es, la raya solo separa.
        guard renglon.allSatisfy({ $0.marco.minX > r.minX - 8 && $0.marco.maxX < r.maxX + 8 }), renglon.count <= 8 else { return nil }
        return limpio(renglon.map(\.texto).joined(separator: " "))
    }

    private static func encima(_ r: CGRect, _ palabras: [Palabra], hasta: CGFloat = 14, conDosPuntos: Bool = false) -> String? {
        let cerca = palabras.filter { $0.marco.maxY < r.minY + 3 && $0.marco.maxY > r.minY - hasta && $0.marco.minX > r.minX - 8 && $0.marco.minX < r.maxX }
        guard let ultima = cerca.map(\.marco.maxY).max() else { return nil }
        let renglon = cerca.filter { $0.marco.maxY > ultima - 5 }.sorted { $0.marco.minX < $1.marco.minX }
        guard !conDosPuntos || renglon.last?.texto.hasSuffix(":") == true else { return nil }
        return limpio(renglon.map(\.texto).joined(separator: " "))
    }

    /// Sin numeración, dos puntos ni otros signos en los bordes.
    private static func limpio(_ texto: String) -> String? {
        let sinNumero = texto.replacingOccurrences(of: #"^\d+(\.\d+)*[.)-]+\s*"#, with: "", options: .regularExpression)
        let t = CreadorFormularios.limpio(sinNumero.trimmingCharacters(in: CharacterSet(charactersIn: " :;,-–•·*|/")))
        guard t.contains(where: \.isLetter) else { return nil }
        guard t.count > 60 else { return t }
        return String(t.prefix(60)).split(separator: " ").dropLast().joined(separator: " ")
    }
}
