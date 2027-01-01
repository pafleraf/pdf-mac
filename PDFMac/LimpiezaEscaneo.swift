import Accelerate
import CoreGraphics
import Foundation

/// Qué se le hace a la imagen de un escaneo.
struct RecetaEscaneo: Equatable, Sendable {
    /// Grados que está girado el contenido, en sentido contrario a las agujas
    /// del reloj. Se gira lo mismo hacia el otro lado.
    var angulo = 0.0
    var borde = false
    var fondo = false

    var vacia: Bool { angulo == 0 && !borde && !fondo }
}

/// Una imagen en memoria: RGB de 8 bits con un byte de relleno, la primera fila arriba.
final class LienzoEscaneo {
    let ctx: CGContext
    let ancho: Int, alto: Int, porFila: Int
    let datos: UnsafeMutablePointer<UInt8>

    init?(ancho: Int, alto: Int) {
        guard ancho > 0, alto > 0, let espacio = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4,
                                  space: espacio, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let memoria = ctx.data else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
        (self.ctx, self.ancho, self.alto, porFila) = (ctx, ancho, alto, ctx.bytesPerRow)
        datos = memoria.assumingMemoryBound(to: UInt8.self)
    }

    var imagen: CGImage? { ctx.makeImage() }

    /// Los tres colores de una copia reducida, de 0 a 255.
    func colores(_ w: Int, _ h: Int) -> [[Float]]? {
        guard let imagen, let menor = LienzoEscaneo(ancho: w, alto: h) else { return nil }
        menor.ctx.interpolationQuality = .medium
        menor.ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<3).map { canal in
            var v = [Float](repeating: 0, count: w * h)
            for f in 0..<h {
                v.withUnsafeMutableBufferPointer { vDSP_vfltu8(menor.datos + f * menor.porFila + canal, 4, $0.baseAddress! + f * w, 1, vDSP_Length(w)) }
            }
            return v
        }
    }

    static func luz(_ c: [[Float]]) -> [Float] {
        vDSP.add(vDSP.add(vDSP.multiply(0.3, c[0]), vDSP.multiply(0.59, c[1])), vDSP.multiply(0.11, c[2]))
    }

    /// Gira el contenido `-angulo` grados alrededor del centro; lo que queda al descubierto es blanco.
    func enderezado(_ angulo: Double) -> LienzoEscaneo? {
        guard let imagen, let nuevo = LienzoEscaneo(ancho: ancho, alto: alto) else { return nil }
        let w = CGFloat(ancho), h = CGFloat(alto)
        nuevo.ctx.interpolationQuality = .high
        nuevo.ctx.translateBy(x: w / 2, y: h / 2)
        nuevo.ctx.rotate(by: -angulo * .pi / 180)
        nuevo.ctx.draw(imagen, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return nuevo
    }
}

/// Lo que se sabe del papel de una página, en celdas de un milímetro.
struct PapelEscaneo {
    let w: Int, h: Int
    /// Lo negro que rodea la hoja.
    private(set) var borde: [Bool]
    /// El color del papel en cada sitio, sin texto, fotos ni sellos.
    private(set) var fondo: [[Float]]
    private(set) var conBorde = false
    private(set) var conFoto = false
    private var fotoEntera = false
    /// Fotos, franjas y sellos: no cuentan para medir la inclinación.
    private var aparte: [Bool] = []
    /// La luz del papel, de 0 a 255.
    private(set) var luz: Float = 255

