import CryptoKit
import Foundation
import Security

/// Lo mínimo de DER, el formato en que van los certificados y las firmas.
enum DER {
    struct Nodo {
        let etiqueta: UInt8
        /// El contenido, y el nodo entero con su cabecera.
        let contenido: Data
        let entero: Data

        /// Los nodos de dentro.
        var hijos: [Nodo] {
            var resto = contenido, salida: [Nodo] = []
            while !resto.isEmpty, let n = DER.leer(resto) {
                salida.append(n)
                resto = resto.dropFirst(n.entero.count)
            }
            return salida
        }

        /// «2.5.4.3»
        var oid: String? {
            guard etiqueta == 0x06, let primero = contenido.first else { return nil }
            var partes = [Int(min(primero / 40, 2))], valor = 0
            partes.append(Int(primero) - partes[0] * 40)
            for b in contenido.dropFirst() {
                guard valor < Int.max >> 8 else { return nil }
                valor = valor << 7 | Int(b & 0x7F)
                if b & 0x80 == 0 { partes.append(valor); valor = 0 }
            }
            return partes.map(String.init).joined(separator: ".")
        }

        var texto: String? {
            switch etiqueta {
            case 0x1E: String(data: contenido, encoding: .utf16BigEndian)
            case 0x14: String(data: contenido, encoding: .isoLatin1)
            default: String(data: contenido, encoding: .utf8) ?? String(data: contenido, encoding: .isoLatin1)
            }
        }

        /// UTCTime o GeneralizedTime, siempre en hora universal.
        var fecha: Date? {
            guard var t = texto, t.hasSuffix("Z") else { return nil }
            if etiqueta == 0x17, let ano = Int(t.prefix(2)) { t = (ano < 50 ? "20" : "19") + t }
            let n = t.dropLast().prefix(14).compactMap(\.wholeNumberValue)
            guard n.count == 14 else { return nil }
            func v(_ i: Int) -> Int { n[i] * 10 + n[i + 1] }
            var c = DateComponents(year: v(0) * 100 + v(2), month: v(4), day: v(6), hour: v(8), minute: v(10), second: v(12))
            c.timeZone = .gmt
            return Calendar(identifier: .gregorian).date(from: c)
        }
    }

    /// El primer nodo de los datos. Nil si está cortado o no es DER.
    static func leer(_ datos: Data) -> Nodo? {
        let i = datos.startIndex
        guard datos.count >= 2, datos[i] & 0x1F != 0x1F else { return nil }
        var largo = Int(datos[i + 1]), cabecera = 2
        if largo & 0x80 != 0 {
            let n = largo & 0x7F
            guard (1...4).contains(n), datos.count >= 2 + n else { return nil }
            largo = datos[(i + 2)..<(i + 2 + n)].reduce(0) { $0 << 8 | Int($1) }
            cabecera += n
        }
        guard datos.count >= cabecera + largo else { return nil }
        return Nodo(etiqueta: datos[i], contenido: Data(datos[(i + cabecera)..<(i + cabecera + largo)]), entero: Data(datos[i..<(i + cabecera + largo)]))
    }

    static func nodo(_ etiqueta: UInt8, _ contenido: Data) -> Data {
        var salida = Data([etiqueta])
        if contenido.count < 0x80 {
            salida.append(UInt8(contenido.count))
        } else {
            let bytes = withUnsafeBytes(of: UInt32(contenido.count).bigEndian) { Array($0.drop { $0 == 0 }) }
            salida.append(0x80 | UInt8(bytes.count))
            salida.append(contentsOf: bytes)
        }
        return salida + contenido
    }

    static func secuencia(_ partes: Data...) -> Data { nodo(0x30, partes.reduce(Data(), +)) }
    static func octetos(_ datos: Data) -> Data { nodo(0x04, datos) }
    static func entero(_ n: UInt8) -> Data { nodo(0x02, Data([n])) }
    static let nulo = Data([0x05, 0x00])

