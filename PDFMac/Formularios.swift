import CoreGraphics
import Foundation
import PDFKit

/// Errores de Rellenar formularios, con el texto que ve el usuario.
enum ErrorFormulario: LocalizedError, Equatable {
    case sinCampos
    case soloXFA
    case necesitaQpdf
    case giradasSinQpdf
    case qpdfFallo(String)

    var errorDescription: String? {
        switch self {
        case .sinCampos:
            "Este PDF no tiene campos para rellenar."
        case .soloXFA:
            "Es un formulario XFA (los «dinámicos» de Adobe): solo se puede rellenar con Adobe Acrobat o Adobe Reader."
        case .necesitaQpdf:
            "Para guardar las casillas y botones marcados sin aplanar hace falta qpdf. Instálalo con «brew install qpdf», o marca «Que no se pueda cambiar»."
        case .giradasSinQpdf:
            "Este formulario tiene textos en páginas giradas, y para que salgan derechos hace falta qpdf. Instálalo con «brew install qpdf»."
        case let .qpdfFallo(detalle):
            "qpdf no pudo guardar el formulario: \(detalle)"
        }
    }
}

/// Un campo del formulario, tal como está ahora. Es un valor: se puede pasar
/// entre hilos y comparar. `pagina` empieza en 0 y `marco` es el `/Rect`.
struct CampoFormulario: Identifiable, Sendable, Equatable {
    enum Tipo: Sendable, Equatable {
        case texto(variasLineas: Bool)
        case casilla
        /// Un botón de un grupo de opciones (radio).
        case opcion
        case lista(opciones: [String])
        case firma
        /// Botones que hacen algo al pulsarlos; no guardan nada.
        case pulsador
    }

    var id: Int
    var pagina: Int
    var marco: CGRect
    var nombre: String
    /// La etiqueta para personas (`/TU`) si la tiene; si no, el nombre.
    var etiqueta: String
    var tipo: Tipo
    /// Texto o elemento elegido; vacío si no tiene.
    var valor: String
    /// Para casillas y opciones: si está marcado.
    var marcado: Bool
    /// Para casillas y opciones: el nombre de su estado marcado (`/Si`, `/tarde`…).
    var nombreMarcado: String

    var rellenable: Bool {
        switch tipo {
        case .firma, .pulsador: false
        default: true
        }
    }

    var vacio: Bool {
        switch tipo {
        case .texto, .lista: valor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Una casilla sin marcar también es una respuesta. Las opciones se miran
        // por grupo, en `Formularios.pendientes`.
        case .opcion: !marcado
        case .casilla, .firma, .pulsador: false
        }
    }
}

enum TipoXFA: Sendable, Equatable {
    case ninguno
    /// XFA y campos normales a la vez: se rellenan los normales y se quita el XFA.
    case hibrido
    case puro
}

struct InfoFormulario: Sendable, Equatable {
    var campos: [CampoFormulario]
    var xfa: TipoXFA
}

/// Rellenar formularios PDF (AcroForm).
///
/// PDFKit dibuja bien los campos de texto y las listas al guardar, pero
/// estropea las casillas y botones de opción que se han tocado: deja un solo
/// dibujo, `/AS /Off` y el valor como texto, y Chrome los muestra sin marcar.
/// Los que no se tocan los deja bien. Por eso se guarda en dos pasos: PDFKit
/// escribe los textos y las listas sobre una copia limpia del original, y
/// después qpdf pone `/V` y `/AS` de cada casilla y opción.
///
/// En las páginas giradas PDFKit dibuja los textos sin mirar el giro. Ahí se le
/// da el campo con las medidas de la página ya derecha, y qpdf devuelve después
/// el campo a su sitio y gira el dibujo.
enum Formularios {

    // MARK: Leer

