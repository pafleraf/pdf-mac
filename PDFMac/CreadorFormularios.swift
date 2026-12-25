import CoreGraphics
import Foundation
import PDFKit

/// Errores de «Crear formularios», con el texto que ve el usuario.
enum ErrorCrearFormulario: LocalizedError, Equatable {
    case sinQpdf
    case sinCambios
    case protegido(String)
    case danado(String)
    case xfa
    case certificado
    case paginaFueraDeRango(Int, total: Int)
    case noComprobado

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Hace falta qpdf. Instálalo con «brew install qpdf»."
        case .sinCambios: "No hay ningún cambio que guardar."
        case let .protegido(nombre): "«\(nombre)» está protegido. Quítale antes la contraseña o los límites con «Proteger con contraseña», si puedes."
        case let .danado(nombre): "«\(nombre)» tiene la estructura dañada y no se le pueden añadir campos. Pásalo antes por «Reparar PDF»."
        case .xfa: "Es un formulario XFA de Adobe. Los campos nuevos no se verían en Acrobat, así que la app no los añade."
        case .certificado: "Quien certificó este PDF no permite añadirle campos: su certificación dejaría de valer."
        case let .paginaFueraDeRango(pagina, total): "La página \(pagina) no existe: el documento tiene \(total)."
        case .noComprobado: "Los campos no han pasado la comprobación. No se ha guardado nada."
        }
    }
}

/// Un campo que se pone sobre la página.
///
/// `marco` va en puntos sobre la página tal como se ve (con el giro aplicado),
/// con el origen arriba a la izquierda y la y hacia abajo.
struct CampoNuevo: Identifiable, Equatable, Sendable {
    enum Clase: String, CaseIterable, Identifiable, Sendable {
        case texto, parrafo, casilla, opcion, lista
        var id: Self { self }
        var nombre: String {
            switch self {
            case .texto: "Texto"
            case .parrafo: "Texto largo"
            case .casilla: "Casilla"
            case .opcion: "Opción"
            case .lista: "Lista"
            }
        }
        var simbolo: String {
            switch self {
            case .texto: "character.cursor.ibeam"
            case .parrafo: "text.justify.left"
            case .casilla: "checkmark.square"
            case .opcion: "smallcircle.filled.circle"
            case .lista: "chevron.up.chevron.down"
            }
        }
        /// Casillas y opciones: siempre cuadradas y sin letra que elegir.
        var esBoton: Bool { self == .casilla || self == .opcion }
    }

    var id = UUID()
    /// Los que comparten grupo son el mismo campo del PDF: las opciones entre
    /// las que se elige una, o un texto repetido en varias páginas.
    var grupo = UUID()
    var clase: Clase
    /// Página, desde 0.
    var pagina: Int
    var marco: CGRect
    var nombre = ""
    var ayuda = ""
    var obligatorio = false
    /// Tamaño de la letra, en puntos.
    var tamano: CGFloat = 11
    /// Máximo de caracteres.
    var limite: Int?
    var borde = true
    /// Lo que se puede elegir en una lista.
    var elementos: [String] = []
    /// Lo que significa este botón de opción.
    var opcion = ""
    /// El objeto del PDF del que se leyó.
    var referencia: String?
    /// Ya tenía algo escrito o marcado.
    var escrito = false

    /// Lo que se guarda, sin lo que solo sirve en pantalla.
    fileprivate var guardado: CampoNuevo {
        var c = self
        c.id = CampoNuevo.nadie
        c.grupo = CampoNuevo.nadie
        return c
    }

    private static let nadie = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}

/// Campo que ha puesto otro programa: se ve, pero no se toca.
struct CampoAjeno: Equatable, Sendable {
    var pagina: Int
    var marco: CGRect
    var nombre: String
}

struct FormularioLeido: Equatable, Sendable {
    var propios: [CampoNuevo] = []
    var ajenos: [CampoAjeno] = []
    var firmado = false
}

