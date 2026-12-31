import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Cambiar tamaño de página», con el texto que ve el usuario.
enum ErrorTamano: LocalizedError, Equatable {
    case sinQpdf
    case medidaNoValida
    case nadaQueCambiar
    case qpdfFallo(String)
    case noCoincide(pagina: Int, que: String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Falta qpdf, el programa que cambia las páginas. Instálalo desde la Terminal con: brew install qpdf"
        case .medidaNoValida: "Esa medida no sirve: el papel tiene que medir entre 20 y 5000 mm por lado y dejar sitio dentro de los márgenes."
        case .nadaQueCambiar: "Todas las páginas tienen ya ese tamaño. No hay nada que cambiar."
        case let .qpdfFallo(detalle): "qpdf no ha podido cambiar el tamaño: \(detalle)"
        case let .noCoincide(pagina, que): "Al comprobar el archivo guardado, en la página \(pagina) no coincide \(que). No se ha guardado."
        }
    }
}

enum Papel: String, CaseIterable, Identifiable, Sendable {
    case a4, a5, a3, carta, legal, primera, medida

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .a4: "A4"
        case .a5: "A5"
        case .a3: "A3"
        case .carta: "Carta"
        case .legal: "Legal"
        case .primera: "Como la primera página"
        case .medida: "A medida"
        }
    }

    /// Lo que se añade al nombre del archivo: «informe-a4.pdf».
    var sufijo: String {
        switch self {
        case .primera, .medida: "tamano"
        default: rawValue
        }
    }

    /// En vertical y en puntos, los que tienen medida fija.
    var tamano: CGSize? {
        switch self {
        case .a4: CGSize(width: 595.28, height: 841.89)
        case .a5: CGSize(width: 419.53, height: 595.28)
        case .a3: CGSize(width: 841.89, height: 1190.55)
        case .carta: CGSize(width: 612, height: 792)
        case .legal: CGSize(width: 612, height: 1008)
        case .primera, .medida: nil
        }
    }
}

struct OpcionesTamano: Hashable, Sendable {
    enum Orientacion: String, CaseIterable, Identifiable, Sendable {
        case cadaUna, vertical, horizontal
        var id: String { rawValue }
        var nombre: String {
            switch self {
            case .cadaUna: "La de cada página"
            case .vertical: "Vertical"
            case .horizontal: "Horizontal"
            }
        }
    }

    enum Contenido: String, CaseIterable, Identifiable, Sendable {
        case ajustar, reducir, igual
        var id: String { rawValue }
        var nombre: String {
            switch self {
            case .ajustar: "Ajustar al papel"
            case .reducir: "Reducir solo si no cabe"
            case .igual: "Dejarlo a su tamaño"
            }
        }
    }

    var papel = Papel.a4
    /// Solo para «A medida», en milímetros.
    var ancho: Double = 210
    var alto: Double = 297
    var orientacion = Orientacion.cadaUna
    var contenido = Contenido.ajustar
    /// En milímetros.
    var margen: Double = 0
}

/// Cómo queda una página: el papel y el sitio del contenido, tal como se ve
/// (con su giro) y con el origen abajo a la izquierda.
struct Encaje: Equatable, Sendable {
    var original: CGSize
    var hoja: CGSize
    var escala: CGFloat
    var sitio: CGRect

    var cambia: Bool {
        abs(original.width - hoja.width) > 1 || abs(original.height - hoja.height) > 1 || abs(escala - 1) > 0.002
    }
    /// Parte del contenido queda fuera del papel.
    var seCorta: Bool { sitio.width > hoja.width + 1 || sitio.height > hoja.height + 1 }
}

enum TamanoPagina {
    static let puntosPorMilimetro: CGFloat = 72 / 25.4

    // MARK: Cuentas

