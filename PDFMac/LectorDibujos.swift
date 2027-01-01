import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Dónde está cada imagen y cada trazo de una página, en puntos de la propia
/// página (sin girar). Recorre lo que dibuja el PDF, también dentro de los grupos.
final class LectorDibujos {
    struct Imagen {
        var flujo: CGPDFStreamRef
        /// Lleva el cuadrado unidad de la imagen a su sitio en la página.
        var matriz: CGAffineTransform
        /// La parte que se ve, si está recortada.
        var visible: CGRect
    }

    struct Trazo {
        var marco: CGRect
        /// Tiene curvas o líneas inclinadas.
        var libre: Bool
        var relleno: Bool
    }

    /// Dónde empieza cada tramo de texto y con qué fuente está escrito.
    struct Tramo {
        var inicio: CGPoint
        /// Hacia dónde se lee, con longitud 1.
        var rumbo: CGVector
        var tamano: CGFloat
        var fuente: FuentePropia
        /// El nombre que le da el PDF, sin el prefijo de las recortadas.
        var nombre = ""
    }

    private(set) var tramos: [Tramo] = []
    private(set) var imagenes: [Imagen] = []
    private(set) var trazos: [Trazo] = []
    /// Hay texto invisible, como el que deja el reconocimiento encima de un escaneo.
    private(set) var textoInvisible = false
    /// Hay texto que se ve.
    private(set) var textoVisible = false

    private struct Estado {
        var ctm = CGAffineTransform.identity
        var recorte = CGRect.infinite
        var fuente: FuentePropia?
        var nombre = ""
        var tamano: CGFloat = 0
        var interlinea: CGFloat = 0
        var invisible = false
    }

    private var matrizTexto = CGAffineTransform.identity
    /// Se ha movido el cursor desde el último texto: se sabe dónde empieza el siguiente.
    private var colocado = false
    private var fuentes: [CGPDFDictionaryRef: FuentePropia] = [:]

    private var estado = Estado()
    private var pila: [Estado] = []
    private var activos: Set<CGPDFStreamRef> = []
    private var puntos: [CGPoint] = []
    private var actual = CGPoint.zero
    private var libre = false
    private var recortar = false

    init(_ pagina: CGPDFPage) {
        let contenido = CGPDFContentStreamCreateWithPage(pagina)
        escanear(contenido)
        CGPDFContentStreamRelease(contenido)
    }

    private func escanear(_ contenido: CGPDFContentStreamRef) {
        let escaner = CGPDFScannerCreate(contenido, Self.tabla, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(escaner)
        CGPDFScannerRelease(escaner)
    }

    // MARK: Caminos

    private func anadir(_ p: CGPoint) {
        let q = p.applying(estado.ctm)
        puntos.append(q)
        actual = p
    }

    private func linea(hasta p: CGPoint) {
        let a = actual.applying(estado.ctm), b = p.applying(estado.ctm)
        if abs(a.x - b.x) > 1, abs(a.y - b.y) > 1 { libre = true }
        anadir(p)
    }

    private func terminar(pintar: Bool, relleno: Bool = false) {
        if let primero = puntos.first {
            var caja = CGRect(origin: primero, size: .zero)
            for p in puntos.dropFirst() { caja = caja.union(CGRect(origin: p, size: .zero)) }
            if pintar {
                let visto = caja.insetBy(dx: -0.25, dy: -0.25).intersection(estado.recorte)
                if !visto.isNull { trazos.append(Trazo(marco: visto, libre: libre, relleno: relleno)) }
            }
            if recortar {
                let corte = estado.recorte.intersection(caja)
                estado.recorte = corte.isNull ? .zero : corte
            }
        }
        puntos = []
        libre = false
        recortar = false
    }

    // MARK: Texto

    private func mover(_ x: CGFloat, _ y: CGFloat) {
        matrizTexto = CGAffineTransform(translationX: x, y: y).concatenating(matrizTexto)
        colocado = true
    }

    private func escribir() {
        if !estado.invisible { textoVisible = true }
        guard colocado, let fuente = estado.fuente else { return }
        colocado = false
        let m = matrizTexto.concatenating(estado.ctm)
        let largo = hypot(m.a, m.b)
        guard largo > 0 else { return }
        tramos.append(Tramo(inicio: CGPoint(x: m.tx, y: m.ty), rumbo: CGVector(dx: m.a / largo, dy: m.b / largo),
                            tamano: abs(estado.tamano) * hypot(m.c, m.d), fuente: fuente, nombre: estado.nombre))
    }

    private func elegirFuente(_ nombre: UnsafePointer<CChar>, _ tamano: CGFloat, _ escaner: CGPDFScannerRef) {
        estado.tamano = tamano
        var dic: CGPDFDictionaryRef?
        guard let objeto = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(escaner), "Font", nombre),
              CGPDFObjectGetValue(objeto, .dictionary, &dic), let dic else { return estado.fuente = nil }
        let fuente = fuentes[dic] ?? FuentePropia(dic)
        fuentes[dic] = fuente
        estado.fuente = fuente
        var base: UnsafePointer<CChar>?
        estado.nombre = CGPDFDictionaryGetName(dic, "BaseFont", &base) ? base.map { FuentePropia.sinPrefijo(String(cString: $0)) } ?? "" : ""
    }

