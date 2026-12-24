import SwiftUI
import UniformTypeIdentifiers

/// Varios PDF o carpetas enteras, con una o más tareas para todos.
struct VistaLotes: View {
    private enum Estado: Equatable {
        case pendiente
        case trabajando(TareaLote?)
        case terminado(Lotes.Final)
    }

    private struct Entrada: Identifiable {
        let archivo: ArchivoLote
        let tamano: Int64
        var estado = Estado.pendiente
        var id: URL { archivo.url }
    }

    /// Lo que se ha elegido o soltado: archivos y carpetas.
    @State private var fuentes: [URL] = []
    @State private var quitados: Set<URL> = []
    @State private var entradas: [Entrada] = []
    @State private var seleccion: Set<URL> = []
    @State private var buscando = false
    @State private var subcarpetas = true
    @State private var ocr = false
    @State private var comprimir = true
    @State private var limpiar = false
    @State private var pdfA = false
    @State private var perfil = PerfilCompresion.pantalla
    @State private var quitarMarcadores = false
    @State private var tarea: Task<Void, Never>?
    @State private var destino: URL?
    @State private var aviso: String?
    @State private var cancelado = false

    private let faltas = Dictionary(uniqueKeysWithValues: TareaLote.allCases.map { ($0, $0.falta) })

    private var trabajando: Bool { tarea != nil }

    private var opciones: OpcionesLote {
        let marcadas: [(TareaLote, Bool)] = [(.ocr, ocr), (.comprimir, comprimir), (.limpiar, limpiar), (.pdfA, pdfA)]
        return OpcionesLote(tareas: Set(marcadas.filter { $0.1 && faltas[$0.0] == .some(nil) }.map(\.0)),
                            perfil: perfil, quitarMarcadores: quitarMarcadores)
    }

    var body: some View {
        VStack(spacing: 0) {
            if fuentes.isEmpty {
                ZonaSoltar(texto: "Elige varios PDF o carpetas enteras", elegir: elegir)
            } else {
                HStack(spacing: 0) {
                    ajustes.frame(width: 320).disabled(trabajando)
                    Divider()
                    lista
                }
            }
            barra
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            anadir(urls)
            return true
        }
        .task(id: Busqueda(fuentes: fuentes, subcarpetas: subcarpetas)) { await buscar() }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Procesar varios PDF")
        .accionPrincipal("Procesar", desactivada: entradas.isEmpty || opciones.tareas.isEmpty || trabajando || buscando, accion: procesar)
        .toolbar {
            ToolbarItemGroup {
                Button("Añadir", systemImage: "plus", action: elegir).disabled(trabajando)
                Button("Quitar", systemImage: "minus", action: quitarSeleccion).disabled(seleccion.isEmpty || trabajando)
            }
        }
    }

    // MARK: Ajustes