    /// El encaje de cada página. `tamanos` son los que se ven, en puntos.
    static func encajes(_ tamanos: [CGSize], opciones o: OpcionesTamano) throws(ErrorTamano) -> [Encaje] {
        guard let primera = tamanos.first else { return [] }
        let base: CGSize = switch o.papel {
        case .primera: primera
        case .medida: CGSize(width: o.ancho * puntosPorMilimetro, height: o.alto * puntosPorMilimetro)
        default: o.papel.tamano ?? primera
        }
        let limites = (20 * puntosPorMilimetro - 0.01)...(5000 * puntosPorMilimetro + 0.01)
        if o.papel == .medida, !limites.contains(base.width) || !limites.contains(base.height) { throw .medidaNoValida }
        let corto = min(base.width, base.height), largo = max(base.width, base.height)
        let margen = o.margen * puntosPorMilimetro
        guard margen >= 0, corto - 2 * margen > 10 else { throw .medidaNoValida }

        return tamanos.map { t in
            let apaisada: Bool = switch o.orientacion {
            case .cadaUna: t.width > t.height + 0.5
            case .vertical: false
            case .horizontal: true
            }
            let hoja = apaisada ? CGSize(width: largo, height: corto) : CGSize(width: corto, height: largo)
            let cabe = min((hoja.width - 2 * margen) / t.width, (hoja.height - 2 * margen) / t.height)
            let escala: CGFloat = switch o.contenido {
            // Un A4 de 595×842 y otro de 595,28×841,89 son el mismo papel.
            case .ajustar: margen == 0 && abs(hoja.width - t.width) <= 1 && abs(hoja.height - t.height) <= 1 ? 1 : cabe
            case .reducir: cabe > 0.998 ? 1 : cabe
            case .igual: 1
            }
            let ancho = t.width * escala, alto = t.height * escala
            return Encaje(original: t, hoja: hoja, escala: escala,
                          sitio: CGRect(x: (hoja.width - ancho) / 2, y: (hoja.height - alto) / 2, width: ancho, height: alto))
        }
    }

    /// «A4», «Carta apaisada» o «180 × 250 mm».
    static func nombre(_ t: CGSize) -> String {
        let corto = min(t.width, t.height), largo = max(t.width, t.height)
        for papel in Papel.allCases {
            if let p = papel.tamano, abs(p.width - corto) <= 2, abs(p.height - largo) <= 2 {
                return papel.nombre + (t.width > t.height ? " horizontal" : "")
            }
        }
        return "\(Int((t.width / puntosPorMilimetro).rounded())) × \(Int((t.height / puntosPorMilimetro).rounded())) mm"
    }

    /// «8 páginas A4, 2 Carta y 1 de 180 × 250 mm», de más a menos.
    static func resumen(_ tamanos: [CGSize]) -> String {
        var cuentas: [(nombre: String, veces: Int)] = []
        for t in tamanos {
            let n = nombre(t)
            if let i = cuentas.firstIndex(where: { $0.nombre == n }) { cuentas[i].veces += 1 } else { cuentas.append((n, 1)) }
        }
        let partes = cuentas.enumerated().sorted { ($1.element.veces, $0.offset) < ($0.element.veces, $1.offset) }.map(\.element)
            .map { "\($0.veces) \($0.nombre.first?.isNumber == true ? "de " : "")\($0.nombre)" }
        return partes.count > 1 ? partes.dropLast().joined(separator: ", ") + " y " + partes.last! : partes.first ?? ""
    }

    // MARK: Lectura

    struct Documento: Equatable, Sendable {
        /// Como se ven, en puntos.
        var tamanos: [CGSize]
        var firmado: Bool
    }

    static func leer(_ url: URL) throws -> Documento {
        let documento = try OperacionesPDF.abrir(url)
        let paginas = (0..<documento.pageCount).compactMap { documento.page(at: $0) }
        return Documento(tamanos: paginas.map(tamanoVisible), firmado: paginas.contains(where: tieneFirma))
    }

    /// Hay un campo de firma digital ya firmado (con su valor, `/V`).
    private static func tieneFirma(_ pagina: PDFPage) -> Bool {
        var notas: CGPDFArrayRef?
        guard let d = pagina.pageRef?.dictionary, CGPDFDictionaryGetArray(d, "Annots", &notas), let notas else { return false }
        return (0..<CGPDFArrayGetCount(notas)).contains { i in
            var nota: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(notas, i, &nota) else { return false }
            // El tipo y el valor pueden estar en el campo del que cuelga.
            var esFirma = false, tieneValor = false, nivel = 0
            while let campo = nota, nivel < 16 {
                var tipo: UnsafePointer<CChar>?, valor: CGPDFDictionaryRef?, padre: CGPDFDictionaryRef?
                if CGPDFDictionaryGetName(campo, "FT", &tipo), let tipo, String(cString: tipo) == "Sig" { esFirma = true }
                if CGPDFDictionaryGetDictionary(campo, "V", &valor) { tieneValor = true }
                nota = CGPDFDictionaryGetDictionary(campo, "Parent", &padre) ? padre : nil
                nivel += 1
            }
            return esFirma && tieneValor
        }
    }

