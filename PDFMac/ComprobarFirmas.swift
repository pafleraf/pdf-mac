import Foundation
import Security

/// Una firma digital que ya trae el PDF.
struct FirmaEncontrada: Identifiable, Equatable, Sendable {
    enum Integridad: Equatable, Sendable {
        case correcta
        /// Lo firmado no es lo que hay ahora.
        case alterada
        /// Formatos antiguos, sellos de tiempo o firmas mal hechas.
        case noComprobable(String)
    }

    enum Confianza: Equatable, Sendable {
        case reconocida
        /// El certificado valía en la fecha que dice la firma, y ya ha caducado.
        case caducada
        case desconocida
    }

    let id: String
    var firmante: DatosCertificado?
    /// La que dice quien firmó. Sin sello de tiempo, nadie la garantiza.
    var fecha: Date?
    var motivo = ""
    var lugar = ""
    var integridad: Integridad
    var confianza = Confianza.desconocida
    /// La firma cubre el archivo entero; si no, después se le añadió algo.
    var llegaAlFinal = false
    /// Hasta dónde llega lo firmado, en bytes.
    var fin = 0

    /// Lo que se ha comprobado, frase a frase.
    var explicacion: [String] {
        switch integridad {
        case let .noComprobable(motivo): return ["\(motivo)."]
        case .alterada: return ["Lo firmado ha cambiado desde que se firmó: esta firma no vale."]
        case .correcta:
            let quien = switch confianza {
            case .reconocida: "macOS reconoce a quien emitió el certificado."
            case .caducada: "El certificado ya ha caducado, pero valía en la fecha que dice la firma."
            case .desconocida: "macOS no reconoce a quien emitió el certificado, así que no se puede asegurar quién firma."
            }
            return [llegaAlFinal ? "El PDF no ha cambiado desde que se firmó."
                : "Lo firmado no ha cambiado, pero después se añadió algo al PDF que esta firma no cubre (puede ser otra firma).", quien]
        }
    }
}

enum ComprobarFirmas {
    /// Las firmas del PDF, de la primera a la última.
    /// - Parameter raices: solo para las pruebas: autoridades en las que confiar además de las de macOS.
    static func leer(_ url: URL, raices: [SecCertificate] = [], motor: MotorQpdf? = MotorQpdf.localizar()) async throws -> [FirmaEncontrada] {
        guard let motor else { throw ErrorFirmaDigital.sinQpdf }
        _ = try OperacionesPDF.abrir(url)
        let objetos = try await Limpieza.objetos(de: url, motor: motor)
        let archivo = try Data(contentsOf: url, options: .mappedIfSafe)
        var salida: [FirmaEncontrada] = [], vistos: Set<String> = []
        func visitar(_ nodo: Any, padre: String, tipo: String?) {
            if let ref = nodo as? String, !vistos.insert(ref).inserted { return }
            guard let campo = objetos.diccionario(nodo) else { return }
            let nombre = [padre, objetos.texto(campo["/T"]) ?? ""].filter { !$0.isEmpty }.joined(separator: ".")
            let clase = objetos.resolver(campo["/FT"]) as? String ?? tipo
            if clase == "/Sig", let valor = objetos.diccionario(campo["/V"]) {
                salida.append(comprobar(valor, id: "\(salida.count)-\(nombre)", objetos: objetos, archivo: archivo, raices: raices))
            }
            for hijo in objetos.lista(campo["/Kids"]) ?? [] { visitar(hijo, padre: nombre, tipo: clase) }
        }
        for campo in objetos.lista(objetos.diccionario(objetos.catalogo?["/AcroForm"])?["/Fields"]) ?? [] { visitar(campo, padre: "", tipo: nil) }
        return salida.sorted { $0.fin < $1.fin }
    }

    /// Quien lo certificó no permite ningún cambio, ni siquiera otra firma.
    static func certificadoSinCambios(_ o: Objetos) -> Bool {
        guard let firma = o.diccionario(o.diccionario(o.catalogo?["/Perms"])?["/DocMDP"]) else { return false }
        return (o.lista(firma["/Reference"]) ?? []).contains {
            let r = o.diccionario($0)
            return o.resolver(r?["/TransformMethod"]) as? String == "/DocMDP" && o.resolver(o.diccionario(r?["/TransformParams"])?["/P"]) as? Int == 1
        }
    }