    // MARK: Imágenes y grupos

    private func dibujar(_ nombre: UnsafePointer<CChar>, _ escaner: CGPDFScannerRef) {
        let contenido = CGPDFScannerGetContentStream(escaner)
        var flujo: CGPDFStreamRef?, tipo: UnsafePointer<CChar>?
        guard let objeto = CGPDFContentStreamGetResource(contenido, "XObject", nombre), CGPDFObjectGetValue(objeto, .stream, &flujo),
              let flujo, let dic = CGPDFStreamGetDictionary(flujo), CGPDFDictionaryGetName(dic, "Subtype", &tipo), let tipo else { return }
        if String(cString: tipo) == "Image" {
            let visible = CGRect(x: 0, y: 0, width: 1, height: 1).applying(estado.ctm).intersection(estado.recorte)
            if !visible.isNull { imagenes.append(Imagen(flujo: flujo, matriz: estado.ctm, visible: visible)) }
            return
        }
        guard activos.count < 12, activos.insert(flujo).inserted else { return }
        let guardado = (estado, pila)
        defer {
            (estado, pila) = guardado
            activos.remove(flujo)
        }
        func numeros(_ clave: String, _ cuantos: Int) -> [CGFloat]? {
            var lista: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dic, clave, &lista), let lista, CGPDFArrayGetCount(lista) == cuantos else { return nil }
            return (0..<cuantos).map { i in
                var v: CGPDFReal = 0
                CGPDFArrayGetNumber(lista, i, &v)
                return v
            }
        }
        if let m = numeros("Matrix", 6) {
            estado.ctm = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]).concatenating(estado.ctm)
        }
        if let c = numeros("BBox", 4) {
            let caja = CGRect(x: min(c[0], c[2]), y: min(c[1], c[3]), width: abs(c[2] - c[0]), height: abs(c[3] - c[1])).applying(estado.ctm)
            let corte = estado.recorte.intersection(caja)
            estado.recorte = corte.isNull ? .zero : corte
        }
        var recursos: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dic, "Resources", &recursos)
        let interior = CGPDFContentStreamCreateWithStream(flujo, recursos ?? dic, contenido)
        escanear(interior)
        CGPDFContentStreamRelease(interior)
    }

    // MARK: Operadores

    /// Solo se lee después de crearla.
    private nonisolated(unsafe) static let tabla = operadores()

    private static func operadores() -> CGPDFOperatorTableRef {
        let tabla = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(tabla, "q") { _, i in
            let r = LectorDibujos.lector(i)
            r.pila.append(r.estado)
        }
        CGPDFOperatorTableSetCallback(tabla, "Q") { _, i in
            let r = LectorDibujos.lector(i)
            if let anterior = r.pila.popLast() { r.estado = anterior }
        }
        CGPDFOperatorTableSetCallback(tabla, "cm") { e, i in
            guard let v = LectorDibujos.numeros(e, 6) else { return }
            let r = LectorDibujos.lector(i)
            r.estado.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(r.estado.ctm)
        }
        CGPDFOperatorTableSetCallback(tabla, "Do") { e, i in
            var nombre: UnsafePointer<CChar>?
            if CGPDFScannerPopName(e, &nombre), let nombre { LectorDibujos.lector(i).dibujar(nombre, e) }
        }
        CGPDFOperatorTableSetCallback(tabla, "Tr") { e, i in
            guard let v = LectorDibujos.numeros(e, 1) else { return }
            LectorDibujos.lector(i).estado.invisible = v[0] == 3
            if v[0] == 3 { LectorDibujos.lector(i).textoInvisible = true }
        }
        CGPDFOperatorTableSetCallback(tabla, "BT") { _, i in
            let r = LectorDibujos.lector(i)
            r.matrizTexto = .identity
            r.colocado = true
        }
        CGPDFOperatorTableSetCallback(tabla, "Tf") { e, i in
            var nombre: UnsafePointer<CChar>?
            guard let v = LectorDibujos.numeros(e, 1), CGPDFScannerPopName(e, &nombre), let nombre else { return }
            LectorDibujos.lector(i).elegirFuente(nombre, v[0], e)
        }
        CGPDFOperatorTableSetCallback(tabla, "Tm") { e, i in
            guard let v = LectorDibujos.numeros(e, 6) else { return }
            let r = LectorDibujos.lector(i)
            r.matrizTexto = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            r.colocado = true
        }
        CGPDFOperatorTableSetCallback(tabla, "Td") { e, i in
            if let v = LectorDibujos.numeros(e, 2) { LectorDibujos.lector(i).mover(v[0], v[1]) }
        }
        CGPDFOperatorTableSetCallback(tabla, "TD") { e, i in
            guard let v = LectorDibujos.numeros(e, 2) else { return }
            LectorDibujos.lector(i).estado.interlinea = -v[1]
            LectorDibujos.lector(i).mover(v[0], v[1])
        }
        CGPDFOperatorTableSetCallback(tabla, "TL") { e, i in
            if let v = LectorDibujos.numeros(e, 1) { LectorDibujos.lector(i).estado.interlinea = v[0] }
        }
        CGPDFOperatorTableSetCallback(tabla, "T*") { _, i in
            let r = LectorDibujos.lector(i)
            r.mover(0, -r.estado.interlinea)
        }
        CGPDFOperatorTableSetCallback(tabla, "Tj") { _, i in LectorDibujos.lector(i).escribir() }
        CGPDFOperatorTableSetCallback(tabla, "TJ") { _, i in LectorDibujos.lector(i).escribir() }
        for salto in ["'", "\""] {
            CGPDFOperatorTableSetCallback(tabla, salto) { _, i in
                let r = LectorDibujos.lector(i)
                r.mover(0, -r.estado.interlinea)
                r.escribir()
            }
        }
        CGPDFOperatorTableSetCallback(tabla, "m") { e, i in
            guard let v = LectorDibujos.numeros(e, 2) else { return }
            LectorDibujos.lector(i).anadir(CGPoint(x: v[0], y: v[1]))
        }
        CGPDFOperatorTableSetCallback(tabla, "l") { e, i in
            guard let v = LectorDibujos.numeros(e, 2) else { return }
            LectorDibujos.lector(i).linea(hasta: CGPoint(x: v[0], y: v[1]))
        }
        CGPDFOperatorTableSetCallback(tabla, "c") { e, i in LectorDibujos.curva(e, i, 6) }
        CGPDFOperatorTableSetCallback(tabla, "v") { e, i in LectorDibujos.curva(e, i, 4) }
        CGPDFOperatorTableSetCallback(tabla, "y") { e, i in LectorDibujos.curva(e, i, 4) }
        CGPDFOperatorTableSetCallback(tabla, "re") { e, i in
            guard let v = LectorDibujos.numeros(e, 4) else { return }
            let r = LectorDibujos.lector(i)
            for p in [CGPoint(x: v[0], y: v[1]), CGPoint(x: v[0] + v[2], y: v[1]), CGPoint(x: v[0] + v[2], y: v[1] + v[3]), CGPoint(x: v[0], y: v[1] + v[3])] { r.anadir(p) }
        }
        CGPDFOperatorTableSetCallback(tabla, "W") { _, i in LectorDibujos.lector(i).recortar = true }
        CGPDFOperatorTableSetCallback(tabla, "W*") { _, i in LectorDibujos.lector(i).recortar = true }
        CGPDFOperatorTableSetCallback(tabla, "n") { _, i in LectorDibujos.lector(i).terminar(pintar: false) }
        CGPDFOperatorTableSetCallback(tabla, "S") { _, i in LectorDibujos.lector(i).terminar(pintar: true) }
        CGPDFOperatorTableSetCallback(tabla, "s") { _, i in LectorDibujos.lector(i).terminar(pintar: true) }
        CGPDFOperatorTableSetCallback(tabla, "f") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "F") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "f*") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "B") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "B*") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "b") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        CGPDFOperatorTableSetCallback(tabla, "b*") { _, i in LectorDibujos.lector(i).terminar(pintar: true, relleno: true) }
        return tabla
    }

    private static func lector(_ info: UnsafeMutableRawPointer?) -> LectorDibujos {
        Unmanaged<LectorDibujos>.fromOpaque(info!).takeUnretainedValue()
    }

    private static func numeros(_ e: CGPDFScannerRef, _ cuantos: Int) -> [CGFloat]? {
        var v = [CGPDFReal](repeating: 0, count: cuantos)
        for i in (0..<cuantos).reversed() { guard CGPDFScannerPopNumber(e, &v[i]) else { return nil } }
        return v
    }

    private static func curva(_ e: CGPDFScannerRef, _ i: UnsafeMutableRawPointer?, _ cuantos: Int) {
        guard let v = numeros(e, cuantos) else { return }
        let r = lector(i)
        for k in stride(from: 0, to: cuantos, by: 2) { r.anadir(CGPoint(x: v[k], y: v[k + 1])) }
        r.libre = true
    }
}

