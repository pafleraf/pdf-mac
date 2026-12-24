import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private let lineas = ["Factura ficticia número 27", "Total: 145,30 euros", "Gracias por su compra"]

/// Carpeta temporal que se borra al terminar la prueba.
private func conCarpeta(_ cuerpo: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-lotes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await cuerpo(url)
}

private func escribir(en ctx: CGContext) {
    for (i, texto) in lineas.enumerated() {
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 24, nil),
        ]))
        ctx.textPosition = CGPoint(x: 60, y: 700 - CGFloat(i) * 60)
        CTLineDraw(linea, ctx)
    }
}

/// PDF ficticio con autor. `escaneado`: el texto va dentro de una imagen a 300 ppp.
@discardableResult
private func crear(_ nombre: String, en carpeta: URL, escaneado: Bool = false, hojas: Int = 1, indice: Bool = false) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(url as CFURL, mediaBox: &caja, [kCGPDFContextAuthor as String: "Ana Autora"] as CFDictionary))
    for _ in 0..<hojas {
        ctx.beginPDFPage(nil)
        if escaneado {
            let escala: CGFloat = 300 / 72
            let imagen = try #require(CGContext(
                data: nil, width: Int(595 * escala), height: Int(842 * escala), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            imagen.setFillColor(CGColor(srgbRed: 0.97, green: 0.96, blue: 0.94, alpha: 1))
            imagen.fill(CGRect(x: 0, y: 0, width: 3000, height: 4000))
            imagen.scaleBy(x: escala, y: escala)
            escribir(en: imagen)
            ctx.draw(try #require(imagen.makeImage()), in: caja)
        } else {
            escribir(en: ctx)
        }
        ctx.endPDFPage()
    }
    if indice {
        let entrada: [CFString: Any] = [kCGPDFOutlineTitle: "Inicio", kCGPDFOutlineDestination: 1]
        CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren: [entrada]] as CFDictionary)
    }
    ctx.closePDF()
    return url
}

private func contenido(_ carpeta: URL) throws -> [String] {
    try FileManager.default.subpathsOfDirectory(atPath: carpeta.path)
        .filter { !$0.hasSuffix(".DS_Store") }.sorted()
}

@Suite struct PruebasLotes {

    // MARK: Buscar

