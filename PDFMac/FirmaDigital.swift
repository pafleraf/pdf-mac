import CoreText
import CryptoKit
import Foundation
import PDFKit

/// Errores de la firma con certificado, con el texto que ve el usuario.
enum ErrorFirmaDigital: LocalizedError, Equatable {
    case sinQpdf
    case protegido(String)
    case danado(String)
    case certificado(String)
    case cancelado
    case noDejaFirmar(String)
    case noCoincide

    /// El error de macOS al usar la clave.
    static func clave(_ fallo: CFError?) -> ErrorFirmaDigital {
        guard let fallo else { return .noDejaFirmar("error desconocido") }
        let codigo = CFErrorGetCode(fallo)
        if codigo == Int(errSecUserCanceled) || codigo == Int(errSecAuthFailed) || codigo == -2 { return .cancelado }
        return .noDejaFirmar(CFErrorCopyDescription(fallo) as String)
    }

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "Hace falta qpdf. Instálalo con «brew install qpdf»."
        case let .protegido(nombre): "«\(nombre)» está protegido. Quítale antes la contraseña o los límites con «Proteger con contraseña», si puedes."
        case let .danado(nombre): "«\(nombre)» tiene la estructura dañada y no se puede firmar tal cual. Pásalo antes por «Reparar PDF»."
        case let .certificado(motivo): "Este certificado no sirve para firmar. \(motivo)."
        case .cancelado: "No se ha firmado: macOS no ha recibido permiso para usar la clave."
        case let .noDejaFirmar(motivo): "macOS no ha podido firmar con este certificado (\(motivo))."
        case .noCoincide: "La firma no ha pasado la comprobación. No se ha guardado nada."
        }
    }
}

/// Lo que se ve en el recuadro de la firma.
struct RecuadroFirma: Equatable, Sendable {
    var nombre: String
    var fecha: Date
    var motivo = ""
    var lugar = ""
    var dibujada: Firma?
    var color = OpcionesFirma.Color.negro

    static let proporcion: CGFloat = 0.36

    var lineas: [String] {
        let cuando = fecha.formatted(Date.FormatStyle(date: .numeric, time: .standard, locale: Locale(identifier: "es_ES")))
        return ["Firmado digitalmente por", nombre, cuando]
            + [("Motivo: ", motivo), ("Lugar: ", lugar)].filter { !$0.1.isEmpty }.map { $0.0 + $0.1 }
    }

    /// El dibujo entero en un tamaño dado, con la y hacia abajo. El texto va como
    /// contornos: no depende de fuentes y sale igual en pantalla y en el PDF.
    func caminos(en t: CGSize) -> [(camino: CGPath, color: CGColor)] {
        var salida: [(CGPath, CGColor)] = []
        let margen = t.height * 0.08, raya = max(0.5, t.height * 0.012)
        salida.append((CGPath(rect: CGRect(origin: .zero, size: t).insetBy(dx: raya / 2, dy: raya / 2), transform: nil)
            .copy(strokingWithWidth: raya, lineCap: .butt, lineJoin: .miter, miterLimit: 10), CGColor(srgbRed: 0.45, green: 0.5, blue: 0.6, alpha: 1)))
        var hueco = CGRect(origin: .zero, size: t).insetBy(dx: margen, dy: margen)
        if let dibujada {
            let zona = CGRect(x: hueco.minX, y: hueco.minY, width: hueco.width * 0.4, height: hueco.height)
            let ancho = min(zona.width, zona.height / dibujada.proporcion), alto = ancho * dibujada.proporcion
            salida.append((dibujada.camino(en: CGRect(x: zona.midX - ancho / 2, y: zona.midY - alto / 2, width: ancho, height: alto)), color.cg))
            hueco = CGRect(x: zona.maxX + margen, y: hueco.minY, width: hueco.maxX - zona.maxX - margen, height: hueco.height)
        }
        salida.append((texto(en: hueco), CGColor(srgbRed: 0.05, green: 0.05, blue: 0.05, alpha: 1)))
        return salida
    }

