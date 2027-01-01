import SwiftUI

/// Mejorar escaneos: a la izquierda qué se arregla y a la derecha la página
/// antes y después.
struct VistaEscaneos: View {
    private struct Clave: Equatable, Sendable {
        let url: URL
        let pagina: Int
        let receta: RecetaEscaneo
    }

    @State private var origen: URL?
    @State private var documento: MejoraEscaneos.Documento?
    @State private var sesion = SesionEdicion(ArreglosEscaneo())
    /// Con los ajustes de partida también hay algo que guardar; una vez guardados, no.
    @State private var guardados: ArreglosEscaneo?
    /// Desde 0.
    @State private var pagina = 0
    @State private var estado = EstadoTarea.listo
    @State private var avance: String?
    @State private var tarea: Task<Void, Never>?
    @State private var guardando = false
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control

    private var arreglos: ArreglosEscaneo { sesion.actual }
    private var paginas: [PaginaEscaneo] { documento?.paginas ?? [] }
    private var trabajando: Bool { estado == .trabajando }
    private var sePuedeGuardar: Bool {
        let quitadas = arreglos.quitadas(paginas).count
        return !trabajando && guardados != arreglos && quitadas < paginas.count && quitadas + arreglos.cambiadas(paginas).count > 0
    }

    var body: some View {
        VStack(spacing: 0) {
            if let origen, documento != nil {
                HSplitView {
                    panel(origen).frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
                    previas(origen).frame(minWidth: 400, maxWidth: .infinity)
                }
                .disabled(trabajando && !guardando)
            } else {
                ZonaSoltar(texto: "Elige el PDF escaneado") { abrir(Dialogos.elegirPDF(varios: false).first) }
                    .disabled(trabajando)
            }
            BarraEstado {
                if trabajando {
                    ProgressView().controlSize(.small)
                    Text(avance ?? "Trabajando…")
                } else {
                    AvisoTarea(estado: estado)
                }
            } acciones: {
                if trabajando { Button("Cancelar") { tarea?.cancel() } }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .preguntaSinGuardar($pendiente, nota: documento?.firmado == true ? "En la copia, la firma digital de este PDF dejará de ser válida." : "",
                            guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Mejorar escaneos")
        .accionPrincipal("Guardar copia", atajo: KeyboardShortcut("s"), desactivada: !sePuedeGuardar) { tarea = Task { await control.guardar(guardarCopia) } }
        .toolbar {
            ToolbarItemGroup {
                BotonesHistorial(sesion: sesion, activos: documento != nil && !trabajando) { volver { $0.deshacer() } } rehacer: { volver { $0.rehacer() } }
            }
        }
    }

    // MARK: Panel

    private func panel(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(PDF_Mac.paginas(paginas.count))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(trabajando)
                    }
                }
                if documento?.firmado == true {
                    Label("Este PDF lleva una firma digital. En la copia dejará de ser válida.", systemImage: "signature").foregroundStyle(.orange)
                }
                if !paginas.contains(where: { $0.tipo == .escaneo }) {
                    Label("Este PDF no tiene páginas escaneadas que mejorar.", systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
            Section("En todo el documento") {
                interruptor("Enderezar", \.enderezar, paginas.count { $0.angulo != 0 && !$0.conNotas }, "torcida", "torcidas")
                interruptor("Quitar el borde negro", \.borde, paginas.count(where: \.conBorde), "con borde", "con borde")
                interruptor("Blanquear el papel", \.fondo, paginas.count { $0.conFondo && !$0.conFoto }, "con fondo", "con fondo")
            }
            if paginas.indices.contains(pagina) { estaPagina(paginas[pagina], origen) }
            let vacias = paginas.indices.filter { paginas[$0].vacia }
            if !vacias.isEmpty {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))], spacing: 10) { ForEach(vacias, id: \.self) { vacia($0, origen) } }
                } header: {
                    Text("Parecen vacías")
                } footer: {
                    Text("Marca las que quieras quitar. Míralas antes: podrían llevar algo muy flojo.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func interruptor(_ nombre: String, _ campo: WritableKeyPath<ArreglosEscaneo, Bool>, _ n: Int, _ una: String, _ varias: String) -> some View {
        Toggle(isOn: Binding { arreglos[keyPath: campo] } set: { v in cambiar { $0[keyPath: campo] = v } }) {
            Text(nombre)
            Text(n == 0 ? "Ninguna página lo necesita" : n == 1 ? "1 página \(una)" : "\(n) páginas \(varias)")
        }
        .disabled(n == 0 && arreglos[keyPath: campo] && !paginas.contains { $0.tipo == .escaneo })
    }

    @ViewBuilder
    private func estaPagina(_ p: PaginaEscaneo, _ origen: URL) -> some View {
        let i = pagina, propio = arreglos[i]
        Section("Página \(i + 1)") {
            if p.tipo == .propia {
                Text("No es un escaneo de página entera: se queda como está.").foregroundStyle(.secondary)
            } else {
                if arreglos.enderezar, !propio.comoEstaba {
                    if p.conNotas {
                        Text("Lleva enlaces, notas o campos que no se moverían con la imagen: no se endereza.").foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Inclinación") {
                            HStack {
                                Slider(value: angulo(i, p), in: -PapelEscaneo.maximoAngulo...PapelEscaneo.maximoAngulo)
                                    .labelsHidden()
                                Text("\((propio.angulo ?? p.angulo).formatted(.number.precision(.fractionLength(1))))°")
                                    .monospacedDigit()
                                    .frame(width: 44, alignment: .trailing)
                                Button("Ángulo detectado", systemImage: "arrow.counterclockwise") { cambiar { $0[i].angulo = nil } }
                                    .labelStyle(.iconOnly)
                                    .disabled(propio.angulo == nil)
                                    .help("Volver al ángulo detectado")
                            }
                        }
                    }
                }
                if arreglos.fondo, p.conFondo, p.conFoto, !propio.comoEstaba {
                    Toggle(isOn: Binding { propio.conFoto } set: { v in cambiar { $0[i].conFoto = v } }) {
                        Text("Blanquear también esta")
                        Text("Parece llevar una foto, que podría quedar demasiado clara.")
                    }
                }
                Toggle("Dejar como estaba", isOn: Binding { propio.comoEstaba } set: { v in cambiar { $0[i].comoEstaba = v } })
            }
            Toggle("Quitar esta página", isOn: quitar(i))
        }
    }

