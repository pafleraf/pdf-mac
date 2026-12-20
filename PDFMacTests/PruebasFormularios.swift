import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PruebasFormularios-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Un PDF escrito a mano a partir de sus objetos (el 1 es el catálogo).
private func pdfAMano(_ objetos: [String], en url: URL) throws {
    var cuerpo = Data("%PDF-1.6\n".utf8)
    var posiciones: [Int] = []
    for (i, objeto) in objetos.enumerated() {
        posiciones.append(cuerpo.count)
        cuerpo.append(Data("\(i + 1) 0 obj\n\(objeto)\nendobj\n".utf8))
    }
    let inicio = cuerpo.count
    var xref = "xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n"
    for p in posiciones { xref += String(format: "%010d 00000 n \n", p) }
    xref += "trailer\n<< /Size \(objetos.count + 1) /Root 1 0 R >>\nstartxref\n\(inicio)\n%%EOF\n"
    cuerpo.append(Data(xref.utf8))
    try cuerpo.write(to: url)
}

private func flujo(_ diccionario: String, _ contenido: String) -> String {
    "<< \(diccionario) /Length \(contenido.utf8.count) >>\nstream\n\(contenido)\nendstream"
}

/// Un formulario como los que hace Acrobat: nombre, observaciones (varias
/// líneas), «acepto» (casilla sin marcar), «turno» (mañana o tarde), «provincia»
/// (lista), «copia» (casilla ya marcada) y una firma.
private func formulario(en carpeta: URL, nombre: String = "solicitud.pdf", xfa: Bool = false, campos: Bool = true,
                        provinciaSinDibujo: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    let texto = "BT /Helv 12 Tf 50 750 Td (Nombre:) Tj 0 -40 Td (Observaciones:) Tj 0 -80 Td (Acepto) Tj 0 -40 Td (Turno) Tj 0 -40 Td (Provincia:) Tj ET"
    let lleno = "q 0 g 2 2 12 12 re f Q", vacio = "q 0 G 0.5 0.5 15 15 re S Q"
    let anotaciones = campos ? "/Annots [6 0 R 7 0 R 8 0 R 10 0 R 11 0 R 12 0 R 16 0 R 17 0 R]" : ""
    let listaCampos = campos ? "[6 0 R 7 0 R 8 0 R 9 0 R 12 0 R 16 0 R 17 0 R]" : "[]"
    let extraXFA = xfa ? "/XFA 18 0 R" : ""
    var objetos = [
        "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields \(listaCampos) /DA (/Helv 0 Tf 0 g) /DR << /Font << /Helv 5 0 R >> >> \(extraXFA) >> >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /Helv 5 0 R >> >> /Contents 4 0 R \(anotaciones) >>",
        flujo("", texto),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (nombre) /TU (Nombre y apellidos) /Rect [150 740 450 765] /F 4 /P 3 0 R /DA (/Helv 12 Tf 0 g) /MK << /BC [0 0 0] >> >>",
        "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 4096 /T (observaciones) /Rect [150 640 450 720] /F 4 /P 3 0 R /DA (/Helv 10 Tf 0 g) /MK << /BC [0 0 0] >> >>",
        "<< /Type /Annot /Subtype /Widget /FT /Btn /T (acepto) /Rect [250 618 266 634] /F 4 /P 3 0 R /V /Off /AS /Off /MK << /BC [0 0 0] >> /AP << /N << /Si 13 0 R /Off 14 0 R >> >> >>",
        "<< /FT /Btn /Ff 49152 /T (turno) /V /Off /Kids [10 0 R 11 0 R] >>",
        "<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [250 578 266 594] /F 4 /P 3 0 R /AS /Off /MK << /BC [0 0 0] >> /AP << /N << /manana 15 0 R /Off 14 0 R >> >> >>",
        "<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [300 578 316 594] /F 4 /P 3 0 R /AS /Off /MK << /BC [0 0 0] >> /AP << /N << /tarde 15 0 R /Off 14 0 R >> >> >>",
        "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (provincia) \(provinciaSinDibujo ? "/V (Valencia)" : "") /Opt [(Madrid) (Sevilla) (Valencia)] /Rect [150 530 350 555] /F 4 /P 3 0 R /DA (/Helv 12 Tf 0 g) /MK << /BC [0 0 0] >> >>",
        flujo("/Type /XObject /Subtype /Form /BBox [0 0 16 16]", lleno),
        flujo("/Type /XObject /Subtype /Form /BBox [0 0 16 16]", vacio),
        flujo("/Type /XObject /Subtype /Form /BBox [0 0 16 16]", lleno),
        "<< /Type /Annot /Subtype /Widget /FT /Btn /T (copia) /Rect [450 618 466 634] /F 4 /P 3 0 R /V /Si /AS /Si /MK << /BC [0 0 0] >> /AP << /N << /Si 13 0 R /Off 14 0 R >> >> >>",
        "<< /Type /Annot /Subtype /Widget /FT /Sig /T (firma) /Rect [150 400 350 450] /F 4 /P 3 0 R >>",
    ]
    if xfa { objetos.append(flujo("", "<xdp:xdp xmlns:xdp=\"http://ns.adobe.com/xdp/\"></xdp:xdp>")) }
    try pdfAMano(objetos, en: url)
    return url
}