    /// En DER, los elementos de un conjunto van ordenados por sus bytes.
    static func conjunto(_ partes: [Data], etiqueta: UInt8 = 0x31) -> Data {
        nodo(etiqueta, partes.sorted { $0.lexicographicallyPrecedes($1) }.reduce(Data(), +))
    }

    static func oid(_ texto: String) -> Data {
        let n = texto.split(separator: ".").compactMap { Int($0) }
        var salida = Data([UInt8(n[0] * 40 + n[1])])
        for valor in n.dropFirst(2) {
            var trozos = [UInt8(valor & 0x7F)], resto = valor >> 7
            while resto > 0 { trozos.insert(UInt8(resto & 0x7F) | 0x80, at: 0); resto >>= 7 }
            salida.append(contentsOf: trozos)
        }
        return nodo(0x06, salida)
    }
}

/// Lo que interesa de un certificado X.509, leído de sus propios bytes.
struct DatosCertificado: Equatable, Sendable {
    /// Para enseñar: sin el DNI, que muchos certificados llevan pegado al nombre.
    var nombre: String
    var emisor: String
    var llevaDocumento: Bool
    var desde: Date
    var hasta: Date
    /// El emisor y el número tal como están escritos: así los identifica la firma.
    var emisorDER: Data
    var numeroDER: Data
    /// Por qué no sirve para firmar documentos; nil si sirve.
    var noSirve: String?

    init?(der: Data) {
        guard let raiz = DER.leer(der), let tbs = raiz.hijos.first else { return nil }
        var campos = tbs.hijos
        if campos.first?.etiqueta == 0xA0 { campos.removeFirst() }
        // Número, algoritmo, emisor, validez, titular, clave…
        guard campos.count >= 6, campos[3].hijos.count == 2,
              let desde = campos[3].hijos[0].fecha, let hasta = campos[3].hijos[1].fecha else { return nil }
        numeroDER = campos[0].entero
        emisorDER = campos[2].entero
        (self.desde, self.hasta) = (desde, hasta)
        let titular = Self.atributos(campos[4]), quien = Self.atributos(campos[2])
        emisor = quien["2.5.4.3"] ?? quien["2.5.4.11"] ?? quien["2.5.4.10"] ?? "Emisor desconocido"
        let comun = titular["2.5.4.3"] ?? titular["2.5.4.10"] ?? "Sin nombre"
        let (limpio, hay) = Self.sinDocumento(comun)
        llevaDocumento = hay || titular["2.5.4.5"] != nil
        if let nombrePila = titular["2.5.4.42"], let apellidos = titular["2.5.4.4"] {
            nombre = "\(nombrePila) \(Self.sinDocumento(apellidos).0)"
        } else {
            nombre = limpio
        }
        noSirve = Self.motivo(campos.first { $0.etiqueta == 0xA3 }?.hijos.first?.hijos ?? [])
    }

    private static func atributos(_ nombre: DER.Nodo) -> [String: String] {
        var salida: [String: String] = [:]
        for par in nombre.hijos.flatMap(\.hijos).map(\.hijos) where par.count == 2 {
            if let oid = par[0].oid, let texto = par[1].texto { salida[oid] = texto }
        }
        return salida
    }

    /// «PÉREZ ANA - NIF 00000000T» → «PÉREZ ANA». También quita los NIE y los CIF.
    static func sinDocumento(_ texto: String) -> (String, Bool) {
        let patron = #"[\s,;:(\[-]*(?:\b(?:DNI|NIF|NIE|CIF|IDCES)\b[\s:-]*)*\b(?:[0-9]{8}[A-Z]|[XYZ][0-9]{7}[A-Z]|[A-W][0-9]{7}[0-9A-J])\b[)\]]*"#
        let limpio = texto.replacingOccurrences(of: patron, with: "", options: [.regularExpression, .caseInsensitive])
        guard limpio != texto else { return (texto, false) }
        let resto = limpio.trimmingCharacters(in: CharacterSet(charactersIn: " -,;:").union(.whitespaces))
        return (resto.isEmpty ? "Sin nombre" : resto, true)
    }

