import SwiftUI

/// Editar el índice del PDF: a la izquierda los marcadores y a la derecha la
/// página a la que llevan.
struct VistaMarcadores: View {
    private struct Clave: Equatable, Sendable {
        let url: URL
        let pagina: Int
    }

    @State private var origen: URL?
    @State private var documento: Marcadores.Documento?
    @State private var sesion = SesionEdicion<[Marcador]>([])
    @State private var elegido: UUID?
    /// La página de la vista previa, desde 1.
    @State private var pagina = 1
    @State private var estado = EstadoTarea.listo
    @State private var avance: String?
    @State private var tarea: Task<Void, Never>?
    @State private var preguntar = false
    /// Mientras se guarda se puede seguir editando; mientras se abre o se buscan títulos, no.
    @State private var guardando = false
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control

    private var marcadores: [Marcador] { sesion.actual }
    private var sePuedeGuardar: Bool { documento != nil && !trabajando && sesion.sinGuardar }
    private var trabajando: Bool { estado == .trabajando }
    private var indice: Int? { marcadores.indice(elegido) }

    var body: some View {
        VStack(spacing: 0) {
            if let origen, let documento {
                HSplitView {
                    editor(origen).frame(minWidth: 380, idealWidth: 460)
                    previa(origen, total: documento.paginas).frame(minWidth: 280)
                }
                .disabled(trabajando && !guardando)
            } else {
                ZonaSoltar(texto: "Elige el PDF") { abrir(Dialogos.elegirPDF(varios: false).first) }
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
                if avance != nil { Button("Cancelar") { tarea?.cancel() } }
            }
            .preguntaSinGuardar($pendiente, nota: documento?.firmado == true ? "En la copia, la firma digital de este PDF dejará de ser válida." : "",
                                guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .confirmationDialog("Ya hay marcadores", isPresented: $preguntar) {
            Button("Sustituirlos") { proponer(sustituir: true) }
            Button("Añadir al final") { proponer(sustituir: false) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("¿Qué hago con ellos cuando encuentre los títulos?")
        }
        .onChange(of: elegido) {
            if let p = indice.flatMap({ marcadores[$0].pagina }) { pagina = p + 1 }
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Editar marcadores")
        .accionPrincipal("Guardar marcadores", atajo: KeyboardShortcut("s"), desactivada: !sePuedeGuardar) { tarea = Task { await control.guardar(guardarCopia) } }
    }

    // MARK: Índice

    private func editor(_ origen: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(trabajando)
                }
                if documento?.firmado == true {
                    Label("Este PDF lleva una firma digital. En la copia dejará de ser válida.", systemImage: "signature")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Proponer con los títulos", systemImage: "wand.and.stars") {
                        if marcadores.isEmpty { proponer(sustituir: true) } else { preguntar = true }
                    }
                    .disabled(trabajando)
                    .help("Busca los títulos del documento y monta un borrador del índice")
                    Spacer()
                    Button("Vaciar") { cambiar { $0 = [] } }
                        .disabled(marcadores.isEmpty)
                        .help("Quita todos los marcadores")
                }
            }
            .padding(12)
            Divider()
            if marcadores.isEmpty {
                ContentUnavailableView("Sin marcadores", systemImage: "list.bullet.indent",
                                       description: Text("Propón un índice con los títulos o añade el primero a mano."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $elegido) {
                    ForEach(marcadores) { fila($0).tag($0.id) }
                        .onMove { desde, hasta in
                            if let i = desde.first { cambiar { $0.mover(i, a: hasta) } }
                        }
                }
                .onDeleteCommand(perform: borrar)
            }
            Divider()
            botones.padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            // Con la altura fija, los botones no saltan al elegir un marcador.
            detalle.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(12)
        }
    }

    private func fila(_ m: Marcador) -> some View {
        HStack {
            Text(m.tituloLimpio)
                .fontWeight(m.nivel == 0 ? .medium : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if let p = m.pagina {
                Text("\(p + 1)").monospacedDigit().foregroundStyle(.secondary)
            } else if case let .propio(_, accion?) = m.destino {
                Image(systemName: "link").foregroundStyle(.secondary).help(accion)
            } else {
                Image(systemName: "questionmark.circle").foregroundStyle(.orange).help("No lleva a ninguna página")
            }
        }
        .padding(.leading, CGFloat(m.nivel) * 18)
    }

    private var botones: some View {
        HStack(spacing: 4) {
            boton("Añadir marcador a la página \(pagina)", "plus") {
                let nuevo = Marcador(titulo: "Página \(pagina)", destino: .pagina(pagina - 1, altura: nil))
                cambiar { $0.anadir(nuevo, despuesDe: indice) }
                elegido = nuevo.id
            }
            boton("Borrar, con lo que lleva dentro", "minus", activo: indice != nil, borrar)
            Divider().frame(height: 16).padding(.horizontal, 4)
            boton("Subir", "arrow.up", activo: indice.map(marcadores.puedeSubir) ?? false) { mover { $0.subir($1) } }
            boton("Bajar", "arrow.down", activo: indice.map(marcadores.puedeBajar) ?? false) { mover { $0.bajar($1) } }
            boton("Sacar del capítulo", "arrow.left.to.line", activo: indice.map(marcadores.puedeSacar) ?? false) { mover { $0.sacar($1) } }
            boton("Meter en el marcador anterior", "arrow.right.to.line", activo: indice.map(marcadores.puedeMeter) ?? false) { mover { $0.meter($1) } }
            Spacer()
            boton("Deshacer", "arrow.uturn.backward", activo: sesion.puedeDeshacer) { volver { $0.deshacer() } }
                .keyboardShortcut("z")
            boton("Rehacer", "arrow.uturn.forward", activo: sesion.puedeRehacer) { volver { $0.rehacer() } }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }

    private func boton(_ nombre: String, _ simbolo: String, activo: Bool = true, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(nombre, systemImage: simbolo).labelStyle(.iconOnly).frame(width: 18, height: 16)
        }
        .disabled(!activo)
        .help(nombre)
    }

    @ViewBuilder
    private var detalle: some View {
        if let i = indice {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Título", text: titulo(marcadores[i].id), prompt: Text("Sin título"))
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text(Self.adonde(marcadores[i])).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Llevar a la página \(pagina)") {
                        cambiar { $0[i].destino = .pagina(pagina - 1, altura: nil) }
                    }
                    .disabled(marcadores[i].pagina == pagina - 1)
                }
            }
        } else {
            Text(marcadores.isEmpty ? "Los marcadores son el índice que sale en la barra lateral del lector."
                 : "Elige un marcador para cambiarlo, o arrástralo para moverlo.")
                .foregroundStyle(.secondary)
        }
    }

    private static func adonde(_ m: Marcador) -> String {
        if let p = m.pagina { return "Lleva a la página \(p + 1)" }
        if case let .propio(_, accion?) = m.destino { return accion }
        return "No lleva a ninguna página"
    }

    private func previa(_ origen: URL, total: Int) -> some View {
        VStack(spacing: 0) {
            let numero = pagina
            PreviaPagina(clave: Clave(url: origen, pagina: numero)) {
                let documento = try OperacionesPDF.abrir(origen)
                guard let p = documento.page(at: numero - 1) else { throw ErrorPDF.paginaFueraDeRango(numero, total: documento.pageCount) }
                return try Conversiones.renderizar(p, numero: numero, ppp: 100)
            }
            Divider()
            HStack {
                boton("Página anterior", "chevron.left", activo: pagina > 1) { pagina -= 1 }
                Text("Página \(pagina) de \(total)").monospacedDigit()
                boton("Página siguiente", "chevron.right", activo: pagina < total) { pagina += 1 }
            }
            .padding(8)
        }
    }

    // MARK: Cambios

    /// Todos los cambios pasan por aquí, para poder deshacerlos.
    private func cambiar(escribiendo: UUID? = nil, _ cambio: (inout [Marcador]) -> Void) {
        let antes = marcadores
        sesion.cambiar(escribiendo, cambio)
        if marcadores != antes, !trabajando { estado = .listo }
    }

    private func volver(_ cambio: (inout SesionEdicion<[Marcador]>) -> Void) {
        cambio(&sesion)
        if indice == nil { elegido = nil }
        if !trabajando { estado = .listo }
    }

    private func mover(_ cambio: (inout [Marcador], Int) -> Void) {
        guard let i = indice else { return }
        cambiar { cambio(&$0, i) }
    }

    private func borrar() {
        guard let i = indice else { return }
        cambiar { $0.borrar(i) }
        elegido = marcadores.isEmpty ? nil : marcadores[min(i, marcadores.count - 1)].id
    }

    private func titulo(_ id: UUID) -> Binding<String> {
        Binding {
            marcadores.indice(id).map { marcadores[$0].titulo } ?? ""
        } set: { texto in
            cambiar(escribiendo: id) { m in
                if let i = m.indice(id) { m[i].titulo = texto }
            }
        }
    }

    // MARK: Trabajo

    private func abrir(_ url: URL?) {
        guard let url, !trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        estado = .trabajando
        tarea = Task {
            do {
                let leido = try await Task.detached(priority: .userInitiated) { try await Marcadores.leer(url) }.value
                (origen, documento, sesion) = (url, leido, SesionEdicion(leido.marcadores))
                (elegido, pagina) = (nil, 1)
                estado = .listo
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    private func proponer(sustituir: Bool) {
        guard let origen else { return }
        estado = .trabajando
        avance = "Buscando títulos…"
        tarea = Task {
            defer { avance = nil }
            do {
                let nuevos = try await Marcadores.proponer(origen) { hechas, total in
                    Task { @MainActor in
                        if avance != nil { avance = "Buscando títulos: página \(hechas) de \(total)" }
                    }
                }
                cambiar { $0 = sustituir ? nuevos : $0 + nuevos }
                elegido = nil
                estado = .hecho(mensaje: (nuevos.count == 1 ? "1 título encontrado" : "\(nuevos.count) títulos encontrados") + ". Revísalos antes de guardar",
                                archivos: [])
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
        let lista = marcadores
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-marcadores")
        guardando = true
        defer { guardando = false }
        estado = .trabajando
        do {
            try await Task.detached(priority: .userInitiated) { try await Marcadores.guardar(lista, de: origen, en: destino) }.value
            sesion.seHaGuardado(lista)
            let cuenta = lista.isEmpty ? "sin marcadores" : lista.count == 1 ? "1 marcador" : "\(lista.count) marcadores"
            estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)»: \(cuenta)", archivos: [destino])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}
