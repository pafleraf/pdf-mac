import AppKit
import CoreText
import Foundation
import PDFKit
import Security
import Testing
@testable import PDF_Mac

private func conCarpeta(_ cuerpo: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-digital-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await cuerpo(url)
}

@discardableResult
private func openssl(_ argumentos: [String], en carpeta: URL) throws -> (codigo: Int32, salida: Data) {
    let p = Process(), tubo = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
    p.arguments = argumentos
    p.currentDirectoryURL = carpeta
    p.standardOutput = tubo
    p.standardError = FileHandle.nullDevice
    try p.run()
    let salida = tubo.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, salida)
}

/// Certificados inventados, creados al empezar. Solo viven en la memoria de las
/// pruebas: no se toca el llavero de este Mac ni lo que contiene.
private struct Ficticios: @unchecked Sendable {
    let raiz: SecCertificate
    let raizPEM: Data
    let persona, eliptica, caducada, cifrar, codigo: Firmante

    static let todos = Result { try Ficticios() }

    private init() throws {
        let c = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-certificados-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: c.appendingPathComponent("emitidos"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: c) }
        try Data().write(to: c.appendingPathComponent("indice"))
        try Data("1000".utf8).write(to: c.appendingPathComponent("serie"))
        func configuracion(_ nombre: String, _ titular: String, _ extensiones: String) throws {
            try Data("""
            [req]
            distinguished_name=dn
            prompt=no
            string_mask=utf8only
            [dn]
            \(titular)
            [ext]
            \(extensiones)
            [ca]
            default_ca=c
            [c]
            database=indice
            serial=serie
            new_certs_dir=emitidos
            default_md=sha256
            policy=p
            preserve=yes
            [p]
            countryName=optional
            organizationName=optional
            serialNumber=optional
            givenName=optional
            surname=optional
            commonName=supplied
            """.utf8).write(to: c.appendingPathComponent("\(nombre).cnf"))
        }
        func pasos(_ lista: [[String]]) throws {
            for paso in lista {
                let r = try openssl(paso, en: c)
                try #require(r.codigo == 0, "openssl \(paso.joined(separator: " "))")
            }
        }
        try configuracion("raiz", "C=ES\nO=Autoridad Inventada\nCN=AC Raíz Inventada", "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign")
        try pasos([
            ["req", "-new", "-utf8", "-newkey", "rsa:2048", "-nodes", "-keyout", "raiz.key", "-config", "raiz.cnf", "-out", "raiz.csr"],
            ["ca", "-selfsign", "-batch", "-notext", "-config", "raiz.cnf", "-keyfile", "raiz.key", "-in", "raiz.csr",
             "-startdate", "20190101000000Z", "-enddate", "20490101000000Z", "-extfile", "raiz.cnf", "-extensions", "ext", "-out", "raiz.pem"],
        ])
        raizPEM = try Data(contentsOf: c.appendingPathComponent("raiz.pem"))
        func emitir(_ nombre: String, _ titular: String, _ usos: String, curva: Bool = false, de: String = "20250101000000Z", a: String = "20450101000000Z") throws -> Firmante {
            try configuracion(nombre, titular, "basicConstraints=CA:FALSE\n" + usos)
            try pasos([
                curva ? ["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "\(nombre).key"] : ["genrsa", "-out", "\(nombre).key", "2048"],
                ["req", "-new", "-utf8", "-key", "\(nombre).key", "-config", "\(nombre).cnf", "-out", "\(nombre).csr"],
                ["ca", "-batch", "-notext", "-config", "\(nombre).cnf", "-cert", "raiz.pem", "-keyfile", "raiz.key", "-in", "\(nombre).csr",
                 "-startdate", de, "-enddate", a, "-extfile", "\(nombre).cnf", "-extensions", "ext", "-out", "\(nombre).pem"],
                ["pkcs12", "-export", "-inkey", "\(nombre).key", "-in", "\(nombre).pem", "-passout", "pass:prueba", "-out", "\(nombre).p12"],
            ])
            var salida: CFArray?
            let datos = try Data(contentsOf: c.appendingPathComponent("\(nombre).p12"))
            try #require(SecPKCS12Import(datos as CFData, [kSecImportExportPassphrase: "prueba", kSecImportToMemoryOnly: true] as CFDictionary, &salida) == errSecSuccess)
            let identidad = try #require((salida as? [[String: Any]])?.first?[kSecImportItemIdentity as String]) as! SecIdentity
            var certificado: SecCertificate?, clave: SecKey?
            SecIdentityCopyCertificate(identidad, &certificado)
            SecIdentityCopyPrivateKey(identidad, &clave)
            let (elCertificado, laClave) = (try #require(certificado), try #require(clave))
            return try #require(Firmante(certificado: elCertificado, clave: laClave))
        }
        let firmar = "keyUsage=critical,digitalSignature,nonRepudiation\nextendedKeyUsage=clientAuth,emailProtection"
        persona = try emitir("persona", "C=ES\nserialNumber=IDCES-00000000T\nGN=LUCÍA\nSN=EJEMPLAR INVENTADA\nCN=EJEMPLAR INVENTADA LUCÍA - 00000000T", firmar)
        eliptica = try emitir("eliptica", "CN=PRUEBA DE CURVA - NIF X0000000T", firmar, curva: true)
        caducada = try emitir("caducada", "CN=PERSONA DE ANTES", firmar, de: "20200101000000Z", a: "20210101000000Z")
        cifrar = try emitir("cifrar", "CN=SOLO CIFRAR", "keyUsage=critical,keyEncipherment")
        codigo = try emitir("codigo", "CN=SOLO PROGRAMAS", "keyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning")
        let der = try openssl(["x509", "-in", "raiz.pem", "-outform", "DER"], en: c).salida
        raiz = try #require(SecCertificateCreateWithData(nil, der as CFData))
    }
}

private enum Indice: CaseIterable { case tabla, objeto }

/// Un PDF ficticio escrito a mano, con el índice en tabla o como objeto.
/// `aparte`: la lista de anotaciones y el formulario son objetos propios.
private func crear(_ nombre: String, en carpeta: URL, indice: Indice = .tabla, giro: Int = 0, corte: String? = nil,
                   campos: Bool = false, aparte: Bool = false, catalogo: String = "", mas: [String] = []) async throws -> URL {
    let texto = "BT /F1 18 Tf 60 700 Td (Contrato ficticio de prueba) Tj ET"
    let pagina = "/Rotate \(giro)" + (corte.map { "/CropBox[\($0)]" } ?? "") + (campos ? "/Annots " + (aparte ? "7 0 R" : "[6 0 R]") : "")
    let formulario = "<</Fields " + (aparte ? "9 0 R" : "[6 0 R]") + "/DA(/Helv 0 Tf 0 g)>>"
    var objetos = [
        "<</Type/Catalog/Pages 2 0 R\(catalogo)" + (campos ? "/AcroForm " + (aparte ? "8 0 R" : formulario) : "") + ">>",
        "<</Type/Pages/Kids[3 0 R 10 0 R]/Count 2/MediaBox[0 0 595 842]/Resources<</Font<</F1 5 0 R>>>>>>",
        "<</Type/Page/Parent 2 0 R/Contents 4 0 R\(pagina)>>",
        "<</Length \(texto.utf8.count)>>\nstream\n\(texto)\nendstream",
        "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
        "<</Type/Annot/Subtype/Widget/FT/Tx/T(Firma1)/V(Valor)/F 4/Rect[60 600 200 620]/P 3 0 R>>",
        "[6 0 R]", formulario, "[6 0 R]",
        "<</Type/Page/Parent 2 0 R/Contents 4 0 R>>",
    ]
    objetos += mas
    var salida = "%PDF-1.7\n", sitios: [Int] = []
    for (i, o) in objetos.enumerated() {
        sitios.append(salida.utf8.count)
        salida += "\(i + 1) 0 obj\n\(o)\nendobj\n"
    }
    let xref = salida.utf8.count
    salida += "xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n" + sitios.map { String(format: "%010d 00000 n \n", $0) }.joined()
    // Sin salto al final: también tiene que valer.
    salida += "trailer\n<</Size \(objetos.count + 1)/Root 1 0 R>>\nstartxref\n\(xref)\n%%EOF"
    let url = carpeta.appendingPathComponent(nombre)
    guard indice == .objeto else { try Data(salida.utf8).write(to: url); return url }
    let base = carpeta.appendingPathComponent("tabla-\(nombre)")
    try Data(salida.utf8).write(to: base)
    let r = try await #require(MotorQpdf.localizar()).ejecutar(argumentos: [base.path, "--object-streams=generate", url.path])
    try #require(r.codigo == 0)
    return url
}

private func entero(_ url: URL) async throws {
    let r = try await #require(MotorQpdf.localizar()).ejecutar(argumentos: ["--check", url.path])
    #expect(r.codigo == 0, "\(r.salida)")
}

private func leer(_ url: URL, fiarse: Bool = true) async throws -> [FirmaEncontrada] {
    try await ComprobarFirmas.leer(url, raices: fiarse ? [try Ficticios.todos.get().raiz] : [])
}

/// Lo firmado y la firma, sacados del archivo sin usar el código de la app.
private func sacar(_ url: URL, cual: Int) throws -> (contenido: Data, cms: Data) {
    let datos = try Data(contentsOf: url)
    let texto = String(decoding: datos, as: Unicode.ASCII.self)
    let m = Array(texto.matches(of: /\/ByteRange \[0 (\d+) (\d+) (\d+) *\]/))[cual]
    let (a, b, c) = (Int(m.1)!, Int(m.2)!, Int(m.3)!)
    let hex = Array(datos[(a + 1)..<(b - 1)])
    let cms = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(decoding: hex[$0...$0 + 1], as: UTF8.self), radix: 16)! })
    return (datos[..<a] + datos[b..<(b + c)], cms)
}

