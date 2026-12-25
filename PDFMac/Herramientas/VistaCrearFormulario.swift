import PDFKit
import SwiftUI

/// Crear formularios: poner campos rellenables sobre un PDF y guardar una copia.
struct VistaCrearFormulario: View {
    @State private var origen: URL?
    @State private var tamanos: [CGSize] = []
    @State private var giradas: Set<Int> = []
    @State private var pagina = 0
    @State private var campos: [CampoNuevo] = []
    @State private var iniciales: [CampoNuevo] = []
    @State private var ajenos: [CampoAjeno] = []
    @State private var firmado = false
    @State private var seleccion: Set<UUID> = []
    /// nil: elegir y mover lo que ya está puesto.
    @State private var herramienta: CampoNuevo.Clase? = .texto
    /// A qué grupo van las opciones nuevas; nil: a uno nuevo.
    @State private var grupoOpciones: UUID?
    @State private var historial: [[CampoNuevo]] = []
    /// Lo que se está escribiendo, para que deshacer no vaya letra a letra.
    @State private var escribiendo: String?
    @State private var sinGuardar = false
    @State private var confirmarCambio = false
    @State private var confirmarFirma = false
    @State private var pendiente: URL?
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    @State private var imagen: CGImage?
    @State private var errorPagina: String?
    @State private var arrastre: Arrastre?
    @State private var lazo: CGRect?
    @FocusState private var paginaActiva: Bool

    private enum Arrastre {
        case mover([UUID: CGRect], movido: Bool, clic: UUID)
        /// La esquina contraria se queda quieta.
        case estirar(UUID, fija: CGPoint)
        case dibujar(CampoNuevo.Clase)
        case lazo(antes: Set<UUID>)
        case nada
    }

    private struct ClavePagina: Equatable { let url: URL; let pagina: Int }