/// Lo que dice el PDF de una fuente. PDFKit pone Helvetica en lugar de las que
/// no están instaladas en el Mac, y con ella se pierden la negrita y la cursiva.
struct FuentePropia: Equatable, Sendable {
    var negrita = false
    var cursiva = false
    var serif = false

    /// «ABCDEF+Georgia» es Georgia con solo algunas letras.
    static func sinPrefijo(_ nombre: String) -> String {
        let partes = nombre.split(separator: "+", maxSplits: 1)
        return partes.count == 2 && partes[0].count == 6 ? String(partes[1]) : nombre
    }

    init(nombre: String, rasgos: Int = 0) {
        let n = (nombre.split(separator: "+").last.map(String.init) ?? nombre).lowercased()
        func contiene(_ partes: [String]) -> Bool { partes.contains { n.contains($0) } }
        negrita = rasgos & (1 << 18) != 0 || contiene(["bold", "black", "heavy", "semibold", "demi", "negrita"])
        cursiva = rasgos & (1 << 6) != 0 || contiene(["italic", "oblique", "cursiva"])
        let palo = contiene(["sans", "arial", "helvetica", "calibri", "verdana", "tahoma"])
        serif = !palo && (rasgos & 2 != 0 || contiene(["times", "serif", "roman", "georgia", "garamond", "cambria", "palatino", "minion", "bookman", "century", "cmr"]))
    }

