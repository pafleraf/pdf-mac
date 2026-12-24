import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Subrayar y comentar: marcar texto y poner notas en el PDF, que se pueden
/// cambiar después aquí o en cualquier otro programa.
struct VistaAnotar: View {
    /// Una versión de la lista a la que se puede volver.
    private struct Paso {
        let marcas: [Anotacion]
        /// La marca cuyo comentario se estaba escribiendo: sus letras cuentan como un solo cambio.
        var escribiendo: String?
    }

    @State private var origen: URL?
    @State private var lienzo: LienzoAnotaciones?
    @State private var visor = VisorAnotar()
    @State private var marcas: [Anotacion] = []
    /// Las marcas tal como se abrieron o se guardaron por última vez.
    @State private var guardadas: [Anotacion] = []
    @State private var elegida: String?
    @State private var sinTexto = 0
    /// La herramienta activa; sin ninguna, el ratón solo selecciona.
    @State private var herramienta: Anotacion.Tipo?
    @AppStorage("anotarColorResaltar") private var colorResaltar = ColorMarca.amarillo
    @AppStorage("anotarColorLineas") private var colorLineas = ColorMarca.rojo
    @AppStorage("anotarColorNota") private var colorNota = ColorMarca.amarillo
    @AppStorage("anotarAutor") private var autor = ""
    @State private var anteriores: [Paso] = []
    @State private var siguientes: [Paso] = []
    @State private var estado = EstadoTarea.listo
    /// El PDF que se quiere abrir cuando hay cambios sin guardar.
    @State private var pendiente: URL?
    @FocusState private var enComentario: Bool

    private var trabajando: Bool { estado == .trabajando }
    private var marca: Anotacion? { marcas.first { $0.id == elegida } }