    private var ajustes: some View {
        Form {
            Section {
                interruptor(.ocr, $ocr, "Solo en las páginas que no tienen texto.")
                interruptor(.comprimir, $comprimir, nil)
                if comprimir {
                    Picker("Calidad", selection: $perfil) {
                        ForEach(PerfilCompresion.allCases) { Text($0.nombre).tag($0) }
                    }
                }
                interruptor(.limpiar, $limpiar, "Autor, fechas, comentarios, adjuntos y JavaScript.")
                if limpiar { Toggle("Quitar también los marcadores", isOn: $quitarMarcadores) }
                interruptor(.pdfA, $pdfA, limpiar ? "Vuelve a apuntar la fecha y el programa, pero no el autor." : nil)
            } header: {
                Text("Tareas")
            } footer: {
                Text("Se hacen en este orden.").foregroundStyle(.secondary)
            }
            if fuentes.contains(where: Lotes.esCarpeta) {
                Section { Toggle("Incluir subcarpetas", isOn: $subcarpetas) }
            }
            Section {
                Text("Los originales no se tocan. De cada PDF se guarda una copia con «\(Lotes.sufijo)» donde elijas. Las de una carpeta van juntas en otra nueva, con las mismas subcarpetas.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func interruptor(_ tarea: TareaLote, _ valor: Binding<Bool>, _ nota: String?) -> some View {
        let falta = faltas[tarea] ?? nil
        Toggle(isOn: falta == nil ? valor : .constant(false)) {
            Text(tarea.nombre)
            if let falta {
                Text(falta).foregroundStyle(.orange)
            } else if let nota {
                Text(nota)
            }
        }
        .disabled(falta != nil)
    }

    // MARK: Lista

    private var lista: some View {
        ScrollViewReader { desplazar in
            List(selection: $seleccion) {
                ForEach(entradas) { entrada in fila(entrada) }
            }
            .onDeleteCommand(perform: quitarSeleccion)
            .overlay {
                if buscando {
                    ProgressView("Buscando PDF…")
                } else if entradas.isEmpty {
                    ContentUnavailableView("No hay ningún PDF", systemImage: "doc.questionmark",
                                           description: Text("Añade otros archivos o incluye las subcarpetas."))
                }
            }
            .onChange(of: enCurso) { _, url in
                if let url { withAnimation { desplazar.scrollTo(url) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var enCurso: URL? {
        entradas.first { if case .trabajando = $0.estado { true } else { false } }?.id
    }

    private func fila(_ entrada: Entrada) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            simbolo(entrada.estado).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(entrada.archivo.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .help(entrada.archivo.ruta)
                    Spacer(minLength: 0)
                    if case let .terminado(.hecho(r)) = entrada.estado {
                        Text(r.cambiado ? "\(tamano(r.original)) → \(tamano(r.final))" : tamano(r.original))
                            .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        Button("Mostrar en el Finder", systemImage: "magnifyingglass") { Dialogos.mostrarEnFinder([r.destino]) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    } else {
                        Text(tamano(entrada.tamano)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                }
                if let detalle = detalle(entrada) {
                    Text(detalle).font(.callout).foregroundStyle(.secondary)
                }
                if case let .terminado(.hecho(r)) = entrada.estado, !r.avisos.isEmpty {
                    Text(frase(r.avisos)).font(.callout).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func simbolo(_ estado: Estado) -> some View {
        switch estado {
        case .pendiente, .terminado(.sinHacer):
            Image(systemName: "doc.richtext").foregroundStyle(.secondary).accessibilityLabel("Pendiente")
        case .trabajando:
            ProgressView().controlSize(.small)
        case let .terminado(.hecho(r)) where !r.avisos.isEmpty:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Guardado, revisar")
        case .terminado(.hecho):
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Guardado")
        case .terminado(.fallo):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityLabel("Error")
        }
    }

    private func detalle(_ entrada: Entrada) -> String? {
        switch entrada.estado {
        case .pendiente, .terminado(.sinHacer): entrada.archivo.carpeta.isEmpty ? nil : entrada.archivo.carpeta
        case let .trabajando(tarea): tarea?.enCurso ?? "Abriendo…"
        case let .terminado(.fallo(motivo)): motivo
        case let .terminado(.hecho(r)):
            frase((r.cambiado ? [] : ["copiado sin cambios"]) + r.notas)
        }
    }

    private func frase(_ partes: [String]) -> String {
        let texto = partes.joined(separator: ", ")
        return texto.prefix(1).uppercased() + texto.dropFirst()
    }

    // MARK: Barra inferior

    private var barra: some View {
        BarraEstado {
            if trabajando {
                ProgressView(value: Double(terminados), total: Double(max(1, entradas.count))).frame(width: 140)
                Text("\(terminados) de \(entradas.count)").monospacedDigit()
            } else if let aviso {
                Label(aviso, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if cancelado, terminados == 0 {
                Text("Cancelado. No se ha guardado nada.").foregroundStyle(.secondary)
            } else if terminados > 0 {
                Label(resumen, systemImage: fallos + revisar > 0 || cancelado ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(fallos + revisar > 0 || cancelado ? .orange : .green)
                    .textSelection(.enabled)
            }
        } acciones: {
            if trabajando {
                Button("Cancelar") { tarea?.cancel() }.keyboardShortcut(.cancelAction)
            } else if terminados > 0 {
                Button("Guardar informe…", action: guardarInforme)
                if let destino, !hechos.isEmpty { Button("Mostrar en el Finder") { Dialogos.mostrarEnFinder([destino]) } }
            }
        }
    }

    private var finales: [Lotes.Final] {
        entradas.compactMap { if case let .terminado(f) = $0.estado { f } else { nil } }
    }
    private var hechos: [ResultadoLote] { finales.compactMap { if case let .hecho(r) = $0 { r } else { nil } } }
    private var fallos: Int { finales.count { if case .fallo = $0 { true } else { false } } }
    private var revisar: Int { hechos.count { !$0.avisos.isEmpty } }
    private var terminados: Int { hechos.count + fallos }

    private var resumen: String {
        var partes = [hechos.count == 1 ? "1 copia guardada" : "\(hechos.count) copias guardadas"]
        if revisar > 0 { partes.append(revisar == 1 ? "1 para revisar" : "\(revisar) para revisar") }
        if fallos > 0 { partes.append(fallos == 1 ? "1 con error" : "\(fallos) con errores") }
        let ahorro = hechos.reduce(0) { $0 + $1.original - $1.final }
        if ahorro > 0 { partes.append("\(tamano(ahorro)) menos") }
        return (cancelado ? "Cancelado: " : "") + partes.joined(separator: " · ")
    }

    // MARK: Acciones

    private struct Busqueda: Equatable {
        let fuentes: [URL]
        let subcarpetas: Bool
    }

    private func elegir() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { anadir(panel.urls) }
    }

    private func anadir(_ urls: [URL]) {
        let validas = urls.filter { Lotes.esCarpeta($0) || !soloPDF([$0]).isEmpty }
        aviso = validas.isEmpty && !urls.isEmpty ? "Solo se pueden añadir PDF y carpetas." : nil
        // Añadir a mano algo que se había quitado lo devuelve.
        quitados.subtract(validas)
        fuentes += validas.filter { !fuentes.contains($0) }
    }

    /// Recorrer una carpeta grande lleva un rato: fuera del hilo principal.
    private func buscar() async {
        guard !fuentes.isEmpty else { entradas = []; return }
        buscando = true
        let (fuentes, subcarpetas) = (fuentes, subcarpetas)
        let halladas = try? await enSegundoPlano {
            Lotes.buscar(fuentes, subcarpetas: subcarpetas).map { ($0, (try? Compresor.tamano($0.url)) ?? 0) }
        }
        // Si ha cambiado lo elegido, ya hay otra búsqueda en marcha.
        guard !Task.isCancelled else { return }
        let antes = Dictionary(uniqueKeysWithValues: entradas.map { ($0.id, $0.estado) })
        entradas = (halladas ?? []).filter { !quitados.contains($0.0.url) }
            .map { Entrada(archivo: $0.0, tamano: $0.1, estado: antes[$0.0.url] ?? .pendiente) }
        buscando = false
    }

    private func quitarSeleccion() {
        guard !trabajando else { return }
        quitados.formUnion(seleccion)
        fuentes.removeAll(where: seleccion.contains)
        entradas.removeAll { seleccion.contains($0.id) }
        seleccion = []
        if entradas.isEmpty { fuentes = []; quitados = [] }
    }

    private func procesar() {
        guard let raiz = Dialogos.elegirCarpeta(en: fuentes.first?.deletingLastPathComponent()) else { return }
        let opciones = opciones
        destino = raiz
        aviso = nil
        cancelado = false
        for i in entradas.indices { entradas[i].estado = .pendiente }
        tarea = Task {
            // Que el Mac no se duerma a mitad de una tanda larga.
            let actividad = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Procesar varios PDF")
            defer {
                ProcessInfo.processInfo.endActivity(actividad)
                tarea = nil
            }
            for i in entradas.indices {
                if Task.isCancelled { break }
                let archivo = entradas[i].archivo
                entradas[i].estado = .trabajando(nil)
                do {
                    let r = try await Lotes.procesar(archivo, en: raiz, opciones: opciones) { paso in
                        Task { @MainActor in
                            if case .trabajando = entradas[i].estado { entradas[i].estado = .trabajando(paso) }
                        }
                    }
                    entradas[i].estado = .terminado(.hecho(r))
                } catch is CancellationError {
                    entradas[i].estado = .pendiente
                } catch {
                    entradas[i].estado = .terminado(.fallo(error.localizedDescription))
                }
            }
            cancelado = Task.isCancelled
        }
    }

    private func guardarInforme() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "informe-pdf.csv"
        panel.directoryURL = destino
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let datos = Lotes.informe(entradas.map { entrada in
            if case let .terminado(f) = entrada.estado { (entrada.archivo, f) } else { (entrada.archivo, .sinHacer) }
        })
        do {
            try datos.write(to: url, options: .atomic)
            aviso = nil
        } catch {
            aviso = "No se pudo guardar «\(url.lastPathComponent)»."
        }
    }

    private func tamano(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
}
