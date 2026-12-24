import SwiftUI

/// Lo que se elige en el selector: un perfil fijo o el personalizado.
/// Mismos valores guardados que `PerfilCompresion`, para no perder la preferencia.
enum OpcionPerfil: String, CaseIterable, Identifiable {
    case pantalla, impresion, sinPerdida, personalizado
    var id: Self { self }

    var fijo: PerfilCompresion? { PerfilCompresion(rawValue: rawValue) }
    var nombre: String { fijo?.nombre ?? "Personalizado" }
}

struct VistaComprimir: View {
    private enum Estado: Equatable {
        case pendiente
        case comprimiendo
        case hecho(ResultadoCompresion)
        case fallo(String)
    }

    private struct Entrada: Identifiable {
        let id = UUID()
        let url: URL
        let tamano: Int64
        var estado = Estado.pendiente
        /// Lo que se ha perdido en la copia, si se ha perdido algo.
        var avisos: [String] = []
    }

    @State private var entradas: [Entrada] = []
    @State private var seleccion: Set<Entrada.ID> = []
    @AppStorage("perfilCompresion") private var perfil = OpcionPerfil.pantalla
    @AppStorage("ajustesPersonalizados") private var personalizados = AjustesPersonalizados()
    @AppStorage("mostrarAnalisis") private var mostrarAnalisis = true
    @State private var tarea: Task<Void, Never>?
    @State private var aviso: String?

    private var trabajando: Bool { tarea != nil }

