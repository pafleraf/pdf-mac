import Foundation
import PDFKit

/// Lo que se puede hacer a muchos PDF de una vez, en el orden en que se hace.
/// El orden importa: el OCR necesita las imágenes con toda su calidad,
/// Ghostscript vuelve a escribir datos del documento al comprimir (por eso se
/// limpia después) y PDF/A va al final porque cualquier cambio posterior
/// podría dejar de cumplirlo.
enum TareaLote: String, CaseIterable, Identifiable, Sendable {
    case ocr, comprimir, limpiar, pdfA

    var id: Self { self }

    var nombre: String {
        switch self {
        case .ocr: "Reconocer texto (OCR)"
        case .comprimir: "Comprimir"
        case .limpiar: "Limpiar datos ocultos"
        case .pdfA: "Convertir a PDF/A"
        }
    }

    /// Mientras se hace.
    var enCurso: String {
        switch self {
        case .ocr: "Reconociendo texto…"
        case .comprimir: "Comprimiendo…"
        case .limpiar: "Limpiando…"
        case .pdfA: "Convirtiendo a PDF/A…"
        }
    }

    /// Lo que falta en el Mac para poder hacerla, o `nil`.
    var falta: String? {
        switch self {
        case .ocr: nil
        case .comprimir: MotorGhostscript.localizar() == nil ? ErrorCompresion.faltaGhostscript.localizedDescription : nil
        case .limpiar: MotorQpdf.localizar() == nil ? ErrorLimpieza.sinQpdf.localizedDescription : nil
        case .pdfA: MotorGhostscript.localizar() == nil ? ErrorPDFA.faltaGhostscript.localizedDescription : nil
        }
    }
}

struct OpcionesLote: Equatable, Sendable {
    var tareas: Set<TareaLote> = []
    var perfil = PerfilCompresion.pantalla
    var quitarMarcadores = false

    var enOrden: [TareaLote] { TareaLote.allCases.filter(tareas.contains) }

    var partesQueQuitar: Set<ParteOculta> {
        Set(ParteOculta.allCases).subtracting(quitarMarcadores ? [] : [.marcadores])
    }
}

/// Un PDF de la tanda.
struct ArchivoLote: Hashable, Sendable {
    let url: URL
    /// La carpeta elegida y las de dentro: «Facturas/2024», o vacío si se eligió suelto.
    var carpeta = ""

    /// «Facturas/2024/enero.pdf».
    var ruta: String { carpeta.isEmpty ? url.lastPathComponent : "\(carpeta)/\(url.lastPathComponent)" }

    /// Dónde va la copia dentro del destino: «Facturas-procesado/2024». Con otro
    /// nombre, guardar al lado de la carpeta original no mezcla copias y originales.
    var carpetaDestino: String {
        var partes = carpeta.components(separatedBy: "/")
        guard !carpeta.isEmpty else { return "" }
        partes[0] += Lotes.sufijo
        return partes.joined(separator: "/")
    }
}

struct ResultadoLote: Equatable, Sendable {
    let destino: URL
    let paginas: Int
    let original: Int64
    let final: Int64
    /// Qué ha pasado en cada tarea: «texto reconocido en 3 páginas», «no se reduce»…
    var notas: [String] = []
    /// Lo que conviene mirar aunque se haya guardado.
    var avisos: [String] = []
    /// `false` si ninguna tarea tenía nada que hacer y la copia es idéntica.
    var cambiado = true
}

enum ErrorLote: LocalizedError, Equatable {
    case sinTareas
    case enTarea(TareaLote, String)

    var errorDescription: String? {
        switch self {
        case .sinTareas: "Marca al menos una tarea."
        case let .enTarea(tarea, detalle): "\(tarea.nombre): \(detalle)"
        }
    }
}

enum Lotes {
    static let sufijo = "-procesado"

    // MARK: Buscar