    private func vacia(_ i: Int, _ origen: URL) -> some View {
        VStack(spacing: 4) {
            Button { pagina = i } label: {
                Miniatura(url: origen, pagina: i)
                    .overlay { Rectangle().stroke(pagina == i ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: pagina == i ? 2 : 1) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ver la página \(i + 1)")
            Toggle("Quitar \(i + 1)", isOn: quitar(i)).toggleStyle(.checkbox)
        }
    }

    private func quitar(_ i: Int) -> Binding<Bool> {
        Binding { arreglos[i].quitar } set: { v in cambiar { $0[i].quitar = v } }
    }

    private func angulo(_ i: Int, _ p: PaginaEscaneo) -> Binding<Double> {
        Binding { arreglos[i].angulo ?? p.angulo } set: { v in
            let redondo = (v * 10).rounded() / 10
            cambiar("angulo \(i)") { $0[i].angulo = redondo }
        }
    }

    // MARK: Antes y después

    private func previas(_ origen: URL) -> some View {
        let i = pagina, receta = paginas.indices.contains(i) ? arreglos.receta(i, paginas[i]) : RecetaEscaneo()
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                previa("Antes", origen, i, RecetaEscaneo())
                Divider()
                if arreglos[i].quitar {
                    ContentUnavailableView("Se quita", systemImage: "trash", description: Text("Esta página no estará en la copia."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    previa(receta.vacia ? "Después (igual)" : "Después", origen, i, receta)
                }
            }
            Divider()
            HStack {
                Button("Página anterior", systemImage: "chevron.left") { pagina -= 1 }.disabled(pagina == 0).help("Página anterior")
                Text("Página \(pagina + 1) de \(paginas.count)").monospacedDigit()
                Button("Página siguiente", systemImage: "chevron.right") { pagina += 1 }.disabled(pagina >= paginas.count - 1).help("Página siguiente")
            }
            .labelStyle(.iconOnly)
            .padding(8)
        }
    }

    private func previa(_ nombre: String, _ origen: URL, _ i: Int, _ receta: RecetaEscaneo) -> some View {
        VStack(spacing: 0) {
            Text(nombre).font(.headline).padding(.top, 8)
            PreviaPagina(clave: Clave(url: origen, pagina: i, receta: receta)) {
                try MejoraEscaneos.vistaPrevia(origen, pagina: i, receta: receta)
            }
            // Al cambiar de página no se queda la de antes mientras se dibuja.
            .id(i)
        }
        .background(.background.secondary)
    }

    // MARK: Cambios

    private func cambiar(_ tramo: AnyHashable? = nil, _ cambio: (inout ArreglosEscaneo) -> Void) {
        sesion.cambiar(tramo, cambio)
        if !trabajando { estado = .listo }
    }

    private func volver(_ paso: (inout SesionEdicion<ArreglosEscaneo>) -> Void) {
        let antes = arreglos
        paso(&sesion)
        estado = .listo
        if let i = paginas.indices.first(where: { antes[$0] != arreglos[$0] }) { pagina = i }
    }

    // MARK: Trabajo

    private func abrir(_ url: URL?) {
        guard let url, !trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        estado = .trabajando
        avance = "Mirando las páginas…"
        tarea = Task {
            defer { avance = nil }
            do {
                let trabajo = Task.detached(priority: .userInitiated) {
                    try MejoraEscaneos.analizar(url) { hechas, total in
                        Task { @MainActor in if avance != nil { avance = "Mirando la página \(hechas) de \(total)" } }
                    }
                }
                let leido = try await withTaskCancellationHandler { try await trabajo.value } onCancel: { trabajo.cancel() }
                (origen, documento, sesion, guardados) = (url, leido, SesionEdicion(ArreglosEscaneo()), nil)
                // Se empieza por la primera que cambia.
                pagina = ArreglosEscaneo().cambiadas(leido.paginas).first ?? 0
                estado = .listo
            } catch is CancellationError {
                estado = .listo
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let elegidos = arreglos, leidas = paginas
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-mejorado")
        guardando = true
        estado = .trabajando
        avance = "Arreglando las páginas…"
        defer { (guardando, avance) = (false, nil) }
        do {
            let trabajo = Task.detached(priority: .userInitiated) {
                try await MejoraEscaneos.guardar(origen, en: destino, arreglos: elegidos, paginas: leidas) { hechas, total in
                    Task { @MainActor in if avance != nil { avance = "Arreglando: página \(hechas) de \(total)" } }
                }
            }
            let r = try await withTaskCancellationHandler { try await trabajo.value } onCancel: { trabajo.cancel() }
            sesion.seHaGuardado(elegidos)
            guardados = elegidos
            estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)»: \(Self.resumen(r))", archivos: [destino])
            return true
        } catch is CancellationError {
            estado = .listo
            return false
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }

    private static func resumen(_ r: MejoraEscaneos.Resultado) -> String {
        var partes: [String] = []
        if r.cambiadas > 0 { partes.append(r.cambiadas == 1 ? "1 página mejorada" : "\(r.cambiadas) páginas mejoradas") }
        if r.quitadas > 0 { partes.append(r.quitadas == 1 ? "1 quitada" : "\(r.quitadas) quitadas") }
        func peso(_ b: Int) -> String { Int64(b).formatted(.byteCount(style: .file)) }
        return partes.joined(separator: ", ") + " (\(peso(r.antes)) → \(peso(r.despues)))"
    }
}

/// Una página en pequeño.
private struct Miniatura: View {
    let url: URL
    let pagina: Int
    @State private var imagen: CGImage?

    var body: some View {
        ZStack {
            Color.white
            if let imagen { Image(decorative: imagen, scale: 1).resizable().scaledToFit() }
        }
        .frame(height: 92)
        .task(id: url) {
            let (url, pagina) = (url, pagina)
            imagen = try? await enSegundoPlano { try MejoraEscaneos.vistaPrevia(url, pagina: pagina, receta: RecetaEscaneo(), ppp: 30) }
        }
    }
}