    private func texto(en hueco: CGRect) -> CGPath {
        // La letra más grande con la que cabe todo.
        var cuerpo = hueco.height / 4
        while cuerpo > 0.5 {
            if let camino = texto(cuerpo, en: hueco) { return camino }
            cuerpo *= 0.94
        }
        return CGMutablePath()
    }

    private func texto(_ cuerpo: CGFloat, en hueco: CGRect) -> CGPath? {
        let camino = CGMutablePath()
        var y: CGFloat = 0
        for (i, linea) in lineas.enumerated() {
            let fuente = CTFontCreateWithName((i == 1 ? "Helvetica-Bold" : "Helvetica") as CFString, cuerpo * (i == 1 ? 1.15 : 0.9), nil)
            let atributos = [NSAttributedString.Key(kCTFontAttributeName as String): fuente]
            let compositor = CTTypesetterCreateWithAttributedString(NSAttributedString(string: linea, attributes: atributos))
            var inicio = 0
            while inicio < linea.utf16.count {
                // No se parte una palabra por la mitad: antes, letra más pequeña.
                let cuantas = CTTypesetterSuggestLineBreak(compositor, inicio, hueco.width)
                let renglon = CTTypesetterCreateLine(compositor, CFRange(location: inicio, length: cuantas))
                guard cuantas > 0, CTLineGetTypographicBounds(renglon, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(renglon) <= hueco.width + 0.5,
                      cuantas == linea.utf16.count - inicio || (linea as NSString).substring(with: NSRange(location: inicio + cuantas - 1, length: 1)).first?.isWhitespace == true
                          || cuerpo < 3
                else { return nil }
                y += CTFontGetAscent(fuente)
                for tramo in CTLineGetGlyphRuns(renglon) as? [CTRun] ?? [] {
                    let n = CTRunGetGlyphCount(tramo)
                    var signos = [CGGlyph](repeating: 0, count: n), sitios = [CGPoint](repeating: .zero, count: n)
                    CTRunGetGlyphs(tramo, CFRange(), &signos)
                    CTRunGetPositions(tramo, CFRange(), &sitios)
                    // Si a Helvetica le falta una letra, el tramo trae otra fuente.
                    let suya = (CTRunGetAttributes(tramo) as NSDictionary)[kCTFontAttributeName].map { $0 as! CTFont } ?? fuente
                    for (signo, p) in zip(signos, sitios) {
                        let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: hueco.minX + p.x, ty: hueco.minY + y)
                        if let letra = CTFontCreatePathForGlyph(suya, signo, nil) { camino.addPath(letra, transform: t) }
                    }
                }
                y += CTFontGetDescent(fuente) + cuerpo * 0.12
                inicio += cuantas
            }
        }
        return y <= hueco.height ? camino : nil
    }

    /// Los mismos caminos, como instrucciones de dibujo del PDF (con la y hacia arriba).
    func contenido(en t: CGSize) -> Data {
        var s = ""
        func n(_ p: CGPoint) -> String { "\(numero(p.x)) \(numero(t.height - p.y)) " }
        func numero(_ v: CGFloat) -> String { ActualizacionPDF.numero((Double(v) * 1000).rounded() / 1000) }
        for (camino, color) in caminos(en: t) {
            s += (color.components ?? [0, 0, 0]).prefix(3).map(numero).joined(separator: " ") + " rg\n"
            var actual = CGPoint.zero, inicio = CGPoint.zero
            camino.applyWithBlock { e in
                let p = e.pointee.points
                switch e.pointee.type {
                case .moveToPoint: s += n(p[0]) + "m\n"; actual = p[0]; inicio = actual
                case .addLineToPoint: s += n(p[0]) + "l\n"; actual = p[0]
                case .addQuadCurveToPoint:
                    // El PDF solo tiene curvas de tercer grado.
                    let (c, f) = (p[0], p[1])
                    s += n(CGPoint(x: actual.x + (c.x - actual.x) * 2 / 3, y: actual.y + (c.y - actual.y) * 2 / 3))
                    s += n(CGPoint(x: f.x + (c.x - f.x) * 2 / 3, y: f.y + (c.y - f.y) * 2 / 3)) + n(f) + "c\n"
                    actual = f
                case .addCurveToPoint: s += n(p[0]) + n(p[1]) + n(p[2]) + "c\n"; actual = p[2]
                case .closeSubpath: s += "h\n"; actual = inicio
                @unknown default: break
                }
            }
            s += "f\n"
        }
        return Data(s.utf8)
    }
}

