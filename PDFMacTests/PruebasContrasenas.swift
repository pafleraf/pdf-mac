import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-clave-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Archivos de la carpeta, incluidos los ocultos (un temporal olvidado empieza por punto).
private func contenido(_ carpeta: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: carpeta.path)) ?? []).sorted()
}

private func motorQpdf() throws -> MotorQpdf {
    try #require(MotorQpdf.localizar(), "Falta qpdf: brew install qpdf")
}

/// PDF de dos páginas con texto, título e índice (estos dos, con pdfmark de Ghostscript).
private func crearPDF(_ nombre: String, en carpeta: URL) async throws -> URL {
    let base = carpeta.appendingPathComponent("base-\(UUID().uuidString).pdf")
    var caja = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = try #require(CGContext(base as CFURL, mediaBox: &caja, nil))
    let fuente = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
    for n in 1...2 {
        ctx.beginPDFPage(nil)
        let linea = CTLineCreateWithAttributedString(NSAttributedString(string: "Pagina \(n) de prueba", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente,
        ]))
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(linea, ctx)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    let marca = carpeta.appendingPathComponent("marca-\(UUID().uuidString).ps")
    try Data("[/Title (Capitulo) /Page 2 /OUT pdfmark\n[/Title (Informe) /DOCINFO pdfmark\n".utf8).write(to: marca)
    let destino = carpeta.appendingPathComponent(nombre)
    let motor = try #require(MotorGhostscript.localizar(), "Falta Ghostscript")
    _ = try await motor.ejecutar(["-q", "-dBATCH", "-dNOPAUSE", "-sDEVICE=pdfwrite",
                                  "-sOutputFile=\(destino.path)", base.path, marca.path])
    try FileManager.default.removeItem(at: base)
    try FileManager.default.removeItem(at: marca)
    return destino
}

private func cabecera(_ url: URL) throws -> String {
    String(decoding: try Data(contentsOf: url).prefix(8), as: UTF8.self)
}

@Suite struct PruebasContrasenas {

    @Test func protegeConAES256YConservaElContenido() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("protegido.pdf")
        let clave = "abrir con espacios 1!"
        try await Contrasenas.proteger(origen, en: destino, opciones: OpcionesProteccion(abrir: clave))

        #expect(try cabecera(destino) == "%PDF-1.7")
        let documento = try #require(PDFDocument(url: destino))
        #expect(documento.isEncrypted && documento.isLocked)
        #expect(!documento.unlock(withPassword: "otra"))
        #expect(documento.unlock(withPassword: clave))
        // Sin límites, quien la abre puede hacer de todo.
        #expect(documento.permissionsStatus == .owner)
        #expect(documento.pageCount == 2)
        let texto = documento.page(at: 1)?.string ?? ""
        #expect(texto.contains("Pagina 2 de prueba"))
        #expect(documento.outlineRoot?.child(at: 0)?.label == "Capitulo")
        #expect(documento.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Informe")

