import Foundation
@preconcurrency import Translation

/// Quien traduce. En las pruebas es uno de mentira.
protocol Traductor: Sendable {
    /// Da cada traducción según la termina, con el número del texto.
    func traducir(_ textos: [[TrozoTexto]]) -> AsyncThrowingStream<(Int, [TrozoTexto]), any Error>
}

enum ModoTraduccion: String, CaseIterable, Identifiable, Sendable {
    case rapido, fiel

    var id: String { rawValue }
    var nombre: String { self == .rapido ? "Rápido" : "Fiel" }
    var estrategia: TranslationSession.Strategy { self == .rapido ? .lowLatency : .highFidelity }
}

/// Los idiomas del traductor de Apple.
enum Idiomas {
    /// Sin las variantes que solo cambian el país («en-AU»), salvo las que se escriben distinto.
    static func disponibles() async -> [Locale.Language] {
        let todos = await LanguageAvailability().supportedLanguages
        let utiles = todos.filter { l in
            let id = l.minimalIdentifier
            return !id.contains("-") || ["pt-PT", "zh-TW", "ar-AE"].contains(id) && !(id == "ar-AE" && todos.contains { $0.minimalIdentifier == "ar" })
        }
        return utiles.sorted { nombre($0).localizedStandardCompare(nombre($1)) == .orderedAscending }
    }

    static func nombre(_ l: Locale.Language) -> String {
        let es = Locale(identifier: "es_ES")
        return (l.minimalIdentifier == "ar-AE" ? "árabe" : es.localizedString(forIdentifier: l.minimalIdentifier)) ?? l.minimalIdentifier
    }

    static func estado(de origen: Locale.Language, a destino: Locale.Language, modo: ModoTraduccion) async -> LanguageAvailability.Status {
        await LanguageAvailability(preferredStrategy: modo.estrategia).status(from: origen, to: destino)
    }

    /// El código para el nombre de la copia: «informe-es.pdf».
    static func codigo(_ l: Locale.Language) -> String { l.minimalIdentifier.lowercased() }
}

/// El traductor de Apple, con los idiomas ya descargados. Trabaja en el Mac.
struct TraductorApple: Traductor {
    let origen: Locale.Language
    let destino: Locale.Language
    let modo: ModoTraduccion

    func traducir(_ textos: [[TrozoTexto]]) -> AsyncThrowingStream<(Int, [TrozoTexto]), any Error> {
        AsyncThrowingStream { salida in
            let tarea = Task {
                let sesion = TranslationSession(installedSource: origen, target: destino, preferredStrategy: modo.estrategia)
                do {
                    // En lote se pierde la negrita: a los textos de un solo estilo se les
                    // vuelve a poner, y los que mezclan varios van de uno en uno.
                    let lisos = textos.enumerated().filter { $1.count == 1 }
                    let pedidos = lisos.map { TranslationSession.Request(sourceText: $1[0].texto, clientIdentifier: "\($0)") }
                    if !pedidos.isEmpty {
                        for try await r in sesion.translate(batch: pedidos) {
                            try Task.checkCancellation()
                            guard let i = r.clientIdentifier.flatMap(Int.init) else { continue }
                            var t = textos[i][0]
                            t.texto = r.targetText
                            salida.yield((i, [t]))
                        }
                    }
                    for (i, t) in textos.enumerated() where t.count > 1 {
                        try Task.checkCancellation()
                        let r = try await sesion.translate(Self.conEstilo(t))
                        salida.yield((i, r.attributedTargetText.map(Self.trozos) ?? [TrozoTexto(texto: r.targetText)]))
                    }
                    salida.finish()
                } catch {
                    if Task.isCancelled { salida.finish(throwing: CancellationError()) }
                    else if TranslationError.notInstalled ~= error { salida.finish(throwing: ErrorTraduccion.faltaDescargar) }
                    else { salida.finish(throwing: ErrorTraduccion.fallo(error.localizedDescription)) }
                }
            }
            salida.onTermination = { _ in tarea.cancel() }
        }
    }

    static func conEstilo(_ trozos: [TrozoTexto]) -> AttributedString {
        trozos.reduce(into: AttributedString()) { salida, t in
            var a = AttributedString(t.texto)
            var estilo: InlinePresentationIntent = []
            if t.negrita { estilo.insert(.stronglyEmphasized) }
            if t.cursiva { estilo.insert(.emphasized) }
            if !estilo.isEmpty { a.inlinePresentationIntent = estilo }
            salida += a
        }
    }

    static func trozos(_ a: AttributedString) -> [TrozoTexto] {
        a.runs.map { r in
            let estilo = r.inlinePresentationIntent ?? []
            return TrozoTexto(texto: String(a[r.range].characters), negrita: estilo.contains(.stronglyEmphasized), cursiva: estilo.contains(.emphasized))
        }
    }
}

extension Traduccion {
    /// Traduce los bloques que lo necesitan. Los textos repetidos (cabeceras de
    /// página, sobre todo) se traducen una vez. `alTraducir` recibe cada
    /// resultado según llega, con los números de los bloques a los que toca.
    @MainActor
    static func traducir(_ bloques: [BloqueTexto], con traductor: any Traductor,
                         alTraducir: (_ ids: [Int], _ texto: [TrozoTexto]) -> Void) async throws {
        var orden: [[TrozoTexto]] = [], quienes: [[TrozoTexto]: [Int]] = [:]
        for b in bloques where b.traducible {
            if quienes[b.original] == nil { orden.append(b.original) }
            quienes[b.original, default: []].append(b.id)
        }
        for try await (i, texto) in traductor.traducir(orden) where orden.indices.contains(i) {
            try Task.checkCancellation()
            guard !BloqueTexto.plano(texto).allSatisfy(\.isWhitespace) else { continue }
            alTraducir(quienes[orden[i]] ?? [], texto)
        }
        try Task.checkCancellation()
    }
}