/// Firma con certificado: PAdES básico (ETSI EN 319 142-1, nivel B-B).
enum FirmaDigital {
    struct Opciones: Equatable, Sendable {
        /// Sin sitio, la firma es invisible.
        var sitio: OpcionesFirma?
        var dibujada: Firma?
        var motivo = ""
        var lugar = ""
    }

    static func recuadro(_ datos: DatosCertificado, _ o: Opciones, fecha: Date) -> RecuadroFirma {
        RecuadroFirma(nombre: datos.nombre, fecha: fecha, motivo: o.motivo, lugar: o.lugar, dibujada: o.dibujada, color: o.sitio?.color ?? .negro)
    }

    /// PDFKit no pinta los campos de firma en las páginas cuya caja de recorte no
    /// empieza en el origen, sean de la app que sean. Los demás lectores, sí.
    static func recortada(_ url: URL, pagina: Int) -> Bool {
        guard let documento = try? OperacionesPDF.abrir(url), let hoja = documento.page(at: pagina) else { return false }
        return hoja.bounds(for: .cropBox).origin != .zero
    }

    /// Un sitio para el recuadro que no tape las firmas que ya se ven en la página.
    static func sitioLibre(_ url: URL, _ sitio: OpcionesFirma) -> CGPoint {
        guard let documento = try? OperacionesPDF.abrir(url), let hoja = documento.page(at: sitio.pagina) else { return sitio.centro }
        let caja = hoja.bounds(for: .cropBox)
        let visible = hoja.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
        let ocupados = hoja.annotations.filter { $0.widgetFieldType == .signature && !$0.bounds.isEmpty }.map { marca in
            let r = marca.bounds.applying(hoja.transform(for: .cropBox)).standardized
            return CGRect(x: r.minX, y: visible.height - r.maxY, width: r.width, height: r.height)
        }
        for y in [0.85, 0.68, 0.51, 0.34, 0.17] {
            for x in [0.7, 0.27] {
                var prueba = sitio
                prueba.centro = CGPoint(x: x, y: y)
                let marco = Firmar.marco(proporcion: RecuadroFirma.proporcion, opciones: prueba, en: visible)
                if !ocupados.contains(where: { $0.intersects(marco) }) { return prueba.centro }
            }
        }
        return sitio.centro
    }