/// Pone campos rellenables en un PDF (AcroForm).
///
/// Se añaden al final del archivo, sin reescribir lo que había. Los campos y sus
/// dibujos se escriben a mano: PDFKit estropea las casillas y las opciones.
enum CreadorFormularios {
    /// Señala en el PDF los campos hechos con la app, para poder corregirlos después.
    private static let marca = "/PMACCampo", marcaOpcion = "/PMACOpcion"

    // MARK: Leer

    static func leer(_ url: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> FormularioLeido {
        _ = try OperacionesPDF.abrir(url)
        guard let motor else { throw ErrorCrearFormulario.sinQpdf }
        return try leer(try await abrir(url, motor: motor).objetos, url)
    }

    /// Abre el PDF para añadirle cosas, con los errores contados para esta herramienta.
    private static func abrir(_ url: URL, motor: MotorQpdf) async throws -> ActualizacionPDF {
        let pdf: ActualizacionPDF
        do { pdf = try await ActualizacionPDF(url, motor: motor) } catch let e as ErrorFirmaDigital {
            if case .protegido = e { throw ErrorCrearFormulario.protegido(url.lastPathComponent) }
            throw ErrorCrearFormulario.danado(url.lastPathComponent)
        }
        let o = pdf.objetos
        if o.diccionario(o.catalogo?["/AcroForm"])?["/XFA"] != nil { throw ErrorCrearFormulario.xfa }
        // Ningún nivel de certificación admite campos nuevos: como mucho, rellenar, firmar y comentar.
        if o.diccionario(o.catalogo?["/Perms"])?["/DocMDP"] != nil { throw ErrorCrearFormulario.certificado }
        return pdf
    }

    private static func leer(_ o: Objetos, _ url: URL) throws -> FormularioLeido {
        let documento = try OperacionesPDF.abrir(url)
        var salida = FormularioLeido(), grupos: [String: UUID] = [:]
        for (i, clave) in o.paginas().enumerated() {
            guard let hoja = documento.page(at: i), let pagina = o.diccionarioPropio(clave) else { continue }
            for case let anotacion in o.lista(pagina["/Annots"]) ?? [] {
                guard let widget = o.diccionario(anotacion), o.resolver(widget["/Subtype"]) as? String == "/Widget",
                      let r = o.lista(widget["/Rect"])?.compactMap({ (o.resolver($0) as? NSNumber)?.doubleValue }), r.count == 4 else { continue }
                let marco = aVista(CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1]).standardized, hoja)
                let suelto = widget["/T"] != nil || widget["/Parent"] == nil
                let campo = suelto ? widget : o.diccionario(widget["/Parent"]) ?? widget
                guard let ref = anotacion as? String, campo[marca] != nil,
                      var nuevo = propio(widget, campo, o, pagina: i, marco: marco) else {
                    salida.ajenos.append(CampoAjeno(pagina: i, marco: marco, nombre: o.texto(campo["/T"]) ?? ""))
                    continue
                }
                nuevo.referencia = ref
                let raiz = suelto ? ref : widget["/Parent"] as? String ?? ref
                nuevo.grupo = grupos[raiz] ?? nuevo.grupo
                grupos[raiz] = nuevo.grupo
                salida.propios.append(nuevo)
            }
        }
        func firmada(_ nodo: Any, _ tipo: String?, _ vistos: Set<String>) -> Bool {
            if let r = nodo as? String, vistos.contains(r) { return false }
            guard let c = o.diccionario(nodo) else { return false }
            let clase = o.resolver(c["/FT"]) as? String ?? tipo
            if clase == "/Sig", c["/V"] != nil { return true }
            let mas = vistos.union([nodo as? String ?? ""])
            return (o.lista(c["/Kids"]) ?? []).contains { firmada($0, clase, mas) }
        }
        salida.firmado = (o.lista(o.diccionario(o.catalogo?["/AcroForm"])?["/Fields"]) ?? []).contains { firmada($0, nil, []) }
        return salida
    }

    private static func propio(_ widget: [String: Any], _ campo: [String: Any], _ o: Objetos, pagina: Int, marco: CGRect) -> CampoNuevo? {
        func valor(_ clave: String) -> Any? { o.resolver(widget[clave] ?? campo[clave]) }
        let rasgos = valor("/Ff") as? Int ?? 0
        let clase: CampoNuevo.Clase
        switch valor("/FT") as? String {
        case "/Tx": clase = rasgos & Rasgo.variasLineas != 0 ? .parrafo : .texto
        case "/Ch": clase = .lista
        case "/Btn": clase = rasgos & Rasgo.opcion != 0 ? .opcion : .casilla
        default: return nil
        }
        var c = CampoNuevo(clase: clase, pagina: pagina, marco: marco)
        c.nombre = o.texto(campo["/T"]) ?? ""
        c.ayuda = o.texto(campo["/TU"]) ?? ""
        if c.ayuda == c.nombre { c.ayuda = "" }
        c.obligatorio = rasgos & Rasgo.obligatorio != 0
        c.limite = valor("/MaxLen") as? Int
        c.borde = o.diccionario(widget["/MK"])?["/BC"] != nil
        c.elementos = (o.lista(campo["/Opt"]) ?? []).compactMap { o.texto($0) }
        c.opcion = o.texto(widget[marcaOpcion]) ?? ""
        if let m = o.texto(valor("/DA"))?.firstMatch(of: /([\d.]+) Tf/), let n = Double(m.1), n > 0 { c.tamano = n }
        let escrito = o.resolver(campo["/V"]) as? String
        c.escrito = escrito.map { !["/Off", "u:", "b:"].contains($0) } ?? false
        return c
    }

    private enum Rasgo {
        static let obligatorio = 1 << 1, variasLineas = 1 << 12, siempreUna = 1 << 14, opcion = 1 << 15, desplegable = 1 << 17
    }

    private static func aVista(_ r: CGRect, _ hoja: PDFPage) -> CGRect {
        let v = r.applying(hoja.transform(for: .cropBox)).standardized
        return CGRect(x: v.minX, y: Recorte.tamanoVisible(hoja).height - v.maxY, width: v.width, height: v.height)
    }

    // MARK: Nombres

    /// El nombre como puede ir en el PDF: el punto separa niveles, así que no cabe.
    static func limpio(_ nombre: String) -> String {
        nombre.replacingOccurrences(of: ".", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// El nombre con el que se guardará cada grupo. Dos campos distintos no pueden llamarse igual.
    static func nombres(_ campos: [CampoNuevo], ajenos: [CampoAjeno]) -> [UUID: String] {
        var usados = Set(ajenos.map(\.nombre)), salida: [UUID: String] = [:]
        for c in enOrden(campos) where salida[c.grupo] == nil {
            let base = limpio(c.nombre).isEmpty ? c.clase.nombre : limpio(c.nombre)
            var n = 2, nombre = base
            while !usados.insert(nombre).inserted { nombre = "\(base) \(n)"; n += 1 }
            salida[c.grupo] = nombre
        }
        return salida
    }

    /// Como se leen: página a página, por renglones y de izquierda a derecha.
    static func enOrden(_ campos: [CampoNuevo]) -> [CampoNuevo] {
        Dictionary(grouping: campos, by: \.pagina).sorted { $0.key < $1.key }.flatMap { _, lista in
            var renglones: [[CampoNuevo]] = []
            for c in lista.sorted(by: { $0.marco.midY < $1.marco.midY }) {
                if let ultimo = renglones.last?.last, c.marco.midY - ultimo.marco.midY < 6 { renglones[renglones.count - 1].append(c) } else { renglones.append([c]) }
            }
            return renglones.flatMap { $0.sorted { $0.marco.minX < $1.marco.minX } }
        }
    }

    /// El nombre del estado marcado de cada opción de un grupo. Sin tildes ni
    /// espacios: hay lectores que no entienden otra cosa en ese sitio.
    static func estados(_ opciones: [String]) -> [String] {
        var usados: Set<String> = ["Off"]
        return opciones.enumerated().map { i, texto in
            let llano = String(texto.folding(options: .diacriticInsensitive, locale: nil).unicodeScalars.map {
                $0.isASCII && $0.properties.isAlphabetic || (48...57).contains($0.value) ? Character($0) : "_"
            }.prefix(40)).split(separator: "_").joined(separator: "_")
            let base = llano.isEmpty ? "Opcion\(i + 1)" : llano
            var n = 2, nombre = base
            while !usados.insert(nombre).inserted { nombre = "\(base)_\(n)"; n += 1 }
            return nombre
        }
    }

    // MARK: Guardar

    /// Guarda una copia con estos campos. Los hechos antes con la app que no
    /// estén en la lista se quitan, y los que no cambian se quedan como están.
    static func guardar(_ origen: URL, campos: [CampoNuevo], en destino: URL, motor: MotorQpdf? = MotorQpdf.localizar()) async throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try OperacionesPDF.abrir(origen)
        guard let motor else { throw ErrorCrearFormulario.sinQpdf }
        var pdf = try await abrir(origen, motor: motor)
        let o = pdf.objetos, antes = try leer(o, origen), total = documento.pageCount, clavesPagina = o.paginas()
        if let fuera = campos.first(where: { !(0..<total).contains($0.pagina) }) {
            throw ErrorCrearFormulario.paginaFueraDeRango(fuera.pagina + 1, total: total)
        }
        guard clavesPagina.count == total else { throw ErrorCrearFormulario.danado(origen.lastPathComponent) }

        // Un grupo se deja quieto si sus campos son justo los que se leyeron.
        func iguales(_ a: [CampoNuevo], _ b: [CampoNuevo]) -> Bool {
            a.count == b.count && a.allSatisfy { c in b.contains { $0.guardado == c.guardado } }
        }
        let grupos = Dictionary(grouping: enOrden(campos), by: \.grupo), anteriores = Dictionary(grouping: antes.propios, by: \.grupo)
        let quietos = grupos.filter { _, lista in anteriores.values.contains { iguales($0, lista) } }
        let quietas = Set(quietos.values.joined().compactMap(\.referencia))
        let quitadas = Set(antes.propios.compactMap(\.referencia)).subtracting(quietas)
        guard !quitadas.isEmpty || quietos.count < grupos.count else { throw ErrorCrearFormulario.sinCambios }

        // Los que no se tocan conservan su nombre, así que cuentan como ocupados.
        let fijos = quietos.values.compactMap(\.first).map { CampoAjeno(pagina: $0.pagina, marco: $0.marco, nombre: $0.nombre) }
        let nombres = nombres(campos.filter { quietos[$0.grupo] == nil }, ajenos: antes.ajenos + fijos)
        var formulario = o.diccionario(o.catalogo?["/AcroForm"]) ?? [:]
        let letra = ponerLetra(&formulario, &pdf)

        var raices: [String] = [], referencias: [UUID: String] = [:]
        for c in enOrden(campos) {
            if let r = c.referencia, quietas.contains(r) { referencias[c.id] = r }
        }
        var hechos: Set<UUID> = []
        for primero in enOrden(campos) where quietos[primero.grupo] == nil && hechos.insert(primero.grupo).inserted {
            let lista = grupos[primero.grupo]!
            var campo = datos(primero, nombre: nombres[primero.grupo]!, letra: letra)
            let raiz = pdf.reservar(), estados = estados(lista.map(\.opcion))
            raices.append(raiz)
            var hijos: [String] = []
            for (i, c) in lista.enumerated() {
                guard let hoja = documento.page(at: c.pagina) else { throw ErrorPDF.sinPaginas }
                var widget = widget(c, hoja: hoja, estado: c.clase == .opcion ? estados[i] : "Si", &pdf)
                widget["/P"] = String(clavesPagina[c.pagina].dropFirst(4))
                if lista.count == 1, c.clase != .opcion {
                    campo.merge(widget) { a, _ in a }
                    referencias[c.id] = raiz
                } else {
                    let hijo = pdf.reservar()
                    widget["/Parent"] = raiz
                    widget["/DA"] = campo["/DA"]
                    // Lo que leen en voz alta los lectores de pantalla.
                    let titulo = c.ayuda.isEmpty ? c.nombre : c.ayuda
                    widget["/TU"] = "u:" + (c.clase == .opcion ? "\(titulo): \(c.opcion)" : titulo)
                    pdf.poner(hijo, widget)
                    referencias[c.id] = hijo
                    hijos.append(hijo)
                }
            }
            if !hijos.isEmpty { campo["/Kids"] = hijos }
            pdf.poner(raiz, campo)
        }

        // Fuera las raíces de lo quitado y de lo cambiado.
        let raicesQuitadas = Set(quitadas.map { r -> String in
            let w = o.diccionario(r)
            return w?["/T"] != nil ? r : w?["/Parent"] as? String ?? r
        })
        let porPagina = Dictionary(grouping: enOrden(campos), by: \.pagina)
        var anotaciones: [Int: [String]] = [:]
        for i in 0..<total {
            let suyas = (porPagina[i] ?? []).compactMap { referencias[$0.id] }
            let cambia = suyas.contains { !quietas.contains($0) } || antes.propios.contains { $0.pagina == i && quitadas.contains($0.referencia ?? "") }
            if cambia { anotaciones[i] = suyas }
        }
        try pdf.ponerCampos(formulario, raices: raices, quitarRaices: raicesQuitadas, anotaciones: anotaciones, quitar: quitadas.union(quietas))

        let carpeta = try Compresor.carpetaTemporal(junto: destino)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let temporal = carpeta.appendingPathComponent("formulario.pdf")
        try pdf.montar().datos.write(to: temporal)
        let (codigo, _) = try await motor.ejecutar(argumentos: ["--check", temporal.path])
        let leido = try await leer(temporal, motor: motor)
        // Un aviso (3) puede venir ya del original.
        guard codigo == 0 || codigo == 3, try OperacionesPDF.numeroDePaginas(temporal) == total, leido.ajenos == antes.ajenos,
              leido.propios.count == campos.count, coinciden(leido.propios, campos) else { throw ErrorCrearFormulario.noComprobado }
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporal)
            } else {
                try FileManager.default.moveItem(at: temporal, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
    }

    /// Lo guardado está donde se puso y es de la misma clase.
    private static func coinciden(_ a: [CampoNuevo], _ b: [CampoNuevo]) -> Bool {
        b.allSatisfy { c in
            a.contains { $0.pagina == c.pagina && $0.clase == c.clase && abs($0.marco.minX - c.marco.minX) + abs($0.marco.minY - c.marco.minY)
                + abs($0.marco.width - c.marco.width) + abs($0.marco.height - c.marco.height) < 0.1 }
        }
    }

    /// Lo que es del campo entero, y no de cada sitio en el que sale.
    private static func datos(_ c: CampoNuevo, nombre: String, letra: String) -> [String: Any] {
        var campo: [String: Any] = ["/T": "u:" + nombre, "/TU": "u:" + (c.ayuda.isEmpty ? nombre : c.ayuda), marca: 1]
        var rasgos = c.obligatorio ? Rasgo.obligatorio : 0
        switch c.clase {
        case .texto, .parrafo:
            campo["/FT"] = "/Tx"
            if c.clase == .parrafo { rasgos |= Rasgo.variasLineas }
            if let limite = c.limite, limite > 0 { campo["/MaxLen"] = limite }
        case .lista:
            campo["/FT"] = "/Ch"
            rasgos |= Rasgo.desplegable
            campo["/Opt"] = c.elementos.map { "u:" + $0 }
        case .casilla, .opcion:
            campo["/FT"] = "/Btn"
            campo["/V"] = "/Off"
            if c.clase == .opcion { rasgos |= Rasgo.opcion | Rasgo.siempreUna }
        }
        campo["/Ff"] = rasgos
        campo["/DA"] = "u:" + (c.clase.esBoton ? "/ZaDb 0 Tf 0 g" : "/\(letra) \(ActualizacionPDF.numero(Double(c.tamano))) Tf 0 g")
        return campo
    }

    /// El campo en un sitio de una página, con su dibujo.
    private static func widget(_ c: CampoNuevo, hoja: PDFPage, estado: String, _ pdf: inout ActualizacionPDF) -> [String: Any] {
        let vuelta = hoja.transform(for: .cropBox).inverted(), alto = Recorte.tamanoVisible(hoja).height, m = c.marco
        let rect = CGRect(x: m.minX, y: alto - m.maxY, width: m.width, height: m.height).applying(vuelta).standardized
        // 4: se imprime.
        var w: [String: Any] = ["/Type": "/Annot", "/Subtype": "/Widget", "/F": 4, "/Rect": [rect.minX, rect.minY, rect.maxX, rect.maxY].map { Double($0) }]
        var aspecto: [String: Any] = [:]
        if c.borde {
            aspecto["/BC"] = [gris, gris, gris]
            w["/BS"] = ["/W": 1, "/S": "/S"] as [String: Any]
        }
        let giro = ((hoja.rotation % 360) + 360) % 360
        if giro != 0 { aspecto["/R"] = giro }
        if c.clase.esBoton { aspecto["/CA"] = "u:" + (c.clase == .opcion ? "l" : "4") }
        w["/MK"] = aspecto
        func dibujo(marcado: Bool) -> String {
            let ref = pdf.reservar()
            // Girado como la página, para que se vea derecho.
            pdf.poner(ref, stream: Data(contenido(c, marcado: marcado).utf8), [
                "/Type": "/XObject", "/Subtype": "/Form", "/BBox": [0, 0, Double(m.width), Double(m.height)],
                "/Matrix": [vuelta.a, vuelta.b, vuelta.c, vuelta.d, 0, 0].map { Double($0) }, "/Resources": [String: Any](),
            ])
            return ref
        }
        if c.clase.esBoton {
            w["/AS"] = "/Off"
            w["/AP"] = ["/N": ["/" + estado: dibujo(marcado: true), "/Off": dibujo(marcado: false)]]
            if c.clase == .opcion { w[marcaOpcion] = "u:" + c.opcion }
        } else {
            w["/AP"] = ["/N": dibujo(marcado: false)]
        }
        return w
    }

    private static let gris = 0.45

    /// El borde y, si está marcado, la señal.
    private static func contenido(_ c: CampoNuevo, marcado: Bool) -> String {
        func n(_ v: CGFloat) -> String { ActualizacionPDF.numero((Double(v) * 1000).rounded() / 1000) }
        let (an, al) = (c.marco.width, c.marco.height)
        func circulo(_ r: CGFloat) -> String {
            let k = r * 0.5523, x = an / 2, y = al / 2
            func p(_ a: CGFloat, _ b: CGFloat) -> String { "\(n(x + a)) \(n(y + b)) " }
            return p(r, 0) + "m " + p(r, k) + p(k, r) + p(0, r) + "c " + p(-k, r) + p(-r, k) + p(-r, 0) + "c "
                + p(-r, -k) + p(-k, -r) + p(0, -r) + "c " + p(k, -r) + p(r, -k) + p(r, 0) + "c h"
        }
        var s = ""
        if c.borde {
            s += "q \(gris) G 1 w " + (c.clase == .opcion ? circulo(min(an, al) / 2 - 0.5) : "0.5 0.5 \(n(an - 1)) \(n(al - 1)) re") + " S Q\n"
        }
        switch c.clase {
        case .texto, .parrafo, .lista: s += "/Tx BMC\nEMC\n"
        case .casilla where marcado:
            s += "q 0 G 1 J 1 j \(n(min(an, al) * 0.12)) w \(n(an * 0.22)) \(n(al * 0.52)) m \(n(an * 0.42)) \(n(al * 0.28)) l \(n(an * 0.78)) \(n(al * 0.76)) l S Q\n"
        case .opcion where marcado: s += "q 0 g \(circulo(min(an, al) * 0.27)) f Q\n"
        case .casilla, .opcion: break
        }
        return s
    }

    /// Se asegura de que el formulario tenga Helvetica con tildes y eñes, sin tocar las letras que ya trae.
    private static func ponerLetra(_ formulario: inout [String: Any], _ pdf: inout ActualizacionPDF) -> String {
        let o = pdf.objetos
        var recursos = o.diccionario(formulario["/DR"]) ?? [:], letras = o.diccionario(recursos["/Font"]) ?? [:]
        func sirve(_ nombre: String) -> Bool {
            let d = o.diccionario(letras["/" + nombre])
            return o.resolver(d?["/BaseFont"]) as? String == "/Helvetica" && o.resolver(d?["/Encoding"]) as? String == "/WinAnsiEncoding"
        }
        func poner(_ nombre: String, _ d: [String: Any]) {
            let ref = pdf.reservar()
            pdf.poner(ref, d.merging(["/Type": "/Font", "/Subtype": "/Type1"]) { a, _ in a })
            letras["/" + nombre] = ref
        }
        let helvetica: [String: Any] = ["/BaseFont": "/Helvetica", "/Encoding": "/WinAnsiEncoding"]
        let nombre: String
        if sirve("Helv") || letras["/Helv"] == nil { nombre = "Helv" } else { nombre = "HelvPMAC" }
        if !sirve(nombre) { poner(nombre, helvetica) }
        if letras["/ZaDb"] == nil { poner("ZaDb", ["/BaseFont": "/ZapfDingbats"]) }
        recursos["/Font"] = letras
        formulario["/DR"] = recursos
        if formulario["/DA"] == nil { formulario["/DA"] = "u:/\(nombre) 0 Tf 0 g" }
        return nombre
    }
}