/// Lo que dice el archivo de un botón, leído con Quartz y no con PDFKit.
private struct EstadoBoton: Equatable {
    var valor: String?
    var apariencia: String?
    /// Los nombres de su `/AP /N`, si es un diccionario (on y off).
    var dibujos: Set<String>
}

/// Los botones de la primera página por nombre de campo; los de un grupo, como «turno/tarde».
private func botones(_ url: URL) throws -> [String: EstadoBoton] {
    // El documento tiene que seguir vivo mientras se leen sus diccionarios.
    let documento = try #require(CGPDFDocument(url as CFURL))
    defer { withExtendedLifetime(documento) {} }
    let pagina = try #require(documento.page(at: 1)?.dictionary)
    var lista: CGPDFArrayRef?
    guard CGPDFDictionaryGetArray(pagina, "Annots", &lista), let lista else { return [:] }
    func nombre(_ d: CGPDFDictionaryRef, _ clave: String) -> String? {
        var n: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(d, clave, &n) ? n.map { String(cString: $0) } : nil
    }
    func texto(_ d: CGPDFDictionaryRef, _ clave: String) -> String? {
        var s: CGPDFStringRef?
        return CGPDFDictionaryGetString(d, clave, &s) ? s.flatMap { CGPDFStringCopyTextString($0) as String? } : nil
    }
    var resultado: [String: EstadoBoton] = [:]
    for i in 0..<CGPDFArrayGetCount(lista) {
        var widget: CGPDFDictionaryRef?
        guard CGPDFArrayGetDictionary(lista, i, &widget), let widget else { continue }
        var campo = widget
        var padre: CGPDFDictionaryRef?
        if texto(widget, "T") == nil, CGPDFDictionaryGetDictionary(widget, "Parent", &padre), let padre { campo = padre }
        guard nombre(campo, "FT") == "Btn", let t = texto(campo, "T") else { continue }
        var dibujos = Set<String>()
        var ap: CGPDFDictionaryRef?, normal: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(widget, "AP", &ap), let ap, CGPDFDictionaryGetDictionary(ap, "N", &normal), let normal {
            CGPDFDictionaryApplyBlock(normal, { clave, _, _ in dibujos.insert(String(cString: clave)); return true }, nil)
        }
        let estado = EstadoBoton(valor: nombre(campo, "V"), apariencia: nombre(widget, "AS"), dibujos: dibujos)
        let clave = unsafeBitCast(campo, to: Int.self) == unsafeBitCast(widget, to: Int.self) ? t : "\(t)/\(dibujos.first { $0 != "Off" } ?? "?")"
        resultado[clave] = estado
    }
    return resultado
}

/// Rellena el documento como lo haría el usuario en la ventana.
private func rellenar(_ documento: PDFDocument, botones: Bool = true) {
    for anotacion in documento.page(at: 0)?.annotations ?? [] {
        switch (anotacion.widgetFieldType, anotacion.fieldName) {
        case (.text, "nombre"): anotacion.widgetStringValue = "Lucía Pérez Ñúñez"
        case (.text, "observaciones"): anotacion.widgetStringValue = "Primera línea\nSegunda línea"
        case (.choice, _): anotacion.widgetStringValue = "Sevilla"
        case (.button, "acepto") where botones: anotacion.buttonWidgetState = .onState
        case (.button, "copia") where botones: anotacion.buttonWidgetState = .offState
        case (.button, "turno") where botones:
            anotacion.buttonWidgetState = anotacion.buttonWidgetStateString == "tarde" ? .onState : .offState
        default: break
        }
    }
}

@Suite("Rellenar formularios")
struct PruebasFormularios {

    @Test func leeLosCamposConSuTipo() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let info = try Formularios.leer(try formulario(en: carpeta))