    static func leer(_ url: URL) throws -> InfoFormulario {
        let documento = try OperacionesPDF.abrir(url)
        let campos = campos(de: documento)
        let xfa = tipoXFA(url, hayCampos: campos.contains { $0.rellenable })
        if xfa == .puro { throw ErrorFormulario.soloXFA }
        guard campos.contains(where: { $0.rellenable }) else { throw ErrorFormulario.sinCampos }
        return InfoFormulario(campos: campos, xfa: xfa)
    }

    /// Los campos del documento en su estado actual, página a página y de arriba abajo.
    static func campos(de documento: PDFDocument) -> [CampoFormulario] {
        var resultado: [CampoFormulario] = []
        for i in 0..<documento.pageCount {
            guard let pagina = documento.page(at: i) else { continue }
            let widgets = pagina.annotations
                .filter { $0.type == "Widget" }
                .sorted { ($0.bounds.maxY, -$0.bounds.minX) > ($1.bounds.maxY, -$1.bounds.minX) }
            for anotacion in widgets {
                guard let tipo = tipo(de: anotacion) else { continue }
                let nombre = anotacion.fieldName ?? ""
                let etiqueta = (anotacion.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/TU")) as? String)
                    .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? nombre
                let boton = tipo == .casilla || tipo == .opcion
                resultado.append(CampoFormulario(
                    id: resultado.count, pagina: i, marco: anotacion.bounds, nombre: nombre, etiqueta: etiqueta, tipo: tipo,
                    valor: boton ? "" : (anotacion.widgetStringValue ?? ""),
                    marcado: boton && anotacion.buttonWidgetState == .onState,
                    nombreMarcado: boton ? anotacion.buttonWidgetStateString : ""))
            }
        }
        return resultado
    }

    private static func tipo(de anotacion: PDFAnnotation) -> CampoFormulario.Tipo? {
        switch anotacion.widgetFieldType {
        case .text: .texto(variasLineas: anotacion.isMultiline)
        case .choice: .lista(opciones: anotacion.choices ?? [])
        case .signature: .firma
        case .button:
            switch anotacion.widgetControlType {
            case .checkBoxControl: .casilla
            case .radioButtonControl: .opcion
            default: .pulsador
            }
        default: nil
        }
    }

    /// Mira `/AcroForm /XFA` en el catálogo.
    static func tipoXFA(_ url: URL, hayCampos: Bool) -> TipoXFA {
        guard let documento = CGPDFDocument(url as CFURL) else { return .ninguno }
        // El catálogo es del documento: tiene que seguir vivo mientras se lee.
        return withExtendedLifetime(documento) { tipoXFA(documento, hayCampos: hayCampos) }
    }

    private static func tipoXFA(_ documento: CGPDFDocument, hayCampos: Bool) -> TipoXFA {
        guard let catalogo = documento.catalog else { return .ninguno }
        var formulario: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalogo, "AcroForm", &formulario), let formulario else { return .ninguno }
        var objeto: CGPDFObjectRef?
        guard CGPDFDictionaryGetObject(formulario, "XFA", &objeto) else { return .ninguno }
        return hayCampos ? .hibrido : .puro
    }

    // MARK: Guardar