    /// Caja de recorte con el giro y, si la página la lleva, su unidad (`/UserUnit`).
    static func tamanoVisible(_ pagina: PDFPage) -> CGSize {
        let t = Hojas.tamanoVisible(pagina), u = unidad(pagina)
        return CGSize(width: t.width * u, height: t.height * u)
    }

    private static func unidad(_ pagina: PDFPage) -> CGFloat {
        guard let d = pagina.pageRef?.dictionary else { return 1 }
        var u: CGPDFReal = 1
        return CGPDFDictionaryGetNumber(d, "UserUnit", &u) && u > 0 ? u : 1
    }

    static func vistaPrevia(_ url: URL, opciones: OpcionesTamano, pagina numero: Int) throws -> CGImage {
        let documento = try OperacionesPDF.abrir(url)
        let paginas = (0..<documento.pageCount).compactMap { documento.page(at: $0) }
        guard paginas.indices.contains(numero) else { throw ErrorPDF.paginaFueraDeRango(numero + 1, total: paginas.count) }
        let e = try encajes(paginas.map(tamanoVisible), opciones: opciones)[numero]
        let f = 1000 / max(e.hoja.width, e.hoja.height)
        guard let ctx = CGContext(data: nil, width: Int(e.hoja.width * f), height: Int(e.hoja.height * f), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ErrorPDF.noSeAbre(url.lastPathComponent) }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.scaleBy(x: f, y: f)
        ctx.translateBy(x: e.sitio.minX, y: e.sitio.minY)
        let t = Hojas.tamanoVisible(paginas[numero])
        ctx.scaleBy(x: e.sitio.width / t.width, y: e.sitio.height / t.height)
        ctx.clip(to: CGRect(origin: .zero, size: t))
        paginas[numero].draw(with: .cropBox, to: ctx)
        guard let imagen = ctx.makeImage() else { throw ErrorPDF.noSeAbre(url.lastPathComponent) }
        return imagen
    }

    // MARK: Guardar

    struct Resultado: Equatable, Sendable {
        var cambiadas: Int
        var total: Int
    }

    static func cambiar(_ origen: URL, en destino: URL, opciones: OpcionesTamano,
                        motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> Resultado {
        guard let motor else { throw ErrorTamano.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let encajes = try encajes(leer(origen).tamanos, opciones: opciones)
        guard encajes.contains(where: \.cambia) else { throw ErrorTamano.nadaQueCambiar }

        let objetos = try await Limpieza.objetos(de: origen, motor: motor)
        var parche = Parche(objetos: objetos)
        let datos = try await tramas(objetos, de: origen, motor: motor)
        try parche.aplicar(encajes, tramas: datos)

        let carpeta = destino.deletingLastPathComponent(), id = UUID().uuidString
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("tamano-\(id).json")
        let temporal = carpeta.appendingPathComponent(".\(id).pdf")
        defer { for url in [json, temporal] { try? FileManager.default.removeItem(at: url) } }
        try JSONSerialization.data(withJSONObject: ["qpdf": [parche.cabecera, parche.cambios]], options: .withoutEscapingSlashes).write(to: json)
        let (codigo, salida) = try await motor.ejecutar(argumentos: [origen.path, "--update-from-json=\(json.path)", temporal.path])
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: temporal.path) else {
            throw ErrorTamano.qpdfFallo(Limpieza.ultimaLinea(salida))
        }
        try comprobar(temporal, origen: origen, encajes: encajes)
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return Resultado(cambiadas: encajes.count(where: \.cambia), total: encajes.count)
    }

    /// Las tramas que usan las páginas, con su diccionario y sus datos (en
    /// base64, sin descomprimir): hay que copiarlas.
    private static func tramas(_ objetos: Objetos, de url: URL, motor: MotorQpdf) async throws -> [String: [String: Any]] {
        var claves: Set<String> = []
        for pagina in objetos.paginas() {
            let recursos = objetos.diccionario(objetos.heredado("/Resources", de: pagina))
            for valor in (objetos.diccionario(recursos?["/Pattern"]) ?? [:]).values {
                if let clave = (valor as? String).flatMap(Objetos.clave), objetos.esStream(clave) { claves.insert(clave) }
            }
        }
        guard !claves.isEmpty else { return [:] }
        let archivo = FileManager.default.temporaryDirectory.appendingPathComponent("tramas-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: archivo) }
        let pedidos = claves.map { clave in
            "--json-object=" + clave.dropFirst(4).split(separator: " ").prefix(2).joined(separator: ",")
        }
        let (codigo, salida) = try await motor.ejecutar(argumentos: ["--json=2", "--json-key=qpdf", "--json-stream-data=inline", "--decode-level=none"]
            + pedidos + [url.path, archivo.path])
        guard codigo == 0 || codigo == 3,
              let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: archivo)) as? [String: Any],
              let tabla = (raiz["qpdf"] as? [Any])?.last as? [String: Any]
        else { throw ErrorTamano.qpdfFallo(Limpieza.ultimaLinea(salida)) }
        return tabla.compactMapValues { ($0 as? [String: Any])?["stream"] as? [String: Any] }
    }