    /// - Parameter mm: milímetros que mide la imagen.
    init?(_ lienzo: LienzoEscaneo, mm: CGSize) {
        w = min(lienzo.ancho, max(8, Int(mm.width.rounded())))
        h = min(lienzo.alto, max(8, Int(mm.height.rounded())))
        guard var colores = lienzo.colores(w, h) else { return nil }
        let (w, h) = (w, h)
        let gris = LienzoEscaneo.luz(colores)

        borde = Self.marco(gris, w, h)
        conBorde = borde.contains(true)
        if conBorde { borde = Self.ensanchar(borde, w, h, 2) }
        for c in 0..<3 { Self.rellenar(&colores[c], borde, w, h) }

        // El punto más claro de alrededor borra el texto y deja el papel con sus sombras.
        fondo = colores.map { Self.maximo($0, w, h, 7) }
        let claro = LienzoEscaneo.luz(fondo)
        let papel = claro.sorted()[w * h * 3 / 4]
        luz = papel
        let amplio = Self.media(claro, w, h, 25)
        let tinte = Self.desvio(fondo, claro)

        // Donde cae de golpe o cambia de color no hay papel: una foto, una franja o un sello.
        var ajeno = [Bool](repeating: false, count: w * h)
        for i in 0..<w * h {
            ajeno[i] = claro[i] < 0.55 * papel || claro[i] < 0.8 * amplio[i] || tinte[i] > 0.12
        }
        aparte = ajeno
        for mancha in Self.manchas(ajeno, w, h) where mancha.count > 150 {
            let tonos = mancha.map { claro[$0] }.sorted()
            guard tonos[tonos.count * 3 / 4] - tonos[tonos.count / 4] > 12 else { continue }
            conFoto = true
            // Lo más claro de una foto parece papel: se aparta el rectángulo entero.
            let xs = mancha.map { $0 % w }, ys = mancha.map { $0 / w }
            for y in ys.min()!...ys.max()! { for x in xs.min()!...xs.max()! { aparte[y * w + x] = true } }
        }
        aparte = Self.ensanchar(aparte, w, h, 2)
        let reparto = Self.reparto(colores, gris, claro, borde, w, h)
        if reparto.deColor > 0.2 || reparto.tapada > 0.1 { conFoto = true }
        // Una foto a toda página: ni su parte oscura es un borde ni sus líneas son renglones.
        if reparto.deColor > 0.4 || reparto.tapada > 0.25 || (conFoto && aparte.count { $0 } > w * h * 2 / 5) {
            fotoEntera = true
            conBorde = false
            borde = [Bool](repeating: false, count: w * h)
        }
        if ajeno.contains(true) {
            ajeno = Self.ensanchar(ajeno, w, h, 9)
            for c in 0..<3 { Self.rellenar(&fondo[c], ajeno, w, h) }
        }
        fondo = fondo.map { Self.media($0, w, h, 7) }
    }

    /// Cuánto se aparta el color de cada celda del más común de la página, sin contar la luz.
    private static func desvio(_ colores: [[Float]], _ luz: [Float]) -> [Float] {
        let divisor = vDSP.threshold(luz, to: 1, with: .clampToThreshold)
        return colores.reduce([Float](repeating: 0, count: luz.count)) { peor, canal in
            let parte = vDSP.divide(canal, divisor)
            var orden = parte
            vDSP.sort(&orden, sortOrder: .ascending)
            return vDSP.maximum(peor, vDSP.absolute(vDSP.add(-orden[orden.count / 2], parte)))
        }
    }

    /// Qué parte de la página es de color y qué parte es oscura, sin papel a menos de
    /// tres milímetros. Entre renglones apretados siempre lo hay; en una foto, no.
    private static func reparto(_ colores: [[Float]], _ gris: [Float], _ claro: [Float], _ borde: [Bool], _ w: Int, _ h: Int) -> (deColor: Double, tapada: Double) {
        let dentro = gris.indices.filter { !borde[$0] }
        guard !dentro.isEmpty else { return (0, 0) }
        let tinte = desvio(colores, gris)
        // Lo negro no tiene color fiable.
        let vivo = maximo(gris.indices.map { gris[$0] > 40 ? -tinte[$0] : 0 }, w, h, 2)
        let cerca = maximo(gris, w, h, 2)
        let deColor = dentro.count { vivo[$0] < -0.06 }
        let tapadas = dentro.count { cerca[$0] < 0.9 * claro[$0] }
        return (Double(deColor) / Double(dentro.count), Double(tapadas) / Double(dentro.count))
    }

    // MARK: Cuadrículas

    /// Lo casi negro que toca el filo. Si ocupa demasiado o encierra cosas
    /// claras (una franja con letras), es parte de la página y no un borde.
    private static func marco(_ gris: [Float], _ w: Int, _ h: Int) -> [Bool] {
        var m = [Bool](repeating: false, count: w * h), pila: [Int] = []
        func mete(_ i: Int) { if !m[i], gris[i] < 70 { m[i] = true; pila.append(i) } }
        for x in 0..<w { mete(x); mete((h - 1) * w + x) }
        for y in 0..<h { mete(y * w); mete(y * w + w - 1) }
        while let i = pila.popLast() {
            let x = i % w, y = i / w
            if x > 0 { mete(i - 1) }
            if x < w - 1 { mete(i + 1) }
            if y > 0 { mete(i - w) }
            if y < h - 1 { mete(i + w) }
        }
        let nada = [Bool](repeating: false, count: w * h)
        let cuantos = m.count { $0 }
        guard cuantos > (w + h) / 20, cuantos < w * h * 2 / 5 else { return nada }
        // El negro del escáner es liso; el suelo oscuro de una foto, no.
        let tonos = gris.indices.filter { m[$0] }.map { gris[$0] }.sorted()
        guard tonos[cuantos * 3 / 4] - tonos[cuantos / 10] < 20 else { return nada }
        let partes = manchas(m.map { !$0 }, w, h).map(\.count)
        guard let hoja = partes.max(), partes.reduce(0, +) - hoja <= w * h / 400 else { return nada }
        // El borde de una hoja torcida acaba en punta, más fina que una celda: en
        // los lados que toca se marca el filo entero.
        let xs = [0, w - 1].filter { x in (0..<h).count { m[$0 * w + x] } > h / 50 }, ys = [0, h - 1].filter { y in (0..<w).count { m[y * w + $0] } > w / 50 }
        for x in xs { for y in 0..<h { m[y * w + x] = true } }
        for y in ys { for x in 0..<w { m[y * w + x] = true } }
        return m
    }

