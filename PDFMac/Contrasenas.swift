import Foundation
import PDFKit

/// Errores de proteger y quitar contraseñas. Los mensajes son fijos: la salida
/// de qpdf nunca se muestra, porque puede contener la contraseña.
enum ErrorContrasena: LocalizedError, Equatable {
    case sinQpdf
    case vacia
    case caracteresNoValidos
    case permisosIgualQueAbrir
    case faltaContrasenaPermisos
    case yaProtegido(String)
    case noProtegido(String)
    case incorrecta
    case fallo(String)

    var errorDescription: String? {
        switch self {
        case .sinQpdf: "No se encuentra qpdf. Instálalo con «brew install qpdf»."
        case .vacia: "Escribe una contraseña."
        case .caracteresNoValidos:
            "Usa solo letras sin tilde ni ñ, números, espacios y signos: Vista Previa y otros lectores no abren el PDF si la contraseña tiene otros caracteres."
        case .permisosIgualQueAbrir: "La contraseña para quitar los límites tiene que ser distinta de la de abrir."
        case .faltaContrasenaPermisos: "Escribe la contraseña para quitar los límites."
        case let .yaProtegido(nombre): "«\(nombre)» ya está protegido. Quítale antes la protección."
        case let .noProtegido(nombre): "«\(nombre)» no tiene contraseña ni límites."
        case .incorrecta: "La contraseña no es correcta."
        case let .fallo(nombre): "No se pudo guardar «\(nombre)». El PDF puede estar dañado."
        }
    }
}

/// Acceso al ejecutable `qpdf` de Homebrew.
struct MotorQpdf: Sendable {
    let ruta: URL

    static let rutasCandidatas = [
        "/opt/homebrew/bin/qpdf",
        "/usr/local/bin/qpdf",
    ]

    static func localizar() -> MotorQpdf? {
        for ruta in rutasCandidatas where FileManager.default.isExecutableFile(atPath: ruta) {
            return MotorQpdf(ruta: URL(fileURLWithPath: ruta))
        }
        return nil
    }

    /// Los argumentos van por la entrada estándar (`@-`), una línea cada uno,
    /// para que las contraseñas no aparezcan en la lista de procesos.
    /// qpdf termina con 0 si todo va bien, 3 si hubo avisos pero escribió el
    /// resultado y 2 si falló.
    func ejecutar(argumentos: [String]) async throws -> (codigo: Int32, salida: String) {
        try await ProgramaExterno.ejecutar(ruta, argumentos: ["@-"], entrada: argumentos.joined(separator: "\n") + "\n")
    }
}

/// Qué se le puede impedir a quien abre el PDF con la contraseña de abrir.
struct OpcionesProteccion: Sendable, Equatable {
    var abrir = ""
    /// Solo hace falta si hay algún límite.
    var quitarLimites = ""
    var impedirImprimir = false
    var impedirCopiar = false
    var impedirModificar = false

    var limita: Bool { impedirImprimir || impedirCopiar || impedirModificar }
}

enum Contrasenas {

    enum Estado: Equatable, Sendable {
        case sinProteger
        /// Se abre sin contraseña, pero tiene limitado imprimir, copiar o modificar.
        case soloLimites
        case conContrasena
    }

    /// Cómo está protegido el PDF y cuántas páginas tiene. PDFKit cuenta las
    /// páginas aunque esté cerrado con contraseña.
    static func estado(_ url: URL) throws(ErrorPDF) -> (estado: Estado, paginas: Int) {
        guard let documento = PDFDocument(url: url), documento.pageCount > 0 else {
            throw .noSeAbre(url.lastPathComponent)
        }
        let estado: Estado = !documento.isEncrypted ? .sinProteger : documento.isLocked ? .conContrasena : .soloLimites
        return (estado, documento.pageCount)
    }

    /// Solo caracteres ASCII imprimibles. PDFKit (y con él Vista Previa) no
    /// abre un PDF cuya contraseña lleve tildes o ñ, aunque esté bien cifrado.
    static func valida(_ contrasena: String) -> Bool {
        contrasena.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
    }

    static func comprobar(_ opciones: OpcionesProteccion) throws(ErrorContrasena) {
        guard !opciones.abrir.isEmpty else { throw .vacia }
        guard valida(opciones.abrir) else { throw .caracteresNoValidos }
        guard opciones.limita else { return }
        guard !opciones.quitarLimites.isEmpty else { throw .faltaContrasenaPermisos }
        guard valida(opciones.quitarLimites) else { throw .caracteresNoValidos }
        guard opciones.quitarLimites != opciones.abrir else { throw .permisosIgualQueAbrir }
    }

    // MARK: Proteger