    /// Guarda una copia de `origen` con los valores de `campos` (sacados del
    /// documento que ha rellenado el usuario). Con `aplanar`, lo escrito pasa a
    /// formar parte de la página y ya no quedan campos.
    static func guardar(
        _ origen: URL, campos: [CampoFormulario], aplanar: Bool, en destino: URL,
        qpdf: MotorQpdf? = MotorQpdf.localizar()
    ) async throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let carpeta = destino.deletingLastPathComponent()
        let temporal = carpeta.appendingPathComponent(".\(UUID().uuidString)-formulario.pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }

        let documento = try OperacionesPDF.abrir(origen)
        let info = try leer(origen)
        let total = documento.pageCount

        if hayTextosGirados(campos, en: documento) {
            guard let qpdf else { throw ErrorFormulario.giradasSinQpdf }
            let girados = aplicar(campos, a: documento, botones: false, enderezar: true)
            guard documento.write(to: temporal) else { throw ErrorPDF.noSeEscribe(destino.lastPathComponent) }
            try await retocar(
                temporal, botones: aplanar ? [] : botonesCambiados(campos, info), girados: girados, comoSellos: aplanar,
                quitarXFA: info.xfa == .hibrido, qpdf: qpdf, carpeta: carpeta)
            if aplanar {
                // Los textos girados ya son sellos, que PDFKit no redibuja: se aplana todo como siempre.
                let retocado = try OperacionesPDF.abrir(temporal)
                try aplanarCopia(retocado, campos: campos, en: temporal, destino: destino)
                await repasar(temporal, qpdf: qpdf, carpeta: carpeta)
            }
        } else if aplanar {
            try aplanarCopia(documento, campos: campos, en: temporal, destino: destino)
        } else {
            let botones = botonesCambiados(campos, info)
            aplicar(campos, a: documento, botones: false)
            guard documento.write(to: temporal) else { throw ErrorPDF.noSeEscribe(destino.lastPathComponent) }
            if !botones.isEmpty || info.xfa == .hibrido {
                guard let qpdf else { throw ErrorFormulario.necesitaQpdf }
                try await retocar(temporal, botones: botones, quitarXFA: info.xfa == .hibrido, qpdf: qpdf, carpeta: carpeta)
            } else if let qpdf {
                await repasar(temporal, qpdf: qpdf, carpeta: carpeta)
            }
        }

        let obtenidas = PDFDocument(url: temporal)?.pageCount ?? 0
        guard obtenidas == total else { throw ErrorPDF.verificacionFallida(esperadas: total, obtenidas: obtenidas) }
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

    /// Al aplanar solo cuenta el dibujo: PDFKit puede marcar los botones él mismo.
    private static func aplanarCopia(_ documento: PDFDocument, campos: [CampoFormulario], en temporal: URL, destino: URL) throws {
        aplicar(campos, a: documento, botones: true)
        guard documento.write(to: temporal, withOptions: [.burnInAnnotationsOption: true]) else {
            throw ErrorPDF.noSeEscribe(destino.lastPathComponent)
        }
    }

    /// Todas las casillas y opciones si ha cambiado alguna; si no, ninguna.
    private static func botonesCambiados(_ campos: [CampoFormulario], _ info: InfoFormulario) -> [CampoFormulario] {
        let botones = campos.filter { $0.tipo == .casilla || $0.tipo == .opcion }
        let original = Dictionary(info.campos.map { (Clave($0), $0.marcado) }, uniquingKeysWith: { a, _ in a })
        return botones.contains { original[Clave($0)] != $0.marcado } ? botones : []
    }

    /// Si hay algo escrito que enderezar en una página girada: ahí no basta con PDFKit.
    static func hayTextosGirados(_ campos: [CampoFormulario], en documento: PDFDocument) -> Bool {
        let escritos = Set(campos.filter { campo in
            switch campo.tipo {
            case .texto, .lista: !campo.valor.isEmpty
            default: false
            }
        }.map { Clave($0) })
        return Set(campos.map(\.pagina)).contains { i in
            guard let pagina = documento.page(at: i), giro(pagina) != 0 else { return false }
            return pagina.annotations.contains {
                $0.type == "Widget" && escritos.contains(Clave(pagina: i, marco: $0.bounds)) && seEndereza($0, giro: giro(pagina))
            }
        }
    }

    /// Los textos de páginas giradas se enderezan, salvo en un impreso que se giró entero
    /// después de hacerlo: el campo no dice su giro y a la vista es más alto que ancho. Ahí
    /// derecho no cabría y se cortaría; se deja en el sentido de las etiquetas del impreso.
    private static func seEndereza(_ anotacion: PDFAnnotation, giro: Int) -> Bool {
        guard giro != 0 else { return false }
        let marco = anotacion.bounds.standardized
        if giro == 180 || marco.height >= marco.width { return true }
        let aspecto = anotacion.value(forAnnotationKey: .widgetAppearanceDictionary)
        let suyo = (aspecto as? PDFAppearanceCharacteristics)?.rotation ?? (aspecto as? [AnyHashable: Any])?["/R"] as? Int ?? 0
        return suyo % 360 != 0
    }

    /// 0, 90, 180 o 270, en el sentido del reloj.
    private static func giro(_ pagina: PDFPage) -> Int { ((pagina.rotation % 360) + 360) % 360 }

    /// PDFKit incrusta la letra de los textos sin decir cuánto ocupa (`/Length`). Los
    /// lectores lo toleran, pero es un error del archivo, y qpdf lo corrige al reescribirlo.
    /// Si no puede, la copia de PDFKit sigue valiendo.
    private static func repasar(_ archivo: URL, qpdf: MotorQpdf, carpeta: URL) async {
        let salida = carpeta.appendingPathComponent(".\(UUID().uuidString)-qpdf.pdf")
        defer { try? FileManager.default.removeItem(at: salida) }
        // 3: ha corregido algo.
        guard let r = try? await qpdf.ejecutar(argumentos: [archivo.path, salida.path]), r.codigo == 0 || r.codigo == 3,
              let paginas = PDFDocument(url: salida)?.pageCount, paginas == PDFDocument(url: archivo)?.pageCount else { return }
        _ = try? FileManager.default.replaceItemAt(archivo, withItemAt: salida)
    }

    /// Para encontrar el mismo widget en otro documento: página y marco.
    private struct Clave: Hashable {
        var pagina: Int
        var x: Int, y: Int, ancho: Int, alto: Int

        init(pagina: Int, marco: CGRect) {
            self.pagina = pagina
            let r = marco.standardized
            (x, y, ancho, alto) = (Int(r.minX.rounded()), Int(r.minY.rounded()), Int(r.width.rounded()), Int(r.height.rounded()))
        }

        init(_ campo: CampoFormulario) { self.init(pagina: campo.pagina, marco: campo.marco) }
    }

    /// Los campos que faltan por rellenar: textos y listas vacíos, y grupos de
    /// opciones sin ninguna elegida (una vez por grupo, con su primera opción).
    static func pendientes(_ campos: [CampoFormulario]) -> [CampoFormulario] {
        let elegidos = Set(campos.filter { $0.tipo == .opcion && $0.marcado }.map(\.nombre))
        var vistos = Set<String>()
        return campos.filter { campo in
            switch campo.tipo {
            case .texto, .lista: return campo.vacio
            case .opcion: return !elegidos.contains(campo.nombre) && vistos.insert(campo.nombre).inserted
            case .casilla, .firma, .pulsador: return false
            }
        }
    }

    /// Cuántos campos rellenables hay, contando cada grupo de opciones una vez.
    static func cuantos(_ campos: [CampoFormulario]) -> Int {
        let rellenables = campos.filter(\.rellenable)
        return rellenables.filter { $0.tipo != .opcion }.count
            + Set(rellenables.filter { $0.tipo == .opcion }.map(\.nombre)).count
    }

    /// Vuelve a dibujar los textos y listas que traen valor. Sirve para que el
    /// visor enseñe lo que ya venía escrito cuando el PDF no trae su dibujo.
    static func redibujar(_ documento: PDFDocument) {
        aplicar(campos(de: documento), a: documento, botones: false)
    }

    /// Un texto o lista de una página girada, mientras PDFKit lo dibuja derecho.
    private struct Girado {
        /// Dónde lo busca qpdf: un sitio provisional que no comparte con ningún otro.
        var clave: Clave
        var marco: CGRect
        var giro: Int
    }

    /// Pone los valores en las anotaciones de `documento`, buscando cada campo
    /// por su página y su marco. Los botones, solo si se pide.
    ///
    /// Con `enderezar`, los textos de páginas giradas se dibujan con el ancho y el
    /// alto que tienen a la vista, en un sitio provisional. Los devuelve para que
    /// `retocar` los deje donde estaban.
    @discardableResult
    private static func aplicar(_ campos: [CampoFormulario], a documento: PDFDocument, botones: Bool, enderezar: Bool = false) -> [Girado] {
        var girados: [Girado] = []
        let porClave = Dictionary(campos.map { (Clave($0), $0) }, uniquingKeysWith: { a, _ in a })
        for i in 0..<documento.pageCount {
            guard let pagina = documento.page(at: i) else { continue }
            for anotacion in pagina.annotations where anotacion.type == "Widget" {
                guard let campo = porClave[Clave(pagina: i, marco: anotacion.bounds)] else { continue }
                switch campo.tipo {
                case .texto, .lista:
                    // Se vuelve a poner aunque no cambie, para que PDFKit lo dibuje: hay
                    // programas (LibreOffice) que guardan el valor sin su dibujo, y
                    // entonces los visores que no lo rehacen lo enseñan vacío.
                    if !campo.valor.isEmpty {
                        let giro = giro(pagina)
                        if enderezar, seEndereza(anotacion, giro: giro) {
                            let marco = anotacion.bounds.standardized, tumbado = giro % 180 != 0
                            let provisional = CGRect(
                                x: -10_000 - CGFloat(girados.count) * 10, y: 0,
                                width: tumbado ? marco.height : marco.width, height: tumbado ? marco.width : marco.height)
                            // PDFKit pone el dibujo anterior de fondo y, con otras medidas, lo
                            // deforma. Sin él dibuja el borde y el fondo que dice `/MK`.
                            anotacion.removeValue(forAnnotationKey: .appearanceDictionary)
                            anotacion.bounds = provisional
                            girados.append(Girado(clave: Clave(pagina: i, marco: provisional), marco: marco, giro: giro))
                        }
                        anotacion.widgetStringValue = ""
                        anotacion.widgetStringValue = campo.valor
                    } else if !(anotacion.widgetStringValue ?? "").isEmpty {
                        anotacion.widgetStringValue = ""
                    }
                case .casilla, .opcion:
                    guard botones else { continue }
                    let estado: PDFWidgetCellState = campo.marcado ? .onState : .offState
                    if anotacion.buttonWidgetState != estado { anotacion.buttonWidgetState = estado }
                case .firma, .pulsador:
                    continue
                }
            }
        }
        return girados
    }

    // MARK: Retoques con qpdf

    /// Arregla con el JSON de qpdf lo que PDFKit deja mal en `archivo`:
    /// - Casillas y opciones: `/V` de cada campo y `/AS` de cada widget, sin tocar los dibujos.
    /// - Textos girados: los devuelve a su `/Rect` y gira su dibujo con `/Matrix`.
    ///   Con `comoSellos` dejan de ser campos, para aplanarlos después.
    private static func retocar(
        _ archivo: URL, botones: [CampoFormulario], girados: [Girado] = [], comoSellos: Bool = false,
        quitarXFA: Bool, qpdf: MotorQpdf, carpeta: URL
    ) async throws {
        let id = UUID().uuidString
        let json = carpeta.appendingPathComponent(".\(id)-formulario.json")
        let parche = carpeta.appendingPathComponent(".\(id)-parche.json")
        let salida = carpeta.appendingPathComponent(".\(id)-qpdf.pdf")
        defer {
            for url in [json, parche, salida] { try? FileManager.default.removeItem(at: url) }
        }

        let (codigo, texto) = try await qpdf.ejecutar(argumentos: ["--json-output", archivo.path, json.path])
        guard codigo == 0 || codigo == 3 else { throw ErrorFormulario.qpdfFallo(ultimaLinea(texto)) }
        guard let raiz = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any],
              let partes = raiz["qpdf"] as? [Any], partes.count == 2,
              var objetos = partes[1] as? [String: Any]
        else { throw ErrorFormulario.qpdfFallo("no se entiende su salida") }

        func diccionario(_ referencia: String) -> [String: Any]? {
            (objetos[referencia] as? [String: Any])?["value"] as? [String: Any]
        }
        func resolver(_ valor: Any?) -> [String: Any]? {
            if let d = valor as? [String: Any] { return d }
            if let r = valor as? String, r.hasSuffix(" R") { return diccionario("obj:\(r)") }
            return nil
        }

        // Página de cada widget: el orden de las páginas y sus /Annots.
        var paginaDe: [String: Int] = [:]
        for (i, referencia) in (listaPaginas(objetos) ?? []).enumerated() {
            guard let pagina = diccionario("obj:\(referencia)") else { continue }
            var anotaciones = pagina["/Annots"] as? [Any] ?? []
            if let r = pagina["/Annots"] as? String, let lista = (objetos["obj:\(r)"] as? [String: Any])?["value"] as? [Any] {
                anotaciones = lista
            }
            for case let a as String in anotaciones { paginaDe[a] = i }
        }

        let deseado = Dictionary(botones.map { (Clave($0), $0.marcado) }, uniquingKeysWith: { a, _ in a })
        var cambiados: [String: [String: Any]] = [:]
        func valor(_ referencia: String) -> [String: Any]? { cambiados[referencia] ?? diccionario(referencia) }

        // Primero los widgets: su /AS. Se anota qué estado queda en cada campo.
        var estadoCampo: [String: String] = [:]
        for (referencia, paginaIndice) in paginaDe {
            let clave = "obj:\(referencia)"
            guard var widget = valor(clave), (widget["/Subtype"] as? String) == "/Widget",
                  let rect = widget["/Rect"] as? [Double], rect.count == 4,
                  let apariencias = resolver(widget["/AP"]), let normal = resolver(apariencias["/N"])
            else { continue }
            let marco = CGRect(x: rect[0], y: rect[1], width: rect[2] - rect[0], height: rect[3] - rect[1])
            guard let marcado = deseado[Clave(pagina: paginaIndice, marco: marco)],
                  let encendido = normal.keys.first(where: { $0 != "/Off" })
            else { continue }
            let estado = marcado ? encendido : "/Off"
            widget["/AS"] = estado
            cambiados[clave] = widget
            // El campo es el propio widget o su /Parent.
            let campo = (widget["/T"] != nil || widget["/Parent"] == nil) ? clave : "obj:\(widget["/Parent"] as? String ?? "")"
            if marcado || estadoCampo[campo] == nil { estadoCampo[campo] = estado }
        }
        for (clave, estado) in estadoCampo {
            guard var campo = valor(clave) else { continue }
            campo["/V"] = estado
            cambiados[clave] = campo
        }

        // Los textos girados: a su sitio, y el dibujo girado como la página.
        var flujos: [String: [String: Any]] = [:]
        let porClave = Dictionary(girados.map { ($0.clave, $0) }, uniquingKeysWith: { a, _ in a })
        for (referencia, paginaIndice) in paginaDe where !girados.isEmpty {
            guard let widget = valor("obj:\(referencia)"), let rect = widget["/Rect"] as? [Double], rect.count == 4,
                  let girado = porClave[Clave(pagina: paginaIndice, marco: CGRect(x: rect[0], y: rect[1], width: rect[2] - rect[0], height: rect[3] - rect[1]))],
                  let dibujo = resolver(widget["/AP"])?["/N"] as? String,
                  let flujo = (objetos["obj:\(dibujo)"] as? [String: Any])?["stream"] as? [String: Any], var datos = flujo["dict"] as? [String: Any]
            else { continue }
            datos["/Matrix"] = switch girado.giro {
            case 90: [0, 1, -1, 0, 0, 0]
            case 180: [-1, 0, 0, -1, 0, 0]
            default: [0, -1, 1, 0, 0, 0]
            }
            flujos["obj:\(dibujo)"] = datos
            var nuevo = widget
            if comoSellos {
                nuevo = ["/Type": "/Annot", "/Subtype": "/Stamp"]
                for clave in ["/F", "/P"] { nuevo[clave] = widget[clave] }
            } else {
                // Para los programas que lo vuelvan a dibujar haciendo caso del giro.
                var aspecto = resolver(widget["/MK"]) ?? [:]
                aspecto["/R"] = girado.giro
                nuevo["/MK"] = aspecto
            }
            let m = girado.marco
            nuevo["/Rect"] = [m.minX, m.minY, m.maxX, m.maxY].map { Double($0) }
            nuevo["/AP"] = ["/N": dibujo]
            cambiados["obj:\(referencia)"] = nuevo
        }
        guard flujos.count == girados.count else { throw ErrorFormulario.qpdfFallo("no se encuentran los textos de las páginas giradas") }

        if quitarXFA, let (claveCatalogo, catalogo) = catalogo(objetos) {
            var nuevo = catalogo
            if var formulario = resolver(catalogo["/AcroForm"]) {
                formulario.removeValue(forKey: "/XFA")
                if let r = catalogo["/AcroForm"] as? String {
                    cambiados["obj:\(r)"] = formulario
                } else {
                    nuevo["/AcroForm"] = formulario
                    cambiados[claveCatalogo] = nuevo
                }
            }
        }
        guard !cambiados.isEmpty else { return }

        objetos = cambiados.mapValues { ["value": $0] }
        for (clave, datos) in flujos { objetos[clave] = ["stream": ["dict": datos]] }
        let cuerpo: [String: Any] = ["qpdf": [partes[0], objetos]]
        try JSONSerialization.data(withJSONObject: cuerpo).write(to: parche)
        let (codigo2, texto2) = try await qpdf.ejecutar(argumentos: [archivo.path, "--update-from-json=\(parche.path)", salida.path])
        guard codigo2 == 0 || codigo2 == 3, FileManager.default.fileExists(atPath: salida.path) else {
            throw ErrorFormulario.qpdfFallo(ultimaLinea(texto2))
        }
        _ = try FileManager.default.replaceItemAt(archivo, withItemAt: salida)
    }