        let (_, salida) = try await motorQpdf().ejecutar(argumentos: ["--show-encryption", "--password=\(clave)", destino.path])
        #expect(salida.contains("R = 6"))
        #expect(salida.contains("file encryption method: AESv3"))
        #expect(contenido(carpeta) == ["informe.pdf", "protegido.pdf"])
    }

    @Test func limitesConSuPropiaContrasena() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let destino = carpeta.appendingPathComponent("limitado.pdf")
        let opciones = OpcionesProteccion(abrir: "abrir", quitarLimites: "duena", impedirImprimir: true, impedirCopiar: true)
        try await Contrasenas.proteger(origen, en: destino, opciones: opciones)

        let usuario = try #require(PDFDocument(url: destino))
        #expect(usuario.unlock(withPassword: "abrir"))
        #expect(usuario.permissionsStatus == .user)
        #expect(!usuario.allowsPrinting)
        #expect(!usuario.allowsCopying)
        #expect(usuario.allowsDocumentChanges)
        let propietario = try #require(PDFDocument(url: destino))
        #expect(propietario.unlock(withPassword: "duena"))
        #expect(propietario.permissionsStatus == .owner)
    }

    @Test func quitaLaContrasenaQuePusimos() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        try await Contrasenas.proteger(origen, en: protegido, opciones: OpcionesProteccion(abrir: "abrir"))
        let e1 = try Contrasenas.estado(protegido)
        #expect(e1.estado == .conContrasena && e1.paginas == 2)

        let libre = carpeta.appendingPathComponent("libre.pdf")
        try await Contrasenas.quitar(protegido, contrasena: "abrir", en: libre)
        let documento = try #require(PDFDocument(url: libre))
        #expect(!documento.isEncrypted)
        let texto = documento.page(at: 0)?.string ?? ""
        #expect(texto.contains("Pagina 1 de prueba"))
        #expect(documento.outlineRoot?.child(at: 0)?.label == "Capitulo")
        let e2 = try Contrasenas.estado(libre)
        #expect(e2.estado == .sinProteger && e2.paginas == 2)
    }

    @Test func contrasenaIncorrectaNoDejaNada() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let protegido = carpeta.appendingPathComponent("protegido.pdf")
        try await Contrasenas.proteger(origen, en: protegido, opciones: OpcionesProteccion(abrir: "abrir"))
        let antes = contenido(carpeta)
        await #expect(throws: ErrorContrasena.incorrecta) {
            try await Contrasenas.quitar(protegido, contrasena: "Abrir", en: carpeta.appendingPathComponent("libre.pdf"))
        }
        await #expect(throws: ErrorContrasena.vacia) {
            try await Contrasenas.quitar(protegido, contrasena: "", en: carpeta.appendingPathComponent("libre.pdf"))
        }
        #expect(contenido(carpeta) == antes)
    }

    /// Un PDF de otro programa puede tener tildes en la contraseña: qpdf la acepta.
    @Test func quitaContrasenaConTildes() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let protegido = carpeta.appendingPathComponent("ajeno.pdf")
        let (codigo, _) = try await motorQpdf().ejecutar(argumentos: [
            origen.path, "--encrypt", "--user-password=contraseña", "--owner-password=dueño", "--bits=256", "--", protegido.path,
        ])
        #expect(codigo == 0)
        let libre = carpeta.appendingPathComponent("libre.pdf")
        try await Contrasenas.quitar(protegido, contrasena: "contraseña", en: libre)
        #expect(PDFDocument(url: libre)?.isEncrypted == false)
    }

    /// PDFKit (y Vista Previa) cifra con RC4 de 128 bits.
    @Test func quitaContrasenaRC4DePDFKit() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let protegido = carpeta.appendingPathComponent("rc4.pdf")
        let documento = try #require(PDFDocument(url: origen))
        #expect(documento.write(to: protegido, withOptions: [.userPasswordOption: "abrir", .ownerPasswordOption: "dueno"]))
        let libre = carpeta.appendingPathComponent("libre.pdf")
        try await Contrasenas.quitar(protegido, contrasena: "abrir", en: libre)
        #expect(PDFDocument(url: libre)?.isEncrypted == false)
    }

    @Test func quitaLimitesSinContrasena() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        let limitado = carpeta.appendingPathComponent("limitado.pdf")
        let (codigo, _) = try await motorQpdf().ejecutar(argumentos: [
            origen.path, "--encrypt", "--user-password=", "--owner-password=dueno", "--bits=256", "--extract=n", "--", limitado.path,
        ])
        #expect(codigo == 0)
        let e3 = try Contrasenas.estado(limitado)
        #expect(e3.estado == .soloLimites && e3.paginas == 2)
        #expect(PDFDocument(url: limitado)?.allowsCopying == false)

        let libre = carpeta.appendingPathComponent("libre.pdf")
        try await Contrasenas.quitar(limitado, contrasena: "", en: libre)
        let documento = try #require(PDFDocument(url: libre))
        #expect(!documento.isEncrypted)
        #expect(documento.allowsCopying)
    }

    @Test func comprobacionesAntesDeProteger() async throws {
        #expect(throws: ErrorContrasena.vacia) { try Contrasenas.comprobar(OpcionesProteccion()) }
        #expect(throws: ErrorContrasena.caracteresNoValidos) { try Contrasenas.comprobar(OpcionesProteccion(abrir: "año")) }
        #expect(throws: ErrorContrasena.caracteresNoValidos) { try Contrasenas.comprobar(OpcionesProteccion(abrir: "linea\nnueva")) }
        #expect(throws: ErrorContrasena.faltaContrasenaPermisos) {
            try Contrasenas.comprobar(OpcionesProteccion(abrir: "abrir", impedirCopiar: true))
        }
        #expect(throws: ErrorContrasena.permisosIgualQueAbrir) {
            try Contrasenas.comprobar(OpcionesProteccion(abrir: "abrir", quitarLimites: "abrir", impedirModificar: true))
        }
        #expect(throws: ErrorContrasena.caracteresNoValidos) {
            try Contrasenas.comprobar(OpcionesProteccion(abrir: "abrir", quitarLimites: "dueño", impedirModificar: true))
        }
        try Contrasenas.comprobar(OpcionesProteccion(abrir: "Abrir 2026 #$%"))
    }

    @Test func noProtegeDosVecesNiQuitaLoQueNoHay() async throws {
        let carpeta = try carpetaTemporal()
        let origen = try await crearPDF("informe.pdf", en: carpeta)
        await #expect(throws: ErrorContrasena.noProtegido("informe.pdf")) {
            try await Contrasenas.quitar(origen, contrasena: "x", en: carpeta.appendingPathComponent("libre.pdf"))
        }
        await #expect(throws: ErrorPDF.destinoEsOrigen) {
            try await Contrasenas.proteger(origen, en: origen, opciones: OpcionesProteccion(abrir: "abrir"))
        }
        // Con solo límites se abre sin contraseña, pero ya está cifrado.
        let limitado = carpeta.appendingPathComponent("limitado.pdf")
        _ = try await motorQpdf().ejecutar(argumentos: [
            origen.path, "--encrypt", "--user-password=", "--owner-password=dueno", "--bits=256", "--print=none", "--", limitado.path,
        ])
        await #expect(throws: ErrorContrasena.yaProtegido("limitado.pdf")) {
            try await Contrasenas.proteger(limitado, en: carpeta.appendingPathComponent("otra.pdf"), opciones: OpcionesProteccion(abrir: "abrir"))
        }
        #expect(contenido(carpeta) == ["informe.pdf", "limitado.pdf"])
    }
}