    /// Cifra con AES de 256 bits. Sin límites, las dos contraseñas de qpdf son
    /// la misma: quien abre el PDF puede hacer de todo. Con límites, la de
    /// quitarlos tiene que ser distinta, o no limitarían nada.
    static func proteger(
        _ origen: URL, en destino: URL, opciones: OpcionesProteccion,
        motor: MotorQpdf? = MotorQpdf.localizar()
    ) async throws {
        try comprobar(opciones)
        guard let motor else { throw ErrorContrasena.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let documento = try OperacionesPDF.abrir(origen)
        if documento.isEncrypted { throw ErrorContrasena.yaProtegido(origen.lastPathComponent) }
        let paginas = documento.pageCount

        let propietario = opciones.limita ? opciones.quitarLimites : opciones.abrir
        try await escribir(en: destino) { temporal in
            let argumentos = [
                origen.path, "--encrypt",
                "--user-password=\(opciones.abrir)", "--owner-password=\(propietario)", "--bits=256",
                "--print=\(opciones.impedirImprimir ? "none" : "full")",
                "--modify=\(opciones.impedirModificar ? "none" : "all")",
                "--extract=\(opciones.impedirCopiar ? "n" : "y")",
                "--", temporal.path,
            ]
            let (codigo, _) = try await motor.ejecutar(argumentos: argumentos)
            guard codigo == 0 || codigo == 3 else { throw ErrorContrasena.fallo(destino.lastPathComponent) }
            try verificarProtegido(temporal, opciones: opciones, paginas: paginas, nombre: destino.lastPathComponent)
        }
    }

    /// Vuelve a abrir el resultado con PDFKit: tiene que pedir la contraseña,
    /// abrirse con ella y tener justo los límites pedidos.
    private static func verificarProtegido(_ url: URL, opciones: OpcionesProteccion, paginas: Int, nombre: String) throws {
        guard let documento = PDFDocument(url: url), documento.isEncrypted, documento.isLocked,
              documento.pageCount == paginas,
              documento.unlock(withPassword: opciones.abrir)
        else { throw ErrorContrasena.fallo(nombre) }
        if opciones.limita {
            guard documento.permissionsStatus == .user,
                  documento.allowsPrinting == !opciones.impedirImprimir,
                  documento.allowsCopying == !opciones.impedirCopiar,
                  documento.allowsDocumentChanges == !opciones.impedirModificar,
                  let otra = PDFDocument(url: url), otra.unlock(withPassword: opciones.quitarLimites),
                  otra.permissionsStatus == .owner
            else { throw ErrorContrasena.fallo(nombre) }
        } else {
            guard documento.permissionsStatus == .owner else { throw ErrorContrasena.fallo(nombre) }
        }
    }

    // MARK: Quitar

    /// Quita la contraseña y los límites. Si el PDF se abre sin contraseña y
    /// solo tiene límites, `contrasena` puede ir vacía. Aquí se admite
    /// cualquier carácter: el PDF puede venir de otro programa.
    static func quitar(
        _ origen: URL, contrasena: String, en destino: URL,
        motor: MotorQpdf? = MotorQpdf.localizar()
    ) async throws {
        guard let motor else { throw ErrorContrasena.sinQpdf }
        try OperacionesPDF.comprobarDestino(destino, origenes: [origen])
        let (estado, paginas) = try estado(origen)
        switch estado {
        case .sinProteger: throw ErrorContrasena.noProtegido(origen.lastPathComponent)
        case .conContrasena where contrasena.isEmpty: throw ErrorContrasena.vacia
        default: break
        }
        // qpdf lee la contraseña de la primera línea.
        if contrasena.contains(where: \.isNewline) { throw ErrorContrasena.incorrecta }

        try await escribir(en: destino) { temporal in
            let argumentos = ["--password=\(contrasena)", "--decrypt", origen.path, temporal.path]
            let (codigo, salida) = try await motor.ejecutar(argumentos: argumentos)
            if codigo == 2, salida.contains("invalid password") { throw ErrorContrasena.incorrecta }
            guard codigo == 0 || codigo == 3,
                  let documento = PDFDocument(url: temporal), !documento.isEncrypted, documento.pageCount == paginas
            else { throw ErrorContrasena.fallo(destino.lastPathComponent) }
        }
    }

    // MARK: Escritura

    /// Escribe en un temporal oculto junto al destino; si `trabajo` termina
    /// sin error, lo coloca en su sitio. Si falla, no queda nada.
    private static func escribir(en destino: URL, _ trabajo: (URL) async throws -> Void) async throws {
        let temporal = destino.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: temporal) }
        try await trabajo(temporal)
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
}
