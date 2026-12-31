import SwiftUI

/// Editar texto: se hace clic en un texto de la página, se corrige a la
/// izquierda y se guarda una copia. Lo que no se toca queda como estaba.
struct VistaEditarTexto: View {
    private struct ClavePagina: Equatable { var carpeta: URL?; var pagina: Int }
    private struct ClaveBase: Equatable { var pagina: Int; var cargada: Bool; var ids: Set<Int> }
    private struct ClavePrevia: Equatable, Sendable { var url: URL; var bloques: [BloqueTexto] }
    /// Una copia de la página sin los textos cambiados.
    private struct Base { var url: URL; var ids: Set<Int> }

    @State private var origen: URL?
    @State private var total = 0
    @State private var firmado = false
    /// Las copias de trabajo, que se borran al terminar.
    @State private var carpeta: URL?
    @State private var pagina = 0
    @State private var paginas: [Int: PaginaEditable] = [:]
    @State private var bases: [Int: Base] = [:]
    @State private var errorPagina: String?

    /// Solo los textos distintos de como venían.
    @State private var sesion = SesionEdicion<[ClaveTexto: CambioTexto]>([:])
    @State private var elegido: Int?
    @State private var senalado: Int?
    /// Si se puede quitar cada texto sin tocar lo de alrededor. Se mira al elegirlo.
    @State private var separables: [ClaveTexto: Bool] = [:]
    @FocusState private var escribiendo: Bool
    @State private var seleccion: TextSelection?

    @State private var estado = EstadoTarea.listo
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control

    private var cambios: [ClaveTexto: CambioTexto] { sesion.actual }
    private var sePuedeGuardar: Bool { origen != nil && !cambios.isEmpty && estado != .trabajando }
    private var clave: ClaveTexto? { elegido.map { ClaveTexto(pagina: pagina, bloque: $0) } }