    /// Tamaño, anotaciones y texto de cada página, y el sitio de una palabra.
    private static func comprobar(_ url: URL, origen: URL, encajes: [Encaje]) throws {
        let antes = try OperacionesPDF.abrir(origen)
        guard let despues = PDFDocument(url: url), despues.pageCount == encajes.count else {
            throw ErrorPDF.verificacionFallida(esperadas: encajes.count, obtenidas: PDFDocument(url: url)?.pageCount ?? 0)
        }
        for (i, e) in encajes.enumerated() {
            guard let a = antes.page(at: i), let d = despues.page(at: i) else { continue }
            let t = tamanoVisible(d), esperado = e.cambia ? e.hoja : e.original
            guard abs(t.width - esperado.width) < 0.6, abs(t.height - esperado.height) < 0.6 else {
                throw ErrorTamano.noCoincide(pagina: i + 1, que: "el tamaño")
            }
            guard a.annotations.count == d.annotations.count else {
                throw ErrorTamano.noCoincide(pagina: i + 1, que: "el número de notas, enlaces o campos")
            }
            guard e.cambia else { continue }
            // De la página de antes a la de ahora, pasando por lo que se ve.
            let u = unidad(a)
            let paso = a.transform(for: .cropBox)
                .concatenating(CGAffineTransform(scaleX: e.escala * u, y: e.escala * u))
                .concatenating(CGAffineTransform(translationX: e.sitio.minX, y: e.sitio.minY))
                .concatenating(d.transform(for: .cropBox).inverted())
            // Los comentarios y los campos, donde estaban respecto al contenido.
            for (x, y) in zip(a.annotations, d.annotations) {
                let b = x.bounds.applying(paso)
                guard abs(b.midX - y.bounds.midX) < 1.5, abs(b.midY - y.bounds.midY) < 1.5 else {
                    throw ErrorTamano.noCoincide(pagina: i + 1, que: "el sitio de una nota, un enlace o un campo")
                }
            }
            guard !e.seCorta, let palabra = Hojas.palabraClave(a), let texto = a.string,
                  let rango = texto.range(of: palabra) else { continue }
            let recortada = a.bounds(for: .cropBox) != a.bounds(for: .mediaBox)
            if !recortada, letras(texto) != letras(d.string ?? "") { throw ErrorTamano.noCoincide(pagina: i + 1, que: "el texto") }
            guard !recortada, let caja = a.selection(for: NSRange(rango, in: texto))?.bounds(for: a).applying(paso) else { continue }
            if !Hojas.esta(palabra, en: caja.insetBy(dx: -2, dy: -2), de: d) {
                throw ErrorTamano.noCoincide(pagina: i + 1, que: "el sitio del texto")
            }
        }
    }

    /// Cuántas veces sale cada letra o cifra: al cambiar la escala, PDFKit puede
    /// partir las líneas y los espacios de otra forma.
    private static func letras(_ texto: String) -> [Character: Int] {
        texto.reduce(into: [:]) { if $1.isLetter || $1.isNumber { $0[$1, default: 0] += 1 } }
    }
}

// MARK: - Los cambios, en el JSON de qpdf