    private static func comprobar(_ valor: [String: Any], id: String, objetos: Objetos, archivo: Data, raices: [SecCertificate]) -> FirmaEncontrada {
        var f = FirmaEncontrada(id: id, integridad: .noComprobable("Está mal hecha y no se puede comprobar"))
        f.fecha = objetos.texto(valor["/M"]).flatMap(fecha)
        f.motivo = objetos.texto(valor["/Reason"]) ?? ""
        f.lugar = objetos.texto(valor["/Location"]) ?? ""
        let rango = (objetos.lista(valor["/ByteRange"]) ?? []).compactMap { objetos.resolver($0) as? Int }
        // Todo el archivo menos el hueco de la propia firma, sin más excepciones:
        // si no, se podría colar algo sin firmar.
        guard rango.count == 4, rango[0] == 0, rango[1] > 0, rango[2] > rango[1] + 2, rango[3] >= 0,
              rango[2] <= archivo.count, rango[3] <= archivo.count - rango[2],
              archivo[rango[1]] == UInt8(ascii: "<"), archivo[rango[2] - 1] == UInt8(ascii: ">"),
              let bytes = hexadecimal(archivo[(rango[1] + 1)..<(rango[2] - 1)]),
              bytes == contenido(valor["/Contents"], objetos)
        else { return f }
        f.fin = rango[2] + rango[3]
        f.llegaAlFinal = archivo[f.fin...].allSatisfy { [0, 9, 10, 12, 13, 32].contains($0) }
        let formato = objetos.resolver(valor["/SubFilter"]) as? String ?? ""
        guard ["/adbe.pkcs7.detached", "/ETSI.CAdES.detached"].contains(formato) else {
            f.integridad = .noComprobable(formato == "/ETSI.RFC3161" ? "Es un sello de tiempo, y la app no los comprueba" : "Usa un formato antiguo que la app no comprueba")
            return f
        }
        // Detrás de la firma, el hueco va relleno de ceros.
        let cms = DER.leer(bytes)?.entero ?? bytes
        var decodificador: CMSDecoder?
        guard CMSDecoderCreate(&decodificador) == errSecSuccess, let decodificador,
              cms.withUnsafeBytes({ CMSDecoderUpdateMessage(decodificador, $0.baseAddress!, $0.count) }) == errSecSuccess,
              CMSDecoderFinalizeMessage(decodificador) == errSecSuccess else { return f }
        CMSDecoderSetDetachedContent(decodificador, (archivo[..<rango[1]] + archivo[rango[2]..<f.fin]) as CFData)
        var estado = CMSSignerStatus.unsigned, confianza: SecTrust?, certificado: SecCertificate?
        // La confianza se evalúa aparte: aquí macOS podría salir a internet.
        guard CMSDecoderCopySignerStatus(decodificador, 0, SecPolicyCreateBasicX509(), false, &estado, &confianza, nil) == errSecSuccess else { return f }
        CMSDecoderCopySignerCert(decodificador, 0, &certificado)
        f.firmante = certificado.flatMap { DatosCertificado(der: SecCertificateCopyData($0) as Data) }
        switch estado {
        case .valid: f.integridad = .correcta
        case .invalidSignature: f.integridad = .alterada
        default: return f
        }
        if let confianza { f.confianza = evaluar(confianza, fecha: f.fecha, hasta: f.firmante?.hasta, raices: raices) }
        return f
    }

    private static func evaluar(_ confianza: SecTrust, fecha: Date?, hasta: Date?, raices: [SecCertificate]) -> FirmaEncontrada.Confianza {
        SecTrustSetNetworkFetchAllowed(confianza, false)
        if !raices.isEmpty {
            SecTrustSetAnchorCertificates(confianza, raices as CFArray)
            SecTrustSetAnchorCertificatesOnly(confianza, false)
        }
        if SecTrustEvaluateWithError(confianza, nil) { return .reconocida }
        guard let fecha, let hasta, hasta < .now, fecha <= hasta else { return .desconocida }
        SecTrustSetVerifyDate(confianza, fecha as CFDate)
        return SecTrustEvaluateWithError(confianza, nil) ? .caducada : .desconocida
    }

    private static func contenido(_ valor: Any?, _ o: Objetos) -> Data? {
        guard let t = o.resolver(valor) as? String else { return nil }
        return t.hasPrefix("b:") ? hexadecimal(Data(t.dropFirst(2).utf8)) : Data(t.dropFirst(2).utf8)
    }

    private static func hexadecimal(_ datos: Data) -> Data? {
        var salida = Data(capacity: datos.count / 2), alto: UInt8?
        for b in datos {
            let v: UInt8
            switch b {
            case 48...57: v = b - 48
            case 65...70: v = b - 55
            case 97...102: v = b - 87
            case 9, 10, 13, 32: continue
            default: return nil
            }
            if let a = alto { salida.append(a << 4 | v); alto = nil } else { alto = v }
        }
        if let alto { salida.append(alto << 4) }
        return salida
    }

    /// «D:20261224193000+01'00'». Lo que falte cuenta como cero; sin zona, la hora de este Mac.
    static func fecha(_ texto: String) -> Date? {
        guard let m = texto.firstMatch(of: /^(?:D:)?(\d{4})(\d{2})?(\d{2})?(\d{2})?(\d{2})?(\d{2})?(?:(Z)|([+-])(\d{2})'?(\d{2})?)?/) else { return nil }
        var c = DateComponents(year: Int(m.1), month: m.2.flatMap { Int($0) } ?? 1, day: m.3.flatMap { Int($0) } ?? 1,
                               hour: m.4.flatMap { Int($0) } ?? 0, minute: m.5.flatMap { Int($0) } ?? 0, second: m.6.flatMap { Int($0) } ?? 0)
        if m.7 != nil { c.timeZone = .gmt } else if let signo = m.8, let horas = m.9.flatMap({ Int($0) }) {
            c.timeZone = TimeZone(secondsFromGMT: (signo == "-" ? -60 : 60) * (horas * 60 + (m.10.flatMap { Int($0) } ?? 0)))
        }
        return Calendar(identifier: .gregorian).date(from: c)
    }
}