    init(_ d: CGPDFDictionaryRef) {
        func nombre(_ d: CGPDFDictionaryRef, _ clave: String) -> String? {
            var valor: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(d, clave, &valor), let valor else { return nil }
            return String(cString: valor)
        }
        // En las fuentes compuestas la descripción está en la descendiente.
        var hija: CGPDFDictionaryRef?, lista: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(d, "DescendantFonts", &lista), let lista { CGPDFArrayGetDictionary(lista, 0, &hija) }
        var descriptor: CGPDFDictionaryRef?, rasgos: CGPDFInteger = 0
        if CGPDFDictionaryGetDictionary(hija ?? d, "FontDescriptor", &descriptor), let descriptor { CGPDFDictionaryGetInteger(descriptor, "Flags", &rasgos) }
        self.init(nombre: nombre(d, "BaseFont") ?? "", rasgos: Int(rasgos))
    }
}

/// Dice con qué fuente está escrita cada letra, por su sitio en la página.
struct BuscadorFuentes {
    private let tramos: [LectorDibujos.Tramo]
    private var cercanos: [LectorDibujos.Tramo] = []
    private var ultimo = CGPoint(x: CGFloat.infinity, y: 0)

    init(_ pagina: PDFPage) { tramos = pagina.pageRef.map { LectorDibujos($0).tramos } ?? [] }