extension ActualizacionPDF {
    /// Cuelga campos del formulario y de sus páginas, estén esas listas escritas
    /// dentro o en objetos aparte.
    /// - Parameters:
    ///   - anotaciones: por página, las que van al final de su lista.
    ///   - quitar: las que salen de las listas de esas páginas.
    mutating func ponerCampos(_ formulario: [String: Any], raices: [String], quitarRaices: Set<String> = [],
                              anotaciones: [Int: [String]], quitar: Set<String> = []) throws {
        let o = objetos
        guard let claveCatalogo = o.claveCatalogo, var catalogo = o.catalogo else { throw ErrorPDF.sinPaginas }
        var formulario = formulario
        func sin(_ lista: [Any]?, _ fuera: Set<String>) -> [Any] {
            (lista ?? []).filter { !(($0 as? String).map(fuera.contains) ?? false) }
        }
        let campos = sin(o.lista(formulario["/Fields"]), quitarRaices) + raices
        if let ref = formulario["/Fields"] as? String { poner(ref, campos) } else { formulario["/Fields"] = campos }
        if let ref = catalogo["/AcroForm"] as? String {
            poner(ref, formulario)
        } else {
            catalogo["/AcroForm"] = formulario
            poner(String(claveCatalogo.dropFirst(4)), catalogo)
        }
        let claves = o.paginas()
        for (i, nuevas) in anotaciones {
            guard claves.indices.contains(i), var pagina = o.diccionarioPropio(claves[i]) else { continue }
            let lista = sin(o.lista(pagina["/Annots"]), quitar) + nuevas
            if let ref = pagina["/Annots"] as? String { poner(ref, lista) } else {
                pagina["/Annots"] = lista
                poner(String(claves[i].dropFirst(4)), pagina)
            }
        }
    }
}
