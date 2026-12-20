import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-limpiar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func motorQpdf() throws -> MotorQpdf {
    try #require(MotorQpdf.localizar(), "Falta qpdf: brew install qpdf")
}

/// Escribe un PDF a mano, objeto a objeto, con su tabla de referencias.
/// `revision` añade un guardado incremental al final que sustituye esos objetos.
private func pdfCrudo(_ objetos: [(Int, Data)], trailer: String, revision: [(Int, Data)] = []) -> Data {
    var datos = Data("%PDF-1.7\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8)
    var posiciones: [Int: Int] = [:]
    func escribir(_ n: Int, _ cuerpo: Data) {
        posiciones[n] = datos.count
        datos.append(Data("\(n) 0 obj\n".utf8))
        datos.append(cuerpo)
        datos.append(Data("\nendobj\n".utf8))
    }
    for (n, cuerpo) in objetos { escribir(n, cuerpo) }
    let maximo = posiciones.keys.max() ?? 0
    let tabla = datos.count
    var xref = "xref\n0 \(maximo + 1)\n0000000000 65535 f \n"
    for i in 1...maximo {
        xref += posiciones[i].map { String(format: "%010d 00000 n \n", $0) } ?? "0000000000 65535 f \n"
    }
    xref += "trailer\n<< /Size \(maximo + 1) /Root 1 0 R \(trailer) >>\nstartxref\n\(tabla)\n%%EOF\n"
    datos.append(Data(xref.utf8))
    if !revision.isEmpty {
        posiciones = [:]
        for (n, cuerpo) in revision { escribir(n, cuerpo) }
        let tabla2 = datos.count
        var xref2 = "xref\n"
        for n in posiciones.keys.sorted() { xref2 += String(format: "%d 1\n%010d 00000 n \n", n, posiciones[n]!) }
        xref2 += "trailer\n<< /Size \(maximo + 1) /Root 1 0 R \(trailer) /Prev \(tabla) >>\nstartxref\n\(tabla2)\n%%EOF\n"
        datos.append(Data(xref2.utf8))
    }
    return datos
}

private func d(_ texto: String) -> Data { Data(texto.utf8) }

private func stream(_ diccionario: String, _ contenido: Data) -> Data {
    var datos = d("<< \(diccionario) /Length \(contenido.count) >>\nstream\n")
    datos.append(contenido)
    datos.append(d("\nendstream"))
    return datos
}

private let xmp = """
<?xpacket begin=""?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
<rdf:Description xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/">\
<dc:creator><rdf:Seq><rdf:li>Ana Autora</rdf:li></rdf:Seq></dc:creator><xmp:CreatorTool>Editor Ficticio 3</xmp:CreatorTool>\
</rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end="w"?>
"""

/// Un informe ficticio de una página con todo lo que se puede esconder en un PDF:
/// información, XMP, un comentario con su ventanita, un enlace, un campo de
/// formulario, un adjunto (en el documento y en la página), JavaScript al abrir,
/// datos privados del programa, una miniatura, un marcador y una versión
/// anterior del texto de la página con un «Dato secreto antiguo».
private func pdfSucio(en carpeta: URL, nombre: String = "sucio.pdf", cambiar: [(Int, Data)] = []) throws -> URL {
    var objetos: [(Int, Data)] = [
        (1, d("<< /Type /Catalog /Pages 2 0 R /Metadata 9 0 R /Names << /EmbeddedFiles 10 0 R /JavaScript 13 0 R >> /OpenAction 15 0 R /AA << /WC 15 0 R >> /PieceInfo << /Editor << /Private (datos del programa) >> >> /Outlines 16 0 R /PageMode /UseOutlines /AcroForm << /Fields [8 0 R] >> >>")),
        (2, d("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")),
        (3, d("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> /Annots [6 0 R 21 0 R 7 0 R 8 0 R 17 0 R] /Thumb 18 0 R /PieceInfo << /Editor << /Private (pagina) >> >> /AA << /O 15 0 R >> >>")),
        (4, stream("", d("BT /F1 14 Tf 72 700 Td (Dato secreto antiguo) Tj ET"))),
        (5, d("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")),
        (6, d("<< /Type /Annot /Subtype /Text /Rect [72 650 92 670] /Contents (Comentario de revision) /T (Ana Autora) /Popup 21 0 R >>")),
        (7, d("<< /Type /Annot /Subtype /Link /Rect [72 600 200 620] /A << /S /URI /URI (https://example.com) >> >>")),
        (8, d("<< /Type /Annot /Subtype /Widget /FT /Tx /T (nombre) /V (Pepe) /Rect [72 500 300 520] /P 3 0 R >>")),
        (9, stream("/Type /Metadata /Subtype /XML", d(xmp))),
        (10, d("<< /Names [(notas.txt) 11 0 R] >>")),
        (11, d("<< /Type /Filespec /F (notas.txt) /UF (notas.txt) /EF << /F 12 0 R >> >>")),
        (12, stream("/Type /EmbeddedFile", d("contenido adjunto"))),
        (13, d("<< /Names [(inicio) 14 0 R] >>")),
        (14, d("<< /S /JavaScript /JS (app.alert\\('hola'\\);) >>")),
        (15, d("<< /S /JavaScript /JS (this.print\\(\\);) >>")),
        (16, d("<< /Type /Outlines /First 20 0 R /Last 20 0 R /Count 1 >>")),
        (17, d("<< /Type /Annot /Subtype /FileAttachment /Rect [300 650 320 670] /FS << /Type /Filespec /F (foto.jpg) /EF << /F 12 0 R >> >> >>")),
        (18, stream("/Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8", Data([0x80]))),
        (19, d("<< /Title (Informe ficticio) /Author (Ana Autora) /Creator (Editor Ficticio 3) /Producer (Motor Ficticio) /CreationDate (D:20261201093000+01'00') /ModDate (D:20261215120000+01'00') >>")),
        (20, d("<< /Title (Capitulo) /Parent 16 0 R /Dest [3 0 R /Fit] >>")),
        (21, d("<< /Type /Annot /Subtype /Popup /Rect [100 600 250 680] /Parent 6 0 R >>")),
    ]
    for (n, cuerpo) in cambiar {
        if let i = objetos.firstIndex(where: { $0.0 == n }) { objetos[i] = (n, cuerpo) } else { objetos.append((n, cuerpo)) }
    }
    let revision = [(4, stream("", d("BT /F1 14 Tf 72 700 Td (Texto visible) Tj ET")))]
    let url = carpeta.appendingPathComponent(nombre)
    try pdfCrudo(objetos, trailer: "/Info 19 0 R", revision: revision).write(to: url)
    return url
}

/// Busca `texto` en los bytes del PDF descomprimido con qpdf («--qdf»): si
/// solo se mirara el archivo tal cual, un stream comprimido lo escondería.
private func contiene(_ url: URL, _ texto: String) async throws -> Bool {
    let abierto = url.deletingLastPathComponent().appendingPathComponent("qdf-\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: abierto) }
    let (codigo, _) = try await motorQpdf().ejecutar(argumentos: ["--qdf", "--decrypt", "--object-streams=disable", url.path, abierto.path])
    #expect(codigo == 0 || codigo == 3)
    return try Data(contentsOf: abierto).range(of: Data(texto.utf8)) != nil
}

private func anotaciones(_ url: URL) throws -> [String] {
    let pagina = try #require(PDFDocument(url: url)?.page(at: 0))
    return pagina.annotations.compactMap(\.type).sorted()
}

@Suite("Limpiar datos ocultos") struct PruebasLimpieza {

    @Test func leeTodoLoQueEstaEscondido() async throws {
        let carpeta = try carpetaTemporal()
        let datos = try await Limpieza.leer(try pdfSucio(en: carpeta), motor: try motorQpdf())

        #expect(datos.informacion.first == .init(nombre: "Título", valor: "Informe ficticio"))
        #expect(datos.informacion.contains(.init(nombre: "Autor", valor: "Ana Autora")))
        #expect(datos.informacion.contains(.init(nombre: "Creado", valor: "1-dic-2026 09:30")))
        #expect(datos.informacion.count == 6)
        #expect(datos.xmp == 1)
        #expect(datos.detalleXMP == [.init(nombre: "Autor", valor: "Ana Autora"), .init(nombre: "Programa", valor: "Editor Ficticio 3")])
        // El comentario cuenta una vez, sin su ventanita, el enlace ni el campo.
        #expect(datos.comentarios == [0: 1])
        #expect(datos.clasesDeComentario == "1 nota")
        #expect(datos.adjuntos == ["notas.txt", "foto.jpg (en la página 1)"])
        // Un script con nombre, la acción al abrir y dos /AA (documento y página).
        #expect(datos.javascript == 4)
        #expect(datos.versionesAnteriores == 1)
        #expect(datos.datosPrograma == 2)
        #expect(datos.miniaturas == 1)
        #expect(datos.marcadores)
        #expect(datos.formulario)
        #expect(!datos.limpio)
    }

    @Test func quitarloTodoDejaSoloLoQueSeVe() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try pdfSucio(en: carpeta)
        let destino = carpeta.appendingPathComponent("sucio-limpio.pdf")
        let resultado = try await Limpieza.limpiar(origen, en: destino, quitar: Set(ParteOculta.allCases), motor: try motorQpdf())

        #expect(resultado.despues.limpio)
        #expect(resultado.quitado == Set(ParteOculta.allCases))
        #expect(resultado.antes.versionesAnteriores == 1)
        // Nada de lo escondido sigue en los bytes del archivo, tampoco la versión anterior.
        for texto in ["secreto", "Ana Autora", "Ficticio", "app.alert", "this.print", "notas.txt", "foto.jpg", "Capitulo", "Private"] {
            #expect(try await !contiene(destino, texto), "Queda «\(texto)»")
        }
        // Lo que se ve sigue: el texto, el enlace y el campo con su valor.
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.page(at: 0)?.string?.contains("Texto visible") == true)
        #expect(try anotaciones(destino) == ["Link", "Widget"])
        #expect(resultado.despues.formulario)
        #expect(documento.page(at: 0)?.annotations.first { $0.type == "Widget" }?.widgetStringValue == "Pepe")
        // El original no se toca: sus bytes (sin comprimir) tienen la versión anterior.
        let original = try Data(contentsOf: origen)
        #expect(original.range(of: Data("Dato secreto antiguo".utf8)) != nil)
        #expect(try await contiene(destino, "Texto visible"))
    }

    @Test func soloQuitaLoMarcado() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try pdfSucio(en: carpeta)
        let destino = carpeta.appendingPathComponent("solo-info.pdf")
        let resultado = try await Limpieza.limpiar(origen, en: destino, quitar: [.informacion], motor: try motorQpdf())

        let despues = resultado.despues
        #expect(despues.informacion.isEmpty)
        #expect(despues.versionesAnteriores == 0)
        #expect(despues.xmp == 1)
        #expect(despues.totalComentarios == 1)
        #expect(despues.adjuntos.count == 2)
        #expect(despues.javascript == 4)
        #expect(despues.marcadores)
        #expect(try await !contiene(destino, "secreto"))
    }

    @Test func losComentariosSeVanConSuVentanitaYLosAdjuntosAparte() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try pdfSucio(en: carpeta)
        let motor = try motorQpdf()

        let sinComentarios = carpeta.appendingPathComponent("sin-comentarios.pdf")
        let r1 = try await Limpieza.limpiar(origen, en: sinComentarios, quitar: [.comentarios], motor: motor)
        #expect(try anotaciones(sinComentarios) == ["FileAttachment", "Link", "Widget"])
        #expect(r1.despues.adjuntos.count == 2)
        // Ni rastro del comentario: la ventanita lo habría mantenido dentro.
        #expect(try await !contiene(sinComentarios, "revision"))

        let sinAdjuntos = carpeta.appendingPathComponent("sin-adjuntos.pdf")
        let r2 = try await Limpieza.limpiar(origen, en: sinAdjuntos, quitar: [.adjuntos], motor: motor)
        #expect(try anotaciones(sinAdjuntos) == ["Link", "Popup", "Text", "Widget"])
        #expect(r2.despues.adjuntos.isEmpty)
        #expect(r2.despues.totalComentarios == 1)
    }

    /// La estructura de accesibilidad nombra el comentario y el adjunto de la
    /// página, y el catálogo lista archivos asociados (`/AF`). Si solo se
    /// soltaran de la página, esos caminos los mantendrían dentro del archivo.
    @Test func noQuedanDentroPorOtrosCaminos() async throws {
        let carpeta = try carpetaTemporal()
        let catalogo = "<< /Type /Catalog /Pages 2 0 R /Metadata 9 0 R /Names << /EmbeddedFiles 10 0 R /JavaScript 13 0 R >> /OpenAction 15 0 R /Outlines 16 0 R /AcroForm << /Fields [8 0 R] >> /StructTreeRoot 22 0 R /MarkInfo << /Marked true >> /AF [11 0 R 24 0 R] >>"
        let origen = try pdfSucio(en: carpeta, cambiar: [
            (1, d(catalogo)),
            (22, d("<< /Type /StructTreeRoot /K [23 0 R] >>")),
            (23, d("<< /Type /StructElem /S /Annot /P 22 0 R /Pg 3 0 R /K [<< /Type /OBJR /Obj 6 0 R >> << /Type /OBJR /Obj 17 0 R >> << /Type /OBJR /Obj 7 0 R >>] >>")),
            (24, d("<< /Type /Filespec /F (factura.xml) /UF (factura.xml) /AFRelationship /Data /EF << /F 25 0 R >> >>")),
            (25, stream("/Type /EmbeddedFile", d("contenido asociado"))),
        ])
        let motor = try motorQpdf()
        let antes = try await Limpieza.leer(origen, motor: motor)
        #expect(antes.adjuntos == ["notas.txt", "foto.jpg (en la página 1)", "factura.xml (asociado)"])

        let destino = carpeta.appendingPathComponent("estructura-limpio.pdf")
        let resultado = try await Limpieza.limpiar(origen, en: destino, quitar: Set(ParteOculta.allCases), motor: motor)
        #expect(resultado.despues.limpio)
        for texto in ["revision", "foto.jpg", "notas.txt", "factura.xml", "contenido adjunto", "contenido asociado", "this.print"] {
            #expect(try await !contiene(destino, texto), "Queda «\(texto)»")
        }
        // El enlace sigue, y la estructura con él.
        #expect(try anotaciones(destino) == ["Link", "Widget"])
        #expect(try await contiene(destino, "/StructTreeRoot"))
        #expect(try await contiene(destino, "https://example.com"))
    }

    /// Con contraseña solo para los permisos se abre sin pedir nada: se limpia
    /// y la copia sigue con los mismos límites.
    @Test func conservaLosLimitesDeUnPDFConPermisos() async throws {
        let carpeta = try carpetaTemporal()
        let motor = try motorQpdf()
        let origen = try pdfSucio(en: carpeta, nombre: "abierto.pdf")
        let limitado = carpeta.appendingPathComponent("limitado.pdf")
        // «Proteger con contraseña» siempre pide una para abrir; este se hace con qpdf.
        let (codigo, _) = try await motor.ejecutar(argumentos: [origen.path, "--encrypt", "--user-password=", "--owner-password=dueño",
                                                                "--bits=256", "--print=none", "--", limitado.path])
        #expect(codigo == 0)
        #expect(try Contrasenas.estado(limitado).estado == .soloLimites)

        let destino = carpeta.appendingPathComponent("limitado-limpio.pdf")
        let resultado = try await Limpieza.limpiar(limitado, en: destino, quitar: Set(ParteOculta.allCases), motor: motor)
        #expect(resultado.antes.tiene(.informacion))
        #expect(resultado.despues.limpio)
        #expect(try Contrasenas.estado(destino).estado == .soloLimites)
        #expect(try await !contiene(destino, "Ana Autora"))
    }

    @Test func unPDFSinNadaNoTieneNadaQueQuitar() async throws {
        let carpeta = try carpetaTemporal()
        let motor = try motorQpdf()
        let objetos: [(Int, Data)] = [
            (1, d("<< /Type /Catalog /Pages 2 0 R >>")),
            (2, d("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")),
            (3, d("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Contents 4 0 R >>")),
            (4, stream("", d("0 0 m 100 100 l S"))),
        ]
        let limpio = carpeta.appendingPathComponent("limpio.pdf")
        try pdfCrudo(objetos, trailer: "").write(to: limpio)
        #expect(try await Limpieza.leer(limpio, motor: motor).limpio)

        // Linealizado («vista web rápida») trae dos startxref sin ser una versión anterior.
        let lineal = carpeta.appendingPathComponent("lineal.pdf")
        _ = try await motor.ejecutar(argumentos: ["--linearize", limpio.path, lineal.path])
        #expect(Limpieza.versionesAnteriores(lineal) == 0)
    }

    @Test func avisaDeLoQueNoPuedeHacer() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try pdfSucio(en: carpeta)
        let motor = try motorQpdf()
        // Sin nada marcado, solo se van las versiones anteriores.
        let soloVersiones = carpeta.appendingPathComponent("solo-versiones.pdf")
        let r = try await Limpieza.limpiar(origen, en: soloVersiones, quitar: [], motor: motor)
        #expect(r.quitado.isEmpty)
        #expect(r.despues.versionesAnteriores == 0)
        #expect(r.despues.informacion.count == 6)
        // Y si tampoco hay versiones, no hay nada que hacer: lo marcado no está.
        await #expect(throws: ErrorLimpieza.nadaQueQuitar) {
            try await Limpieza.limpiar(soloVersiones, en: carpeta.appendingPathComponent("x.pdf"), quitar: [], motor: motor)
        }
        await #expect(throws: ErrorLimpieza.nadaQueQuitar) {
            let sinInfo = carpeta.appendingPathComponent("sin-info.pdf")
            _ = try await Limpieza.limpiar(soloVersiones, en: sinInfo, quitar: [.informacion], motor: motor)
            try await Limpieza.limpiar(sinInfo, en: carpeta.appendingPathComponent("y.pdf"), quitar: [.informacion], motor: motor)
        }
        await #expect(throws: ErrorPDF.destinoEsOrigen) {
            try await Limpieza.limpiar(origen, en: origen, quitar: [.informacion], motor: motor)
        }
        await #expect(throws: ErrorLimpieza.sinQpdf) {
            try await Limpieza.leer(origen, motor: nil)
        }
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        try await Contrasenas.proteger(origen, en: protegido, opciones: OpcionesProteccion(abrir: "clave"), motor: motor)
        await #expect(throws: ErrorPDF.protegido("protegido.pdf")) {
            try await Limpieza.leer(protegido, motor: motor)
        }
    }

    @Test func entiendeFechasYTextos() throws {
        #expect(Limpieza.fecha("D:20261201093000+01'00'") == "1-dic-2026 09:30")
        #expect(Limpieza.fecha("D:20260305") == "5-mar-2026")
        #expect(Limpieza.fecha("ayer") == "ayer")
        #expect(Limpieza.valoresXML(xmp, etiqueta: "dc:creator") == ["Ana Autora"])
        #expect(Limpieza.valoresXML("<x pdf:Producer=\"Motor 2\"/>", etiqueta: "pdf:Producer") == ["Motor 2"])
        let objetos = Objetos(cabecera: [:], tabla: [:])
        // UTF-16 con marca: «Ñu».
        #expect(objetos.texto("b:feff00d10075") == "Ñu")
        #expect(objetos.texto("u:Título") == "Título")
    }
}
