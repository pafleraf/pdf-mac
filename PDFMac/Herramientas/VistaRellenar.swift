import Combine
import PDFKit
import SwiftUI

/// Rellenar formularios: escribir en los campos del PDF y guardar una copia.
struct VistaRellenar: View {
    @State private var origen: URL?
    /// El documento en el que escribe el usuario. No se guarda tal cual: se
    /// leen sus valores y se pasan a una copia limpia del original.
    @State private var documento: PDFDocument?
    @State private var campos: [CampoFormulario] = []
    /// Cómo venían en el archivo.
    @State private var iniciales: [CampoFormulario] = []
    /// Cómo estaban al abrir o al guardar por última vez, para saber si hay cambios sin guardar.
    @State private var guardados: [CampoFormulario] = []
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control
    @State private var xfa = TipoXFA.ninguno
    @State private var seleccion: Int?
    @AppStorage("rellenarAplanar") private var aplanar = false
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    private let hayQpdf = MotorQpdf.localizar() != nil
    private let reloj = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            if let documento, let origen {
                HStack(spacing: 8) {
                    Text(origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                        .disabled(estado == .trabajando)
                    Spacer()
                    Text(resumen).foregroundStyle(.secondary)
                    Button("Siguiente vacío", action: siguienteVacio)
                        .disabled(Formularios.pendientes(campos).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
                HSplitView {
                    ListaCampos(campos: campos, seleccion: $seleccion)
                        .frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
                    VisorFormulario(documento: documento, seleccionado: campos.first { $0.id == seleccion })
                        .frame(minWidth: 360)
                }
            } else {
                ZonaSoltar(texto: "Elige el formulario PDF que quieres rellenar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                AvisoTarea(estado: estado)
            } acciones: {
                if documento != nil {
                    Toggle("Que no se pueda cambiar", isOn: $aplanar)
                        .help("Aplana el formulario: lo escrito pasa a formar parte de la página y ya no quedan campos.")
                }
            }
        }
        .onReceive(reloj) { _ in leerCampos() }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { terminarEscritura(); return campos != guardados }, guardar: guardarCopia)
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Rellenar formularios")
        .accionPrincipal("Guardar…", atajo: KeyboardShortcut("s", modifiers: .command), desactivada: !sePuedeGuardar) { tarea = Task { await control.guardar(guardarCopia) } }
    }

    private var sePuedeGuardar: Bool { documento != nil && estado != .trabajando }

    private var resumen: String {
        let vacios = Formularios.pendientes(campos).count
        let total = Formularios.cuantos(campos)
        let campos = total == 1 ? "1 campo" : "\(total) campos"
        return vacios == 0 ? "\(campos), todos rellenos" : "\(campos), \(vacios == 1 ? "1 vacío" : "\(vacios) vacíos")"
    }

    /// Las casillas y opciones que cambian respecto a como venían.
    private var cambianBotones: Bool {
        let antes = Dictionary(iniciales.map { ($0.id, $0.marcado) }, uniquingKeysWith: { a, _ in a })
        return campos.contains { ($0.tipo == .casilla || $0.tipo == .opcion) && antes[$0.id] != $0.marcado }
    }

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        terminarEscritura()
        if campos != guardados { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        do {
            let info = try Formularios.leer(url)
            let abierto = try OperacionesPDF.abrir(url)
            Formularios.redibujar(abierto)
            documento = abierto
            origen = url
            iniciales = info.campos
            let leidos = Formularios.campos(de: abierto)
            (campos, guardados) = (leidos, leidos)
            xfa = info.xfa
            seleccion = nil
            estado = xfa == .hibrido
                ? .hechoConAviso(mensaje: "Este formulario también trae una versión XFA de Adobe. Al guardar se quita, para que todos los programas enseñen lo que rellenes", archivos: [])
                : .listo
        } catch {
            documento = nil
            origen = nil
            campos = []
            guardados = []
            estado = .fallo(error.localizedDescription)
        }
    }

    /// PDFKit no avisa cuando se escribe en un campo: se miran cada poco.
    private func leerCampos() {
        guard let documento, estado != .trabajando else { return }
        let nuevos = Formularios.campos(de: documento)
        if nuevos != campos { campos = nuevos }
    }

    /// PDFKit guarda lo escrito en un campo al salir de él: se termina la edición.
    private func terminarEscritura() {
        guard documento != nil else { return }
        control.ventana?.makeFirstResponder(nil)
        leerCampos()
    }

    private func siguienteVacio() {
        let vacios = Formularios.pendientes(campos)
        guard !vacios.isEmpty else { return }
        seleccion = (vacios.first { $0.id > (seleccion ?? -1) } ?? vacios[0]).id
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, let documento, sePuedeGuardar else { return false }
        terminarEscritura()
        if !aplanar && cambianBotones && !hayQpdf {
            estado = .fallo(ErrorFormulario.necesitaQpdf.localizedDescription)
            return false
        }
        let campos = Formularios.campos(de: documento)
        if !hayQpdf && Formularios.hayTextosGirados(campos, en: documento) {
            estado = .fallo(ErrorFormulario.giradasSinQpdf.localizedDescription)
            return false
        }
        let base = "\(origen.nombreSinExtension)-\(aplanar ? "aplanado" : "rellenado")"
        let propuesto = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: base)
        guard let destino = Dialogos.guardarPDF(nombre: propuesto.lastPathComponent, en: origen.deletingLastPathComponent()) else { return false }
        let aplanar = aplanar
        estado = .trabajando
        do {
            try await Formularios.guardar(origen, campos: campos, aplanar: aplanar, en: destino)
            let vacios = Formularios.pendientes(campos).count
            var mensaje = "Guardado «\(destino.lastPathComponent)»" + (aplanar ? ", aplanado" : "")
            if vacios > 0 { mensaje += vacios == 1 ? ". Queda 1 campo vacío" : ". Quedan \(vacios) campos vacíos" }
            guardados = campos
            estado = vacios > 0 ? .hechoConAviso(mensaje: mensaje, archivos: [destino]) : .hecho(mensaje: mensaje, archivos: [destino])
            return true
        } catch is CancellationError {
            estado = .fallo("Cancelado. No se ha guardado nada.")
        } catch {
            estado = .fallo(error.localizedDescription)
        }
        return false
    }
}