    /// Las celdas de cada mancha.
    private static func manchas(_ m: [Bool], _ w: Int, _ h: Int) -> [[Int]] {
        var quedan = m, salida: [[Int]] = []
        for inicio in 0..<w * h where quedan[inicio] {
            var mancha = [inicio], k = 0
            quedan[inicio] = false
            while k < mancha.count {
                let i = mancha[k], x = i % w, y = i / w
                k += 1
                for (j, cabe) in [(i - 1, x > 0), (i + 1, x < w - 1), (i - w, y > 0), (i + w, y < h - 1)] where cabe && quedan[j] {
                    quedan[j] = false
                    mancha.append(j)
                }
            }
            salida.append(mancha)
        }
        return salida
    }

    private static func ensanchar(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
        maximo(m.map { $0 ? 1 : 0 }, w, h, r).map { $0 > 0 }
    }

    /// Pasa una ventana de `2r + 1` por cada fila y luego por cada columna. Fuera de la cuadrícula hay `fuera`.
    private static func ventana(_ a: [Float], _ w: Int, _ h: Int, _ r: Int, fuera: Float,
                                _ operacion: (UnsafePointer<Float>, UnsafeMutablePointer<Float>, vDSP_Length, vDSP_Length) -> Void) -> [Float] {
        func filas(_ a: [Float], _ w: Int, _ h: Int) -> [Float] {
            var ancha = [Float](repeating: fuera, count: w + 2 * r), hecha = [Float](repeating: 0, count: w * h), girada = hecha
            for y in 0..<h {
                ancha.replaceSubrange(r..<r + w, with: a[y * w..<y * w + w])
                hecha.withUnsafeMutableBufferPointer { operacion(ancha, $0.baseAddress! + y * w, vDSP_Length(w), vDSP_Length(2 * r + 1)) }
            }
            vDSP_mtrans(hecha, 1, &girada, 1, vDSP_Length(w), vDSP_Length(h))
            return girada
        }
        return filas(filas(a, w, h), h, w)
    }

    private static func maximo(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        ventana(a, w, h, r, fuera: -1) { vDSP_vswmax($0, 1, $1, 1, $2, $3) }
    }

    private static func media(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        func suma(_ a: [Float]) -> [Float] { ventana(a, w, h, r, fuera: 0) { vDSP_vswsum($0, 1, $1, 1, $2, $3) } }
        return vDSP.divide(suma(a), suma([Float](repeating: 1, count: w * h)))
    }

    /// Extiende hacia dentro de `hueco` lo que hay alrededor.
    private static func rellenar(_ f: inout [Float], _ hueco: [Bool], _ w: Int, _ h: Int) {
        var falta = hueco
        var pendientes = (0..<w * h).filter { hueco[$0] }
        guard !pendientes.isEmpty, pendientes.count < w * h else { return }
        while !pendientes.isEmpty {
            var hechos: [(Int, Float)] = []
            for i in pendientes {
                let x = i % w, y = i / w
                var suma: Float = 0, n: Float = 0
                for b in max(0, y - 1)...min(h - 1, y + 1) { for a in max(0, x - 1)...min(w - 1, x + 1) where !falta[b * w + a] { suma += f[b * w + a]; n += 1 } }
                if n > 0 { hechos.append((i, suma / n)) }
            }
            for (i, v) in hechos { f[i] = v; falta[i] = false }
            pendientes.removeAll { !falta[$0] }
        }
    }

    // MARK: Medir

    /// Cuánto se aparta cada punto del papel, de 0 (papel) a 1, en una copia con
    /// cuatro puntos por milímetro. Lo que queda cerca del filo no cuenta.
    private func tinta(_ lienzo: LienzoEscaneo) -> (v: [Float], w: Int, h: Int)? {
        let tw = w * 4, th = h * 4
        guard let colores = lienzo.colores(tw, th) else { return nil }
        let gris = LienzoEscaneo.luz(colores), claro = LienzoEscaneo.luz(fondo)
        var v = [Float](repeating: 0, count: tw * th)
        let mx = max(4, w / 20), my = max(4, h / 20)
        for y in my * 4..<(h - my) * 4 { for x in mx * 4..<(w - mx) * 4 {
            let c = y / 4 * w + x / 4
            if !borde[c] { v[y * tw + x] = 1 - gris[y * tw + x] / max(claro[c], 1) }
        } }
        return (v, tw, th)
    }

