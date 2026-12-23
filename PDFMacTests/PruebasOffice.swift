import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func carpetaTemporal() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-pruebas-office-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func motor() throws -> MotorLibreOffice {
    try #require(MotorLibreOffice.localizar(), "Falta LibreOffice: brew install --cask libreoffice")
}

private let rtf = #"""
{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}
\f0\fs28 Informe de prueba\par
\fs22 Con acentos: canci\'f3n, ni\'f1o.\par
\page Segunda p\'e1gina.\par
}
"""#

private let fodp = """
<?xml version="1.0" encoding="UTF-8"?>
<office:document xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" office:version="1.3" office:mimetype="application/vnd.oasis.opendocument.presentation">
 <office:body><office:presentation>
  <draw:page draw:name="d1"><draw:frame svg:x="2cm" svg:y="2cm" svg:width="20cm" svg:height="3cm"><draw:text-box><text:p>Diapositiva uno</text:p></draw:text-box></draw:frame></draw:page>
  <draw:page draw:name="d2"><draw:frame svg:x="2cm" svg:y="2cm" svg:width="20cm" svg:height="3cm"><draw:text-box><text:p>Diapositiva dos</text:p></draw:text-box></draw:frame></draw:page>
 </office:presentation></office:body>
</office:document>
"""

private func escribir(_ texto: String, _ nombre: String, en carpeta: URL) throws -> URL {
    let url = carpeta.appendingPathComponent(nombre)
    try Data(texto.utf8).write(to: url)
    return url
}

/// Crea un documento de Office a partir de otro con el propio LibreOffice
/// (no hay Word ni PowerPoint para crearlos). Sale en la misma carpeta.
private func generar(_ origen: URL, como formato: String) async throws -> URL {
    let perfil = try carpetaTemporal()
    defer { try? FileManager.default.removeItem(at: perfil) }
    let carpeta = origen.deletingLastPathComponent()
    _ = try await ProgramaExterno.ejecutar(try motor().ruta, argumentos: [
        "--headless", "--norestore", "--nolockcheck", "-env:UserInstallation=\(perfil.absoluteString)",
        "--convert-to", formato, "--outdir", carpeta.path, origen.path,
    ])
    let url = carpeta.appendingPathComponent(origen.deletingPathExtension().lastPathComponent + "." + formato)
    #expect(FileManager.default.fileExists(atPath: url.path), "no se ha generado \(url.lastPathComponent)")
    return url
}

private func texto(_ url: URL) throws -> (paginas: Int, texto: String) {
    let documento = try #require(PDFDocument(url: url))
    return (documento.pageCount, documento.string ?? "")
}

@Suite(.serialized) struct PruebasOffice {
    @Test func compruebaQueElArchivoEsLoQueDice() throws {
        let carpeta = try carpetaTemporal()
        let bueno = try escribir(rtf, "bueno.rtf", en: carpeta)
        try ConversorOffice.comprobar(bueno)

        let basura = carpeta.appendingPathComponent("basura.docx")
        try Data((0..<3000).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }).write(to: basura)
        #expect(throws: ErrorOffice.noPareceDocumento("basura.docx")) { try ConversorOffice.comprobar(basura) }

        // Un .docx con contraseña va en un contenedor OLE.
        let cifrado = carpeta.appendingPathComponent("cifrado.xlsx")
        try Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 100)).write(to: cifrado)
        #expect(throws: ErrorOffice.protegido("cifrado.xlsx")) { try ConversorOffice.comprobar(cifrado) }

        let binario = carpeta.appendingPathComponent("tabla.csv")
        try Data([0x61, 0x3B, 0x00, 0x62]).write(to: binario)
        #expect(throws: ErrorOffice.noPareceDocumento("tabla.csv")) { try ConversorOffice.comprobar(binario) }

        let rtfFalso = try escribir("hola", "falso.rtf", en: carpeta)
        #expect(throws: ErrorOffice.noPareceDocumento("falso.rtf")) { try ConversorOffice.comprobar(rtfFalso) }

        let otro = try escribir("x", "nota.pages", en: carpeta)
        #expect(throws: ErrorOffice.formatoNoAdmitido("nota.pages")) { try ConversorOffice.comprobar(otro) }
        #expect(!ConversorOffice.admitido(otro))
        #expect(ConversorOffice.admitido(carpeta.appendingPathComponent("A.DOCX")))
        #expect(!ConversorOffice.admitido(carpeta.appendingPathComponent("a.pdf")))
    }

    /// Word, Excel y PowerPoint (generados por LibreOffice) y los de texto, con su texto y sus páginas.
    @Test func convierteLosTresTiposYLosDeTexto() async throws {
        let m = try motor()
        let carpeta = try carpetaTemporal()
        let origenRTF = try escribir(rtf, "informe.rtf", en: carpeta)
        let csv = try escribir("Nombre;Cantidad\nManzanas;3\nPeras;5\n", "tabla.csv", en: carpeta)
        let docx = try await generar(origenRTF, como: "docx")
        let xlsx = try await generar(csv, como: "xlsx")
        let pptx = try await generar(try escribir(fodp, "diapositivas.fodp", en: carpeta), como: "pptx")
        try FileManager.default.removeItem(at: origenRTF)
        let rtfSolo = try escribir(rtf, "solo.rtf", en: carpeta)

        let progreso = Contador()
        let resultados = try await ConversorOffice.convertir([docx, xlsx, pptx, csv, rtfSolo], motor: m) { progreso.valor = $0 }
        #expect(progreso.valor == 5)
        #expect(resultados.allSatisfy { $0.error == nil })
        let destinos = resultados.compactMap(\.destino)
        #expect(destinos.map(\.lastPathComponent) == ["informe.pdf", "tabla.pdf", "diapositivas.pdf", "tabla (2).pdf", "solo.pdf"])

        let (pw, tw) = try texto(destinos[0])
        #expect(pw == 2)
        #expect(tw.contains("Informe de prueba") && tw.contains("canción") && tw.contains("niño"))
        #expect(try texto(destinos[1]).texto.contains("Manzanas"))
        let (pp, tp) = try texto(destinos[2])
        #expect(pp == 2 && tp.contains("Diapositiva dos"))
        #expect(try texto(destinos[3]).texto.contains("Peras"))
        #expect(try texto(destinos[4]).paginas == 2)
        for destino in destinos {
            let cabecera = try FileHandle(forReadingFrom: destino).read(upToCount: 8) ?? Data()
            #expect(String(decoding: cabecera, as: UTF8.self) == "%PDF-1.7", "\(destino.lastPathComponent)")
        }
    }

    /// Un archivo malo no detiene los demás, no deja nada y no pisa un PDF que ya existía.
    @Test func unoMaloNoParaLosDemasNiPisaNada() async throws {
        let m = try motor()
        let carpeta = try carpetaTemporal()
        let existente = carpeta.appendingPathComponent("informe.pdf")
        try Data("no tocar".utf8).write(to: existente)
        let bueno = try escribir(rtf, "informe.rtf", en: carpeta)
        let malo = carpeta.appendingPathComponent("malo.docx")
        try Data(repeating: 0x41, count: 500).write(to: malo)

        let resultados = try await ConversorOffice.convertir([malo, bueno], motor: m)
        #expect(resultados[0].destino == nil)
        #expect(resultados[0].error == ErrorOffice.noPareceDocumento("malo.docx").localizedDescription)
        #expect(resultados[1].destino?.lastPathComponent == "informe (2).pdf")
        #expect(try Data(contentsOf: existente) == Data("no tocar".utf8))
        let archivos = try FileManager.default.contentsOfDirectory(atPath: carpeta.path).sorted()
        #expect(archivos == ["informe (2).pdf", "informe.pdf", "informe.rtf", "malo.docx"])

        let mensaje = await VistaOfficeAPDF.estado(de: resultados)
        guard case let .hechoConAviso(texto, archivos: creados) = mensaje else {
            Issue.record("se esperaba un aviso: \(mensaje)")
            return
        }
        #expect(texto.hasPrefix("Guardado «informe (2).pdf»") && texto.contains("malo.docx"))
        #expect(creados.count == 1)
    }

    @Test func sinLibreOfficeAvisaConLaInstalacion() async throws {
        let carpeta = try carpetaTemporal()
        let bueno = try escribir(rtf, "a.rtf", en: carpeta)
        await #expect(throws: ErrorOffice.faltaLibreOffice) { try await ConversorOffice.convertir([bueno], motor: nil) }
        #expect(ErrorOffice.faltaLibreOffice.localizedDescription.contains("brew install --cask libreoffice"))
    }

    /// Pasado el límite se corta LibreOffice: no queda el proceso ni ningún PDF.
    @Test func cortaSiTardaDemasiado() async throws {
        let m = try motor()
        let carpeta = try carpetaTemporal()
        let bueno = try escribir(rtf, "lento.rtf", en: carpeta)
        let resultados = try await ConversorOffice.convertir([bueno], motor: m, limite: .milliseconds(200))
        #expect(resultados[0].error == ErrorOffice.tardaDemasiado("lento.rtf").localizedDescription)
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["lento.rtf"])
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await procesosDeConversion() == 0)
    }

    /// Un programa que no hace caso cuando se le pide terminar (a LibreOffice
    /// le pasa si se cancela mientras arranca) se corta a la fuerza.
    @Test(.timeLimit(.minutes(1))) func cortaAlQueNoQuiereTerminar() async throws {
        let tarea = Task {
            try await ProgramaExterno.ejecutar(URL(fileURLWithPath: "/bin/sh"),
                                               argumentos: ["-c", "trap '' TERM; i=0; while [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done"])
        }
        try await Task.sleep(for: .milliseconds(500))
        let inicio = ContinuousClock.now
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        #expect(ContinuousClock.now - inicio < .seconds(10))
    }

    @Test func cancelarNoDejaNada() async throws {
        let m = try motor()
        let carpeta = try carpetaTemporal()
        let bueno = try escribir(rtf, "c.rtf", en: carpeta)
        let tarea = Task { try await ConversorOffice.convertir([bueno], motor: m) }
        try await Task.sleep(for: .milliseconds(300))
        tarea.cancel()
        await #expect(throws: CancellationError.self) { try await tarea.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: carpeta.path) == ["c.rtf"])
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await procesosDeConversion() == 0)
    }
}

private final class Contador: @unchecked Sendable {
    var valor = 0
}

/// Procesos de LibreOffice lanzados por el conversor (su perfil temporal lleva «pdfmac-office»).
private func procesosDeConversion() async throws -> Int {
    let (codigo, salida) = try await ProgramaExterno.ejecutar(URL(fileURLWithPath: "/usr/bin/pgrep"), argumentos: ["-f", "soffice .*pdfmac-office-"])
    return codigo == 0 ? salida.split(separator: "\n").count : 0
}