/// La lista de campos, con su valor o «Vacío».
private struct ListaCampos: View {
    let campos: [CampoFormulario]
    @Binding var seleccion: Int?

    var body: some View {
        List(selection: $seleccion) {
            ForEach(campos) { campo in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: simbolo(campo.tipo))
                        .foregroundStyle(apagado(campo) ? Color.secondary : Color.accentColor)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(campo.etiqueta.isEmpty ? "Sin nombre" : campo.etiqueta).lineLimit(2)
                        Text(detalle(campo))
                            .font(.callout)
                            .foregroundStyle(apagado(campo) ? .secondary : .primary)
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 2)
                .tag(campo.id)
            }
        }
    }

    /// En gris lo que está vacío, sin marcar o no se rellena aquí.
    private func apagado(_ campo: CampoFormulario) -> Bool {
        switch campo.tipo {
        case .texto, .lista: campo.vacio
        case .casilla, .opcion: !campo.marcado
        case .firma, .pulsador: true
        }
    }

    private func simbolo(_ tipo: CampoFormulario.Tipo) -> String {
        switch tipo {
        case .texto: "character.cursor.ibeam"
        case .casilla: "checkmark.square"
        case .opcion: "smallcircle.filled.circle"
        case .lista: "chevron.up.chevron.down"
        case .firma: "signature"
        case .pulsador: "button.programmable"
        }
    }

    private func detalle(_ campo: CampoFormulario) -> String {
        switch campo.tipo {
        case .firma: return "Firma digital: no se rellena aquí. Para una firma dibujada, usa «Firmar»."
        case .pulsador: return "Botón"
        case .casilla: return campo.marcado ? "Marcada" : "Sin marcar"
        case .opcion: return campo.marcado ? "Elegida: \(campo.nombreMarcado)" : "Opción «\(campo.nombreMarcado)»"
        case .texto, .lista: return campo.vacio ? "Vacío" : campo.valor.replacingOccurrences(of: "\n", with: " ")
        }
    }
}

/// El PDF con sus campos, en el que se escribe directamente. Marca el campo
/// elegido en la lista con un recuadro naranja y salta a él.
private struct VisorFormulario: NSViewRepresentable {
    let documento: PDFDocument
    let seleccionado: CampoFormulario?

    final class Coordinador {
        var marca: PDFAnnotation?
        var seleccionado: Int?
    }

    func makeCoordinator() -> Coordinador { Coordinador() }

    func makeNSView(context: Context) -> PDFView {
        let vista = PDFView()
        vista.autoScales = true
        vista.displayMode = .singlePageContinuous
        vista.backgroundColor = .windowBackgroundColor
        return vista
    }

    func updateNSView(_ vista: PDFView, context: Context) {
        let c = context.coordinator
        if vista.document !== documento {
            vista.document = documento
            c.marca = nil
            c.seleccionado = nil
        }
        guard c.seleccionado != seleccionado?.id else { return }
        c.seleccionado = seleccionado?.id
        if let marca = c.marca { marca.page?.removeAnnotation(marca) }
        c.marca = nil
        guard let campo = seleccionado, let pagina = documento.page(at: campo.pagina) else { return }
        let marco = campo.marco.insetBy(dx: -3, dy: -3)
        let marca = PDFAnnotation(bounds: marco, forType: .square, withProperties: nil)
        marca.color = .systemOrange
        let borde = PDFBorder()
        borde.lineWidth = 2
        marca.border = borde
        pagina.addAnnotation(marca)
        c.marca = marca
        vista.go(to: marco.insetBy(dx: -40, dy: -80), on: pagina)
    }
}
