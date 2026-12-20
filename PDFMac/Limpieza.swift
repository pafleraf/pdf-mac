import Foundation
import PDFKit

/// Errores de limpiar datos ocultos.
enum ErrorLimpieza: LocalizedError, Equatable {
    case sinQpdf
    case nadaQueQuitar
    case qpdfFallo(String)
    /// La copia se ha vuelto a leer y aún tiene algo de lo que había que quitar.
    case quedanDatos(String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "No se encuentra qpdf. Instálalo con «brew install qpdf»."
        case .nadaQueQuitar: "Marca al menos una cosa que quitar."
        case let .qpdfFallo(detalle): "qpdf no ha podido con el archivo (\(detalle))."
        case let .quedanDatos(que): "La copia todavía tiene \(que). No se ha guardado."
        }
    }
}

/// Lo que se puede quitar. Las versiones anteriores se van siempre: qpdf
/// escribe el archivo de nuevo y solo guarda lo que el documento usa.
enum ParteOculta: String, CaseIterable, Sendable, Identifiable {
    case informacion, xmp, comentarios, adjuntos, javascript, datosPrograma, miniaturas, marcadores

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .informacion: "Información del documento"
        case .xmp: "Descripción XMP"
        case .comentarios: "Comentarios y notas"
        case .adjuntos: "Archivos adjuntos"
        case .javascript: "JavaScript y acciones automáticas"
        case .datosPrograma: "Datos privados del programa"
        case .miniaturas: "Miniaturas de las páginas"
        case .marcadores: "Marcadores"
        }
    }

    /// Para ir dentro de una frase: «Quitado: la información del documento, …».
    var enFrase: String {
        switch self {
        case .informacion: "la información del documento"
        case .xmp: "la descripción XMP"
        case .comentarios: "los comentarios"
        case .adjuntos: "los adjuntos"
        case .javascript: "el JavaScript"
        case .datosPrograma: "los datos privados del programa"
        case .miniaturas: "las miniaturas"
        case .marcadores: "los marcadores"
        }
    }
}

/// Lo que lleva un PDF y no se ve en la página.
struct DatosOcultos: Equatable, Sendable {
    struct Dato: Equatable, Sendable, Hashable {
        let nombre: String
        let valor: String
    }

    /// El diccionario `/Info`: título, autor, programa, fechas…
    var informacion: [Dato] = []
    /// Cuántos objetos llevan su propia descripción XMP (el documento, imágenes…).
    var xmp = 0
    /// Lo que dice el XMP del documento: autor y programa.
    var detalleXMP: [Dato] = []
    /// Comentarios por página (desde 0). No cuentan enlaces ni campos de formulario.
    var comentarios: [Int: Int] = [:]
    /// Comentarios por tipo («/Text», «/Highlight»…).
    var tiposComentario: [String: Int] = [:]
    var adjuntos: [String] = []
    var javascript = 0
    /// Veces que el archivo se ha guardado encima de sí mismo con lo anterior dentro.
    var versionesAnteriores = 0
    var datosPrograma = 0
    var miniaturas = 0
    var marcadores = false
    var formulario = false
    /// Capas apagadas: contenido que está en la página pero no se ve.
    var capasOcultas = false

    var totalComentarios: Int { comentarios.values.reduce(0, +) }

    /// «1 nota y 1 resaltado»: deja claro que algunos se ven en la página.
    var clasesDeComentario: String {
        let nombres: [String: (String, String)] = [
            "/Text": ("nota", "notas"), "/FreeText": ("texto escrito", "textos escritos"),
            "/Highlight": ("resaltado", "resaltados"), "/Underline": ("subrayado", "subrayados"),
            "/StrikeOut": ("tachado", "tachados"), "/Squiggly": ("subrayado ondulado", "subrayados ondulados"),
            "/Ink": ("dibujo a mano", "dibujos a mano"), "/Stamp": ("sello", "sellos"),
            "/Square": ("rectángulo", "rectángulos"), "/Circle": ("círculo", "círculos"),
            "/Line": ("línea", "líneas"), "/Polygon": ("polígono", "polígonos"), "/PolyLine": ("trazo", "trazos"),
            "/Caret": ("marca de inserción", "marcas de inserción"), "/Sound": ("sonido", "sonidos"),
        ]
        var cuentas: [String: Int] = [:]
        for (tipo, n) in tiposComentario {
            let nombre = nombres[tipo].map { n == 1 ? $0.0 : $0.1 } ?? (n == 1 ? "otra marca" : "otras marcas")
            cuentas[nombre, default: 0] += n
        }
        let partes = cuentas.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\($0.value) \($0.key)" }
        guard let ultima = partes.last else { return "" }
        return partes.count == 1 ? ultima : partes.dropLast().joined(separator: ", ") + " y " + ultima
    }