    var body: some View {
        VStack(spacing: 0) {
            if entradas.isEmpty {
                ZonaSoltar(texto: "Elige los PDF que quieres comprimir") { anadir(Dialogos.elegirPDF(varios: true)) }
            } else {
                lista
            }
            Divider()
            selectorPerfil
            barraInferior
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            anadir(soloPDF(urls))
            return true
        }
        .navigationTitle("Comprimir PDF")
        .inspector(isPresented: $mostrarAnalisis) {
            PanelAnalisis(url: entradaAnalizada?.url, personalizados: personalizados)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .accionPrincipal("Comprimir", desactivada: entradas.isEmpty || trabajando, accion: comprimir)
        .toolbar {
            ToolbarItem {
                Button("Análisis", systemImage: "sidebar.right") { mostrarAnalisis.toggle() }
                    .help("Mostrar u ocultar el análisis del archivo seleccionado")
            }
            ToolbarItemGroup {
                Button("Añadir", systemImage: "plus") { anadir(Dialogos.elegirPDF(varios: true)) }
                    .disabled(trabajando)
                Button("Quitar", systemImage: "minus", action: quitarSeleccion)
                    .disabled(seleccion.isEmpty || trabajando)
            }
        }
        .onDisappear { tarea?.cancel() }
    }

    private var lista: some View {
        List(selection: $seleccion) {
            ForEach(entradas) { entrada in
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entrada.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        if !entrada.avisos.isEmpty {
                            Text(entrada.avisos.comoFrase)
                                .font(.callout).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    estado(de: entrada)
                }
                .padding(.vertical, 2)
            }
            .onDelete { if !trabajando { entradas.remove(atOffsets: $0) } }
        }
        .onDeleteCommand(perform: quitarSeleccion)
    }

    @ViewBuilder
    private func estado(de entrada: Entrada) -> some View {
        switch entrada.estado {
        case .pendiente:
            Text(tamano(entrada.tamano)).foregroundStyle(.secondary).monospacedDigit()
        case .comprimiendo:
            ProgressView().controlSize(.small)
        case let .hecho(resultado) where resultado.guardado:
            HStack(spacing: 6) {
                Text("\(tamano(resultado.original)) → \(tamano(resultado.comprimido))").monospacedDigit()
                Text("−\(porcentaje(resultado.reduccion))")
                    .font(.callout.bold()).foregroundStyle(.green).monospacedDigit()
                if let destino = resultado.destino {
                    Button("Mostrar", systemImage: "magnifyingglass") { Dialogos.mostrarEnFinder([destino]) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
        case .hecho:
            Text("No se reduce con este perfil: no se ha creado copia")
                .foregroundStyle(.secondary)
                .help("Comprimido no bajaba ni un 1 % (o incluso crecía), así que no se guarda.")
        case let .fallo(mensaje):
            Label("Error", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help(mensaje)
        }
    }

    /// El archivo del panel de análisis: el seleccionado o, si no hay uno solo, el primero.
    private var entradaAnalizada: Entrada? {
        if seleccion.count == 1, let elegida = entradas.first(where: { seleccion.contains($0.id) }) { return elegida }
        return entradas.first
    }

    private var selectorPerfil: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Calidad", selection: $perfil) {
                ForEach(OpcionPerfil.allCases) { Text($0.nombre).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(trabajando)
            if let fijo = perfil.fijo {
                Text(fijo.descripcion).font(.callout).foregroundStyle(.secondary)
            } else {
                controlesPersonalizados.disabled(trabajando)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private var controlesPersonalizados: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                Toggle("Reducir resolución a", isOn: $personalizados.reducirResolucion)
                Picker("Resolución", selection: $personalizados.resolucion) {
                    ForEach(AjustesPersonalizados.resoluciones, id: \.self) { Text("\($0) ppp").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!personalizados.reducirResolucion)
            }
            // Con el panel de análisis abierto en una ventana estrecha no caben en una línea.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { calidadYColor }
                VStack(alignment: .leading, spacing: 8) { calidadYColor }
            }
            Text("Se aplica siempre, aunque la imagen ya esté cerca de esa resolución o sea JPEG.")
                .font(.callout).foregroundStyle(.secondary)
            if personalizados.color != .sinCambiar {
                Text("Cambiar el color tarda más con muchas fotos: Ghostscript convierte cada píxel antes de reducir la imagen (unos 12 s con 35 MB de fotos del móvil).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var calidadYColor: some View {
        Picker("Calidad de imagen", selection: $personalizados.calidad) {
            ForEach(AjustesPersonalizados.Calidad.allCases) { Text($0.nombre).tag($0) }
        }
        .fixedSize()
        Picker("Color", selection: $personalizados.color) {
            ForEach(AjustesPersonalizados.Color.allCases) { Text($0.nombre).tag($0) }
        }
        .fixedSize()
    }

    private var barraInferior: some View {
        BarraEstado {
            if let aviso {
                Text(aviso).foregroundStyle(.secondary)
            } else if let mensaje = primerError {
                Label(mensaje, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).lineLimit(2).textSelection(.enabled)
            }
        } acciones: {
            if trabajando {
                Button("Cancelar") { tarea?.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var primerError: String? {
        for entrada in entradas { if case let .fallo(mensaje) = entrada.estado { return mensaje } }
        return nil
    }

    // MARK: Acciones

    private func anadir(_ urls: [URL]) {
        var errores: [String] = []
        for url in urls where !entradas.contains(where: { $0.url == url }) {
            do {
                _ = try OperacionesPDF.numeroDePaginas(url)
                entradas.append(Entrada(url: url, tamano: (try? Compresor.tamano(url)) ?? 0))
            } catch {
                errores.append(error.localizedDescription)
            }
        }
        aviso = errores.isEmpty ? nil : errores.joined(separator: "\n")
    }

    private func quitarSeleccion() {
        guard !trabajando else { return }
        entradas.removeAll { seleccion.contains($0.id) }
        seleccion = []
    }

    private func comprimir() {
        guard let carpeta = Dialogos.elegirCarpeta(en: entradas.first?.url.deletingLastPathComponent()) else { return }
        let ajustes: any AjustesGhostscript = perfil.fijo ?? personalizados
        aviso = nil
        for i in entradas.indices {
            entradas[i].estado = .pendiente
            entradas[i].avisos = []
        }
        tarea = Task {
            defer { tarea = nil }
            for i in entradas.indices {
                if Task.isCancelled { break }
                let origen = entradas[i].url
                let destino = OperacionesPDF.nombreLibre(en: carpeta, base: "\(origen.nombreSinExtension)-comprimido")
                entradas[i].estado = .comprimiendo
                do {
                    let resultado = try await Compresor.comprimir(origen, ajustes: ajustes, en: destino)
                    if let copia = resultado.destino {
                        entradas[i].avisos = await Perdidas.avisos(original: origen, copia: copia)
                    }
                    entradas[i].estado = .hecho(resultado)
                } catch is CancellationError {
                    entradas[i].estado = .pendiente
                    aviso = "Cancelado."
                    break
                } catch {
                    entradas[i].estado = .fallo(error.localizedDescription)
                }
            }
            if !Task.isCancelled { aviso = resumen() }
        }
    }

    private func resumen() -> String {
        let resultados = entradas.compactMap { entrada -> ResultadoCompresion? in
            if case let .hecho(r) = entrada.estado, r.guardado { return r }
            return nil
        }
        guard !resultados.isEmpty else { return "No se ha creado ningún archivo." }
        let antes = resultados.reduce(0) { $0 + $1.original }
        let despues = resultados.reduce(0) { $0 + $1.comprimido }
        let total = 1 - Double(despues) / Double(antes)
        let revisar = entradas.count { !$0.avisos.isEmpty }
        return "Ahorrado \(tamano(antes - despues)) en total (−\(porcentaje(total)))."
            + (revisar == 0 ? "" : " \(revisar) para revisar.")
    }

    private func tamano(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func porcentaje(_ valor: Double) -> String {
        valor.formatted(.percent.precision(.fractionLength(0)))
    }
}