    /// `centro` va en puntos de la página sin girar.
    mutating func fuente(en centro: CGPoint) -> FuentePropia? { tramo(en: centro)?.fuente }

    mutating func tramo(en centro: CGPoint) -> LectorDibujos.Tramo? {
        // En la misma línea sirven los mismos candidatos.
        if centro.x != ultimo.x, centro.y != ultimo.y {
            ultimo = centro
            cercanos = tramos.filter { t in
                let dx = centro.x - t.inicio.x, dy = centro.y - t.inicio.y
                let altura = dy * t.rumbo.dx - dx * t.rumbo.dy
                return altura > -0.35 * t.tamano && altura < t.tamano
            }
        }
        var mejor: LectorDibujos.Tramo?, distancia = CGFloat.infinity
        for t in cercanos {
            let avance = (centro.x - t.inicio.x) * t.rumbo.dx + (centro.y - t.inicio.y) * t.rumbo.dy
            if avance > -0.1 * t.tamano, avance < distancia { (mejor, distancia) = (t, avance) }
        }
        return mejor
    }
}

// MARK: - Imágenes listas para el documento

/// Una imagen del PDF con su sitio en la página (normalizado, como `BloqueMD.marco`).
struct ImagenWord: Sendable, Equatable {
    var datos: Data
    /// «jpg» o «png».
    var ext: String
    var marco: CGRect
    /// Tamaño con el que se ve, en puntos.
    var tamano: CGSize
    /// Es un gráfico hecho con líneas, copiado como imagen.
    var dibujo = false

    var huella: Data { Data(SHA256.hash(data: datos)) }
}

/// Las imágenes y los gráficos de una página.
struct DibujosPagina: Sendable, Equatable {
    var imagenes: [ImagenWord] = []
    /// Bloques de texto que ya se ven dentro de una imagen o de un gráfico.
    var tapados: Set<Int> = []
    var fondos = 0
    var ilegibles = 0
    /// Gráficos que no se han copiado porque llevan texto de verdad dentro.
    var omitidos = 0
}