    private static func motivo(_ extensiones: [DER.Nodo]) -> String? {
        var valores: [String: DER.Nodo] = [:]
        for e in extensiones.map(\.hijos) {
            if let oid = e.first?.oid, let v = e.last, v.etiqueta == 0x04 { valores[oid] = DER.leer(v.contenido) }
        }
        if valores["2.5.29.19"]?.hijos.first?.contenido.first == 0xFF { return "Es de una autoridad, no de una persona" }
        // Los dos primeros bits: firma digital y compromiso con el contenido.
        if let uso = valores["2.5.29.15"], (uso.contenido.dropFirst().first ?? 0) & 0xC0 == 0 { return "No es para firmar" }
        if let usos = valores["2.5.29.37"]?.hijos.compactMap(\.oid) {
            let documentos: Set = ["2.5.29.37.0", "1.3.6.1.5.5.7.3.2", "1.3.6.1.5.5.7.3.4", "1.3.6.1.5.5.7.3.36",
                                   "1.2.840.113583.1.1.5", "1.3.6.1.4.1.311.10.3.12"]
            if documentos.isDisjoint(with: usos) {
                return usos.contains("1.3.6.1.5.5.7.3.3") ? "Es para firmar programas" : "No es para firmar documentos"
            }
        }
        return nil
    }

    func problema(en fecha: Date) -> String? {
        if fecha > hasta { return "Caducó el \(hasta.formatted(date: .long, time: .omitted))" }
        if fecha < desde { return "Aún no es válido" }
        return noSirve
    }
}

/// Un certificado con su clave privada. La clave es una referencia: si está en
/// el llavero o en una tarjeta, no sale de allí, y es macOS quien pide permiso.
struct Firmante: Identifiable, @unchecked Sendable {
    let certificado: SecCertificate
    let clave: SecKey
    /// Los certificados intermedios que haya en este Mac, para que quien compruebe la firma los tenga.
    var cadena: [SecCertificate] = []
    let datos: DatosCertificado
    var id: Data { Data(SHA256.hash(data: SecCertificateCopyData(certificado) as Data)) }

    init?(certificado: SecCertificate, clave: SecKey, cadena: [SecCertificate] = []) {
        guard let datos = DatosCertificado(der: SecCertificateCopyData(certificado) as Data) else { return nil }
        (self.certificado, self.clave, self.cadena, self.datos) = (certificado, clave, cadena, datos)
    }