    /// Los PDF sueltos y los que hay dentro de las carpetas, sin repetir. Se
    /// salta lo oculto y no entra en paquetes ni en enlaces a otras carpetas.
    /// Dentro de una carpeta también se salta las copias de otra tanda; para
    /// procesar una de ellas hay que elegirla a mano.
    static func buscar(_ fuentes: [URL], subcarpetas: Bool) -> [ArchivoLote] {
        var vistos: Set<URL> = []
        var archivos: [ArchivoLote] = []
        func anadir(_ url: URL, carpeta: String) {
            if vistos.insert(url.resolvingSymlinksInPath().standardizedFileURL).inserted {
                archivos.append(ArchivoLote(url: url, carpeta: carpeta))
            }
        }
        func recorrer(_ url: URL, como ruta: String) {
            let claves: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentTypeKey]
            let contenido = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: claves, options: .skipsHiddenFiles)) ?? []
            let ordenado = contenido.filter { !esCopia($0) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let carpetas = ordenado.filter(esCarpeta)
            for pdf in soloPDF(ordenado.filter { !carpetas.contains($0) }) { anadir(pdf, carpeta: ruta) }
            guard subcarpetas else { return }
            for dentro in carpetas { recorrer(dentro, como: "\(ruta)/\(dentro.lastPathComponent)") }
        }
        for fuente in fuentes {
            if esCarpeta(fuente) {
                recorrer(fuente, como: fuente.lastPathComponent)
            } else if !soloPDF([fuente]).isEmpty {
                anadir(fuente, carpeta: "")
            }
        }
        return archivos
    }

    /// «informe-procesado.pdf», «informe-procesado (2).pdf» o la carpeta «Facturas-procesado».
    static func esCopia(_ url: URL) -> Bool {
        let nombre = esCarpeta(url) ? url.lastPathComponent : url.nombreSinExtension
        return nombre.wholeMatch(of: try! Regex(".*\(sufijo)( \\([0-9]+\\))?")) != nil
    }

    static func esCarpeta(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    // MARK: Procesar

    /// Hace las tareas una detrás de otra sobre copias temporales y solo coloca
    /// la última. Si una falla o se cancela, no queda nada de ese archivo.
    static func procesar(
        _ archivo: ArchivoLote, en raiz: URL, opciones: OpcionesLote,
        paso: @Sendable (TareaLote) -> Void = { _ in }
    ) async throws -> ResultadoLote {
        guard !opciones.tareas.isEmpty else { throw ErrorLote.sinTareas }
        let origen = archivo.url
        let antes = try Ficha(origen)
        let temporal = try Compresor.carpetaTemporal(junto: raiz)
        defer { try? FileManager.default.removeItem(at: temporal) }

        var actual = origen
        var texto = antes.texto
        var notas: [String] = [], avisos: [String] = []
        for tarea in opciones.enOrden {
            try Task.checkCancellation()
            paso(tarea)
            // Cada paso en su carpeta y con el nombre de siempre, que es el que sale en los errores.
            let carpeta = temporal.appendingPathComponent(tarea.rawValue)
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
            let salida = carpeta.appendingPathComponent(origen.lastPathComponent)
            do {
                switch tarea {
                case .ocr:
                    do {
                        let r = try await Reconocedor.reconocer(actual, en: salida)
                        if r.lineas == 0 {
                            notas.append("OCR: no se ha encontrado texto")
                        } else {
                            notas.append("texto reconocido en \(paginas(r.reconocidas))")
                            // Desde aquí, lo reconocido tampoco se puede perder.
                            texto = TextoPDF.extraer(salida)
                        }
                    } catch ErrorOCR.yaTieneTexto {
                        notas.append("ya tenía texto")
                    }
                case .comprimir:
                    let r = try await Compresor.comprimir(actual, perfil: opciones.perfil, en: salida)
                    notas.append(r.guardado ? "comprimido" : "no se reduce")
                case .limpiar:
                    do {
                        _ = try await Limpieza.limpiar(actual, en: salida, quitar: opciones.partesQueQuitar)
                        notas.append("sin datos ocultos")
                    } catch ErrorLimpieza.nadaQueQuitar {
                        notas.append("no tenía datos ocultos")
                    }
                case .pdfA:
                    let r = try await ConversorPDFA.convertir(actual, en: salida)
                    notas.append(r.validado ? "cumple PDF/A-2b" : "convertido a PDF/A-2b")
                    if !r.validado { avisos.append("PDF/A sin validar: falta veraPDF") }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Un programa cortado al cancelar puede salir como otro error.
                try Task.checkCancellation()
                throw ErrorLote.enTarea(tarea, error.localizedDescription)
            }
            if FileManager.default.fileExists(atPath: salida.path) { actual = salida }
        }

        let cambiado = actual != origen
        if cambiado {
            let despues = try Ficha(actual)
            guard despues.paginas == antes.paginas else {
                throw ErrorPDF.verificacionFallida(esperadas: antes.paginas, obtenidas: despues.paginas)
            }
            avisos += perdidas(antes, despues, texto: texto, opciones: opciones)
        }

        try Task.checkCancellation()
        let carpeta = archivo.carpeta.isEmpty ? raiz : raiz.appendingPathComponent(archivo.carpetaDestino)
        let destino: URL
        do {
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
            destino = OperacionesPDF.nombreLibre(en: carpeta, base: origen.nombreSinExtension + sufijo)
            if cambiado {
                try FileManager.default.moveItem(at: actual, to: destino)
            } else {
                try FileManager.default.copyItem(at: origen, to: destino)
            }
        } catch {
            throw ErrorPDF.noSeEscribe(origen.nombreSinExtension + sufijo + ".pdf")
        }
        return ResultadoLote(destino: destino, paginas: antes.paginas, original: try Compresor.tamano(origen),
                             final: try Compresor.tamano(destino), notas: notas, avisos: avisos, cambiado: cambiado)
    }

    /// Lo que se compara del original y de la copia.
    struct Ficha: Equatable {
        var paginas: Int
        var texto: String
        var campos = 0
        var enlaces = 0
        /// Notas, resaltados y demás. Sin contar las ventanitas de las notas.
        var notas = 0
        var marcadores: Bool
        var limitado: Bool
        var firmado: Bool

        init(_ url: URL) throws {
            let documento = try OperacionesPDF.abrir(url)
            paginas = documento.pageCount
            texto = documento.string ?? ""
            for i in 0..<documento.pageCount {
                for anotacion in documento.page(at: i)?.annotations ?? [] {
                    switch anotacion.type {
                    case "Widget": campos += 1
                    case "Link": enlaces += 1
                    case "Popup": break
                    default: notas += 1
                    }
                }
            }
            marcadores = (documento.outlineRoot?.numberOfChildren ?? 0) > 0
            limitado = documento.isEncrypted
            // El hueco firmado va siempre a la vista en el archivo, sin comprimir.
            firmado = (try? Data(contentsOf: url, options: .mappedIfSafe))?.range(of: Data("/ByteRange".utf8)) != nil
        }
    }

    private static func perdidas(_ antes: Ficha, _ despues: Ficha, texto: String, opciones: OpcionesLote) -> [String] {
        var avisos: [String] = []
        let faltan = TextoPDF.perdidos(original: texto, resultado: despues.texto)
        if faltan > 0 { avisos.append((faltan == 1 ? "falta 1" : "faltan \(faltan)") + " de \(TextoPDF.normalizado(texto).count) caracteres de texto") }
        if despues.campos < antes.campos { avisos.append("el formulario ya no se puede rellenar en la copia") }
        if despues.enlaces < antes.enlaces { avisos.append("se han perdido enlaces (\(despues.enlaces) de \(antes.enlaces))") }
        if despues.notas < antes.notas, !opciones.tareas.contains(.limpiar) { avisos.append("se han perdido notas o resaltados") }
        if antes.marcadores, !despues.marcadores, !(opciones.tareas.contains(.limpiar) && opciones.quitarMarcadores) {
            avisos.append("se han perdido los marcadores")
        }
        if antes.firmado { avisos.append("la firma digital deja de valer en la copia") }
        if antes.limitado, !despues.limitado { avisos.append("la copia ya no lleva la contraseña de permisos") }
        return avisos
    }

    // MARK: Informe

    /// Cómo ha quedado cada archivo, para el informe.
    enum Final: Equatable, Sendable {
        case hecho(ResultadoLote)
        case fallo(String)
        case sinHacer
    }

    static func informe(_ archivos: [(ArchivoLote, Final)]) -> Data {
        func kB(_ bytes: Int64) -> ValorCelda {
            .numero(Decimal(bytes) / 1000, FormatoNumero(decimales: 1))
        }
        let cabecera = ["Archivo", "Carpeta", "Resultado", "Detalle", "Avisos", "Páginas", "Original (kB)", "Copia (kB)", "Guardado en"]
        return GuardarTablas.csv([cabecera.map(ValorCelda.texto)] + archivos.map { archivo, final in
            let inicio: [ValorCelda] = [.texto(archivo.url.lastPathComponent), .texto(archivo.carpeta)]
            let resto: [ValorCelda] = switch final {
            case let .hecho(r):
                [.texto(!r.avisos.isEmpty ? "Guardado, revisar" : r.cambiado ? "Guardado" : "Sin cambios"),
                 .texto(r.notas.joined(separator: ", ")), .texto(r.avisos.joined(separator: ", ")),
                 .numero(Decimal(r.paginas), FormatoNumero()), kB(r.original), kB(r.final), .texto(r.destino.path)]
            case let .fallo(motivo): [.texto("Error"), .texto(motivo)] + Array(repeating: .vacio, count: 5)
            case .sinHacer: [.texto("Sin hacer")] + Array(repeating: .vacio, count: 6)
            }
            return inicio + resto
        })
    }
}
