import CoreGraphics
import Foundation
import Vision

/// En los escaneos Vision se salta a menudo las celdas con una sola cifra, y la
/// casilla vacía parece correcta. Aquí se mira si las celdas vacías tienen algo
/// escrito y, si es así, se vuelven a leer ampliadas.
enum Rescate {
    static func completar(_ bloques: inout [BloqueMD], imagen: CGImage) async throws {
        guard bloques.contains(where: { $0.tabla?.celdas.contains { $0.contains("") } ?? false }), let gris = Gris(imagen) else { return }
        for i in bloques.indices {
            guard var tabla = bloques[i].tabla, !tabla.cortesX.isEmpty || !tabla.cortesY.isEmpty else { continue }
            let xs = [bloques[i].marco.minX] + tabla.cortesX + [bloques[i].marco.maxX]
            let ys = [bloques[i].marco.maxY] + tabla.cortesY + [bloques[i].marco.minY]
            for f in tabla.celdas.indices {
                for c in tabla.celdas[f].indices where tabla.celdas[f][c].isEmpty && !tabla.combinadas.contains(CeldaMD(fila: f, columna: c)) {
                    try Task.checkCancellation()
                    let zona = CGRect(x: xs[c], y: ys[f + 1], width: xs[c + 1] - xs[c], height: ys[f] - ys[f + 1])
                    guard let tinta = gris.tinta(en: zona) else { continue }
                    tabla.dudosas.insert(CeldaMD(fila: f, columna: c))
                    if let texto = try await leer(tinta, de: imagen) { tabla.celdas[f][c] = texto }
                }
            }
            if !tabla.dudosas.isEmpty { bloques[i] = Montador.bloque(tabla, marco: bloques[i].marco, reconocida: true) }
        }
    }

    /// Vision no suele leer una cifra sola, pero sí repetida: se dibuja el
    /// recorte tres veces en fila y vale lo que salga igual las tres. En la
    /// prueba, una sola vez leía 34 de 38 cifras y tres veces juntas, las 38.
    static func leer(_ zona: CGRect, de imagen: CGImage, veces: Int = 3) async throws -> String? {
        guard let recorte = imagen.cropping(to: zona.insetBy(dx: -1, dy: -1)) else { return nil }
        let alto: CGFloat = 64, escala = alto / max(CGFloat(recorte.height), 20)
        let ancho = CGFloat(recorte.width) * escala, hueco: CGFloat = 14, margen: CGFloat = 60
        let lienzo = CGSize(width: (ancho + hueco) * CGFloat(veces) + 2 * margen, height: alto + 2 * margen)
        guard let ctx = CGContext(data: nil, width: Int(lienzo.width), height: Int(lienzo.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: lienzo))
        ctx.interpolationQuality = .high
        for n in 0..<veces {
            let h = CGFloat(recorte.height) * escala
            ctx.draw(recorte, in: CGRect(x: margen + CGFloat(n) * (ancho + hueco), y: (lienzo.height - h) / 2, width: ancho, height: h))
        }
        guard let ampliada = ctx.makeImage() else { return nil }
        var peticion = RecognizeTextRequest()
        peticion.recognitionLevel = .accurate
        peticion.recognitionLanguages = Reconocedor.idiomas.map { Locale.Language(identifier: $0) }
        peticion.usesLanguageCorrection = false
        let leido: [RecognizedTextObservation]
        do {
            leido = try await peticion.perform(on: ampliada)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
        let palabras = leido.sorted { $0.boundingBox.origin.x < $1.boundingBox.origin.x }
            .compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").split(separator: " ").map(String.init)
        return repetido(palabras, veces: veces)
    }

    /// «3 3 3» o «333» → «3»; si no sale lo mismo cada vez, nada.
    static func repetido(_ palabras: [String], veces: Int) -> String? {
        for lista in [palabras, palabras.joined().map(String.init)] where !lista.isEmpty && lista.count % veces == 0 {
            let n = lista.count / veces, primera = Array(lista[0..<n])
            if (1..<veces).allSatisfy({ Array(lista[($0 * n)..<(($0 + 1) * n)]) == primera }) {
                return primera.joined(separator: lista.count == palabras.count ? " " : "")
            }
        }
        return nil
    }
}

/// La página en grises, para buscar qué celdas tienen algo escrito.
struct Gris {
    let ancho: Int, alto: Int
    private let datos: [UInt8]

    init?(_ imagen: CGImage) {
        ancho = imagen.width
        alto = imagen.height
        var datos = [UInt8](repeating: 255, count: ancho * alto)
        let (w, h) = (ancho, alto)
        let hecho = datos.withUnsafeMutableBytes { memoria -> Bool in
            guard let ctx = CGContext(data: memoria.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard hecho else { return nil }
        self.datos = datos
    }

    /// Lo escrito dentro de `zona` (normalizada, origen abajo), en píxeles con el
    /// origen arriba. Las líneas de la tabla no cuentan: cruzan la zona entera.
    func tinta(en zona: CGRect) -> CGRect? {
        let x0 = max(0, Int(zona.minX * CGFloat(ancho))), x1 = min(ancho, Int(zona.maxX * CGFloat(ancho)))
        let y0 = max(0, Int((1 - zona.maxY) * CGFloat(alto))), y1 = min(alto, Int((1 - zona.minY) * CGFloat(alto)))
        guard x1 - x0 > 4, y1 - y0 > 4 else { return nil }
        var cuenta = [Int](repeating: 0, count: 256)
        for y in y0..<y1 { for x in x0..<x1 { cuenta[Int(datos[y * ancho + x])] += 1 } }
        // El fondo es el tono que más se repite.
        let fondo = cuenta.indices.max { cuenta[$0] < cuenta[$1] }!
        func marcado(_ x: Int, _ y: Int) -> Bool { abs(Int(datos[y * ancho + x]) - fondo) > 70 }
        // El borde difuminado de las líneas se quita con ellas.
        func sinLineas(_ rango: Range<Int>, _ esLinea: (Int) -> Bool) -> [Int] {
            let lineas = rango.filter(esLinea)
            return rango.filter { i in !lineas.contains { abs($0 - i) <= 2 } }
        }
        let columnas = sinLineas(x0..<x1) { x in (y0..<y1).count { marcado(x, $0) } * 10 >= (y1 - y0) * 7 }
        let filas = sinLineas(y0..<y1) { y in (x0..<x1).count { marcado($0, y) } * 10 >= (x1 - x0) * 7 }
        var caja: (Int, Int, Int, Int)?, puntos = 0
        for y in filas {
            for x in columnas where marcado(x, y) {
                puntos += 1
                caja = caja.map { (min($0.0, x), min($0.1, y), max($0.2, x), max($0.3, y)) } ?? (x, y, x, y)
            }
        }
        // Menos de unos pocos puntos es suciedad del escaneo.
        guard let caja, puntos >= 15 else { return nil }
        return CGRect(x: caja.0, y: caja.1, width: caja.2 - caja.0 + 1, height: caja.3 - caja.1 + 1)
    }
}
