import SwiftUI

/// Protege un PDF con contraseña o se la quita, según cómo esté el que se elige.
struct VistaContrasena: View {
    @State private var origen: URL?
    @State private var paginasOrigen = 0
    @State private var estadoOrigen = Contrasenas.Estado.sinProteger
    @State private var opciones = OpcionesProteccion()
    @State private var repetida = ""
    @State private var contrasenaActual = ""
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    private let hayQpdf = MotorQpdf.localizar() != nil

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text("\(origen.lastPathComponent) · \(paginas(paginasOrigen))")
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                                    .disabled(estado == .trabajando)
                            }
                        }
                        Text(resumen).foregroundStyle(.secondary)
                    }
                    if estadoOrigen == .sinProteger { formularioProteger } else { formularioQuitar }
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres proteger o desproteger") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                if hayQpdf {
                    AvisoTarea(estado: estado)
                } else {
                    Label(ErrorContrasena.sinQpdf.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button(estadoOrigen == .sinProteger ? "Proteger" : textoQuitar, action: ejecutar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!listo)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Proteger con contraseña")
    }

    // MARK: Formularios

    @ViewBuilder private var formularioProteger: some View {
        Section("Contraseña para abrir") {
            SecureField("Contraseña", text: $opciones.abrir)
            SecureField("Repítela", text: $repetida)
            if let aviso = avisoProteger {
                Text(aviso).foregroundStyle(.orange)
            } else {
                Text("Sin tildes ni ñ: Vista Previa no abriría el PDF. Si la olvidas, no hay forma de recuperar el contenido.")
                    .foregroundStyle(.secondary)
            }
        }
        Section {
            Toggle("Impedir imprimir", isOn: $opciones.impedirImprimir)
            Toggle("Impedir copiar texto e imágenes", isOn: $opciones.impedirCopiar)
            Toggle("Impedir modificar", isOn: $opciones.impedirModificar)
            if opciones.limita {
                SecureField("Contraseña para quitar los límites", text: $opciones.quitarLimites)
                Text("Tiene que ser distinta de la de abrir. Vista Previa y Acrobat respetan los límites, pero algunos programas los ignoran.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Límites (opcional)")
        }
    }

    @ViewBuilder private var formularioQuitar: some View {
        Section {
            if estadoOrigen == .conContrasena {
                SecureField("Contraseña actual", text: $contrasenaActual)
                Text("Se guarda una copia sin contraseña ni límites, con «-sin-contrasena» junto al original.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Se guarda una copia sin límites, con «-sin-contrasena» junto al original. No hace falta contraseña.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Textos

    private var resumen: String {
        switch estadoOrigen {
        case .sinProteger: "No tiene contraseña. Se guardará una copia protegida con «-protegido» junto al original."
        case .conContrasena: "Pide contraseña para abrirse."
        case .soloLimites: "Se abre sin contraseña, pero tiene limitado imprimir, copiar o modificar."
        }
    }

    private var textoQuitar: String {
        estadoOrigen == .conContrasena ? "Quitar contraseña" : "Quitar límites"
    }

    /// Aviso en cuanto se escribe algo que no valdría; vacío no se avisa.
    private var avisoProteger: String? {
        if !Contrasenas.valida(opciones.abrir) || !Contrasenas.valida(opciones.quitarLimites) {
            return ErrorContrasena.caracteresNoValidos.localizedDescription
        }
        if !repetida.isEmpty, repetida != opciones.abrir { return "Las dos contraseñas no coinciden." }
        if opciones.limita, !opciones.quitarLimites.isEmpty, opciones.quitarLimites == opciones.abrir {
            return ErrorContrasena.permisosIgualQueAbrir.localizedDescription
        }
        return nil
    }

    private var listo: Bool {
        guard hayQpdf, origen != nil, estado != .trabajando else { return false }
        switch estadoOrigen {
        case .sinProteger:
            return !opciones.abrir.isEmpty && repetida == opciones.abrir && avisoProteger == nil
                && (!opciones.limita || !opciones.quitarLimites.isEmpty)
        case .conContrasena: return !contrasenaActual.isEmpty
        case .soloLimites: return true
        }
    }

    // MARK: Acciones

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            let (estadoNuevo, total) = try Contrasenas.estado(url)
            origen = url
            paginasOrigen = total
            estadoOrigen = estadoNuevo
            olvidarContrasenas()
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func olvidarContrasenas() {
        opciones.abrir = ""
        opciones.quitarLimites = ""
        repetida = ""
        contrasenaActual = ""
    }

    private func ejecutar() {
        guard let origen else { return }
        let carpeta = origen.deletingLastPathComponent()
        let proteger = estadoOrigen == .sinProteger
        let destino = OperacionesPDF.nombreLibre(
            en: carpeta, base: "\(origen.nombreSinExtension)-\(proteger ? "protegido" : "sin-contrasena")")
        let actuales = opciones
        let contrasena = contrasenaActual
        estado = .trabajando
        tarea = Task {
            do {
                if proteger {
                    try await Contrasenas.proteger(origen, en: destino, opciones: actuales)
                    estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)», protegido con contraseña", archivos: [destino])
                } else {
                    try await Contrasenas.quitar(origen, contrasena: contrasena, en: destino)
                    estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)», sin protección", archivos: [destino])
                }
                olvidarContrasenas()
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }
}