        #expect(info.xfa == .ninguno)
        let porNombre = Dictionary(grouping: info.campos, by: \.nombre)
        #expect(Set(porNombre.keys) == ["nombre", "observaciones", "acepto", "turno", "provincia", "copia", "firma"])
        let nombre = try #require(porNombre["nombre"]?.first)
        #expect(nombre.tipo == .texto(variasLineas: false))
        #expect(nombre.etiqueta == "Nombre y apellidos")
        #expect(porNombre["observaciones"]?.first?.tipo == .texto(variasLineas: true))
        #expect(porNombre["provincia"]?.first?.tipo == .lista(opciones: ["Madrid", "Sevilla", "Valencia"]))
        #expect(porNombre["acepto"]?.first?.tipo == .casilla)
        #expect(porNombre["acepto"]?.first?.marcado == false)
        #expect(porNombre["copia"]?.first?.marcado == true)
        #expect(porNombre["turno"]?.map(\.tipo) == [.opcion, .opcion])
        #expect(Set(porNombre["turno"]?.map(\.nombreMarcado) ?? []) == ["manana", "tarde"])
        #expect(porNombre["firma"]?.first?.tipo == .firma)
        #expect(porNombre["firma"]?.first?.rellenable == false)
        // De arriba abajo.
        #expect(info.campos.first?.nombre == "nombre")
        #expect(info.campos.map(\.id) == Array(0..<info.campos.count))
    }

    @Test func guardaLosValoresYLasCasillasQuedanBien() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try formulario(en: carpeta)
        let antes = try Data(contentsOf: origen)

        let vivo = try #require(PDFDocument(url: origen))
        rellenar(vivo)
        let destino = carpeta.appendingPathComponent("rellenado.pdf")
        try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: false, en: destino)

        // El original no cambia.
        #expect(try Data(contentsOf: origen) == antes)

        // Las casillas, por dentro: valor y estado son nombres y los dos dibujos siguen.
        let b = try botones(destino)
        #expect(b["acepto"] == EstadoBoton(valor: "Si", apariencia: "Si", dibujos: ["Si", "Off"]))
        #expect(b["copia"] == EstadoBoton(valor: "Off", apariencia: "Off", dibujos: ["Si", "Off"]))
        #expect(b["turno/tarde"] == EstadoBoton(valor: "tarde", apariencia: "tarde", dibujos: ["tarde", "Off"]))
        #expect(b["turno/manana"] == EstadoBoton(valor: "tarde", apariencia: "Off", dibujos: ["manana", "Off"]))

        // Y PDFKit lo vuelve a abrir con todo en su sitio.
        let guardado = try Formularios.leer(destino).campos
        let valor = { (n: String) in guardado.first { $0.nombre == n } }
        #expect(valor("nombre")?.valor == "Lucía Pérez Ñúñez")
        #expect(valor("observaciones")?.valor == "Primera línea\nSegunda línea")
        #expect(valor("provincia")?.valor == "Sevilla")
        #expect(valor("acepto")?.marcado == true)
        #expect(valor("copia")?.marcado == false)
        #expect(guardado.filter { $0.nombre == "turno" && $0.marcado }.map(\.nombreMarcado) == ["tarde"])
        // No quedan archivos temporales.
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: carpeta.path)) == ["solicitud.pdf", "rellenado.pdf"])
    }

    @Test func sinTocarLasCasillasNoHaceFaltaQpdf() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try formulario(en: carpeta)

        let vivo = try #require(PDFDocument(url: origen))
        rellenar(vivo, botones: false)
        let destino = carpeta.appendingPathComponent("rellenado.pdf")
        try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: false, en: destino, qpdf: nil)

        // La casilla que ya venía marcada sigue igual por dentro.
        let b = try botones(destino)
        #expect(b["copia"] == EstadoBoton(valor: "Si", apariencia: "Si", dibujos: ["Si", "Off"]))
        #expect(b["acepto"] == EstadoBoton(valor: "Off", apariencia: "Off", dibujos: ["Si", "Off"]))
        #expect(try Formularios.leer(destino).campos.first { $0.nombre == "nombre" }?.valor == "Lucía Pérez Ñúñez")
    }

    @Test func conCasillasYSinQpdfNoGuardaNada() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try formulario(en: carpeta)

        let vivo = try #require(PDFDocument(url: origen))
        rellenar(vivo)
        let destino = carpeta.appendingPathComponent("rellenado.pdf")
        await #expect(throws: ErrorFormulario.necesitaQpdf) {
            try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: false, en: destino, qpdf: nil)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["solicitud.pdf"])
    }

    @Test func aplanadoNoQuedanCamposYElTextoSeBusca() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try formulario(en: carpeta)

        let vivo = try #require(PDFDocument(url: origen))
        rellenar(vivo)
        let destino = carpeta.appendingPathComponent("aplanado.pdf")
        // Aplanar no necesita qpdf.
        try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: true, en: destino, qpdf: nil)

        let documento = try #require(PDFDocument(url: destino))
        let pagina = try #require(documento.page(at: 0))
        #expect(pagina.annotations.filter { $0.type == "Widget" }.isEmpty)
        let texto = try #require(documento.string)
        #expect(texto.contains("Lucía Pérez Ñúñez"))
        #expect(texto.contains("Segunda línea"))
        #expect(texto.contains("Sevilla"))

        // La casilla marcada se ve: hay píxeles negros donde estaba.
        let imagen = pagina.thumbnail(of: CGSize(width: 595, height: 842), for: .mediaBox)
        let tiff = try #require(imagen.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        let escala = CGFloat(bitmap.pixelsWide) / 595
        let centro = bitmap.colorAt(x: Int(258 * escala), y: Int((842 - 626) * escala))
        #expect((centro?.brightnessComponent ?? 1) < 0.3)
        #expect(throws: ErrorFormulario.sinCampos) { try Formularios.leer(destino) }
    }

    @Test func unValorSinDibujoSeDibujaAlGuardar() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        // Como hace LibreOffice: la lista trae valor, pero no su dibujo (/AP).
        let origen = try formulario(en: carpeta, provinciaSinDibujo: true)
        let vivo = try #require(PDFDocument(url: origen))
        #expect(Formularios.campos(de: vivo).first { $0.nombre == "provincia" }?.valor == "Valencia")

        let destino = carpeta.appendingPathComponent("rellenado.pdf")
        try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: false, en: destino, qpdf: nil)

        let documento = try #require(CGPDFDocument(destino as CFURL))
        let tieneDibujo = withExtendedLifetime(documento) { () -> Bool in
            guard let pagina = documento.page(at: 1)?.dictionary else { return false }
            var lista: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(pagina, "Annots", &lista), let lista else { return false }
            for i in 0..<CGPDFArrayGetCount(lista) {
                var widget: CGPDFDictionaryRef?
                var t: CGPDFStringRef?
                var ap: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(lista, i, &widget), let widget, CGPDFDictionaryGetString(widget, "T", &t), let t,
                      (CGPDFStringCopyTextString(t) as String?) == "provincia" else { continue }
                return CGPDFDictionaryGetDictionary(widget, "AP", &ap)
            }
            return false
        }
        #expect(tieneDibujo)
    }

    @Test func cuentaLosPendientesPorGrupo() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let vivo = try #require(PDFDocument(url: try formulario(en: carpeta)))
        // nombre, observaciones, acepto, turno (un grupo), provincia y copia; la firma no cuenta.
        #expect(Formularios.cuantos(Formularios.campos(de: vivo)) == 6)
        // Sin rellenar faltan los dos textos, la lista y el turno, una sola vez.
        #expect(Formularios.pendientes(Formularios.campos(de: vivo)).map(\.nombre) == ["nombre", "observaciones", "turno", "provincia"])

        rellenar(vivo)
        // Con «tarde» elegida, «mañana» sin marcar ya no falta; las casillas nunca faltan.
        #expect(Formularios.pendientes(Formularios.campos(de: vivo)).isEmpty)
    }

    @Test func avisaSiNoHayCamposOSiEsXFA() throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }

        let sinCampos = try formulario(en: carpeta, nombre: "sin.pdf", campos: false)
        #expect(throws: ErrorFormulario.sinCampos) { try Formularios.leer(sinCampos) }

        let soloXFA = try formulario(en: carpeta, nombre: "xfa.pdf", xfa: true, campos: false)
        #expect(throws: ErrorFormulario.soloXFA) { try Formularios.leer(soloXFA) }

        let hibrido = try formulario(en: carpeta, nombre: "hibrido.pdf", xfa: true)
        #expect(try Formularios.leer(hibrido).xfa == .hibrido)
    }

    @Test func alGuardarUnHibridoSeQuitaElXFA() async throws {
        let carpeta = try carpetaTemporal()
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let origen = try formulario(en: carpeta, xfa: true)

        let vivo = try #require(PDFDocument(url: origen))
        rellenar(vivo, botones: false)
        let destino = carpeta.appendingPathComponent("rellenado.pdf")
        try await Formularios.guardar(origen, campos: Formularios.campos(de: vivo), aplanar: false, en: destino)

        // Si quedara el XFA, Acrobat enseñaría el formulario XFA vacío en vez de lo rellenado.
        #expect(Formularios.tipoXFA(destino, hayCampos: true) == .ninguno)
        #expect(try Formularios.leer(destino).campos.first { $0.nombre == "nombre" }?.valor == "Lucía Pérez Ñúñez")
    }
}