    static let maximoAngulo = 10.0

    /// La inclinación que mejor separa las filas con tinta de las que no tienen
    /// (0 si no se ve clara) y qué parte de la página lleva tinta.
    func medir(_ lienzo: LienzoEscaneo) -> (angulo: Double, tinta: Double) {
        guard let (v, tw, th) = tinta(lienzo) else { return (0, 1) }
        let parte = Double(v.count { $0 > 0.1 }) / Double(tw * th)
        var xs: [Float] = [], ys: [Float] = []
        for i in v.indices where v[i] > 0.25 && !aparte[i / tw / 4 * w + i % tw / 4] { xs.append(Float(i % tw - tw / 2)); ys.append(Float(i / tw - th / 2)) }
        guard !fotoEntera, xs.count > 300 else { return (0, parte) }
        // Saltos irregulares: uno fijo podría coincidir con el ancho de la página.
        let salto = xs.count / 20_000 + 1
        if salto > 1 {
            let elegidos = stride(from: 0, to: xs.count - salto, by: salto).map { $0 + $0 / salto % salto }
            (xs, ys) = (elegidos.map { xs[$0] }, elegidos.map { ys[$0] })
        }
        let medio = Int(hypot(Double(tw), Double(th)) / 2) + 2
        func nota(_ grados: Double) -> Double {
            let s = Float(sin(grados * .pi / 180)), c = Float(cos(grados * .pi / 180))
            var filas = [Float](repeating: 0, count: medio * 2)
            for y in vDSP.add(multiplication: (ys, c), multiplication: (xs, s)) { filas[Int(y.rounded()) + medio] += 1 }
            return Double(vDSP.sumOfSquares(vDSP.subtract(filas.dropFirst(), filas.dropLast())))
        }
        let gruesas = stride(from: -Self.maximoAngulo, through: Self.maximoAngulo, by: 0.2).map { ($0, nota($0)) }
        var mejor = gruesas.max { $0.1 < $1.1 }!
        for i in -10...10 {
            let g = mejor.0 + Double(i) * 0.02, n = nota(g)
            if n > mejor.1 { mejor = (g, n) }
        }
        let normal = gruesas.map(\.1).sorted()[gruesas.count / 2]
        guard mejor.1 > normal * 2.5, abs(mejor.0) >= 0.1, abs(mejor.0) < Self.maximoAngulo - 0.1 else { return (0, parte) }
        return ((mejor.0 * 100).rounded() / 100, parte)
    }

    // MARK: Limpiar

    /// Un poco por debajo del papel ya es blanco: quita el grano sin llevarse el lápiz.
    private static let blanco: Float = 0.97

    /// Pone el papel blanco y pinta de blanco el borde negro.
    func limpiar(_ l: LienzoEscaneo, fondo conFondo: Bool, borde conBorde: Bool) {
        let n = vDSP_Length(l.ancho)
        // En qué celda cae cada columna, para interpolar entre centros.
        let columnas: [Float] = (0..<l.ancho).map { min(max((Float($0) + 0.5) * Float(w) / Float(l.ancho) - 0.5, 0), Float(w) - 1.001) }
        var fila = [Float](repeating: 0, count: l.ancho), papel = fila
        for y in 0..<l.alto {
            let inicio = l.datos + y * l.porFila
            if conFondo {
                let fy = min(max((Float(y) + 0.5) * Float(h) / Float(l.alto) - 0.5, 0), Float(h) - 1.001)
                let arriba = Int(fy), t = fy - Float(arriba)
                for c in 0..<3 {
                    let mezcla = vDSP.add(vDSP.multiply((1 - t) * Self.blanco / 255, fondo[c][(arriba * w)..<(arriba * w + w)]),
                                          vDSP.multiply(t * Self.blanco / 255, fondo[c][(arriba * w + w)..<(arriba * w + 2 * w)]))
                    vDSP_vlint(mezcla, columnas, 1, &papel, 1, n, vDSP_Length(w))
                    vDSP.threshold(papel, to: 0.05, with: .clampToThreshold, result: &papel)
                    vDSP_vfltu8(inicio + c, 4, &fila, 1, n)
                    vDSP.divide(fila, papel, result: &fila)
                    vDSP.clip(fila, to: 0...255, result: &fila)
                    vDSP_vfixru8(fila, 1, inicio + c, 4, n)
                }
            }
            if conBorde {
                let f = min(h - 1, y * h / l.alto) * w
                var x = 0
                while x < w {
                    guard borde[f + x] else { x += 1; continue }
                    let desde = x
                    while x < w, borde[f + x] { x += 1 }
                    let a = desde * l.ancho / w, b = x * l.ancho / w
                    memset(inicio + a * 4, 255, (b - a) * 4)
                }
            }
        }
    }
}