private func pintar(_ url: URL, pagina: Int = 0) throws -> NSBitmapImageRep {
    let documento = try #require(PDFDocument(url: url)), hoja = try #require(documento.page(at: pagina))
    defer { withExtendedLifetime(documento) {} }
    return NSBitmapImageRep(cgImage: try Conversiones.renderizar(hoja, numero: 1, ppp: 144))
}

@Suite("Firma con certificado")
struct PruebasFirmaDigital {
    private var firma: Firma { Firma(dibujo: [[CGPoint(x: 0, y: 40), CGPoint(x: 30, y: 0), CGPoint(x: 60, y: 50), CGPoint(x: 120, y: 10)]])! }

    @Test("Firma sin tocar lo anterior, con cualquier índice y clase de clave", arguments: Indice.allCases, [false, true])
    fileprivate func firmar(indice: Indice, curva: Bool) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get(), quien = curva ? f.eliptica : f.persona
            let origen = try await crear("contrato.pdf", en: c, indice: indice), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: quien, opciones: .init(sitio: .init(), motivo: "Conformidad", lugar: "Cádiz"), en: destino)
            #expect(try Data(contentsOf: destino).starts(with: Data(contentsOf: origen)))
            try await entero(destino)
            let firmas = try await leer(destino)
            #expect(firmas.count == 1)
            let una = try #require(firmas.first)
            #expect(una.integridad == .correcta && una.confianza == .reconocida && una.llegaAlFinal)
            #expect(una.motivo == "Conformidad" && una.lugar == "Cádiz")
            let cuando = try #require(una.fecha)
            #expect(abs(cuando.timeIntervalSinceNow) < 60)
            #expect(una.firmante?.nombre == (curva ? "PRUEBA DE CURVA" : "LUCÍA EJEMPLAR INVENTADA"))
            // Una autoridad inventada no es de fiar para macOS.
            #expect(try await leer(destino, fiarse: false).first?.confianza == .desconocida)
            #expect(PDFDocument(url: destino)?.page(at: 0)?.string?.contains("Contrato ficticio") == true)
        }
    }

    @Test("OpenSSL da la firma por buena, y lleva la huella del certificado que pide PAdES")
    func ajeno() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(), en: destino)
            let (contenido, cms) = try sacar(destino, cual: 0)
            try contenido.write(to: c.appendingPathComponent("contenido"))
            try cms.write(to: c.appendingPathComponent("firma.der"))
            try f.raizPEM.write(to: c.appendingPathComponent("raiz.pem"))
            let verificar = ["cms", "-verify", "-binary", "-inform", "DER", "-in", "firma.der", "-content", "contenido", "-CAfile", "raiz.pem", "-purpose", "any"]
            #expect(try openssl(verificar, en: c).codigo == 0)
            let estructura = String(decoding: try openssl(["cms", "-cmsout", "-print", "-inform", "DER", "-in", "firma.der"], en: c).salida, as: UTF8.self)
            #expect(estructura.contains("1.2.840.113549.1.9.16.2.47"))
            // PAdES prohíbe la hora dentro de la firma: va en el PDF.
            #expect(!estructura.contains("1.2.840.113549.1.9.5"))
            // Y no da por bueno cualquier cosa.
            try (contenido + Data("x".utf8)).write(to: c.appendingPathComponent("contenido"))
            #expect(try openssl(verificar, en: c).codigo != 0)
        }
    }

    @Test("Se puede firmar dos veces y las dos valen", arguments: Indice.allCases)
    fileprivate func dosVeces(indice: Indice) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c, indice: indice)
            let una = c.appendingPathComponent("una.pdf"), dos = c.appendingPathComponent("dos.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init()), en: una)
            try await FirmaDigital.firmar(una, con: f.eliptica, opciones: .init(sitio: .init(centro: CGPoint(x: 0.3, y: 0.85))), en: dos)
            try await entero(dos)
            let firmas = try await leer(dos)
            #expect(firmas.map(\.integridad) == [.correcta, .correcta])
            #expect(firmas.map(\.llegaAlFinal) == [false, true])
            #expect(firmas.map { $0.firmante?.nombre } == ["LUCÍA EJEMPLAR INVENTADA", "PRUEBA DE CURVA"])
            #expect(PDFDocument(url: dos)?.page(at: 0)?.annotations.count == 2)
        }
    }

    @Test("La segunda firma empieza donde no tapa a la primera", arguments: [0, 90, 180, 270])
    func sitioLibre(giro: Int) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c, giro: giro), una = c.appendingPathComponent("una.pdf")
            var sitio = OpcionesFirma(ancho: 0.42)
            sitio.centro = FirmaDigital.sitioLibre(origen, sitio)
            #expect(sitio.centro == CGPoint(x: 0.7, y: 0.85))
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: sitio), en: una)
            #expect(FirmaDigital.sitioLibre(una, sitio) == CGPoint(x: 0.27, y: 0.85))
            // En la otra página no hay nada que tapar.
            sitio.pagina = 1
            #expect(FirmaDigital.sitioLibre(una, sitio) == CGPoint(x: 0.7, y: 0.85))
        }
    }

    @Test("Un solo byte cambiado se nota; lo añadido después, también")
    func cambios() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(), en: destino)
            let bueno = try Data(contentsOf: destino)
            var malo = bueno
            let sitio = try #require(malo.range(of: Data("Contrato".utf8)))
            malo[sitio.lowerBound] = UInt8(ascii: "K")
            let otro = c.appendingPathComponent("tocado.pdf")
            try malo.write(to: otro)
            #expect(try await leer(otro).first?.integridad == .alterada)

            try (bueno + Data("% algo más\n".utf8)).write(to: otro)
            let leidas = try await leer(otro), anadida = try #require(leidas.first)
            #expect(anadida.integridad == .correcta && !anadida.llegaAlFinal)
        }
    }

    @Test("No da por buena una firma que deja fuera más de lo debido")
    func hueco() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(), en: destino)
            var datos = try Data(contentsOf: destino)
            let abre = try #require(datos.range(of: Data("/ByteRange [0 ".utf8)))
            // El primer tramo pasa a acabar antes: lo que queda en medio no estaría firmado.
            let cifra = abre.upperBound
            datos[cifra] = datos[cifra] == UInt8(ascii: "1") ? UInt8(ascii: "2") : UInt8(ascii: "1")
            try datos.write(to: destino)
            guard case .noComprobable = try await leer(destino).first?.integridad else { Issue.record("la ha dado por comprobable"); return }
        }
    }

    @Test("Rechaza los certificados que no sirven")
    func noSirven() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            #expect(f.persona.datos.problema(en: .now) == nil && f.eliptica.datos.problema(en: .now) == nil)
            #expect(f.caducada.datos.problema(en: .now)?.hasPrefix("Caducó el 1 de enero de 2021") == true)
            #expect(f.cifrar.datos.problema(en: .now) == "No es para firmar")
            #expect(f.codigo.datos.problema(en: .now) == "Es para firmar programas")
            #expect(f.persona.datos.problema(en: .init(timeIntervalSince1970: 0)) == "Aún no es válido")
            #expect(DatosCertificado(der: SecCertificateCopyData(f.raiz) as Data)?.noSirve == "Es de una autoridad, no de una persona")
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            for malo in [f.caducada, f.cifrar, f.codigo] {
                await #expect(throws: ErrorFirmaDigital.self) { try await FirmaDigital.firmar(origen, con: malo, opciones: .init(), en: destino) }
            }
            // Una clave que no es la del certificado: la comprobación final lo nota.
            let mezclado = try #require(Firmante(certificado: f.persona.certificado, clave: f.codigo.clave))
            await #expect(throws: ErrorFirmaDigital.noCoincide) { try await FirmaDigital.firmar(origen, con: mezclado, opciones: .init(), en: destino) }
            #expect(!FileManager.default.fileExists(atPath: destino.path))
        }
    }

    @Test("Un certificado que valía al firmar y ha caducado se distingue de uno desconocido")
    func caducada() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            let entonces = try #require(ComprobarFirmas.fecha("D:20200601120000Z"))
            try await FirmaDigital.firmar(origen, con: f.caducada, opciones: .init(), en: destino, fecha: entonces)
            let leidas = try await leer(destino), una = try #require(leidas.first)
            #expect(una.integridad == .correcta && una.confianza == .caducada && una.fecha == entonces)
            #expect(try await leer(destino, fiarse: false).first?.confianza == .desconocida)
        }
    }

    @Test("El recuadro sale derecho y en su sitio, con la página girada o recortada", arguments: [0, 90, 180, 270], [nil, "100 150 500 700"])
    func recuadro(giro: Int, corte: String?) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c, giro: giro, corte: corte), destino = c.appendingPathComponent("firmado.pdf")
            let sitio = OpcionesFirma(pagina: 0, centro: CGPoint(x: 0.65, y: 0.65), ancho: 0.5, color: .azul)
            let opciones = FirmaDigital.Opciones(sitio: sitio, dibujada: firma, motivo: "Conformidad"), fecha = Date.now
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: opciones, en: destino, fecha: fecha)

            // Lo que enseña la vista previa, dibujado aparte sobre blanco.
            let hoja = try #require(PDFDocument(url: origen)?.page(at: 0)), caja = hoja.bounds(for: .cropBox)
            let visible = giro % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
            let marco = Firmar.marco(proporcion: RecuadroFirma.proporcion, opciones: sitio, en: visible)
            // PDFKit no pinta los campos de firma de las páginas recortadas (los de
            // ninguna app). El mismo aspecto, como sello corriente, sí.
            var bytes = try Data(contentsOf: destino)
            let clase = try #require(bytes.range(of: Data("/Subtype /Widget".utf8)))
            bytes.replaceSubrange(clase, with: Data("/Subtype /Stamp ".utf8))
            let sello = c.appendingPathComponent("sello.pdf")
            try bytes.write(to: sello)
            let salida = try pintar(sello)
            let ancho = salida.pixelsWide, alto = salida.pixelsHigh
            let ctx = try #require(CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(.white)
            ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
            ctx.translateBy(x: 0, y: CGFloat(alto))
            ctx.scaleBy(x: CGFloat(ancho) / visible.width, y: -CGFloat(alto) / visible.height)
            ctx.translateBy(x: marco.minX, y: marco.minY)
            for (camino, color) in FirmaDigital.recuadro(f.persona.datos, opciones, fecha: fecha).caminos(en: marco.size) {
                ctx.setFillColor(color)
                ctx.addPath(camino)
                ctx.fillPath()
            }
            let esperado = NSBitmapImageRep(cgImage: try #require(ctx.makeImage()))
            func tinta(_ r: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
                guard let color = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent < 0.6
            }
            var ambas = 0, alguna = 0
            let escala = CGFloat(ancho) / visible.width
            for y in Int(marco.minY * escala)..<Int(marco.maxY * escala) {
                for x in Int(marco.minX * escala)..<Int(marco.maxX * escala) {
                    let (a, b) = (tinta(salida, x, y), tinta(esperado, x, y))
                    if a && b { ambas += 1 }
                    if a || b { alguna += 1 }
                }
            }
            #expect(alguna > 1000)
            #expect(Double(ambas) / Double(alguna) > 0.85, "coincide \(Double(ambas) / Double(alguna))")
        }
    }

    @Test("Respeta los formularios y las listas que ya había", arguments: Indice.allCases, [false, true])
    fileprivate func formulario(indice: Indice, aparte: Bool) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("solicitud.pdf", en: c, indice: indice, campos: true, aparte: aparte), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init()), en: destino)
            try await entero(destino)
            let marcas = try #require(PDFDocument(url: destino)?.page(at: 0)?.annotations)
            // «Firma1» ya era un campo de texto: la firma coge otro nombre.
            #expect(Set(marcas.compactMap(\.fieldName)) == ["Firma1", "Firma2"])
            #expect(marcas.first { $0.fieldName == "Firma1" }?.widgetStringValue == "Valor")
            #expect(try await leer(destino).map(\.integridad) == [.correcta])
        }
    }

    @Test("Invisible, o en otra página")
    func sitios() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(), en: destino)
            #expect(try pintar(origen).tiffRepresentation == pintar(destino).tiffRepresentation)
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init(pagina: 1)), en: destino)
            #expect(try pintar(origen).tiffRepresentation == pintar(destino).tiffRepresentation)
            #expect(try pintar(origen, pagina: 1).tiffRepresentation != pintar(destino, pagina: 1).tiffRepresentation)
            await #expect(throws: ErrorFirma.paginaFueraDeRango(3, total: 2)) {
                try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init(pagina: 2)), en: destino)
            }
        }
    }

    @Test("El DNI no se escribe en el PDF fuera del certificado")
    func sinDNI() async throws {
        let f = try Ficticios.todos.get()
        #expect(f.persona.datos.llevaDocumento && f.eliptica.datos.llevaDocumento && !f.caducada.datos.llevaDocumento)
        #expect(f.persona.datos.emisor == "AC Raíz Inventada")
        #expect(!FirmaDigital.recuadro(f.persona.datos, .init(), fecha: .now).lineas.joined().contains("00000000"))
        #expect(DatosCertificado.sinDocumento("PÉREZ PÉREZ ANA - NIF 12345678Z") == ("PÉREZ PÉREZ ANA", true))
        #expect(DatosCertificado.sinDocumento("NOMBRE ANA PÉREZ - NIF 12345678Z") == ("NOMBRE ANA PÉREZ", true))
        #expect(DatosCertificado.sinDocumento("12345678Z ANA PÉREZ (R: B1234567J)") == ("ANA PÉREZ (R: B1234567J)", true)
                || DatosCertificado.sinDocumento("12345678Z ANA PÉREZ (R: B1234567J)").0.contains("12345678Z") == false)
        #expect(DatosCertificado.sinDocumento("PÉREZ ANA (FIRMA)") == ("PÉREZ ANA (FIRMA)", false))
        #expect(DatosCertificado.sinDocumento("12345678Z") == ("Sin nombre", true))
        try await conCarpeta { c in
            let origen = try await crear("contrato.pdf", en: c), destino = c.appendingPathComponent("firmado.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init()), en: destino)
            // Fuera del hueco de la firma, ni a la vista ni en hexadecimal (ASCII o UTF-16).
            let texto = String(decoding: try sacar(destino, cual: 0).contenido, as: UTF8.self).lowercased()
            func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
            #expect(texto.contains(hex("EJEMPLAR".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })))
            #expect(!texto.contains("00000000t") && !texto.contains(hex(Array("00000000T".utf8))))
            #expect(!texto.contains(hex("00000000T".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })))
        }
    }

    @Test("Poner campos en un PDF firmado conserva la firma, y avisa de que lo está", arguments: Indice.allCases)
    fileprivate func camposDespues(indice: Indice) async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get()
            let origen = try await crear("contrato.pdf", en: c, indice: indice), firmado = c.appendingPathComponent("firmado.pdf"), destino = c.appendingPathComponent("campos.pdf")
            try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(sitio: .init()), en: firmado)
            #expect(try await CreadorFormularios.leer(firmado).firmado)
            let campo = CampoNuevo(clase: .texto, pagina: 0, marco: CGRect(x: 60, y: 300, width: 200, height: 20), nombre: "Nota")
            try await CreadorFormularios.guardar(firmado, campos: [campo], en: destino)
            try await entero(destino)
            let firmas = try await leer(destino)
            #expect(firmas.map(\.integridad) == [.correcta] && firmas.map(\.llegaAlFinal) == [false])
        }
    }

    @Test("Protegidos, dañados y certificados sin permiso de cambios: se explica y no se guarda nada")
    func rechazados() async throws {
        try await conCarpeta { c in
            let f = try Ficticios.todos.get(), destino = c.appendingPathComponent("firmado.pdf")
            let origen = try await crear("contrato.pdf", en: c), protegido = c.appendingPathComponent("protegido.pdf")
            let motor = try #require(MotorQpdf.localizar())
            _ = try await motor.ejecutar(argumentos: ["--encrypt", "", "clave", "256", "--modify=none", "--", origen.path, protegido.path])
            await #expect(throws: ErrorFirmaDigital.protegido("protegido.pdf")) {
                try await FirmaDigital.firmar(protegido, con: f.persona, opciones: .init(), en: destino)
            }
            let roto = c.appendingPathComponent("roto.pdf")
            var texto = String(decoding: try Data(contentsOf: origen), as: UTF8.self)
            texto = texto.replacing(/startxref\n\d+/, with: "startxref\n77")
            try Data(texto.utf8).write(to: roto)
            await #expect(throws: ErrorFirmaDigital.danado("roto.pdf")) {
                try await FirmaDigital.firmar(roto, con: f.persona, opciones: .init(), en: destino)
            }
            let certificado = try await crear("certificado.pdf", en: c, catalogo: "/Perms<</DocMDP 11 0 R>>", mas: [
                "<</Type/Sig/Reference[<</TransformMethod/DocMDP/TransformParams<</P 1>>>>]>>",
            ])
            await #expect(throws: ErrorFirmaDigital.self) { try await FirmaDigital.firmar(certificado, con: f.persona, opciones: .init(), en: destino) }
            await #expect(throws: (any Error).self) { try await FirmaDigital.firmar(origen, con: f.persona, opciones: .init(), en: origen) }
            #expect(!FileManager.default.fileExists(atPath: destino.path))
            #expect(try await leer(origen).isEmpty)
        }
    }

    @Test("Las fechas del PDF, de ida y vuelta")
    func fechas() throws {
        let fecha = Date(timeIntervalSince1970: 1_766_600_000)
        for segundos in [0, 3600, -12600, 20700] {
            let zona = try #require(TimeZone(secondsFromGMT: segundos))
            #expect(ComprobarFirmas.fecha(FirmaDigital.fechaPDF(fecha, zona: zona)) == fecha)
        }
        let zona = try #require(TimeZone(secondsFromGMT: -12600))
        #expect(FirmaDigital.fechaPDF(fecha, zona: zona) == "D:20251224144320-03'30'")
        #expect(ComprobarFirmas.fecha("ayer") == nil)
    }
}