    /// Los del Llavero. Leer la lista no usa las claves ni pide permiso.
    /// - Parameter llaveros: solo para las pruebas; si no, los de siempre.
    static func delLlavero(_ llaveros: [Any]? = nil) -> [Firmante] {
        var consulta = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true] as [CFString: Any]
        consulta[kSecMatchSearchList] = llaveros
        var salida: CFTypeRef?
        guard SecItemCopyMatching(consulta as CFDictionary, &salida) == errSecSuccess, let lista = salida as? [SecIdentity] else { return [] }
        var vistos: Set<Data> = []
        return lista.compactMap { identidad -> Firmante? in
            var certificado: SecCertificate?, clave: SecKey?
            guard SecIdentityCopyCertificate(identidad, &certificado) == errSecSuccess, let certificado,
                  SecIdentityCopyPrivateKey(identidad, &clave) == errSecSuccess, let clave else { return nil }
            return Firmante(certificado: certificado, clave: clave, cadena: intermedios(certificado))
        }
        .filter { vistos.insert($0.id).inserted }
        .sorted { ($0.datos.problema(en: .now) == nil ? 0 : 1, $0.datos.nombre) < ($1.datos.problema(en: .now) == nil ? 0 : 1, $1.datos.nombre) }
    }

    private static func intermedios(_ certificado: SecCertificate) -> [SecCertificate] {
        var confianza: SecTrust?
        guard SecTrustCreateWithCertificates(certificado, SecPolicyCreateBasicX509(), &confianza) == errSecSuccess, let confianza else { return [] }
        // Sin salir a internet a buscarlos.
        SecTrustSetNetworkFetchAllowed(confianza, false)
        _ = SecTrustEvaluateWithError(confianza, nil)
        let cadena = SecTrustCopyCertificateChain(confianza) as? [SecCertificate] ?? []
        return cadena.dropFirst().filter { c in
            // La raíz no hace falta: quien comprueba usa la suya.
            guard let d = DatosCertificado(der: SecCertificateCopyData(c) as Data) else { return false }
            return SecCertificateCopyNormalizedSubjectSequence(c) != SecCertificateCopyNormalizedIssuerSequence(c) && !d.emisorDER.isEmpty
        }
    }

    // MARK: Firmar

    /// La firma CMS separada de los datos, como la pide PAdES básico: lleva dentro
    /// la huella del propio certificado, para que no se pueda cambiar por otro.
    /// La hora va en el PDF, no aquí.
    func firmar(huella: Data) throws -> Data {
        let sha256 = DER.secuencia(DER.oid("2.16.840.1.101.3.4.2.1"), DER.nulo)
        let datosFirmados = DER.oid("1.2.840.113549.1.7.1")
        func atributo(_ oid: String, _ valor: Data) -> Data { DER.secuencia(DER.oid(oid), DER.nodo(0x31, valor)) }
        let atributos = [
            atributo("1.2.840.113549.1.9.3", datosFirmados),
            atributo("1.2.840.113549.1.9.4", DER.octetos(huella)),
            // signing-certificate-v2; sin decir algoritmo es SHA-256.
            atributo("1.2.840.113549.1.9.16.2.47", DER.secuencia(DER.secuencia(DER.secuencia(DER.octetos(id))))),
        ]
        let (algoritmo, identificador): (SecKeyAlgorithm, Data) = if esEliptica {
            (.ecdsaSignatureMessageX962SHA256, DER.secuencia(DER.oid("1.2.840.10045.4.3.2")))
        } else {
            (.rsaSignatureMessagePKCS1v15SHA256, DER.secuencia(DER.oid("1.2.840.113549.1.1.1"), DER.nulo))
        }
        var fallo: Unmanaged<CFError>?
        // Se firman como conjunto (0x31), aunque luego se escriban con la etiqueta [0].
        guard let firma = SecKeyCreateSignature(clave, algoritmo, DER.conjunto(atributos) as CFData, &fallo) as Data? else {
            throw ErrorFirmaDigital.clave(fallo?.takeRetainedValue())
        }
        let quien = DER.secuencia(datos.emisorDER, datos.numeroDER)
        let firmante = DER.secuencia(DER.entero(1), quien, sha256, DER.conjunto(atributos, etiqueta: 0xA0), identificador, DER.octetos(firma))
        let certificados = ([certificado] + cadena).map { SecCertificateCopyData($0) as Data }
        let cuerpo = DER.secuencia(DER.entero(1), DER.nodo(0x31, sha256), DER.secuencia(datosFirmados),
                                   DER.conjunto(certificados, etiqueta: 0xA0), DER.nodo(0x31, firmante))
        return DER.secuencia(DER.oid("1.2.840.113549.1.7.2"), DER.nodo(0xA0, cuerpo))
    }

    private var esEliptica: Bool {
        (SecKeyCopyAttributes(clave) as? [CFString: Any])?[kSecAttrKeyType] as? String == kSecAttrKeyTypeECSECPrimeRandom as String
    }

    /// Cuánto puede ocupar la firma, para reservarle el sitio.
    var tamanoMaximo: Int {
        ([certificado] + cadena).reduce(4096) { $0 + CFDataGetLength(SecCertificateCopyData($1)) }
    }
}