    @Test func encuentraLosPDFConSusCarpetas() async throws {
        try await conCarpeta { base in
            let facturas = base.appendingPathComponent("Facturas")
            for n in ["mes 10.pdf", "mes 2.pdf", "2024/enero.PDF", "2024/viejas/a.pdf", ".oculta/x.pdf", ".y.pdf"] {
                try crear(n, en: facturas)
            }
            try Data("hola".utf8).write(to: facturas.appendingPathComponent("notas.txt"))
            let suelto = try crear("suelto.pdf", en: base)

            let todos = Lotes.buscar([facturas, suelto], subcarpetas: true)
            #expect(todos.map(\.ruta) == ["Facturas/mes 2.pdf", "Facturas/mes 10.pdf", "Facturas/2024/enero.PDF",
                                          "Facturas/2024/viejas/a.pdf", "suelto.pdf"])
            #expect(Lotes.buscar([facturas], subcarpetas: false).map(\.ruta) == ["Facturas/mes 2.pdf", "Facturas/mes 10.pdf"])
            // El mismo archivo por dos caminos solo cuenta una vez.
            let dos = Lotes.buscar([facturas.appendingPathComponent("mes 2.pdf"), facturas], subcarpetas: false)
            #expect(dos.map(\.ruta) == ["mes 2.pdf", "Facturas/mes 10.pdf"])
        }
    }

    /// Guardar en la carpeta que se propone, o dentro de la propia, no mezcla ni repite.
    @Test func lasCopiasNoEntranEnLaSiguienteTanda() async throws {
        try await conCarpeta { base in
            let actas = base.appendingPathComponent("Actas")
            try crear("2024/marzo.pdf", en: actas)
            try crear("resumen procesado.pdf", en: actas)
            let antes = Lotes.buscar([actas], subcarpetas: true)
            #expect(antes.count == 2)
            for raiz in [base, actas] {
                for archivo in antes {
                    _ = try await Lotes.procesar(archivo, en: raiz, opciones: OpcionesLote(tareas: [.limpiar]))
                }
            }
            #expect(FileManager.default.fileExists(atPath: base.appendingPathComponent("Actas-procesado/2024/marzo-procesado.pdf").path))
            #expect(FileManager.default.fileExists(atPath: actas.appendingPathComponent("Actas-procesado/2024/marzo-procesado.pdf").path))
            try crear("suelto-procesado (2).pdf", en: actas)
            #expect(Lotes.buscar([actas], subcarpetas: true) == antes)
            // Elegida a mano, sí.
            #expect(Lotes.buscar([actas.appendingPathComponent("suelto-procesado (2).pdf")], subcarpetas: true).count == 1)
        }
    }

    // MARK: Encadenar

    /// Lo más delicado: lo que reconoce el OCR tiene que seguir ahí después de
    /// que Ghostscript escriba el archivo dos veces.
    @Test(arguments: [PerfilCompresion.pantalla, .impresion])
    func lasCuatroTareasSeguidasConservanElTexto(_ perfil: PerfilCompresion) async throws {
        try await conCarpeta { base in
            let origen = try crear("escaneo.pdf", en: base, escaneado: true)
            let intacto = try Data(contentsOf: origen)
            let salida = base.appendingPathComponent("salida")
            try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)
            let pasos = Pasos()
            let r = try await Lotes.procesar(
                ArchivoLote(url: origen, carpeta: "Archivo/2024"), en: salida,
                opciones: OpcionesLote(tareas: Set(TareaLote.allCases), perfil: perfil)
            ) { pasos.anadir($0) }

            #expect(pasos.lista == [.ocr, .comprimir, .limpiar, .pdfA])
            #expect(r.avisos.isEmpty, "\(r.avisos)")
            #expect(r.notas == ["texto reconocido en 1 página", "comprimido", "sin datos ocultos", "cumple PDF/A-2b"])
            #expect(r.final < r.original)
            let texto = try #require(PDFDocument(url: r.destino)?.string)
            for linea in lineas { #expect(TextoPDF.normalizado(texto).contains(TextoPDF.normalizado(linea)), "\(texto)") }
            // PDF/A vuelve a escribir datos del documento: el autor no puede volver.
            let datos = try await Limpieza.leer(r.destino)
            #expect(!datos.informacion.contains { $0.valor.contains("Ana Autora") })
            #expect(!datos.detalleXMP.contains { $0.valor.contains("Ana Autora") })
            // Ni restos ni archivos a medias, y el original igual.
            #expect(try contenido(salida) == ["Archivo-procesado", "Archivo-procesado/2024", "Archivo-procesado/2024/escaneo-procesado.pdf"])
            #expect(try Data(contentsOf: origen) == intacto)
        }
    }

    @Test func sinNadaQueHacerSeCopiaIgual() async throws {
        try await conCarpeta { base in
            let origen = try crear("texto.pdf", en: base)
            let archivo = ArchivoLote(url: origen)
            let r = try await Lotes.procesar(archivo, en: base, opciones: OpcionesLote(tareas: [.ocr]))
            #expect(!r.cambiado && r.notas == ["ya tenía texto"])
            #expect(try Data(contentsOf: r.destino) == Data(contentsOf: origen))
            // Dos veces en la misma carpeta: no pisa la primera.
            let otra = try await Lotes.procesar(archivo, en: base, opciones: OpcionesLote(tareas: [.ocr]))
            #expect(otra.destino.lastPathComponent == "texto-procesado (2).pdf")
        }
    }

    @Test func avisaSiSePierdeLaProteccionOLosMarcadores() async throws {
        try await conCarpeta { base in
            let documento = try #require(PDFDocument(url: try crear("a.pdf", en: base, escaneado: true, indice: true)))
            let limitado = base.appendingPathComponent("limitado.pdf")
            #expect(documento.write(to: limitado, withOptions: [.ownerPasswordOption: "prueba"]))
            let r = try await Lotes.procesar(ArchivoLote(url: limitado), en: base, opciones: OpcionesLote(tareas: [.comprimir]))
            #expect(r.avisos.contains("la copia ya no lleva la contraseña de permisos"))
            #expect(!r.avisos.contains("se han perdido los marcadores"))
            #expect(PDFDocument(url: r.destino)?.outlineRoot?.child(at: 0)?.label == "Inicio")

            let sin = try await Lotes.procesar(ArchivoLote(url: r.destino), en: base,
                                               opciones: OpcionesLote(tareas: [.limpiar], quitarMarcadores: true))
            #expect((PDFDocument(url: sin.destino)?.outlineRoot?.numberOfChildren ?? 0) == 0)
            #expect(sin.avisos.isEmpty)
        }
    }

    /// Ghostscript aplana los formularios: se guarda, pero hay que decirlo.
    @Test func avisaSiElFormularioDejaDeRellenarse() async throws {
        try await conCarpeta { base in
            let documento = try #require(PDFDocument(url: try crear("a.pdf", en: base, escaneado: true)))
            let campo = PDFAnnotation(bounds: CGRect(x: 60, y: 300, width: 200, height: 24), forType: .widget, withProperties: nil)
            campo.widgetFieldType = .text
            campo.fieldName = "nombre"
            documento.page(at: 0)?.addAnnotation(campo)
            let origen = base.appendingPathComponent("impreso.pdf")
            #expect(documento.write(to: origen))
            let r = try await Lotes.procesar(ArchivoLote(url: origen), en: base, opciones: OpcionesLote(tareas: [.comprimir]))
            #expect(r.avisos == ["el formulario ya no se puede rellenar en la copia"])
        }
    }

    /// Lo mismo que muestran «Comprimir» y «Convertir a PDF/A» usadas sueltas.
    @Test func lasHerramientasSueltasTambienAvisan() async throws {
        try await conCarpeta { base in
            let limpio = try crear("a.pdf", en: base, escaneado: true)
            let documento = try #require(PDFDocument(url: limpio))
            let campo = PDFAnnotation(bounds: CGRect(x: 60, y: 300, width: 200, height: 24), forType: .widget, withProperties: nil)
            campo.widgetFieldType = .text
            campo.fieldName = "nombre"
            documento.page(at: 0)?.addAnnotation(campo)
            let impreso = base.appendingPathComponent("impreso.pdf")
            #expect(documento.write(to: impreso))

            for (origen, esperado) in [(impreso, ["el formulario ya no se puede rellenar en la copia"]), (limpio, [])] {
                let nombre = origen.nombreSinExtension
                let comprimido = base.appendingPathComponent("\(nombre)-comprimido.pdf")
                try #require(try await Compresor.comprimir(origen, perfil: .pantalla, en: comprimido).guardado)
                #expect(await Perdidas.avisos(original: origen, copia: comprimido) == esperado)
                let pdfa = base.appendingPathComponent("\(nombre)-pdfa.pdf")
                _ = try await ConversorPDFA.convertir(origen, en: pdfa)
                #expect(await Perdidas.avisos(original: origen, copia: pdfa, texto: false) == esperado)
            }
            let falta = base.appendingPathComponent("no-existe.pdf")
            #expect(await Perdidas.avisos(original: limpio, copia: falta) == ["no se ha podido comparar la copia con el original"])
        }
    }

    // MARK: Errores

    @Test func unoMaloNoDejaRestos() async throws {
        try await conCarpeta { base in
            let danado = base.appendingPathComponent("roto.pdf")
            try Data("%PDF-1.7\nnada".utf8).write(to: danado)
            let cerrado = base.appendingPathComponent("cerrado.pdf")
            #expect(try #require(PDFDocument(url: try crear("a.pdf", en: base)))
                .write(to: cerrado, withOptions: [.userPasswordOption: "prueba", .ownerPasswordOption: "prueba"]))
            let salida = base.appendingPathComponent("salida")
            try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)
            let opciones = OpcionesLote(tareas: [.comprimir])
            await #expect(throws: ErrorPDF.noSeAbre("roto.pdf")) {
                try await Lotes.procesar(ArchivoLote(url: danado, carpeta: "x"), en: salida, opciones: opciones)
            }
            await #expect(throws: ErrorPDF.protegido("cerrado.pdf")) {
                try await Lotes.procesar(ArchivoLote(url: cerrado, carpeta: "x"), en: salida, opciones: opciones)
            }
            await #expect(throws: ErrorLote.sinTareas) {
                try await Lotes.procesar(ArchivoLote(url: danado), en: salida, opciones: OpcionesLote())
            }
            #expect(try contenido(salida).isEmpty)
        }
    }

    @Test func cancelarNoDejaNada() async throws {
        try await conCarpeta { base in
            let origen = try crear("largo.pdf", en: base, escaneado: true, hojas: 8)
            let salida = base.appendingPathComponent("salida")
            try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)
            let (empieza, aviso) = AsyncStream<Void>.makeStream()
            let tarea = Task {
                try await Lotes.procesar(ArchivoLote(url: origen, carpeta: "x"), en: salida,
                                         opciones: OpcionesLote(tareas: [.comprimir, .pdfA])) { _ in aviso.yield() }
            }
            for await _ in empieza { break }
            try await Task.sleep(for: .milliseconds(150))
            tarea.cancel()
            await #expect(throws: CancellationError.self) { try await tarea.value }
            #expect(try contenido(salida).isEmpty)
        }
    }

    // MARK: Tanda

    @Test func cincuentaSeguidos() async throws {
        try await conCarpeta { base in
            let entrada = base.appendingPathComponent("Entrada")
            for i in 1...50 { try crear("\(i % 5)/doc \(i) 100%.pdf", en: entrada) }
            let salida = base.appendingPathComponent("salida")
            try FileManager.default.createDirectory(at: salida, withIntermediateDirectories: true)
            let archivos = Lotes.buscar([entrada], subcarpetas: true)
            #expect(archivos.count == 50)
            for archivo in archivos {
                let r = try await Lotes.procesar(archivo, en: salida, opciones: OpcionesLote(tareas: [.limpiar]))
                #expect(r.avisos.isEmpty && r.notas == ["sin datos ocultos"])
            }
            let copias = try contenido(salida).filter { $0.hasSuffix(".pdf") }
            #expect(copias.count == 50)
            #expect(copias.contains("Entrada-procesado/2/doc 7 100%-procesado.pdf"))
        }
    }

    // MARK: Informe

    @Test func elInformeDiceQueHaPasadoConCadaUno() throws {
        let a = ArchivoLote(url: URL(filePath: "/x/uno.pdf"), carpeta: "Facturas"), b = ArchivoLote(url: URL(filePath: "/x/dos.pdf"))
        let hecho = ResultadoLote(destino: URL(filePath: "/y/uno-procesado.pdf"), paginas: 3, original: 1_500_000, final: 200_400,
                                  notas: ["comprimido", "cumple PDF/A-2b"], avisos: ["la firma; ya no vale"])
        let csv = try #require(String(data: Lotes.informe([(a, .hecho(hecho)), (b, .fallo("No se abre")), (b, .sinHacer)]), encoding: .utf8))
        let filas = csv.components(separatedBy: "\r\n")
        #expect(filas[1] == "uno.pdf;Facturas;Guardado, revisar;comprimido, cumple PDF/A-2b;\"la firma; ya no vale\";3;1500,0;200,4;/y/uno-procesado.pdf")
        #expect(filas[2] == "dos.pdf;;Error;No se abre;;;;;")
        #expect(filas[3] == "dos.pdf;;Sin hacer;;;;;;")
        #expect(filas[0].split(separator: ";").count == 9)
    }
}

private final class Pasos: @unchecked Sendable {
    private let cierre = NSLock()
    private var tareas: [TareaLote] = []
    var lista: [TareaLote] { cierre.withLock { tareas } }
    func anadir(_ t: TareaLote) { cierre.withLock { tareas.append(t) } }
}