    var body: some View {
        VStack(spacing: 0) {
            if let origen, let lienzo {
                barra
                Divider()
                HSplitView {
                    PantallaAnotar(visor: visor, lienzo: lienzo, marcas: marcas, elegida: elegida, activa: herramienta != nil)
                        .frame(minWidth: 340)
                    panel(origen).frame(minWidth: 240, idealWidth: 290, maxWidth: 420)
                }
                .disabled(trabajando)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres comentar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado { AvisoTarea(estado: estado) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .confirmationDialog("Hay cambios sin guardar", isPresented: Binding { pendiente != nil } set: { if !$0 { pendiente = nil } },
                            presenting: pendiente) { url in
            Button("Abrir sin guardar", role: .destructive) { cargar(url) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Si abres «\($0.lastPathComponent)» se pierden las marcas que no has guardado.")
        }
        .onAppear(perform: conectar)
        .navigationTitle("Subrayar y comentar")
        .accionPrincipal("Guardar copia", atajo: KeyboardShortcut("s"), desactivada: lienzo == nil || trabajando || marcas == guardadas, accion: guardar)
        .toolbar {
            ToolbarItemGroup {
                Button("Deshacer", systemImage: "arrow.uturn.backward") { volver(de: &anteriores, a: &siguientes) }
                    .keyboardShortcut("z")
                    .disabled(anteriores.isEmpty || trabajando)
                Button("Rehacer", systemImage: "arrow.uturn.forward") { volver(de: &siguientes, a: &anteriores) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(siguientes.isEmpty || trabajando)
            }
        }
    }

    // MARK: Herramientas

    private var barra: some View {
        HStack(spacing: 6) {
            boton(.resaltado, "Resaltar", "h", "Resalta el texto seleccionado, o el que selecciones después")
            boton(.subrayado, "Subrayar", "u", "Subraya el texto seleccionado, o el que selecciones después")
            boton(.tachado, "Tachar", "s", "Tacha el texto seleccionado, o el que selecciones después")
            boton(.nota, "Nota", "n", "Pulsa en la página donde quieras poner la nota")
            Divider().frame(height: 18).padding(.horizontal, 4)
            Paleta(tipo: tipoDelColor, elegido: ColorMarca(tintaDelColor, tipo: tipoDelColor), elegir: elegirColor)
                .disabled(marca?.tipo.editable == false && herramienta == nil)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .disabled(trabajando)
    }

    private func boton(_ tipo: Anotacion.Tipo, _ nombre: String, _ tecla: KeyEquivalent, _ ayuda: String) -> some View {
        Toggle(isOn: Binding { herramienta == tipo } set: { pulsar(tipo, $0) }) {
            Label(nombre, systemImage: tipo.simbolo).labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
        }
        .toggleStyle(.button)
        .keyboardShortcut(tecla, modifiers: [.command, .control])
        .help(ayuda)
    }

    /// Los colores son los de la herramienta activa; si no hay, los de la marca elegida.
    private var tipoDelColor: Anotacion.Tipo {
        if let herramienta { return herramienta }
        if let marca, marca.tipo.editable { return marca.tipo }
        return .resaltado
    }

    private var tintaDelColor: Tinta {
        if herramienta == nil, let marca, marca.tipo.editable { return marca.tinta }
        return color(tipoDelColor).tinta(tipoDelColor)
    }

    private func color(_ tipo: Anotacion.Tipo) -> ColorMarca {
        switch tipo {
        case .resaltado: colorResaltar
        case .nota: colorNota
        default: colorLineas
        }
    }

    private func elegirColor(_ nuevo: ColorMarca) {
        let tipo = tipoDelColor
        switch tipo {
        case .resaltado: colorResaltar = nuevo
        case .nota: colorNota = nuevo
        default: colorLineas = nuevo
        }
        if herramienta == nil, let marca, marca.tipo.editable {
            cambiar { lista in
                guard let i = lista.firstIndex(where: { $0.id == marca.id }) else { return }
                lista[i].tinta = nuevo.tinta(tipo)
                lista[i].fecha = Date()
            }
        }
    }

    /// Con texto seleccionado lo marca; sin él, deja la herramienta activa.
    private func pulsar(_ tipo: Anotacion.Tipo, _ encender: Bool) {
        guard encender else { herramienta = nil; return }
        if tipo != .nota, let s = visor.currentSelection, !(s.string ?? "").isEmpty {
            herramienta = nil
            marcar(s, tipo)
        } else {
            herramienta = tipo
            elegida = nil
        }
    }

    private func marcar(_ seleccion: PDFSelection, _ tipo: Anotacion.Tipo) {
        guard let lienzo else { return }
        let nuevas = Anotacion.marcar(seleccion, en: lienzo.documento, tipo: tipo, tinta: color(tipo).tinta(tipo), autor: autorLimpio)
        visor.clearSelection()
        guard !nuevas.isEmpty else { return }
        cambiar { $0 += nuevas }
        elegida = nuevas[0].id
    }

    private var autorLimpio: String { autor.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Panel

    private func panel(_ origen: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                }
                if sinTexto > 0 {
                    Label(sinTexto == lienzo?.documento.pageCount
                          ? "Este PDF no tiene texto que marcar. Pásalo antes por «Reconocer texto (OCR)»; las notas sí se pueden poner."
                          : "\(paginas(sinTexto)) sin texto que marcar. Para esas, usa antes «Reconocer texto (OCR)».",
                          systemImage: "text.viewfinder")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            Divider()
            if marcas.isEmpty {
                ContentUnavailableView("Sin marcas", systemImage: "highlighter",
                                       description: Text(sinTexto == lienzo?.documento.pageCount ? "Pulsa Nota para poner una en la página." : "Selecciona texto y pulsa Resaltar, Subrayar o Tachar."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { lista in
                    List(selection: $elegida) {
                        ForEach(porPagina, id: \.pagina) { grupo in
                            Section("Página \(grupo.pagina + 1)") {
                                ForEach(grupo.marcas) { fila($0).tag($0.id).id($0.id) }
                            }
                        }
                    }
                    .onDeleteCommand(perform: borrar)
                    .onChange(of: elegida) { if let elegida { lista.scrollTo(elegida) } }
                }
            }
            Divider()
            detalle
        }
    }

    private var porPagina: [(pagina: Int, marcas: [Anotacion])] {
        Dictionary(grouping: marcas, by: \.pagina).sorted { $0.key < $1.key }.map { (pagina: $0.key, marcas: $0.value) }
    }

    private func fila(_ m: Anotacion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: m.respondeA == nil ? m.tipo.simbolo : "arrowshape.turn.up.left")
                .frame(width: 18)
                .padding(.vertical, 2)
                .background(Color(nsColor: m.tinta.color).opacity(m.tipo.editable ? 0.55 : 0), in: .rect(cornerRadius: 4))
                .accessibilityLabel(m.respondeA == nil ? m.tipo.nombre : "Respuesta")
            VStack(alignment: .leading, spacing: 2) {
                if !m.texto.isEmpty { Text(m.texto).lineLimit(2) }
                if !m.comentario.isEmpty {
                    Text(m.comentario).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                } else if m.texto.isEmpty {
                    Text(m.tipo == .nota ? "Nota vacía" : m.tipo.nombre).foregroundStyle(.secondary)
                }
                if !m.autor.isEmpty { Text(m.autor).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
        .padding(.leading, m.respondeA == nil ? 0 : 16)
    }

    private var detalle: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let marca {
                HStack {
                    Text(marca.respondeA == nil ? marca.tipo.nombre : "Respuesta").fontWeight(.medium)
                    Spacer()
                    Button("Borrar", systemImage: "trash", action: borrar)
                        .labelStyle(.iconOnly)
                        .help("Borrar esta marca")
                }
                if marca.tipo.editable {
                    TextField("Comentario", text: comentario(marca.id), prompt: Text("Escribe un comentario"), axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)
                        .focused($enComentario)
                } else {
                    Text("Está hecha con otro programa. Aquí solo se puede borrar.").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text(herramienta == .nota ? "Pulsa en la página donde quieras poner la nota."
                     : herramienta != nil ? "Selecciona el texto que quieras marcar. Escape para dejarlo."
                     : "Elige una marca para comentarla o borrarla.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                TextField("Autor", text: $autor, prompt: Text("Autor (opcional)"))
                    .textFieldStyle(.roundedBorder)
                    .help("Se guarda en el PDF con cada marca nueva. Vacío, no se guarda ningún nombre.")
                Menu("Exportar") {
                    Button("Markdown…") { exportar(.markdown) }
                    Button("CSV para Excel…") { exportar(.csv) }
                }
                .fixedSize()
                .disabled(marcas.isEmpty)
                .help("Guarda la lista de marcas y comentarios")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func comentario(_ id: String) -> Binding<String> {
        Binding {
            marcas.first { $0.id == id }?.comentario ?? ""
        } set: { texto in
            cambiar(escribiendo: id) { lista in
                guard let i = lista.firstIndex(where: { $0.id == id }), lista[i].comentario != texto else { return }
                lista[i].comentario = texto
                lista[i].fecha = Date()
            }
        }
    }

    // MARK: Cambios

    /// Todos los cambios pasan por aquí, para poder deshacerlos.
    private func cambiar(escribiendo: String? = nil, _ cambio: (inout [Anotacion]) -> Void) {
        guard let lienzo, !trabajando else { return }
        var nuevas = marcas
        cambio(&nuevas)
        guard nuevas != marcas else { return }
        if escribiendo == nil || anteriores.last?.escribiendo != escribiendo {
            anteriores.append(Paso(marcas: marcas, escribiendo: escribiendo))
        }
        siguientes = []
        marcas = escribiendo == nil ? nuevas.enOrden(lienzo.documento) : nuevas
        estado = .listo
    }

    private func volver(de pila: inout [Paso], a otra: inout [Paso]) {
        guard let paso = pila.popLast() else { return }
        otra.append(Paso(marcas: marcas))
        marcas = paso.marcas
        if marca == nil { elegida = nil }
        estado = .listo
    }

    private func borrar() {
        guard let elegida, let i = marcas.firstIndex(where: { $0.id == elegida }) else { return }
        cambiar { $0.quitar([elegida]) }
        self.elegida = marcas.isEmpty ? nil : marcas[min(i, marcas.count - 1)].id
    }

    /// Lo que pasa al usar el ratón y el teclado en la página.
    private func conectar() {
        visor.alSoltar = { [visor] in
            guard let herramienta, herramienta != .nota, let s = visor.currentSelection, !(s.string ?? "").isEmpty else { return }
            marcar(s, herramienta)
        }
        visor.alPulsar = { pagina, punto in
            guard let lienzo else { return false }
            let numero = lienzo.documento.index(for: pagina)
            if herramienta == .nota {
                let nueva = Anotacion.nota(en: punto, de: pagina, numero: numero, tinta: colorNota.tinta(.nota), autor: autorLimpio)
                cambiar { $0.append(nueva) }
                herramienta = nil
                elegida = nueva.id
                // Cuando ya se haya puesto el campo en pantalla.
                Task { enComentario = true }
                return true
            }
            // La última es la que está encima.
            let debajo = marcas.last { $0.pagina == numero && $0.contiene(punto) }
            if herramienta == nil { elegida = debajo?.id }
            // Sobre una nota no hay texto que seleccionar, y PDFKit abriría su propia ventana.
            return debajo?.lineas.isEmpty == true
        }
        visor.alEscapar = { herramienta = nil }
        visor.alBorrar = borrar
    }

    // MARK: Abrir y guardar

    private func abrir(_ url: URL?) {
        guard let url else { return }
        if marcas == guardadas { cargar(url) } else { pendiente = url }
    }

    private func cargar(_ url: URL) {
        do {
            let nuevo = try LienzoAnotaciones(url, enPantalla: true)
            lienzo = nuevo
            origen = url
            marcas = nuevo.puestas.enOrden(nuevo.documento)
            guardadas = marcas
            (anteriores, siguientes, elegida, herramienta) = ([], [], nil, nil)
            sinTexto = Anotaciones.paginasSinTexto(nuevo.documento)
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func guardar() {
        guard let origen else { return }
        let lista = marcas
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-comentado")
        estado = .trabajando
        Task {
            do {
                let r = try await enSegundoPlano { try Anotaciones.guardar(lista, de: origen, en: destino) }
                guardadas = lista
                var mensaje = "Guardado «\(destino.lastPathComponent)»: \(r.marcas == 0 ? "sin marcas" : r.marcas == 1 ? "1 marca" : "\(r.marcas) marcas")"
                if !r.avisos.isEmpty { mensaje += ". Atención: " + r.avisos.joined(separator: "; ") }
                estado = r.avisos.isEmpty ? .hecho(mensaje: mensaje, archivos: [destino]) : .hechoConAviso(mensaje: mensaje, archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    private enum Formato { case markdown, csv }

    private func exportar(_ formato: Formato) {
        guard let origen else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [formato == .csv ? .commaSeparatedText : UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(origen.nombreSinExtension)-comentarios.\(formato == .csv ? "csv" : "md")"
        panel.directoryURL = origen.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let datos = formato == .csv ? Anotaciones.csv(marcas) : Data(Anotaciones.markdown(marcas, titulo: origen.lastPathComponent).utf8)
        do {
            try datos.write(to: url, options: .atomic)
            estado = .hecho(mensaje: "Guardada la lista en «\(url.lastPathComponent)»", archivos: [url])
        } catch {
            estado = .fallo("No se pudo guardar «\(url.lastPathComponent)».")
        }
    }
}

/// Los cinco colores, con el elegido marcado.
private struct Paleta: View {
    let tipo: Anotacion.Tipo
    let elegido: ColorMarca?
    let elegir: (ColorMarca) -> Void

    var body: some View {
        ForEach(ColorMarca.allCases) { c in
            Button { elegir(c) } label: {
                Circle()
                    .fill(Color(nsColor: c.tinta(tipo).color))
                    .strokeBorder(.primary.opacity(0.25), lineWidth: 1)
                    .frame(width: 18, height: 18)
                    .padding(3)
                    .overlay { if c == elegido { Circle().strokeBorder(.primary, lineWidth: 2) } }
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help(c.nombre)
            .accessibilityLabel(c.nombre)
            .accessibilityAddTraits(c == elegido ? .isSelected : [])
        }
    }
}

/// El visor de PDFKit, que además avisa de los clics y de las teclas.
final class VisorAnotar: PDFView {
    /// Devuelve true si ya se ha encargado del clic.
    var alPulsar: (PDFPage, CGPoint) -> Bool = { _, _ in false }
    var alSoltar: () -> Void = {}
    var alEscapar: () -> Void = {}
    var alBorrar: () -> Void = {}

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(documentView)
        let p = convert(event.locationInWindow, from: nil)
        if let pagina = page(for: p, nearest: false), alPulsar(pagina, convert(p, to: pagina)) { return }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        alSoltar()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: alEscapar()
        case 51, 117: alBorrar()
        default: super.keyDown(with: event)
        }
    }
}

private struct PantallaAnotar: NSViewRepresentable {
    let visor: VisorAnotar
    let lienzo: LienzoAnotaciones
    let marcas: [Anotacion]
    let elegida: String?
    let activa: Bool

    /// También es el delegado del visor. No puede serlo el propio visor: PDFKit se llamaría a sí mismo sin fin.
    final class Coordinador: NSObject, @MainActor PDFViewDelegate {
        /// Con una herramienta activa, pulsar un enlace no lo abre.
        var ignorarEnlaces = false
        var recuadro: PDFAnnotation?
        var elegida: Anotacion?

        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            if !ignorarEnlaces { NSWorkspace.shared.open(url) }
        }
    }

    func makeCoordinator() -> Coordinador { Coordinador() }

    func makeNSView(context: Context) -> VisorAnotar {
        visor.autoScales = true
        visor.displayMode = .singlePageContinuous
        visor.backgroundColor = .windowBackgroundColor
        visor.delegate = context.coordinator
        return visor
    }

    func updateNSView(_ vista: VisorAnotar, context: Context) {
        let c = context.coordinator
        c.ignorarEnlaces = activa
        if vista.document !== lienzo.documento {
            vista.document = lienzo.documento
            c.recuadro = nil
            c.elegida = nil
        }
        if lienzo.puestas != marcas {
            for i in lienzo.mostrar(marcas) {
                if let p = lienzo.documento.page(at: i) { vista.annotationsChanged(on: p) }
            }
        }
        // Un recuadro alrededor de la elegida. Solo está en pantalla: se guarda desde el original.
        let m = marcas.first { $0.id == elegida }
        guard c.elegida?.id != m?.id || c.elegida?.marco != m?.marco else { return }
        if let r = c.recuadro, let p = r.page {
            p.removeAnnotation(r)
            vista.annotationsChanged(on: p)
        }
        c.recuadro = nil
        c.elegida = m
        guard let m, let pagina = lienzo.documento.page(at: m.pagina) else { return }
        let marco = m.marco.insetBy(dx: -4, dy: -4)
        let r = PDFAnnotation(bounds: marco, forType: .square, withProperties: nil)
        r.color = .controlAccentColor
        let borde = PDFBorder()
        borde.lineWidth = 1.5
        r.border = borde
        pagina.addAnnotation(r)
        c.recuadro = r
        vista.annotationsChanged(on: pagina)
        // Solo se mueve si no se ve.
        let enVista = vista.convert(marco, from: pagina)
        if !vista.bounds.contains(enVista) { vista.go(to: marco.insetBy(dx: -40, dy: -120), on: pagina) }
    }
}