    func tiene(_ parte: ParteOculta) -> Bool {
        switch parte {
        case .informacion: !informacion.isEmpty
        case .xmp: xmp > 0
        case .comentarios: totalComentarios > 0
        case .adjuntos: !adjuntos.isEmpty
        case .javascript: javascript > 0
        case .datosPrograma: datosPrograma > 0
        case .miniaturas: miniaturas > 0
        case .marcadores: marcadores
        }
    }

    var limpio: Bool { ParteOculta.allCases.allSatisfy { !tiene($0) } && versionesAnteriores == 0 }
}

struct ResultadoLimpieza: Sendable, Equatable {
    let antes: DatosOcultos
    let despues: DatosOcultos
    let quitado: Set<ParteOculta>
}

enum Limpieza {

    // MARK: Leer

    /// Lee lo que hay oculto en `url` con el JSON de qpdf, sin el contenido de los streams.
    static func leer(_ url: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> DatosOcultos {
        guard let motor else { throw ErrorLimpieza.sinQpdf }
        _ = try OperacionesPDF.abrir(url)
        let objetos = try await objetos(de: url, motor: motor)
        var datos = analizar(objetos)
        datos.versionesAnteriores = versionesAnteriores(url)
        if let referencia = objetos.catalogo?["/Metadata"] as? String, let numero = Objetos.numero(referencia) {
            datos.detalleXMP = await detalleXMP(url, objeto: numero, motor: motor)
        }
        return datos
    }

    private static func objetos(de url: URL, motor: MotorQpdf) async throws -> Objetos {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("limpiar-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        let (codigo, salida) = try await motor.ejecutar(argumentos: ["--json-output", "--json-stream-data=none", url.path, json.path])
        guard codigo == 0 || codigo == 3 else { throw ErrorLimpieza.qpdfFallo(ultimaLinea(salida)) }
        guard let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], partes.count == 2,
              let cabecera = partes[0] as? [String: Any], let tabla = partes[1] as? [String: Any]
        else { throw ErrorLimpieza.qpdfFallo("no se entiende su salida") }
        return Objetos(cabecera: cabecera, tabla: tabla)
    }

    static func analizar(_ objetos: Objetos) -> DatosOcultos {
        var datos = DatosOcultos()
        if let info = objetos.diccionario(objetos.trailer["/Info"]) {
            datos.informacion = info.keys.sorted { orden($0) < orden($1) }.compactMap { clave in
                guard let texto = objetos.texto(info[clave]), !texto.isEmpty else { return nil }
                return .init(nombre: nombreCampo(clave), valor: clave.hasSuffix("Date") ? fecha(texto) : texto)
            }
        }
        let catalogo = objetos.catalogo ?? [:]
        if let nombres = objetos.diccionario(catalogo["/Names"]) {
            datos.adjuntos = objetos.arbolDeNombres(nombres["/EmbeddedFiles"]).map(\.clave)
            datos.javascript += objetos.arbolDeNombres(nombres["/JavaScript"]).count
        }
        if let esquema = objetos.diccionario(catalogo["/Outlines"]), esquema["/First"] != nil { datos.marcadores = true }
        if let formulario = objetos.diccionario(catalogo["/AcroForm"]), let campos = objetos.lista(formulario["/Fields"]), !campos.isEmpty {
            datos.formulario = true
        }
        if let capas = objetos.diccionario(catalogo["/OCProperties"]), let d = objetos.diccionario(capas["/D"]),
           let apagadas = objetos.lista(d["/OFF"]), !apagadas.isEmpty {
            datos.capasOcultas = true
        }

        var ficheros = Set(objetos.arbolDeNombres((objetos.diccionario(catalogo["/Names"]) ?? [:])["/EmbeddedFiles"]).compactMap { $0.valor as? String })
        for (i, clave) in objetos.paginas().enumerated() {
            guard let pagina = objetos.diccionario(clave) else { continue }
            if pagina["/Thumb"] != nil { datos.miniaturas += 1 }
            for anotacion in objetos.lista(pagina["/Annots"]) ?? [] {
                guard let a = objetos.diccionario(anotacion) else { continue }
                let tipo = a["/Subtype"] as? String ?? ""
                if tipo == "/FileAttachment" {
                    let fichero = objetos.diccionario(a["/FS"])
                    let nombre = objetos.texto(fichero?["/UF"]) ?? objetos.texto(fichero?["/F"]) ?? "sin nombre"
                    datos.adjuntos.append("\(nombre) (en la página \(i + 1))")
                    if let r = a["/FS"] as? String { ficheros.insert(r) }
                }
                if esComentario(tipo) {
                    datos.comentarios[i, default: 0] += 1
                    datos.tiposComentario[tipo, default: 0] += 1
                }
            }
        }

        // Lo que puede estar en cualquier objeto.
        for clave in objetos.tabla.keys where clave.hasPrefix("obj:") {
            guard let diccionario = objetos.diccionarioPropio(clave) else { continue }
            recorrer(diccionario) { d in
                if d["/Metadata"] != nil { datos.xmp += 1 }
                if d["/PieceInfo"] != nil { datos.datosPrograma += 1 }
                if d["/AA"] != nil { datos.javascript += 1 }
                for accion in ["/A", "/OpenAction"] where esScript(objetos.diccionario(d[accion])) { datos.javascript += 1 }
                // Archivos asociados (PDF/A-3, facturas electrónicas), si no se han contado ya.
                for fichero in objetos.lista(d["/AF"]) ?? [] where (fichero as? String).map({ ficheros.insert($0).inserted }) ?? true {
                    let f = objetos.diccionario(fichero)
                    datos.adjuntos.append("\(objetos.texto(f?["/UF"]) ?? objetos.texto(f?["/F"]) ?? "sin nombre") (asociado)")
                }
            }
        }
        return datos
    }

    /// Lo primero de `quitar` que aparece en cualquier objeto del archivo, se
    /// llegue a él o no desde las páginas.
    static func restos(_ objetos: Objetos, quitar: Set<ParteOculta>) -> ParteOculta? {
        var encontrado: Set<ParteOculta> = []
        if objetos.diccionario(objetos.trailer["/Info"]) != nil { encontrado.insert(.informacion) }
        for clave in objetos.tabla.keys where clave.hasPrefix("obj:") {
            guard let diccionario = objetos.diccionarioPropio(clave) else { continue }
            recorrer(diccionario) { d in
                let tipo = d["/Type"] as? String
                let subtipo = d["/Subtype"] as? String ?? ""
                // Toda anotación lleva /Rect; las imágenes y los dibujos, /BBox.
                let anotacion = d["/Rect"] != nil && d["/Subtype"] != nil
                if d["/Metadata"] != nil || tipo == "/Metadata" { encontrado.insert(.xmp) }
                if anotacion && subtipo != "/Popup" && esComentario(subtipo) { encontrado.insert(.comentarios) }
                if (anotacion && subtipo == "/FileAttachment") || tipo == "/EmbeddedFile" || (tipo == "/Filespec" && d["/EF"] != nil) || d["/AF"] != nil {
                    encontrado.insert(.adjuntos)
                }
                if d["/AA"] != nil || esScript(d) { encontrado.insert(.javascript) }
                if d["/PieceInfo"] != nil { encontrado.insert(.datosPrograma) }
                if d["/Thumb"] != nil { encontrado.insert(.miniaturas) }
                if tipo == "/Outlines" { encontrado.insert(.marcadores) }
            }
        }
        return ParteOculta.allCases.first { quitar.contains($0) && encontrado.contains($0) }
    }

    /// Los enlaces y los campos de formulario se ven y se usan: no son
    /// comentarios. Las ventanitas (`/Popup`) van con su comentario y los
    /// adjuntos se cuentan aparte.
    private static func esComentario(_ tipo: String) -> Bool {
        !["/Link", "/Widget", "/Popup", "/FileAttachment"].contains(tipo)
    }

    /// Una acción que ejecuta código o abre otro programa.
    private static func esScript(_ accion: [String: Any]?) -> Bool {
        guard let tipo = accion?["/S"] as? String else { return false }
        return tipo == "/JavaScript" || tipo == "/Launch"
    }

    /// Llama a `visitar` con `diccionario` y con cada diccionario anidado en él
    /// (sin seguir referencias a otros objetos).
    private static func recorrer(_ diccionario: [String: Any], _ visitar: ([String: Any]) -> Void) {
        visitar(diccionario)
        for valor in diccionario.values { recorrerValor(valor, visitar) }
    }

    private static func recorrerValor(_ valor: Any, _ visitar: ([String: Any]) -> Void) {
        if let d = valor as? [String: Any] { recorrer(d, visitar) }
        if let l = valor as? [Any] { for v in l { recorrerValor(v, visitar) } }
    }

    /// Cuántas veces se ha guardado añadiendo al final. Cada guardado así deja
    /// otro `startxref`; los PDF linealizados («vista web rápida») traen uno
    /// más de serie.
    static func versionesAnteriores(_ url: URL) -> Int {
        guard let datos = try? Data(contentsOf: url, options: .mappedIfSafe) else { return 0 }
        let marca = Data("startxref".utf8)
        var cuenta = 0
        var desde = datos.startIndex
        while let r = datos.range(of: marca, in: desde..<datos.endIndex) {
            cuenta += 1
            desde = r.upperBound
        }
        let principio = datos.prefix(1024)
        let linealizado = principio.range(of: Data("/Linearized".utf8)) != nil
        return max(0, cuenta - 1 - (linealizado ? 1 : 0))
    }

    /// Autor y programa del XMP del documento.
    private static func detalleXMP(_ url: URL, objeto: Int, motor: MotorQpdf) async -> [DatosOcultos.Dato] {
        guard let (codigo, texto) = try? await motor.ejecutar(argumentos: ["--show-object=\(objeto)", "--filtered-stream-data", url.path]),
              codigo == 0 || codigo == 3
        else { return [] }
        var datos: [DatosOcultos.Dato] = []
        let autores = valoresXML(texto, etiqueta: "dc:creator")
        if !autores.isEmpty { datos.append(.init(nombre: "Autor", valor: autores.joined(separator: ", "))) }
        for (etiqueta, nombre) in [("xmp:CreatorTool", "Programa"), ("pdf:Producer", "Generado con")] {
            if let valor = valoresXML(texto, etiqueta: etiqueta).first { datos.append(.init(nombre: nombre, valor: valor)) }
        }
        return datos
    }

    /// Texto de `<etiqueta>…</etiqueta>`, o de sus `<rdf:li>`, o el atributo `etiqueta="…"`.
    static func valoresXML(_ xml: String, etiqueta: String) -> [String] {
        let nombre = NSRegularExpression.escapedPattern(for: etiqueta)
        var valores: [String] = []
        if let bloque = xml.firstMatch(of: try! Regex("<\(nombre)[^>]*>([\\s\\S]*?)</\(nombre)>")) {
            let dentro = String(bloque.output[1].substring ?? "")
            let items = dentro.matches(of: try! Regex("<rdf:li[^>]*>([\\s\\S]*?)</rdf:li>")).compactMap { $0.output[1].substring.map(String.init) }
            valores = items.isEmpty ? [dentro] : items
        } else if let atributo = xml.firstMatch(of: try! Regex("\(nombre)=\"([^\"]*)\"")) {
            valores = [String(atributo.output[1].substring ?? "")]
        }
        return valores.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // MARK: Limpiar

    /// Guarda en `destino` una copia sin lo que diga `quitar`, la vuelve a leer
    /// y comprueba que no queda nada de ello ni versiones anteriores. Con
    /// `quitar` vacío solo se quitan las versiones anteriores, si las hay.
    static func limpiar(
        _ origen: URL, en destino: URL, quitar: Set<ParteOculta>,
        motor: MotorQpdf? = MotorQpdf.localizar()
    ) async throws -> ResultadoLimpieza {
        guard let motor else { throw ErrorLimpieza.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let paginas = try OperacionesPDF.abrir(origen).pageCount
        let antes = try await leer(origen, motor: motor)
        guard quitar.contains(where: antes.tiene) || antes.versionesAnteriores > 0 else { throw ErrorLimpieza.nadaQueQuitar }
        let objetos = try await objetos(de: origen, motor: motor)
        let parche = cambios(objetos, quitar: quitar)

        let carpeta = destino.deletingLastPathComponent()
        let id = UUID().uuidString
        let json = carpeta.appendingPathComponent(".\(id)-limpiar.json")
        let temporal = carpeta.appendingPathComponent(".\(id).pdf")
        defer {
            for url in [json, temporal] { try? FileManager.default.removeItem(at: url) }
        }
        var argumentos = [origen.path]
        if !parche.isEmpty {
            try JSONSerialization.data(withJSONObject: ["qpdf": [objetos.cabecera, parche]]).write(to: json)
            argumentos.append("--update-from-json=\(json.path)")
        }
        argumentos.append(temporal.path)
        let (codigo, salida) = try await motor.ejecutar(argumentos: argumentos)
        guard codigo == 0 || codigo == 3, FileManager.default.fileExists(atPath: temporal.path) else {
            throw ErrorLimpieza.qpdfFallo(ultimaLinea(salida))
        }

        guard let copia = PDFDocument(url: temporal), copia.pageCount == paginas else {
            throw ErrorPDF.verificacionFallida(esperadas: paginas, obtenidas: PDFDocument(url: temporal)?.pageCount ?? 0)
        }
        let despues = try await leer(temporal, motor: motor)
        if let queda = quitar.sorted(by: { $0.rawValue < $1.rawValue }).first(where: { despues.tiene($0) }) {
            throw ErrorLimpieza.quedanDatos(queda.enFrase)
        }
        if despues.versionesAnteriores > 0 { throw ErrorLimpieza.quedanDatos("versiones anteriores dentro") }
        // Leer la copia mira lo que cuelga de las páginas y del catálogo. Además
        // se miran todos los objetos que quedan, por si algo sigue por otro camino.
        if let queda = restos(try await Self.objetos(de: temporal, motor: motor), quitar: quitar) {
            throw ErrorLimpieza.quedanDatos(queda.enFrase)
        }

        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
        return ResultadoLimpieza(antes: antes, despues: despues, quitado: quitar.filter { antes.tiene($0) })
    }

    /// Los objetos que cambian, en el formato de `--update-from-json`. De los
    /// streams solo se manda el diccionario: qpdf conserva su contenido.
    static func cambios(_ objetos: Objetos, quitar: Set<ParteOculta>) -> [String: Any] {
        var nuevos: [String: [String: Any]] = [:]
        func actual(_ clave: String) -> [String: Any]? { nuevos[clave] ?? objetos.diccionarioPropio(clave) }

        // Lo que puede estar en cualquier objeto.
        for clave in objetos.tabla.keys where clave.hasPrefix("obj:") {
            guard let diccionario = objetos.diccionarioPropio(clave) else { continue }
            var cambiado = false
            let limpio = limpiarDiccionario(diccionario, quitar: quitar, objetos: objetos, cambiado: &cambiado)
            if cambiado { nuevos[clave] = limpio }
        }

        // El catálogo: adjuntos, JavaScript de documento y marcadores.
        if let claveCatalogo = objetos.claveCatalogo, var catalogo = actual(claveCatalogo) {
            var cambiado = false
            if let valorNombres = catalogo["/Names"] {
                let claveNombres = (valorNombres as? String).flatMap(Objetos.clave)
                if var nombres = claveNombres.flatMap(actual) ?? (valorNombres as? [String: Any]) {
                    let antes = nombres.count
                    if quitar.contains(.adjuntos) { nombres.removeValue(forKey: "/EmbeddedFiles") }
                    if quitar.contains(.javascript) { nombres.removeValue(forKey: "/JavaScript") }
                    if nombres.count != antes {
                        if nombres.isEmpty {
                            catalogo.removeValue(forKey: "/Names")
                            cambiado = true
                        } else if let claveNombres {
                            nuevos[claveNombres] = nombres
                        } else {
                            catalogo["/Names"] = nombres
                            cambiado = true
                        }
                    }
                }
            }
            if quitar.contains(.marcadores), catalogo["/Outlines"] != nil {
                catalogo.removeValue(forKey: "/Outlines")
                if catalogo["/PageMode"] as? String == "/UseOutlines" { catalogo.removeValue(forKey: "/PageMode") }
                cambiado = true
            }
            if cambiado { nuevos[claveCatalogo] = catalogo }
        }

        // Las anotaciones de cada página.
        if quitar.contains(.comentarios) || quitar.contains(.adjuntos) {
            for clave in objetos.paginas() {
                guard var pagina = actual(clave), let anotaciones = objetos.lista(pagina["/Annots"]) else { continue }
                func sobra(_ anotacion: Any) -> Bool {
                    let tipo = objetos.diccionario(anotacion)?["/Subtype"] as? String ?? ""
                    return (quitar.contains(.adjuntos) && tipo == "/FileAttachment")
                        || (quitar.contains(.comentarios) && esComentario(tipo))
                }
                let quitadas = Set(anotaciones.filter(sobra).compactMap { $0 as? String })
                // Una ventanita se va con su anotación: si se quedara, su /Parent
                // mantendría la anotación dentro del archivo.
                let quedan = anotaciones.filter { anotacion in
                    if sobra(anotacion) { return false }
                    let a = objetos.diccionario(anotacion)
                    if a?["/Subtype"] as? String == "/Popup" {
                        if let padre = a?["/Parent"] as? String { return !quitadas.contains(padre) }
                        return !quitar.contains(.comentarios)
                    }
                    return true
                }
                guard quedan.count != anotaciones.count else { continue }
                if quedan.isEmpty { pagina.removeValue(forKey: "/Annots") } else { pagina["/Annots"] = quedan }
                nuevos[clave] = pagina
            }
        }

        var resultado: [String: Any] = [:]
        for (clave, diccionario) in nuevos {
            resultado[clave] = objetos.esStream(clave) ? ["stream": ["dict": diccionario]] : ["value": diccionario]
        }
        var trailer = objetos.trailer
        if quitar.contains(.informacion), trailer["/Info"] != nil {
            for clave in ["/Info", "/Prev", "/XRefStm"] { trailer.removeValue(forKey: clave) }
            resultado["trailer"] = ["value": trailer]
        }
        for clave in sinCamino(objetos, nuevos: nuevos, trailer: trailer) { resultado[clave] = ["value": NSNull()] }
        return resultado
    }

    /// Claves que solo señalan hacia atrás o hacia un lado: la página de una
    /// anotación, el comentario de una ventanita o de una respuesta, y la
    /// estructura de accesibilidad, que nombra anotaciones para leerlas.
    private static let haciaAtras: Set<String> = ["/Parent", "/P", "/IRT", "/Pg", "/StructTreeRoot"]

    /// Lo que se ha soltado puede seguir dentro del archivo si otro objeto lo
    /// nombra por uno de esos caminos de lado: qpdf solo descarta lo que nada
    /// nombra. Esta función busca lo que cuelga de lo soltado y ya no se alcanza
    /// desde el tráiler por un camino normal, para dejarlo en nulo. Lo que se
    /// comparte con lo que se queda (una fuente, una imagen) se alcanza y no se toca.
    static func sinCamino(_ objetos: Objetos, nuevos: [String: [String: Any]], trailer: [String: Any]) -> Set<String> {
        func antes(_ clave: String) -> [String] { referencias(objetos.valorPropio(clave), saltando: haciaAtras) }
        func despues(_ clave: String) -> [String] {
            if let nuevo = nuevos[clave] { return referencias(nuevo, saltando: haciaAtras) }
            return antes(clave)
        }
        // Lo soltado: referencias que estaban y ya no están.
        var soltado: Set<String> = []
        for clave in nuevos.keys { soltado.formUnion(Set(antes(clave)).subtracting(despues(clave))) }
        soltado.formUnion(Set(referencias(objetos.trailer, saltando: ["/Prev", "/XRefStm"]))
            .subtracting(referencias(trailer, saltando: ["/Prev", "/XRefStm"])))
        guard !soltado.isEmpty else { return [] }

        func alcanzables(desde inicio: [String], siguiendo hijos: (String) -> [String]) -> Set<String> {
            var vistos: Set<String> = []
            var pendientes = inicio
            while let clave = pendientes.popLast() {
                guard objetos.tabla[clave] != nil, vistos.insert(clave).inserted else { continue }
                pendientes.append(contentsOf: hijos(clave))
            }
            return vistos
        }
        let colgado = alcanzables(desde: Array(soltado), siguiendo: antes)
        let vivo = alcanzables(desde: referencias(trailer, saltando: ["/Prev", "/XRefStm"]), siguiendo: despues)
        return colgado.subtracting(vivo)
    }

    /// Las referencias («obj:…») dentro de un valor del JSON, sin seguirlas.
    static func referencias(_ valor: Any?, saltando: Set<String> = []) -> [String] {
        var resultado: [String] = []
        func visitar(_ v: Any?) {
            if let texto = v as? String, let clave = Objetos.clave(texto) { resultado.append(clave) }
            if let d = v as? [String: Any] { for (k, hijo) in d where !saltando.contains(k) { visitar(hijo) } }
            if let l = v as? [Any] { for hijo in l { visitar(hijo) } }
        }
        visitar(valor)
        return resultado
    }

    /// Quita de `diccionario` y de los que lleva dentro las claves que tocan.
    private static func limpiarDiccionario(
        _ diccionario: [String: Any], quitar: Set<ParteOculta>, objetos: Objetos, cambiado: inout Bool
    ) -> [String: Any] {
        var d = diccionario
        var claves: [String] = []
        if quitar.contains(.xmp) { claves.append("/Metadata") }
        if quitar.contains(.datosPrograma) { claves.append("/PieceInfo") }
        if quitar.contains(.miniaturas) { claves.append("/Thumb") }
        if quitar.contains(.adjuntos) { claves.append("/AF") }
        if quitar.contains(.javascript) {
            claves.append("/AA")
            for accion in ["/A", "/OpenAction"] where esScript(objetos.diccionario(d[accion])) { claves.append(accion) }
        }
        for clave in claves where d[clave] != nil {
            d.removeValue(forKey: clave)
            cambiado = true
        }
        for (clave, valor) in d {
            d[clave] = limpiarValor(valor, quitar: quitar, objetos: objetos, cambiado: &cambiado)
        }
        return d
    }

    private static func limpiarValor(_ valor: Any, quitar: Set<ParteOculta>, objetos: Objetos, cambiado: inout Bool) -> Any {
        if let d = valor as? [String: Any] { return limpiarDiccionario(d, quitar: quitar, objetos: objetos, cambiado: &cambiado) }
        if let l = valor as? [Any] { return l.map { limpiarValor($0, quitar: quitar, objetos: objetos, cambiado: &cambiado) } }
        return valor
    }

    // MARK: Textos

    private static let nombres: [String: String] = [
        "/Title": "Título", "/Author": "Autor", "/Subject": "Asunto", "/Keywords": "Palabras clave",
        "/Creator": "Programa", "/Producer": "Generado con", "/CreationDate": "Creado", "/ModDate": "Modificado",
        "/Trapped": "Reventado",
    ]

    private static func nombreCampo(_ clave: String) -> String { nombres[clave] ?? String(clave.dropFirst()) }

    private static func orden(_ clave: String) -> Int {
        ["/Title", "/Author", "/Subject", "/Keywords", "/Creator", "/Producer", "/CreationDate", "/ModDate"].firstIndex(of: clave) ?? 99
    }

    /// «D:20261201093000+01'00'» → «1-dic-2026 09:30».
    static func fecha(_ texto: String) -> String {
        var t = Substring(texto)
        if t.hasPrefix("D:") { t = t.dropFirst(2) }
        let digitos = t.prefix { $0.isNumber }
        guard digitos.count >= 8,
              let anio = Int(digitos.prefix(4)), let mes = Int(digitos.dropFirst(4).prefix(2)), let dia = Int(digitos.dropFirst(6).prefix(2)),
              (1...12).contains(mes)
        else { return texto }
        let meses = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
        var resultado = "\(dia)-\(meses[mes - 1])-\(anio)"
        if digitos.count >= 12 { resultado += " \(digitos.dropFirst(8).prefix(2)):\(digitos.dropFirst(10).prefix(2))" }
        return resultado
    }

    private static func ultimaLinea(_ texto: String) -> String {
        texto.split(separator: "\n").last.map(String.init) ?? "error desconocido"
    }
}

/// Los objetos de un PDF tal como los da `qpdf --json-output` (versión 2).
struct Objetos {
    let cabecera: [String: Any]
    let tabla: [String: Any]

    var trailer: [String: Any] { (tabla["trailer"] as? [String: Any])?["value"] as? [String: Any] ?? [:] }
    var claveCatalogo: String? { (trailer["/Root"] as? String).flatMap(Self.clave) }
    var catalogo: [String: Any]? { claveCatalogo.flatMap(diccionarioPropio) }

    /// «12 0 R» → «obj:12 0 R».
    static func clave(_ referencia: String) -> String? {
        esReferencia(referencia) ? "obj:\(referencia)" : nil
    }

    static func numero(_ referencia: String) -> Int? {
        esReferencia(referencia) ? Int(referencia.split(separator: " ")[0]) : nil
    }

    static func esReferencia(_ texto: String) -> Bool {
        texto.wholeMatch(of: /\d+ \d+ R/) != nil
    }

    func esStream(_ clave: String) -> Bool { (tabla[clave] as? [String: Any])?["stream"] != nil }

    /// El diccionario del objeto `clave` («obj:…»): su valor, o el de su stream.
    func diccionarioPropio(_ clave: String) -> [String: Any]? {
        guard let objeto = tabla[clave] as? [String: Any] else { return nil }
        if let valor = objeto["value"] as? [String: Any] { return valor }
        return (objeto["stream"] as? [String: Any])?["dict"] as? [String: Any]
    }

    func valorPropio(_ clave: String) -> Any? {
        guard let objeto = tabla[clave] as? [String: Any] else { return nil }
        return objeto["value"] ?? ((objeto["stream"] as? [String: Any])?["dict"])
    }

    /// Sigue una referencia si lo es.
    func resolver(_ valor: Any?) -> Any? {
        if let texto = valor as? String {
            if texto.hasPrefix("obj:") { return valorPropio(texto) }
            if let clave = Self.clave(texto) { return valorPropio(clave) }
        }
        return valor
    }

    func diccionario(_ valor: Any?) -> [String: Any]? { resolver(valor) as? [String: Any] }
    func lista(_ valor: Any?) -> [Any]? { resolver(valor) as? [Any] }

    /// Texto de una cadena del JSON: «u:…» va tal cual; «b:…» es hexadecimal
    /// (UTF-16 con su marca, o Latin-1).
    func texto(_ valor: Any?) -> String? {
        guard let cadena = resolver(valor) as? String else { return nil }
        if cadena.hasPrefix("u:") { return String(cadena.dropFirst(2)) }
        if cadena.hasPrefix("b:") {
            let hex = Array(cadena.dropFirst(2))
            var bytes: [UInt8] = []
            var i = 0
            while i + 1 < hex.count {
                if let b = UInt8(String(hex[i...i + 1]), radix: 16) { bytes.append(b) }
                i += 2
            }
            if bytes.starts(with: [0xFE, 0xFF]) { return String(bytes: bytes.dropFirst(2), encoding: .utf16BigEndian) }
            return String(bytes: bytes, encoding: .isoLatin1)
        }
        if cadena.hasPrefix("/") { return String(cadena.dropFirst()) }
        return cadena
    }

    /// Las claves («obj:…») de las páginas, en orden.
    func paginas() -> [String] {
        var resultado: [String] = []
        var vistos: Set<String> = []
        func visitar(_ referencia: Any?) {
            guard let r = referencia as? String, let clave = Self.clave(r), vistos.insert(clave).inserted,
                  let nodo = diccionarioPropio(clave)
            else { return }
            if let hijos = lista(nodo["/Kids"]) {
                for hijo in hijos { visitar(hijo) }
            } else {
                resultado.append(clave)
            }
        }
        visitar(catalogo?["/Pages"])
        return resultado
    }

    /// Las entradas de un árbol de nombres (`/Names` y `/Kids`).
    func arbolDeNombres(_ raiz: Any?) -> [(clave: String, valor: Any)] {
        var resultado: [(String, Any)] = []
        var profundidad = 0
        func visitar(_ nodo: Any?) {
            guard profundidad < 32, let d = diccionario(nodo) else { return }
            if let nombres = lista(d["/Names"]) {
                var i = 0
                while i + 1 < nombres.count {
                    resultado.append((texto(nombres[i]) ?? "sin nombre", nombres[i + 1]))
                    i += 2
                }
            }
            profundidad += 1
            for hijo in lista(d["/Kids"]) ?? [] { visitar(hijo) }
            profundidad -= 1
        }
        visitar(raiz)
        return resultado
    }
}