    private var visible: CGSize { tamanos.indices.contains(pagina) ? tamanos[pagina] : CGSize(width: 1, height: 1) }
    private var elegidos: [CampoNuevo] { campos.filter { seleccion.contains($0.id) } }
    /// El campo cuyas propiedades se enseñan: uno, o varios sitios del mismo.
    private var elegido: CampoNuevo? { Set(elegidos.map(\.grupo)).count == 1 ? elegidos.first : nil }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    panel(origen)
                        .frame(minWidth: 300, idealWidth: 330, maxWidth: 400)
                    zonaPagina(origen)
                        .frame(minWidth: 360)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres convertir en formulario") { pedirCambio() }
            }
            BarraEstado { AvisoTarea(estado: estado) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = soloPDF(urls).first else { return false }
            pedirCambio(url)
            return true
        }
        .confirmationDialog("¿Dejar los campos sin guardar?", isPresented: $confirmarCambio) {
            Button("Dejarlos y abrir otro", role: .destructive) { elegirYAbrir(pendiente) }
        } message: {
            Text("Los cambios en este PDF se perderán.")
        }
        .confirmationDialog("Este PDF ya está firmado", isPresented: $confirmarFirma) {
            Button("Guardar la copia", action: guardar)
        } message: {
            Text("La firma se conserva en la copia, pero algunos programas dirán que el PDF ha cambiado después de firmarse. Lo normal es añadir los campos antes de firmar.")
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Crear formularios")
        .accionPrincipal("Guardar copia", atajo: KeyboardShortcut("s", modifiers: .command),
                         desactivada: origen == nil || estado == .trabajando || campos == iniciales) {
            if firmado { confirmarFirma = true } else { guardar() }
        }
    }

    // MARK: Panel

    private func panel(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(paginas(tamanos.count))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { pedirCambio() }
                    }
                }
            }
            Section("Qué poner") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                    botonHerramienta(nil, nombre: "Elegir y mover", simbolo: "cursorarrow")
                    ForEach(CampoNuevo.Clase.allCases) { botonHerramienta($0, nombre: $0.nombre, simbolo: $0.simbolo) }
                }
                if herramienta == .opcion { selectorGrupo }
                Text(ayuda).font(.callout).foregroundStyle(.secondary)
                Group {
                    if tamanos.count > 1 {
                        Menu("Buscar huecos") {
                            Button("En esta página") { buscar([pagina]) }
                            Button("En todo el documento") { buscar(nil) }
                        }
                    } else {
                        Button("Buscar huecos") { buscar(nil) }
                    }
                }
                .disabled(estado == .trabajando)
                .help("Propone campos donde haya líneas para escribir o cuadraditos para marcar. Luego los revisas.")
            }
            if let elegido { propiedades(elegido) } else if elegidos.count > 1 {
                Section("\(elegidos.count) campos elegidos") { alinear }
            }
            let avisos = EdicionCampos.avisos(campos, giradas: giradas)
            if !avisos.isEmpty {
                Section {
                    ForEach(avisos, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
                }
            }
            listaCampos
        }
        .formStyle(.grouped)
    }

    private var ayuda: String {
        switch herramienta {
        case nil: "Haz clic en un campo para elegirlo, o arrastra alrededor de varios. Con mayúsculas se suman."
        case .texto, .parrafo, .lista: "Arrastra para dibujar el campo, o haz clic donde lo quieras."
        case .casilla: "Haz clic donde vaya cada casilla."
        case .opcion: "Haz clic donde vaya cada opción. De un grupo solo se puede marcar una."
        }
    }

    private func botonHerramienta(_ clase: CampoNuevo.Clase?, nombre: String, simbolo: String) -> some View {
        Button {
            herramienta = clase
            escribiendo = nil
            if clase != nil { seleccion = [] }
            if clase == .opcion { grupoOpciones = nil }
        } label: {
            Label(nombre, systemImage: simbolo)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(herramienta == clase ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(herramienta == clase ? .isSelected : [])
    }

    /// Los grupos de opciones, una vez cada uno.
    private var grupos: [CampoNuevo] {
        campos.filter { $0.clase == .opcion }.reduce(into: []) { l, c in if !l.contains(where: { $0.grupo == c.grupo }) { l.append(c) } }
    }

    private var selectorGrupo: some View {
        Picker("Poner en", selection: $grupoOpciones) {
            Text("Un grupo nuevo").tag(UUID?.none)
            ForEach(grupos) { Text($0.nombre).tag(UUID?.some($0.grupo)) }
        }
    }

    @ViewBuilder private func propiedades(_ c: CampoNuevo) -> some View {
        Section(c.clase == .opcion ? "Opción" : c.clase.nombre) {
            if c.clase == .opcion, seleccion.count == 1 {
                TextField("Significa", text: deSitio(\.opcion, c, "opcion"), prompt: Text("Sí, No, A veces…"))
            }
            TextField(c.clase == .opcion ? "Grupo" : "Nombre", text: deGrupo(\.nombre, c, "nombre"), prompt: Text(c.clase.nombre))
            if let final = CreadorFormularios.nombres(campos, ajenos: ajenos)[c.grupo], final != CreadorFormularios.limpio(c.nombre), !c.nombre.isEmpty {
                Text("Ya hay otro campo con ese nombre. Se guardará como «\(final)».").font(.callout).foregroundStyle(.orange)
            }
            TextField("Ayuda", text: deGrupo(\.ayuda, c, "ayuda"), prompt: Text("Sale al pasar el ratón"))
            if c.clase == .lista {
                LabeledContent("Elementos") {
                    TextEditor(text: elementos(c))
                        .font(.body)
                        .multilineTextAlignment(.leading)
                        .frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                }
                Text("Uno en cada renglón.").font(.callout).foregroundStyle(.secondary)
            }
            Toggle("Obligatorio", isOn: deGrupo(\.obligatorio, c, nil))
            if !c.clase.esBoton {
                LabeledContent("Tamaño de letra") {
                    HStack {
                        Slider(value: deGrupo(\.tamano, c, "tamano"), in: 6...24, step: 1)
                        Text("\(Int(c.tamano)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            }
            if c.clase == .texto || c.clase == .parrafo {
                Toggle("Limitar los caracteres", isOn: Binding { c.limite != nil } set: { si in cambiar(c.grupo, nil) { $0.limite = si ? 100 : nil } })
                if c.limite != nil {
                    TextField("Máximo", value: Binding { c.limite ?? 100 } set: { n in cambiar(c.grupo, "limite") { $0.limite = min(max(n, 1), 32000) } }, format: .number.grouping(.never))
                }
            }
            Toggle("Dibujar el borde", isOn: deGrupo(\.borde, c, nil))
                .help("Quítalo si en la página ya hay una línea o un recuadro.")
            if c.clase != .opcion, tamanos.count > 1 {
                let sitios = campos.filter { $0.grupo == c.grupo }.count
                Button("Repetir en todas las páginas") { repetir(c) }.disabled(sitios >= tamanos.count)
                if sitios > 1 {
                    Text("Sale en \(sitios) sitios: lo que se escriba en uno aparece en todos.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if elegidos.count > 1 { alinear }
        }
    }

    private var alinear: some View {
        Menu("Alinear") {
            ForEach(EdicionCampos.Alineacion.allCases) { a in
                Button(a.nombre) {
                    guardarHistorial()
                    campos = EdicionCampos.alinear(campos, seleccion, a)
                }
                .disabled(elegidos.count < a.minimo)
            }
        }
    }

    private var listaCampos: some View {
        Section("Campos (\(campos.count))") {
            HStack {
                Button("Deshacer", action: deshacer)
                    .keyboardShortcut("z", modifiers: .command)
                    // Mientras se escribe, ⌘Z deshace lo tecleado.
                    .disabled(historial.isEmpty || escribiendo != nil && !paginaActiva)
                Button("Duplicar", action: duplicar)
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(seleccion.isEmpty)
                Button("Borrar", role: .destructive, action: borrar)
                    .disabled(seleccion.isEmpty)
            }
            if campos.isEmpty {
                Text("Ninguno todavía.").foregroundStyle(.secondary)
            } else {
                ForEach(CreadorFormularios.enOrden(campos)) { c in
                    Button {
                        escribiendo = nil
                        herramienta = nil
                        pagina = c.pagina
                        seleccion = [c.id]
                    } label: {
                        HStack {
                            Image(systemName: c.clase.simbolo).frame(width: 18)
                            Text(titulo(c)).lineLimit(1)
                            Spacer()
                            Text("pág. \(c.pagina + 1)").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .background(seleccion.contains(c.id) ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 4))
                }
            }
            if !ajenos.isEmpty {
                Text(ajenos.count == 1 ? "Hay 1 campo de otro programa, en gris. No se toca." : "Hay \(ajenos.count) campos de otro programa, en gris. No se tocan.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func titulo(_ c: CampoNuevo) -> String {
        let nombre = c.nombre.isEmpty ? c.clase.nombre : c.nombre
        return c.clase == .opcion ? "\(nombre): \(c.opcion)" : nombre
    }

    // MARK: Cambiar propiedades

    private func cambiar(_ grupo: UUID, _ clave: String?, _ cambio: (inout CampoNuevo) -> Void) {
        var nuevos = campos
        for i in nuevos.indices where nuevos[i].grupo == grupo { cambio(&nuevos[i]) }
        guard nuevos != campos else { return }
        apuntar(clave.map { "\(grupo)-\($0)" })
        campos = nuevos
    }

    /// Guarda cómo estaba antes, una sola vez por cada texto que se escribe.
    private func apuntar(_ clave: String?) {
        if clave == nil || clave != escribiendo { guardarHistorial() }
        escribiendo = clave
    }

    private func deGrupo<T: Equatable>(_ ruta: WritableKeyPath<CampoNuevo, T>, _ c: CampoNuevo, _ clave: String?) -> Binding<T> {
        Binding { campos.first { $0.id == c.id }?[keyPath: ruta] ?? c[keyPath: ruta] } set: { nuevo in cambiar(c.grupo, clave) { $0[keyPath: ruta] = nuevo } }
    }

    private func deSitio<T: Equatable>(_ ruta: WritableKeyPath<CampoNuevo, T>, _ c: CampoNuevo, _ clave: String?) -> Binding<T> {
        Binding { campos.first { $0.id == c.id }?[keyPath: ruta] ?? c[keyPath: ruta] } set: { nuevo in
            guard let i = campos.firstIndex(where: { $0.id == c.id }), campos[i][keyPath: ruta] != nuevo else { return }
            apuntar(clave.map { "\(c.id)-\($0)" })
            campos[i][keyPath: ruta] = nuevo
        }
    }

    /// Mientras se escribe se respetan los renglones vacíos; al guardar se quitan.
    private func elementos(_ c: CampoNuevo) -> Binding<String> {
        Binding { (campos.first { $0.id == c.id } ?? c).elementos.joined(separator: "\n") } set: { t in
            cambiar(c.grupo, "elementos") { $0.elementos = t.isEmpty ? [] : t.components(separatedBy: "\n") }
        }
    }

    // MARK: Página

    private func zonaPagina(_ origen: URL) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { cambiarPagina(pagina - 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(pagina == 0)
                    .accessibilityLabel("Página anterior")
                Text("Página \(pagina + 1) de \(max(tamanos.count, 1))").monospacedDigit()
                Button { cambiarPagina(pagina + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(pagina >= tamanos.count - 1)
                    .accessibilityLabel("Página siguiente")
            }
            .padding(8)
            Group {
                if let imagen {
                    Image(decorative: imagen, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .overlay { capa }
                        .shadow(radius: 2)
                } else if let errorPagina {
                    Text(errorPagina).foregroundStyle(.orange).multilineTextAlignment(.center)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding([.horizontal, .bottom], 16)
        }
        .background(.background.secondary)
        .task(id: ClavePagina(url: origen, pagina: pagina)) { await cargarPagina(origen, pagina) }
    }

    private func cargarPagina(_ url: URL, _ indice: Int) async {
        do {
            let nueva = try await enSegundoPlano {
                guard let hoja = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                // Los campos los dibuja la pantalla, no la página.
                for a in hoja.annotations where a.type == "Widget" { hoja.removeAnnotation(a) }
                return try Conversiones.renderizar(hoja, numero: indice + 1, ppp: 144)
            }
            guard !Task.isCancelled else { return }
            imagen = nueva
            errorPagina = nil
        } catch {
            guard !Task.isCancelled else { return }
            imagen = nil
            errorPagina = error.localizedDescription
        }
    }

    /// Ocupa justo la imagen de la página: sus coordenadas, por la escala, son las de la página.
    private var capa: some View {
        GeometryReader { geo in
            let escala = geo.size.width / visible.width
            Canvas { contexto, _ in
                for a in ajenos where a.pagina == pagina {
                    let r = enVista(a.marco, escala)
                    contexto.fill(Path(r), with: .color(.gray.opacity(0.25)))
                    contexto.stroke(Path(r), with: .color(.gray), lineWidth: 1)
                }
                for c in campos where c.pagina == pagina { dibujar(c, escala, &contexto) }
                if let lazo {
                    contexto.fill(Path(enVista(lazo, escala)), with: .color(.accentColor.opacity(0.12)))
                    contexto.stroke(Path(enVista(lazo, escala)), with: .color(.accentColor), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { arrastrando($0, escala: escala) }
                .onEnded { soltado($0, escala: escala) })
            .focusable()
            .focusEffectDisabled()
            .focused($paginaActiva)
            // La tecla de borrar llega como orden («deleteBackward:»), no como pulsación.
            .onDeleteCommand(perform: borrar)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { tecla in
                guard !seleccion.isEmpty else { return .ignored }
                let paso: CGFloat = tecla.modifiers.contains(.shift) ? 10 : 1
                let d: CGSize = switch tecla.key {
                case .leftArrow: CGSize(width: -paso, height: 0)
                case .rightArrow: CGSize(width: paso, height: 0)
                case .upArrow: CGSize(width: 0, height: -paso)
                default: CGSize(width: 0, height: paso)
                }
                apuntar("flechas")
                colocar(EdicionCampos.mover(marcosElegidos, d, en: visible))
                return .handled
            }
            .onKeyPress(.escape) {
                guard !seleccion.isEmpty else { return .ignored }
                seleccion = []
                return .handled
            }
            .accessibilityLabel("Página con \(campos.count { $0.pagina == pagina }) campos")
        }
    }

    private func enVista(_ r: CGRect, _ escala: CGFloat) -> CGRect {
        CGRect(x: r.minX * escala, y: r.minY * escala, width: r.width * escala, height: r.height * escala)
    }

    private func dibujar(_ c: CampoNuevo, _ escala: CGFloat, _ contexto: inout GraphicsContext) {
        let r = enVista(c.marco, escala), marcado = seleccion.contains(c.id)
        let forma = c.clase == .opcion ? Path(ellipseIn: r) : Path(r)
        contexto.fill(forma, with: .color(.accentColor.opacity(marcado ? 0.3 : 0.16)))
        contexto.stroke(forma, with: .color(c.obligatorio ? .red : .accentColor), style: StrokeStyle(lineWidth: marcado ? 2 : 1, dash: c.borde ? [] : [3, 2]))
        if !c.clase.esBoton {
            var dentro = contexto
            dentro.clip(to: Path(r))
            let letra = min(max(9, c.tamano * escala * 0.8), 12)
            dentro.draw(Text(titulo(c)).font(.system(size: letra)).foregroundStyle(Color.accentColor),
                        at: CGPoint(x: r.minX + 4, y: c.clase == .parrafo ? r.minY + letra * 0.8 : r.midY), anchor: .leading)
            if c.clase == .lista {
                contexto.draw(Text(Image(systemName: "chevron.up.chevron.down")).font(.system(size: 9)).foregroundStyle(Color.accentColor), at: CGPoint(x: r.maxX - 9, y: r.midY))
            }
        }
        guard marcado, seleccion.count == 1 else { return }
        for p in esquinas(conAsas(c.marco, escala)) {
            let asa = CGRect(x: p.x * escala - 4, y: p.y * escala - 4, width: 8, height: 8)
            contexto.fill(Path(asa), with: .color(.white))
            contexto.stroke(Path(asa), with: .color(.accentColor), lineWidth: 1.5)
        }
    }

    /// Las asas de lo pequeño van un poco por fuera, para no taparlo.
    private func conAsas(_ r: CGRect, _ escala: CGFloat) -> CGRect {
        let falta = min(max(0, 24 / escala - min(r.width, r.height)) / 2, 5 / escala)
        return r.insetBy(dx: -falta, dy: -falta)
    }

    private func esquinas(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    // MARK: Ratón

    private var marcosElegidos: [UUID: CGRect] {
        Dictionary(elegidos.filter { $0.pagina == pagina }.map { ($0.id, $0.marco) }, uniquingKeysWith: { a, _ in a })
    }

    private func colocar(_ marcos: [UUID: CGRect]) {
        for i in campos.indices { if let m = marcos[campos[i].id] { campos[i].marco = m } }
    }

    private func enPagina(_ p: CGPoint, _ escala: CGFloat) -> CGPoint {
        CGPoint(x: min(max(p.x / escala, 0), visible.width), y: min(max(p.y / escala, 0), visible.height))
    }

    private func campoEn(_ p: CGPoint, _ escala: CGFloat) -> CampoNuevo? {
        let margen = 3 / escala
        return campos.last { $0.pagina == pagina && $0.marco.insetBy(dx: -margen, dy: -margen).contains(p) }
    }

    private func arrastrando(_ valor: DragGesture.Value, escala: CGFloat) {
        let p0 = enPagina(valor.startLocation, escala), p = enPagina(valor.location, escala)
        if arrastre == nil { empezar(en: p0, escala: escala) }
        switch arrastre {
        case let .mover(inicio, movido, clic):
            let d = CGSize(width: p.x - p0.x, height: p.y - p0.y)
            guard movido || hypot(d.width, d.height) > 1 else { return }
            if !movido {
                guardarHistorial()
                arrastre = .mover(inicio, movido: true, clic: clic)
            }
            colocar(EdicionCampos.mover(inicio, d, en: visible))
        case let .estirar(id, fija):
            guard let i = campos.firstIndex(where: { $0.id == id }) else { return }
            campos[i].marco = rectangulo(fija, p, cuadrado: campos[i].clase.esBoton)
        case let .dibujar(clase):
            lazo = clase.esBoton ? nil : rectangulo(p0, p, cuadrado: false)
        case let .lazo(antes):
            let zona = CGRect(x: min(p0.x, p.x), y: min(p0.y, p.y), width: abs(p.x - p0.x), height: abs(p.y - p0.y))
            lazo = zona
            seleccion = antes.union(campos.filter { $0.pagina == pagina && $0.marco.intersects(zona) }.map(\.id))
        case .nada, nil: break
        }
    }

    /// Entre la esquina quieta y el ratón, sin salirse de la página.
    private func rectangulo(_ fija: CGPoint, _ p: CGPoint, cuadrado: Bool) -> CGRect {
        var an = max(abs(p.x - fija.x), EdicionCampos.minimo), al = max(abs(p.y - fija.y), EdicionCampos.minimo)
        if cuadrado { an = max(an, al); al = an }
        return EdicionCampos.dentro(CGRect(x: p.x < fija.x ? fija.x - an : fija.x, y: p.y < fija.y ? fija.y - al : fija.y, width: an, height: al), en: visible)
    }

    private func empezar(en p: CGPoint, escala: CGFloat) {
        escribiendo = nil
        activarPagina()
        let sumar = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
        // Las esquinas del elegido, antes que lo de debajo.
        if seleccion.count == 1, let c = elegidos.first, c.pagina == pagina {
            let asas = conAsas(c.marco, escala), e = esquinas(asas), reales = esquinas(c.marco)
            // La más cercana: en una casilla pequeña las asas se tocan.
            if let n = e.indices.min(by: { hypot(e[$0].x - p.x, e[$0].y - p.y) < hypot(e[$1].x - p.x, e[$1].y - p.y) }),
               hypot(e[n].x - p.x, e[n].y - p.y) <= min(6 / escala, min(asas.width, asas.height) / 3) {
                guardarHistorial()
                arrastre = .estirar(c.id, fija: reales[3 - n])
                return
            }
        }
        if let c = campoEn(p, escala) {
            if sumar {
                if seleccion.contains(c.id) { seleccion.remove(c.id); arrastre = .nada; return }
                seleccion.insert(c.id)
            } else if !seleccion.contains(c.id) { seleccion = [c.id] }
            if c.clase == .opcion { grupoOpciones = c.grupo }
            arrastre = .mover(marcosElegidos, movido: false, clic: c.id)
        } else if let herramienta {
            seleccion = []
            arrastre = .dibujar(herramienta)
        } else {
            if !sumar { seleccion = [] }
            arrastre = .lazo(antes: seleccion)
        }
    }

    private func soltado(_ valor: DragGesture.Value, escala: CGFloat) {
        defer { arrastre = nil; lazo = nil }
        let p0 = enPagina(valor.startLocation, escala), p = enPagina(valor.location, escala)
        switch arrastre {
        case let .dibujar(clase):
            let dibujado = abs(p.x - p0.x) > 8 && abs(p.y - p0.y) > 5
            crear(clase, dibujado ? rectangulo(p0, p, cuadrado: clase.esBoton) : porDefecto(clase, en: p0))
        case let .mover(_, movido, clic):
            // Un clic sin mover, con varios elegidos, se queda con ese.
            if !movido, seleccion.count > 1, NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty { seleccion = [clic] }
        default: break
        }
    }

    /// Da el teclado a la página. Ponerlo a `true` cuando ya lo está no hace nada,
    /// aunque el foco real se haya perdido.
    private func activarPagina() {
        guard paginaActiva else { paginaActiva = true; return }
        paginaActiva = false
        DispatchQueue.main.async { paginaActiva = true }
    }

    /// Como el último de su clase; el clic cae en su centro o en su borde izquierdo.
    private func porDefecto(_ clase: CampoNuevo.Clase, en p: CGPoint) -> CGRect {
        var t = campos.last { $0.clase == clase }?.marco.size ?? .zero
        if t == .zero {
            t = switch clase {
            case .texto, .lista: CGSize(width: 180, height: 20)
            case .parrafo: CGSize(width: 260, height: 70)
            case .casilla, .opcion: CGSize(width: 13, height: 13)
            }
        }
        return EdicionCampos.dentro(CGRect(x: clase.esBoton ? p.x - t.width / 2 : p.x, y: p.y - t.height / 2, width: t.width, height: t.height), en: visible)
    }

    private func crear(_ clase: CampoNuevo.Clase, _ marco: CGRect) {
        guardarHistorial()
        var c = CampoNuevo(clase: clase, pagina: pagina, marco: marco)
        if let ultimo = campos.last(where: { $0.clase == clase }) { (c.tamano, c.borde) = (ultimo.tamano, ultimo.borde) }
        if clase == .opcion {
            if let grupoOpciones, let hermano = campos.first(where: { $0.grupo == grupoOpciones }) {
                (c.grupo, c.nombre, c.ayuda, c.obligatorio) = (hermano.grupo, hermano.nombre, hermano.ayuda, hermano.obligatorio)
            } else {
                c.nombre = EdicionCampos.libre("Grupo", campos.map(\.nombre))
                grupoOpciones = c.grupo
            }
            c.opcion = EdicionCampos.libre("Opción", campos.filter { $0.grupo == c.grupo }.map(\.opcion))
        } else {
            c.nombre = EdicionCampos.libre(clase.nombre, campos.map(\.nombre))
        }
        campos.append(c)
        seleccion = [c.id]
    }

    // MARK: Edición

    private func guardarHistorial() {
        historial.append(campos)
        if historial.count > 100 { historial.removeFirst() }
        escribiendo = nil
        sinGuardar = true
    }

    private func deshacer() {
        guard let anterior = historial.popLast() else { return }
        campos = anterior
        escribiendo = nil
        seleccion.formIntersection(campos.map(\.id))
        if !campos.contains(where: { $0.grupo == grupoOpciones }) { grupoOpciones = nil }
    }

    private func duplicar() {
        guard !seleccion.isEmpty else { return }
        let nuevos = EdicionCampos.duplicar(campos, seleccion, en: visible)
        guardarHistorial()
        campos += nuevos
        seleccion = Set(nuevos.map(\.id))
    }

    private func repetir(_ c: CampoNuevo) {
        let nuevos = EdicionCampos.repetir(c, campos, paginas: tamanos)
        guard !nuevos.isEmpty else { return }
        guardarHistorial()
        campos += nuevos
    }

    private func borrar() {
        guard !seleccion.isEmpty else { return }
        guardarHistorial()
        campos.removeAll { seleccion.contains($0.id) }
        seleccion = []
        if !campos.contains(where: { $0.grupo == grupoOpciones }) { grupoOpciones = nil }
    }

    private func cambiarPagina(_ nueva: Int) {
        escribiendo = nil
        seleccion = []
        pagina = min(max(nueva, 0), max(tamanos.count - 1, 0))
    }

    private func buscar(_ cuales: [Int]?) {
        guard let origen else { return }
        var ocupados: [Int: [CGRect]] = [:]
        for (p, m) in campos.map({ ($0.pagina, $0.marco) }) + ajenos.map({ ($0.pagina, $0.marco) }) { ocupados[p, default: []].append(m) }
        let ya = ocupados
        estado = .trabajando
        tarea = Task {
            do {
                let r = try await enSegundoPlano { try BuscadorHuecos.buscar(origen, paginas: cuales, ocupados: ya) }
                guard !Task.isCancelled, self.origen == origen else { return }
                let escaneo = r.sinTexto.isEmpty ? "" : (r.sinTexto.count == 1 ? " La página \(r.sinTexto[0] + 1) no tiene texto (parece un escaneo) y ahí no se puede buscar." : " Hay \(r.sinTexto.count) páginas sin texto (parecen escaneos) y ahí no se puede buscar.")
                guard !r.campos.isEmpty else {
                    estado = .hechoConAviso(mensaje: "No se han encontrado huecos nuevos." + escaneo, archivos: [])
                    return
                }
                guardarHistorial()
                var usados = campos.map(\.nombre)
                let nuevos = r.campos.map { c in
                    var c = c
                    c.nombre = EdicionCampos.libre(c.nombre, usados)
                    usados.append(c.nombre)
                    return c
                }
                campos += nuevos
                herramienta = nil
                if !nuevos.contains(where: { $0.pagina == pagina }) { pagina = nuevos[0].pagina }
                seleccion = Set(nuevos.filter { $0.pagina == pagina }.map(\.id))
                let mensaje = (nuevos.count == 1 ? "Propuesto 1 campo." : "Propuestos \(nuevos.count) campos.") + " Revisa su sitio y su nombre antes de guardar." + escaneo
                estado = escaneo.isEmpty ? .hecho(mensaje: mensaje, archivos: []) : .hechoConAviso(mensaje: mensaje, archivos: [])
            } catch {
                guard !Task.isCancelled else { return }
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    // MARK: Abrir y guardar

    private func pedirCambio(_ url: URL? = nil) {
        guard estado != .trabajando else { return }
        if sinGuardar, campos != iniciales {
            pendiente = url
            confirmarCambio = true
        } else {
            elegirYAbrir(url)
        }
    }

    private func elegirYAbrir(_ url: URL?) {
        guard let url = url ?? Dialogos.elegirPDF(varios: false).first else { return }
        estado = .trabajando
        tarea = Task {
            do {
                let leido = try await CreadorFormularios.leer(url)
                let (medidas, giros) = try await enSegundoPlano {
                    let d = try OperacionesPDF.abrir(url), hojas = (0..<d.pageCount).map { d.page(at: $0) }
                    return (hojas.map { $0.map(Recorte.tamanoVisible) ?? .zero }, Set(hojas.indices.filter { (hojas[$0]?.rotation ?? 0) % 360 != 0 }))
                }
                guard !Task.isCancelled else { return }
                origen = url
                (tamanos, giradas) = (medidas, giros)
                (campos, iniciales, ajenos, firmado) = (leido.propios, leido.propios, leido.ajenos, leido.firmado)
                pagina = 0
                imagen = nil
                historial = []
                seleccion = []
                escribiendo = nil
                grupoOpciones = nil
                sinGuardar = false
                herramienta = campos.isEmpty ? .texto : nil
                estado = .listo
            } catch {
                guard !Task.isCancelled else { return }
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    private func guardar() {
        guard let origen else { return }
        let lista = campos.map { c in
            var c = c
            c.elementos = c.elementos.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return c
        }
        // Al corregir uno ya hecho no se repite «-formulario».
        let base = origen.nombreSinExtension.replacingOccurrences(of: #"-formulario( \(\d+\))?$"#, with: "", options: .regularExpression)
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(base)-formulario")
        estado = .trabajando
        tarea = Task {
            do {
                try await CreadorFormularios.guardar(origen, campos: lista, en: destino)
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)»", archivos: [destino])
                sinGuardar = false
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}