enum Dibujos {
    /// `bloques` son los de la página, ya derecha. `conTexto`: la página tiene texto seleccionable.
    static func leer(_ pagina: PDFPage, numero: Int, bloques: [BloqueMD], conTexto: Bool) -> DibujosPagina {
        guard let cg = pagina.pageRef else { return DibujosPagina() }
        let transformacion = pagina.transform(for: .cropBox)
        let vista = pagina.bounds(for: .cropBox).applying(transformacion).standardized
        guard vista.width > 0, vista.height > 0 else { return DibujosPagina() }
        let lector = LectorDibujos(cg)
        func normal(_ r: CGRect) -> CGRect {
            let q = r.applying(transformacion).standardized.intersection(vista)
            if q.isNull { return .null }
            return CGRect(x: (q.minX - vista.minX) / vista.width, y: (q.minY - vista.minY) / vista.height, width: q.width / vista.width, height: q.height / vista.height)
        }
        func puntos(_ m: CGRect) -> CGSize { CGSize(width: m.width * vista.width, height: m.height * vista.height) }

        var salida = DibujosPagina()
        var sitios: [(imagen: LectorDibujos.Imagen, marco: CGRect)] = []
        for i in lector.imagenes {
            let m = normal(i.visible)
            guard !m.isNull else { continue }
            let t = puntos(m)
            // Lo diminuto son rayas y adornos.
            if max(t.width, t.height) >= 12, min(t.width, t.height) >= 4 { sitios.append((i, m)) }
        }
        // El propio escaneo, entero o en tiras, no es una imagen del documento:
        // su texto ya está. Una foto a página completa sin texto sí lo es.
        let letras = bloques.reduce(0) { $0 + $1.plano.count }
        let cubierto = sitios.reduce(0) { $0 + $1.marco.width * $1.marco.height }
        if letras >= 20 {
            if !conTexto, cubierto > 0.6 { return salida }
            sitios.removeAll { s in
                guard s.marco.width * s.marco.height > 0.85 else { return false }
                if !lector.textoInvisible { salida.fondos += 1 }
                return true
            }
            if lector.textoInvisible, cubierto > 0.6 { return salida }
        }

        var hechas: [CGPDFStreamRef: (Data, String)?] = [:]
        for (i, m) in sitios {
            let t = puntos(m)
            var datos: (Data, String)?
            if derecha(i, transformacion) {
                if let ya = hechas[i.flujo] { datos = ya } else {
                    datos = ExtractorImagenes.paraDocumento(i.flujo)
                    hechas[i.flujo] = .some(datos)
                }
            }
            // Girada, recortada o en un formato raro: se copia como se ve en la página.
            if datos == nil {
                let ppp = ExtractorImagenes.tamano(i.flujo).map { Double(max($0.ancho, $0.alto)) / Double(max(t.width, t.height)) * 72 } ?? 200
                datos = copiar(pagina, m, ppp: min(300, max(150, ppp))).map { ($0, "png") }
            }
            if let (d, ext) = datos { salida.imagenes.append(ImagenWord(datos: d, ext: ext, marco: m, tamano: t)) } else { salida.ilegibles += 1 }
        }
        // Lo que Vision lee dentro de una foto ya se ve en la foto.
        for (n, b) in bloques.enumerated() where b.reconocido {
            let c = CGPoint(x: b.marco.midX, y: b.marco.midY)
            if salida.imagenes.contains(where: { $0.marco.contains(c) }) { salida.tapados.insert(n) }
        }
        if conTexto || lector.imagenes.isEmpty {
            graficos(lector.trazos.map { ($0, normal($0.marco)) }, pagina: pagina, bloques: bloques, en: vista.size, &salida)
        }
        return salida
    }

    /// Sin girar, sin voltear y sin recortar: los bytes originales valen.
    private static func derecha(_ i: LectorDibujos.Imagen, _ transformacion: CGAffineTransform) -> Bool {
        if ExtractorImagenes.esMascara(i.flujo) { return false }
        let m = i.matriz.concatenating(transformacion)
        guard m.a > 0, m.d > 0, abs(m.b) < 0.02 * m.a, abs(m.c) < 0.02 * m.d else { return false }
        let entera = CGRect(x: 0, y: 0, width: 1, height: 1).applying(i.matriz)
        return i.visible.width >= entera.width * 0.97 && i.visible.height >= entera.height * 0.97
    }

    // MARK: Gráficos hechos con líneas