    private func cambios(en p: Int) -> [Int: CambioTexto] {
        Dictionary(uniqueKeysWithValues: cambios.filter { $0.key.pagina == p }.map { ($0.key.bloque, $0.value) })
    }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    panel(origen).frame(minWidth: 290, idealWidth: 330, maxWidth: 420)
                    zonaPagina.frame(minWidth: 400, maxWidth: .infinity)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF con el texto que quieres cambiar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado { AvisoTarea(estado: estado) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = soloPDF(urls).first else { return false }
            abrir(url)
            return true
        }
        .preguntaSinGuardar($pendiente, nota: firmado ? "En la copia, la firma digital de este PDF dejará de ser válida." : "",
                            guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .task(id: ClavePagina(carpeta: carpeta, pagina: pagina)) { await leerPagina() }
        .task(id: ClaveBase(pagina: pagina, cargada: paginas[pagina] != nil, ids: Set(cambios(en: pagina).keys))) { await prepararBase() }
        .task(id: clave) { await mirarElegido() }
        .onDisappear(perform: borrarCopias)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in borrarCopias() }
        .navigationTitle("Editar texto")
        .accionPrincipal("Guardar copia", atajo: KeyboardShortcut("s"), desactivada: !sePuedeGuardar) { Task { await control.guardar(guardarCopia) } }
        .toolbar {
            ToolbarItemGroup {
                BotonesHistorial(sesion: sesion, activos: origen != nil) { volver { $0.deshacer() } } rehacer: { volver { $0.rehacer() } }
            }
        }
    }

    /// Deshace o rehace y enseña el texto que ha cambiado.
    private func volver(_ paso: (inout SesionEdicion<[ClaveTexto: CambioTexto]>) -> Void) {
        let antes = cambios
        paso(&sesion)
        estado = .listo
        let distintos = Set(antes.keys).union(cambios.keys).filter { antes[$0] != cambios[$0] }
        // El cursor apuntaba al texto de antes.
        seleccion = nil
        if let c = distintos.first { (pagina, elegido) = (c.pagina, c.bloque) }
    }

    // MARK: Panel

    private func panel(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(PDF_Mac.paginas(total))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(estado == .trabajando)
                    }
                }
                if firmado {
                    Label("Este PDF lleva una firma digital. En la copia dejará de ser válida.", systemImage: "signature").foregroundStyle(.orange)
                }
            }
            if let p = paginas[pagina], let b = p.bloques.first(where: { $0.id == elegido }) {
                textoElegido(b, p)
            } else if paginas[pagina]?.intacta == nil {
                Section {
                    Text("Haz clic en un texto de la página para cambiarlo.").foregroundStyle(.secondary)
                }
            }
            lista
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func textoElegido(_ b: BloqueTexto, _ p: PaginaEditable) -> some View {
        let id = ClaveTexto(pagina: pagina, bloque: b.id), c = cambios[id] ?? CambioTexto(b), puede = separables[id]
        Section("Texto elegido") {
            if puede == false {
                Label("Este texto no se puede cambiar sin tocar lo de alrededor.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Group {
                TextField("Texto", text: Binding { c.plano } set: { nuevo in
                    cambiar(b, "texto") { $0.escribir(nuevo, siVacio: b.original.first ?? TrozoTexto(texto: "")) }
                }, selection: $seleccion, prompt: Text("Vacío: se borra de la página"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...12)
                    .focused($escribiendo)
                HStack {
                    Toggle(isOn: Binding { c.negrita } set: { v in cambiar(b, nil) { $0.poner(negrita: v) } }) { Label("Negrita", systemImage: "bold") }
                    Toggle(isOn: Binding { c.cursiva } set: { v in cambiar(b, nil) { $0.poner(cursiva: v) } }) { Label("Cursiva", systemImage: "italic") }
                    ColorPicker("Color", selection: Binding { CGColor.init(srgbRed: c.color.rojo, green: c.color.verde, blue: c.color.azul, alpha: 1) } set: { v in
                        cambiar(b, "color") { if let color = Self.color(v) { $0.color = color } }
                    }, supportsOpacity: false)
                        .labelsHidden()
                    Spacer()
                    Button("Borrar", systemImage: "trash") { cambiar(b, nil) { $0.texto = [] } }.disabled(c.texto.isEmpty)
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                Stepper(value: Binding { Double(c.tamano) } set: { v in cambiar(b, "tamano") { $0.tamano = min(max(v, 4), 200) } }, in: 4...200, step: 0.5) {
                    LabeledContent("Tamaño") { Text("\(Double(c.tamano).formatted(.number.precision(.fractionLength(0...1)))) pt").monospacedDigit() }
                }
            }
            .disabled(puede != true || estado == .trabajando)
            avisos(b, c, p)
            if cambios[id] != nil {
                Button("Dejarlo como estaba") { cambiar(b, nil) { $0 = CambioTexto(b) } }.disabled(estado == .trabajando)
            }
        }
    }

    @ViewBuilder
    private func avisos(_ b: BloqueTexto, _ c: CambioTexto, _ p: PaginaEditable) -> some View {
        if cambios[ClaveTexto(pagina: pagina, bloque: b.id)] != nil {
            let puesto = EdicionTexto.aplicar(c, a: b)
            if Escritura.componer(puesto, minima: 1).desborda {
                let reducido = Escritura.componer(puesto)
                Label("No cabe en su sitio: puede salirse o tapar lo de alrededor.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if !reducido.desborda {
                    Button("Reducir la letra para que quepa") { cambiar(b, nil) { $0.tamano = (c.tamano * reducido.escala * 10).rounded(.down) / 10 } }
                }
            }
            if b.letra == nil {
                Text("El Mac no tiene la letra de este texto\(p.letras[b.id].map { $0.isEmpty ? "" : " (\($0))" } ?? ""). Se escribe con \(b.serif ? "Times" : "Helvetica").")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if (p.companeros[b.id]?.count ?? 1) > 1 {
                Text("El PDF escribe este texto junto con otro de su línea, que se vuelve a escribir igual.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var lista: some View {
        let orden = cambios.keys.sorted { ($0.pagina, $0.bloque) < ($1.pagina, $1.bloque) }
        if !orden.isEmpty {
            Section("Textos cambiados (\(orden.count))") {
                ForEach(orden, id: \.self) { k in
                    Button {
                        ir(k.pagina)
                        elegir(k.bloque)
                    } label: {
                        HStack {
                            if noCabe(k) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("No cabe en su sitio") }
                            Text(cambios[k].map { $0.plano.isEmpty ? "Borrado" : $0.plano } ?? "").lineLimit(1)
                            Spacer()
                            Text("pág. \(k.pagina + 1)").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .background(k == clave ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 4))
                }
            }
        }
    }

    private func noCabe(_ k: ClaveTexto) -> Bool {
        guard let c = cambios[k], let b = paginas[k.pagina]?.bloques.first(where: { $0.id == k.bloque }) else { return false }
        return Escritura.componer(EdicionTexto.aplicar(c, a: b), minima: 1).desborda
    }

    private static func color(_ c: CGColor) -> BloqueTexto.ColorTexto? {
        guard let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, s.count >= 3 else { return nil }
        return .init(rojo: s[0], verde: s[1], azul: s[2])
    }

    /// Lo seguido sobre lo mismo (`que`) se deshace de una vez.
    private func cambiar(_ b: BloqueTexto, _ que: String?, _ hacer: (inout CambioTexto) -> Void) {
        let k = ClaveTexto(pagina: pagina, bloque: b.id)
        guard separables[k] == true, estado != .trabajando else { return }
        var c = cambios[k] ?? CambioTexto(b)
        hacer(&c)
        // Si no se está escribiendo en el campo, el cursor apunta al texto de antes.
        if que != "texto" { seleccion = nil }
        sesion.cambiar(que.map { "\($0)-\(k.pagina)-\(k.bloque)" }) { $0[k] = c == CambioTexto(b) ? nil : c }
        estado = .listo
    }

    // MARK: Página

    @ViewBuilder
    private var zonaPagina: some View {
        VStack(spacing: 0) {
            if let p = paginas[pagina] {
                if let motivo = p.intacta {
                    Label(Self.explicacion(motivo), systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
                }
                hoja(p)
            } else if let errorPagina {
                ContentUnavailableView("No se puede leer esta página", systemImage: "exclamationmark.triangle", description: Text(errorPagina))
            } else {
                ProgressView {
                    Text("Leyendo la página…")
                    Text("La primera vez tarda bastante más.").font(.caption)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if total > 1 {
                HStack {
                    Button("Página anterior", systemImage: "chevron.left") { ir(pagina - 1) }.disabled(pagina == 0)
                    Text("Página \(pagina + 1) de \(total)").monospacedDigit()
                    Button("Página siguiente", systemImage: "chevron.right") { ir(pagina + 1) }.disabled(pagina + 1 >= total)
                }
                .labelStyle(.iconOnly)
                .padding(6)
            }
        }
    }

    private static func explicacion(_ m: MotivoIntacta) -> String {
        switch m {
        case .sinTexto: "Esta página no tiene texto que se pueda cambiar."
        case .escaneada: "Esta página es un escaneo con texto reconocido: su texto forma parte de la imagen."
        case .tumbada: "El texto de esta página va tumbado. Ponlo derecho con «Rotar páginas» y vuelve a probar."
        case .ilegible: "El PDF no dice qué letras son las de esta página, así que no se pueden cambiar."
        case .noSePuede: "El texto de esta página forma parte del dibujo y no se puede cambiar."
        }
    }

    private func elegir(_ id: Int?) {
        guard id != elegido else { return }
        (elegido, seleccion) = (id, nil)
    }

    private func ir(_ p: Int) {
        guard p != pagina else { return }
        (pagina, elegido, senalado, seleccion) = (p, nil, nil, nil)
    }

    private func hoja(_ p: PaginaEditable) -> some View {
        // Mientras se prepara la base de un cambio, se ve la anterior.
        let base = bases[p.pagina] ?? Base(url: p.suelta, ids: [])
        let bloques = p.aEscribir(base.ids, cambios(en: p.pagina)).map { b in
            var b = b
            b.pagina = 0
            return b
        }
        return PreviaPagina(clave: ClavePrevia(url: base.url, bloques: bloques)) {
            let d = try DocumentoConCapas(base.url)
            Escritura.preparar(d, bloques: bloques, minima: 1)
            guard let h = d.pagina(0) else { throw ErrorPDF.sinPaginas }
            return try Conversiones.renderizar(h, numero: 1, ppp: 144)
        }
        .id(p.pagina)
        .overlay {
            GeometryReader { g in
                // El mismo margen que deja PreviaPagina.
                let escala = max(0.01, min((g.size.width - 32) / p.tamano.width, (g.size.height - 32) / p.tamano.height))
                let x0 = (g.size.width - p.tamano.width * escala) / 2, y0 = (g.size.height - p.tamano.height * escala) / 2
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { elegir(nil) }
                    // Los pequeños, encima de los grandes.
                    ForEach(p.bloques.sorted { $0.marco.width * $0.marco.height > $1.marco.width * $1.marco.height }) { b in
                        let r = b.marco.insetBy(dx: -3, dy: -1)
                        zona(b)
                            .frame(width: r.width * escala, height: r.height * escala)
                            .offset(x: x0 + r.minX * escala, y: y0 + (p.tamano.height - r.maxY) * escala)
                    }
                }
            }
        }
    }

    private func zona(_ b: BloqueTexto) -> some View {
        let suyo = elegido == b.id, cambiado = cambios[ClaveTexto(pagina: b.pagina, bloque: b.id)] != nil
        return Button { elegir(b.id) } label: {
            Rectangle()
                .fill(Color.accentColor.opacity(suyo ? 0.12 : senalado == b.id ? 0.08 : 0))
                .strokeBorder(Color.accentColor.opacity(suyo ? 0.9 : senalado == b.id ? 0.6 : cambiado ? 0.35 : 0), lineWidth: suyo ? 1.5 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { dentro in if dentro { senalado = b.id } else if senalado == b.id { senalado = nil } }
        .accessibilityLabel(BloqueTexto.plano(b.original))
        .accessibilityHint("Elegir para cambiarlo")
        .accessibilityAddTraits(suyo ? .isSelected : [])
    }

    // MARK: Trabajo

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func borrarCopias() {
        if let carpeta { try? FileManager.default.removeItem(at: carpeta) }
    }

    private func cargar(_ url: URL) {
        do {
            let leido = try TamanoPagina.leer(url)
            let nueva = FileManager.default.temporaryDirectory.appendingPathComponent("editar-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: nueva, withIntermediateDirectories: true)
            borrarCopias()
            (origen, total, firmado, carpeta) = (url, leido.tamanos.count, leido.firmado, nueva)
            (pagina, paginas, bases, separables, elegido, errorPagina, seleccion) = (0, [:], [:], [:], nil, nil, nil)
            sesion = SesionEdicion([:])
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func leerPagina() async {
        guard let origen, let carpeta, paginas[pagina] == nil else { return }
        errorPagina = nil
        do {
            let p = try await EdicionTexto.leer(origen, pagina: pagina, en: carpeta)
            guard self.carpeta == carpeta else { return }
            paginas[p.pagina] = p
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { errorPagina = error.localizedDescription }
        }
    }

    private func prepararBase() async {
        guard let p = paginas[pagina] else { return }
        let ids = Set(cambios(en: pagina).keys)
        guard ids != bases[pagina]?.ids ?? [] else { return }
        do {
            let url = try await EdicionTexto.base(p, sin: ids)
            guard !Task.isCancelled, paginas[p.pagina]?.suelta == p.suelta else { return }
            bases[p.pagina] = Base(url: url, ids: ids)
        } catch {
            if !Task.isCancelled { estado = .fallo(error.localizedDescription) }
        }
    }

    private func mirarElegido() async {
        guard let k = clave, let p = paginas[k.pagina] else { return }
        if separables[k] == nil {
            do {
                let puede = try await EdicionTexto.seSepara(p, k.bloque)
                guard !Task.isCancelled else { return }
                separables[k] = puede
            } catch {
                if !Task.isCancelled { estado = .fallo(error.localizedDescription) }
                return
            }
        }
        guard separables[k] == true, let b = p.bloques.first(where: { $0.id == k.bloque }) else { return }
        // Al entrar, el Mac selecciona todo el campo y una tecla lo borraría:
        // el cursor va al final.
        escribiendo = true
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        seleccion = TextSelection(insertionPoint: (cambios[k] ?? CambioTexto(b)).plano.endIndex)
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let puestos = cambios, hojas = Array(paginas.values), noCaben = puestos.keys.count(where: noCabe)
        estado = .trabajando
        do {
            let destino = Conversiones.libre(en: origen.deletingLastPathComponent(), base: origen.nombreSinExtension + "-editado", extension: "pdf")
            try await EdicionTexto.guardar(origen, paginas: hojas, cambios: puestos, en: destino)
            sesion.seHaGuardado(puestos)
            let mensaje = "Guardado «\(destino.lastPathComponent)»"
            estado = noCaben == 0 ? .hecho(mensaje: mensaje, archivos: [destino])
                : .hechoConAviso(mensaje: mensaje + (noCaben == 1 ? ": 1 texto no cabe en su sitio." : ": \(noCaben) textos no caben en su sitio."), archivos: [destino])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}