    private static func ultimaLinea(_ texto: String) -> String {
        texto.split(separator: "\n").last.map(String.init) ?? "error desconocido"
    }

    /// El catálogo: el objeto con `/Type /Catalog`.
    private static func catalogo(_ objetos: [String: Any]) -> (String, [String: Any])? {
        for (clave, objeto) in objetos {
            if let valor = (objeto as? [String: Any])?["value"] as? [String: Any], (valor["/Type"] as? String) == "/Catalog" {
                return (clave, valor)
            }
        }
        return nil
    }

    /// Las páginas en orden, recorriendo el árbol desde el catálogo.
    private static func listaPaginas(_ objetos: [String: Any]) -> [String]? {
        func valor(_ r: String) -> [String: Any]? { (objetos["obj:\(r)"] as? [String: Any])?["value"] as? [String: Any] }
        guard let (_, cat) = catalogo(objetos), let raiz = cat["/Pages"] as? String else { return nil }
        var resultado: [String] = []
        var vistos = Set<String>()
        func recorrer(_ r: String) {
            guard vistos.insert(r).inserted, let nodo = valor(r) else { return }
            if (nodo["/Type"] as? String) == "/Page" {
                resultado.append(r)
            } else {
                for case let hijo as String in (nodo["/Kids"] as? [Any]) ?? [] { recorrer(hijo) }
            }
        }
        recorrer(raiz)
        return resultado
    }
}