    private static func graficos(_ trazos: [(LectorDibujos.Trazo, CGRect)], pagina: PDFPage, bloques: [BloqueMD], en vista: CGSize, _ salida: inout DibujosPagina) {
        let tablas = bloques.filter { $0.tabla != nil }.map { $0.marco.insetBy(dx: -0.01, dy: -0.01) }
        let utiles = trazos.filter { t, m in
            guard !m.isNull, m.width * m.height < 0.5 else { return false }
            let c = CGPoint(x: m.midX, y: m.midY)
            return !tablas.contains { $0.contains(c) } && !salida.imagenes.contains { $0.marco.insetBy(dx: -0.01, dy: -0.01).contains(m) }
        }
        guard utiles.count >= 3, utiles.count <= 20_000 else {
            if utiles.count > 20_000 { salida.omitidos += 1 }
            return
        }
        for grupo in agrupar(utiles.map(\.1), separacion: CGSize(width: 9 / vista.width, height: 9 / vista.height)) {
            let suyos = grupo.map { utiles[$0].0 }
            var marco = grupo.map { utiles[$0].1 }.reduce(CGRect.null) { $0.union($1) }
            let ancho = marco.width * vista.width, alto = marco.height * vista.height
            // Un gráfico tiene formas libres o varias barras; los recuadros y las rayas, no.
            let barras = suyos.count { $0.relleno && $0.marco.width > 4 && $0.marco.height > 4 }
            guard ancho > 40, alto > 40, suyos.count >= 3, suyos.contains(where: \.libre) || barras >= 3 else { continue }
            // Los rótulos de los ejes suelen quedar justo fuera.
            var dentro = Set<Int>()
            for (n, b) in bloques.enumerated() where b.tabla == nil && !b.plano.isEmpty {
                let cerca = marco.insetBy(dx: -16 / vista.width, dy: -16 / vista.height)
                let pie = b.plano.range(of: #"^(fig|gr[áa]f|tabla|ilustr|imagen|fuente)"#, options: [.regularExpression, .caseInsensitive]) != nil
                if marco.contains(CGPoint(x: b.marco.midX, y: b.marco.midY)) || (!pie && b.plano.count <= 40 && b.tamano < 13 && cerca.contains(b.marco)) { dentro.insert(n) }
            }
            // Con párrafos de verdad dentro es un recuadro con adornos: su texto tiene que poder editarse.
            let textos = dentro.map { bloques[$0] }
            if textos.contains(where: { $0.lineas > 3 || $0.plano.count > 120 || $0.elementos.count > 8 }) || textos.reduce(0, { $0 + $1.plano.count }) > 500 {
                salida.omitidos += 1
                continue
            }
            for t in textos { marco = marco.union(t.marco) }
            marco = marco.insetBy(dx: -3 / vista.width, dy: -3 / vista.height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let datos = copiar(pagina, marco, ppp: 220) else {
                salida.omitidos += 1
                continue
            }
            salida.tapados.formUnion(dentro)
            // Las imágenes que quedan dentro ya se ven en la copia.
            salida.imagenes.removeAll { marco.contains($0.marco) }
            salida.imagenes.append(ImagenWord(datos: datos, ext: "png", marco: marco,
                                              tamano: CGSize(width: marco.width * vista.width, height: marco.height * vista.height), dibujo: true))
        }
    }

    /// Junta los que se tocan o casi.
    static func agrupar(_ marcos: [CGRect], separacion: CGSize) -> [[Int]] {
        var padre = Array(marcos.indices)
        func raiz(_ i: Int) -> Int {
            var i = i
            while padre[i] != i { padre[i] = padre[padre[i]]; i = padre[i] }
            return i
        }
        let grandes = marcos.map { $0.insetBy(dx: -separacion.width / 2, dy: -separacion.height / 2) }
        // De izquierda a derecha, solo se comparan los que aún pueden tocarse.
        let orden = marcos.indices.sorted { grandes[$0].minX < grandes[$1].minX }
        var abiertos: [Int] = []
        for i in orden {
            abiertos.removeAll { grandes[$0].maxX < grandes[i].minX }
            for j in abiertos where grandes[j].intersects(grandes[i]) { padre[raiz(j)] = raiz(i) }
            abiertos.append(i)
        }
        return Dictionary(grouping: marcos.indices, by: raiz).values.sorted { $0[0] < $1[0] }
    }

    /// Un trozo de la página tal como se ve, en PNG.
    static func copiar(_ pagina: PDFPage, _ marco: CGRect, ppp: Double) -> Data? {
        let base = Conversiones.pixeles(de: pagina, ppp: 72)
        var escala = ppp / 72
        let anchoPagina = Double(base.ancho), altoPagina = Double(base.alto)
        let pixeles = marco.width * marco.height * anchoPagina * altoPagina * escala * escala
        if pixeles > 25_000_000 { escala *= (25_000_000 / pixeles).squareRoot() }
        let ancho = Int((marco.width * anchoPagina * escala).rounded(.up)), alto = Int((marco.height * altoPagina * escala).rounded(.up))
        guard ancho > 0, alto > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
        ctx.interpolationQuality = .high
        ctx.translateBy(x: -marco.minX * anchoPagina * escala, y: -marco.minY * altoPagina * escala)
        ctx.scaleBy(x: escala, y: escala)
        pagina.draw(with: .cropBox, to: ctx)
        return ctx.makeImage().flatMap(ExtractorImagenes.png)
    }
}