/// Reúne los objetos que cambian. El contenido de la página no se toca: se le
/// pone delante y detrás un trozo que lo escala y lo coloca. Lo que el PDF mide
/// desde la esquina de la página (notas, destinos, degradados) se mueve aparte.
private struct Parche {
    let objetos: Objetos
    private(set) var cabecera: [String: Any]
    private(set) var cambios: [String: Any] = [:]
    private var siguiente: Int
    /// Notas y campos ya movidos, por si dos páginas nombran el mismo.
    private var movidas: Set<String> = []

    init(objetos: Objetos) {
        self.objetos = objetos
        cabecera = objetos.cabecera
        siguiente = (objetos.tabla.keys.compactMap { $0.hasPrefix("obj:") ? Objetos.numero(String($0.dropFirst(4))) : nil }.max() ?? 0) + 1
    }

    /// Escala y desplazamiento, en el espacio de la página.
    private struct Paso {
        let s: Double, x: Double, y: Double
        func enX(_ v: Double) -> Double { v * s + x }
        func enY(_ v: Double) -> Double { v * s + y }
        var matriz: [Any] { [Parche.n(s), 0, 0, Parche.n(s), Parche.n(x), Parche.n(y)] }
    }

    /// Un número que JSON y PDF escriben igual, sin exponentes ni colas de decimales.
    private static func n(_ v: Double) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), v))
    }

    private func numeros(_ valor: Any?) -> [Double]? {
        guard let lista = objetos.lista(valor) else { return nil }
        let n = lista.compactMap { (objetos.resolver($0) as? NSNumber)?.doubleValue }
        return n.count == lista.count ? n : nil
    }

    private mutating func nuevo(_ objeto: [String: Any]) -> String {
        let referencia = "\(siguiente) 0 R"
        siguiente += 1
        cabecera["maxobjectid"] = siguiente - 1
        cambios["obj:\(referencia)"] = objeto
        return referencia
    }

    private mutating func poner(_ diccionario: [String: Any], en clave: String) {
        cambios[clave] = objetos.esStream(clave) ? ["stream": ["dict": diccionario]] : ["value": diccionario]
    }

    mutating func aplicar(_ encajes: [Encaje], tramas: [String: [String: Any]]) throws {
        let paginas = objetos.paginas()
        guard paginas.count == encajes.count else { throw ErrorPDF.verificacionFallida(esperadas: encajes.count, obtenidas: paginas.count) }
        for (clave, e) in zip(paginas, encajes) where !e.cambia {
            for nota in objetos.lista(objetos.diccionarioPropio(clave)?["/Annots"]) ?? [] {
                if let c = (nota as? String).flatMap(Objetos.clave) { movidas.insert(c) }
            }
        }
        var pasos: [String: Paso] = [:]
        for (clave, e) in zip(paginas, encajes) where e.cambia {
            pasos[clave] = try pagina(clave, encaje: e, tramas: tramas)
        }
        destinos(pasos)
    }

    private mutating func pagina(_ clave: String, encaje e: Encaje, tramas: [String: [String: Any]]) throws -> Paso {
        guard var d = objetos.diccionarioPropio(clave),
              let media = numeros(objetos.heredado("/MediaBox", de: clave)), media.count == 4
        else { throw ErrorTamano.qpdfFallo("una página no tiene medidas") }
        func caja(_ l: [Double]) -> CGRect { CGRect(x: min(l[0], l[2]), y: min(l[1], l[3]), width: abs(l[2] - l[0]), height: abs(l[3] - l[1])) }
        var visible = caja(media)
        if let recorte = numeros(objetos.heredado("/CropBox", de: clave)), recorte.count == 4 {
            let r = caja(recorte).intersection(visible)
            if !r.isEmpty { visible = r }
        }
        let giro = (objetos.resolver(objetos.heredado("/Rotate", de: clave)) as? NSNumber)?.intValue ?? 0
        let hoja = giro % 180 == 0 ? e.hoja : CGSize(width: e.hoja.height, height: e.hoja.width)
        let unidad = (objetos.resolver(d["/UserUnit"]) as? NSNumber)?.doubleValue ?? 1
        // Todo va centrado, así que el giro solo cambia el ancho por el alto.
        let s = Double(e.escala) * (unidad > 0 ? unidad : 1)
        let paso = Paso(s: s, x: (hoja.width - visible.width * s) / 2 - visible.minX * s,
                        y: (hoja.height - visible.height * s) / 2 - visible.minY * s)

        d["/MediaBox"] = [0, 0, Self.n(hoja.width), Self.n(hoja.height)]
        // El recorte se hace abajo, para que lo recortado no asome en los márgenes nuevos.
        for sobra in ["/BleedBox", "/TrimBox", "/ArtBox", "/UserUnit", "/Thumb"] { d.removeValue(forKey: sobra) }
        d["/CropBox"] = d["/MediaBox"]

        func texto(_ v: Double) -> String { Self.n(v).stringValue }
        let antes = """
        q
        \(texto(s)) 0 0 \(texto(s)) \(texto(paso.x)) \(texto(paso.y)) cm
        \(texto(visible.minX)) \(texto(visible.minY)) \(texto(visible.width)) \(texto(visible.height)) re W n

        """
        func trozo(_ t: String) -> [String: Any] { ["stream": ["dict": [String: Any](), "data": Data(t.utf8).base64EncodedString()]] }
        var contenido: [Any] = []
        if let lista = objetos.lista(d["/Contents"]) { contenido = lista } else if let uno = d["/Contents"] as? String { contenido = [uno] }
        if !contenido.isEmpty { d["/Contents"] = [nuevo(trozo(antes))] + contenido + [nuevo(trozo("\nQ\n"))] }

        // Los degradados y las tramas se miden desde la esquina de la página y no
        // les afecta la escala de arriba. Se copian con la suya: otra página puede
        // usar los mismos.
        if var recursos = objetos.diccionario(objetos.heredado("/Resources", de: clave)),
           var patrones = objetos.diccionario(recursos["/Pattern"]), !patrones.isEmpty {
            for (nombre, valor) in patrones {
                let clave = (valor as? String).flatMap(Objetos.clave)
                let trama = clave.flatMap { tramas[$0] }
                guard var patron = trama?["dict"] as? [String: Any] ?? objetos.diccionario(valor),
                      let m = patron["/Matrix"] == nil ? [1, 0, 0, 1, 0, 0] : numeros(patron["/Matrix"]), m.count == 6
                else { throw ErrorTamano.qpdfFallo("no se entiende un degradado o una trama") }
                patron["/Matrix"] = [m[0] * s, m[1] * s, m[2] * s, m[3] * s, paso.enX(m[4]), paso.enY(m[5])].map(Self.n)
                if let clave, objetos.esStream(clave) {
                    guard let datos = trama?["data"] as? String else { throw ErrorTamano.qpdfFallo("no se puede leer una trama") }
                    patrones[nombre] = nuevo(["stream": ["dict": patron, "data": datos]])
                } else {
                    patrones[nombre] = nuevo(["value": patron])
                }
            }
            recursos["/Pattern"] = patrones
            d["/Resources"] = recursos
        }

        if let notas = objetos.lista(d["/Annots"]) {
            // Las que están escritas dentro de la propia página se cambian ahí mismo.
            var lista: [Any] = []
            for nota in notas {
                if let c = (nota as? String).flatMap(Objetos.clave) {
                    guard let a = objetos.diccionarioPropio(c) else { lista.append(nota); continue }
                    if movidas.insert(c).inserted {
                        poner(mover(a, paso), en: c)
                        lista.append(nota)
                    } else {
                        // Otra página nombra la misma nota: esta se queda con una copia.
                        lista.append(nuevo(["value": mover(a, paso)]))
                    }
                } else if let a = nota as? [String: Any] {
                    lista.append(mover(a, paso))
                } else {
                    lista.append(nota)
                }
            }
            d["/Annots"] = lista
        }
        poner(d, en: clave)
        return paso
    }

    /// Una nota, un enlace o un campo. Su dibujo se adapta solo a la caja nueva.
    private func mover(_ nota: [String: Any], _ p: Paso) -> [String: Any] {
        var a = nota
        func puntos(_ l: [Double]) -> [Any] { l.enumerated().map { Self.n($0.offset % 2 == 0 ? p.enX($0.element) : p.enY($0.element)) } }
        for clave in ["/Rect", "/QuadPoints", "/Vertices", "/L", "/CL"] {
            if let l = numeros(a[clave]) { a[clave] = puntos(l) }
        }
        if let trazos = objetos.lista(a["/InkList"]) { a["/InkList"] = trazos.map { t in numeros(t).map(puntos) ?? t } }
        // Medidas, que se escalan sin moverse.
        for clave in ["/RD", "/LL", "/LLE", "/LLO"] {
            if let l = numeros(a[clave]) { a[clave] = l.map { Self.n($0 * p.s) } }
            else if let v = objetos.resolver(a[clave]) as? NSNumber { a[clave] = Self.n(v.doubleValue * p.s) }
        }
        if var estilo = objetos.diccionario(a["/BS"]) {
            estilo["/W"] = Self.n(((objetos.resolver(estilo["/W"]) as? NSNumber)?.doubleValue ?? 1) * p.s)
            a["/BS"] = estilo
        } else if let borde = objetos.lista(a["/Border"]), borde.count >= 3, let b = numeros(Array(borde.prefix(3)) as [Any]) {
            a["/Border"] = b.map { Self.n($0 * p.s) } + borde.dropFirst(3)
        }
        // El tamaño de letra, por si el visor vuelve a dibujar el campo.
        if a["/Subtype"] as? String == "/Widget" || a["/Subtype"] as? String == "/FreeText" {
            var da: Any? = a["/DA"], padre = objetos.diccionario(a["/Parent"]), nivel = 0
            while da == nil, let q = padre, nivel < 16 { da = q["/DA"]; padre = objetos.diccionario(q["/Parent"]); nivel += 1 }
            da = da ?? objetos.diccionario(objetos.catalogo?["/AcroForm"])?["/DA"]
            if let texto = objetos.texto(da), let nuevo = Self.letra(texto, por: p.s) { a["/DA"] = "u:" + nuevo }
        }
        return a
    }

    /// «/Helv 12 Tf 0 g» por 0,5 → «/Helv 6 Tf 0 g». El 0 (tamaño automático) se deja.
    static func letra(_ da: String, por s: Double) -> String? {
        guard let m = da.firstMatch(of: /([0-9.]+)(\s+Tf)/), let v = Double(m.1), v > 0 else { return nil }
        return da.replacingCharacters(in: m.1.startIndex..<m.1.endIndex, with: n(v * s).stringValue)
    }

    /// Los destinos («página 3, a esta altura») de enlaces, marcadores y nombres,
    /// estén donde estén: son listas que empiezan por la página.
    private mutating func destinos(_ pasos: [String: Paso]) {
        for (clave, objeto) in objetos.tabla where clave.hasPrefix("obj:") {
            let cambio = cambios[clave] as? [String: Any]
            guard let o = cambio ?? (objeto as? [String: Any]) else { continue }
            var hubo = false
            if let valor = o["value"] {
                let v = destino(valor, pasos, &hubo)
                if hubo { cambios[clave] = ["value": v] }
            } else if var stream = o["stream"] as? [String: Any], let dict = stream["dict"] {
                stream["dict"] = destino(dict, pasos, &hubo)
                if hubo { cambios[clave] = ["stream": stream] }
            }
        }
    }

    private func destino(_ valor: Any, _ pasos: [String: Paso], _ hubo: inout Bool) -> Any {
        if let d = valor as? [String: Any] { return d.mapValues { destino($0, pasos, &hubo) } }
        guard let l = valor as? [Any] else { return valor }
        if l.count >= 3, let p = (l[0] as? String).flatMap(Objetos.clave).flatMap({ pasos[$0] }), let tipo = l[1] as? String {
            // Qué es cada número que sigue: x, y o el aumento, que se queda igual.
            let ejes: [Character]? = switch tipo {
            case "/XYZ": ["x", "y", "z"]
            case "/FitH", "/FitBH": ["y"]
            case "/FitV", "/FitBV": ["x"]
            case "/FitR": ["x", "y", "x", "y"]
            default: nil
            }
            if let ejes {
                hubo = true
                return Array(l.prefix(2)) + zip(l.dropFirst(2), ejes).map { v, eje -> Any in
                    guard eje != "z", let n = (objetos.resolver(v) as? NSNumber)?.doubleValue else { return v }
                    return Self.n(eje == "x" ? p.enX(n) : p.enY(n))
                }
            }
        }
        return l.map { destino($0, pasos, &hubo) }
    }
}

extension Objetos {
    /// Un dato de la página o, si no lo tiene, de las carpetas que la contienen.
    func heredado(_ nombre: String, de clave: String) -> Any? {
        var nodo = diccionarioPropio(clave), nivel = 0
        while let d = nodo, nivel < 64 {
            if let valor = d[nombre], !(valor is NSNull) { return valor }
            nodo = diccionario(d["/Parent"])
            nivel += 1
        }
        return nil
    }
}