    static func firmar(_ origen: URL, con firmante: Firmante, opciones: Opciones, en destino: URL, fecha: Date = .now,
                       motor: MotorQpdf? = MotorQpdf.localizar()) async throws {
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        guard let motor else { throw ErrorFirmaDigital.sinQpdf }
        if let problema = firmante.datos.problema(en: fecha) { throw ErrorFirmaDigital.certificado(problema) }
        let paginas = try OperacionesPDF.numeroDePaginas(origen)
        var pdf = try await ActualizacionPDF(origen, motor: motor)
        if ComprobarFirmas.certificadoSinCambios(pdf.objetos) {
            throw ErrorFirmaDigital.noDejaFirmar("quien certificó el PDF prohibió cualquier cambio, y firmarlo rompería su certificación")
        }
        let valor = try preparar(&pdf, origen: origen, firmante: firmante, opciones: opciones, fecha: fecha)
        let montado = pdf.montar()
        let firmado = try await enSegundoPlano { try cerrar(montado.datos, objeto: montado.sitios[valor]!, firmante: firmante) }

        // Aparte, y solo se deja en su sitio si la comprobación sale bien.
        let carpeta = try Compresor.carpetaTemporal(junto: destino)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let temporal = carpeta.appendingPathComponent("firmado.pdf")
        try firmado.write(to: temporal)
        let firmas = try await ComprobarFirmas.leer(temporal, motor: motor)
        guard firmado.starts(with: pdf.original), try OperacionesPDF.numeroDePaginas(temporal) == paginas,
              let nuestra = firmas.last(where: \.llegaAlFinal), nuestra.integridad == .correcta, nuestra.firmante?.numeroDER == firmante.datos.numeroDER
        else { throw ErrorFirmaDigital.noCoincide }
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

    // MARK: Montar

    private static let huecoRango = "[0 0000000000 0000000000 0000000000]"

    /// Añade el campo, su aspecto y el sitio de la firma. Devuelve el número del objeto que la llevará.
    private static func preparar(_ pdf: inout ActualizacionPDF, origen: URL, firmante: Firmante, opciones: Opciones, fecha: Date) throws -> Int {
        let o = pdf.objetos
        let claves = o.paginas(), indice = opciones.sitio?.pagina ?? 0
        guard let claveCatalogo = o.claveCatalogo, var catalogo = o.catalogo else { throw ErrorFirmaDigital.danado(origen.lastPathComponent) }
        guard claves.indices.contains(indice), var pagina = o.diccionarioPropio(claves[indice]) else {
            throw ErrorFirma.paginaFueraDeRango(indice + 1, total: claves.count)
        }
        let refPagina = String(claves[indice].dropFirst(4)), refValor = pdf.reservar(), refCampo = pdf.reservar()

        // El valor, con los huecos que se rellenan al cerrar.
        var textos = "/Name \(ActualizacionPDF.cadena(firmante.datos.nombre)) /M \(ActualizacionPDF.cadena(fechaPDF(fecha)))"
        if !opciones.motivo.isEmpty { textos += " /Reason \(ActualizacionPDF.cadena(opciones.motivo))" }
        if !opciones.lugar.isEmpty { textos += " /Location \(ActualizacionPDF.cadena(opciones.lugar))" }
        pdf.poner(refValor, Data("<</Type /Sig /Filter /Adobe.PPKLite /SubFilter /ETSI.CAdES.detached /ByteRange \(huecoRango) /Contents <".utf8)
            + Data(repeating: UInt8(ascii: "0"), count: firmante.tamanoMaximo * 2) + Data("> \(textos)>>".utf8))

        // El campo, que es a la vez su recuadro en la página. 132: se imprime y no se mueve.
        var campo: [String: Any] = ["/Type": "/Annot", "/Subtype": "/Widget", "/FT": "/Sig", "/F": 132, "/P": refPagina, "/V": refValor, "/Rect": [0, 0, 0, 0]]
        if let sitio = opciones.sitio {
            let documento = try OperacionesPDF.abrir(origen)
            guard let hoja = documento.page(at: indice) else { throw ErrorPDF.sinPaginas }
            let caja = hoja.bounds(for: .cropBox)
            let visible = hoja.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
            let marco = Firmar.marco(proporcion: RecuadroFirma.proporcion, opciones: sitio, en: visible)
            let vuelta = hoja.transform(for: .cropBox).inverted()
            let rect = CGRect(x: marco.minX, y: visible.height - marco.maxY, width: marco.width, height: marco.height).applying(vuelta).standardized
            campo["/Rect"] = [rect.minX, rect.minY, rect.maxX, rect.maxY].map { Double($0) }
            let refAspecto = pdf.reservar()
            // Girado como la página, para que se lea derecho.
            pdf.poner(refAspecto, stream: recuadro(firmante.datos, opciones, fecha: fecha).contenido(en: marco.size), [
                "/Type": "/XObject", "/Subtype": "/Form", "/BBox": [0, 0, Double(marco.width), Double(marco.height)],
                "/Matrix": [vuelta.a, vuelta.b, vuelta.c, vuelta.d, 0, 0].map { Double($0) }, "/Resources": [String: Any](),
            ])
            campo["/AP"] = ["/N": refAspecto]
        }

        // Formulario y campos, estén escritos dentro o aparte.
        var formulario = o.diccionario(catalogo["/AcroForm"]) ?? [:]
        let campos = o.lista(formulario["/Fields"]) ?? []
        let usados = Set(campos.compactMap { o.texto(o.diccionario($0)?["/T"]) })
        var n = 1
        while usados.contains("Firma\(n)") { n += 1 }
        campo["/T"] = "u:Firma\(n)"
        pdf.poner(refCampo, campo)
        formulario["/SigFlags"] = (formulario["/SigFlags"] as? Int ?? 0) | 3
        if let ref = formulario["/Fields"] as? String { pdf.poner(ref, campos + [refCampo]) } else { formulario["/Fields"] = campos + [refCampo] }
        if let ref = catalogo["/AcroForm"] as? String {
            pdf.poner(ref, formulario)
        } else {
            catalogo["/AcroForm"] = formulario
            pdf.poner(String(claveCatalogo.dropFirst(4)), catalogo)
        }
        let anotaciones = (o.lista(pagina["/Annots"]) ?? []) + [refCampo]
        if let ref = pagina["/Annots"] as? String { pdf.poner(ref, anotaciones) } else {
            pagina["/Annots"] = anotaciones
            pdf.poner(refPagina, pagina)
        }
        return Objetos.numero(refValor)!
    }

    /// Escribe qué bytes se firman, los firma y pone la firma en su hueco.
    private static func cerrar(_ montado: Data, objeto: Int, firmante: Firmante) throws -> Data {
        var datos = montado
        let abre = Data("/Contents <".utf8), hueco = firmante.tamanoMaximo * 2
        guard let rango = datos.range(of: Data(huecoRango.utf8), in: objeto..<datos.count),
              let contenido = datos.range(of: abre, in: rango.upperBound..<datos.count) else { throw ErrorFirmaDigital.noCoincide }
        let desde = contenido.upperBound - 1, hasta = contenido.upperBound + hueco + 1
        let texto = "[0 \(desde) \(hasta) \(datos.count - hasta)"
        datos.replaceSubrange(rango, with: Data((texto + String(repeating: " ", count: huecoRango.count - texto.count - 1) + "]").utf8))
        var huella = SHA256()
        huella.update(data: datos[..<desde])
        huella.update(data: datos[hasta...])
        let firma = try firmante.firmar(huella: Data(huella.finalize()))
        guard firma.count * 2 <= hueco else { throw ErrorFirmaDigital.noDejaFirmar("la firma ocupa más de lo previsto") }
        let hex = Data(firma.map(ActualizacionPDF.hex).joined().utf8)
        datos.replaceSubrange((desde + 1)..<(desde + 1 + hex.count), with: hex)
        return datos
    }

    /// «D:20261224193000+01'00'»
    static func fechaPDF(_ fecha: Date, zona: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zona
        let d = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fecha)
        let minutos = zona.secondsFromGMT(for: fecha) / 60
        func dos(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        return "D:\(String(format: "%04d", d.year ?? 0))\(dos(d.month))\(dos(d.day))\(dos(d.hour))\(dos(d.minute))\(dos(d.second))"
            + "\(minutos < 0 ? "-" : "+")\(dos(abs(minutos) / 60))'\(dos(abs(minutos) % 60))'"
    }
}
