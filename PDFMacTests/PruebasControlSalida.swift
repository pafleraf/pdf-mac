import AppKit
import Testing
@testable import PDF_Mac

/// Volver atrás, cerrar y salir con cambios sin guardar, con herramientas de mentira.
@MainActor
struct PruebasControlSalida {
    /// Una herramienta que contesta a la pregunta como se le diga.
    @MainActor
    final class Falsa {
        enum Respuesta { case guardar, guardarYFallar, descartar, cancelar, nada }
        let control = ControlSalida()
        var sesion = SesionEdicion(0)
        var respuesta: Respuesta
        var preguntas = 0
        private var espera: Salida?

        /// Contesta que sí a la pregunta que se dejó sin contestar.
        func contestar() { espera?.seguir() }

        init(_ respuesta: Respuesta, cambios: Int = 1) {
            self.respuesta = respuesta
            sesion.cambiar { $0 = cambios }
            control.entra(.init(sinGuardar: { self.sesion.sinGuardar }, preguntar: { salida in
                self.preguntas += 1
                switch self.respuesta {
                case .guardar: self.sesion.seHaGuardado(self.sesion.actual); salida.seguir()
                case .descartar: salida.seguir()
                case .cancelar, .guardarYFallar: salida.quedarse()
                case .nada: self.espera = salida
                }
            }))
        }
    }

    /// Un guardado que no acaba hasta que se le diga.
    @MainActor
    final class Guardado {
        private var fin: CheckedContinuation<Bool, Never>?
        func hacer() async -> Bool { await withCheckedContinuation { fin = $0 } }
        func acabar(_ bien: Bool) { fin?.resume(returning: bien); fin = nil }
        var empezado: Bool { fin != nil }
    }

    private func hasta(_ condicion: () -> Bool) async {
        for _ in 0..<500 where !condicion() { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(condicion())
    }

    // MARK: Una ventana

    @Test("Sin cambios no se pregunta; con cambios, se sale según lo que se conteste")
    func respuestas() async {
        let limpia = Falsa(.cancelar, cambios: 0)
        #expect(await limpia.control.permiso())
        #expect(limpia.preguntas == 0)
        for (respuesta, sale) in [(Falsa.Respuesta.guardar, true), (.descartar, true), (.cancelar, false), (.guardarYFallar, false)] {
            let f = Falsa(respuesta)
            #expect(await f.control.permiso() == sale)
            #expect(f.preguntas == 1)
        }
    }

    @Test("Después de cancelar se puede volver a pedir")
    func otraVez() async {
        let f = Falsa(.cancelar)
        #expect(await f.control.permiso() == false)
        f.respuesta = .descartar
        #expect(await f.control.permiso())
        #expect(f.preguntas == 2)
    }

    @Test("Si se está guardando, salir espera; si el guardado falla, no se sale ni se pregunta", arguments: [true, false])
    func esperaAlGuardado(bien: Bool) async {
        let f = Falsa(.descartar), guardado = Guardado()
        let boton = Task {
            await f.control.guardar {
                guard await guardado.hacer() else { return false }
                f.sesion.seHaGuardado(f.sesion.actual)
                return true
            }
        }
        await hasta { guardado.empezado }
        var salio: Bool?
        let salida = Task { salio = await f.control.permiso() }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(salio == nil && f.control.hayPendiente)
        guardado.acabar(bien)
        await salida.value
        #expect(await boton.value == bien)
        #expect(salio == bien && f.preguntas == 0)
    }

    @Test("Lo que se cambia mientras se guarda hace que se pregunte")
    func cambiarMientrasSeGuarda() async {
        let f = Falsa(.cancelar), guardado = Guardado()
        let boton = Task {
            await f.control.guardar {
                let lista = f.sesion.actual
                let bien = await guardado.hacer()
                f.sesion.seHaGuardado(lista)
                return bien
            }
        }
        await hasta { guardado.empezado }
        let salida = Task { await f.control.permiso() }
        f.sesion.cambiar { $0 = 9 }
        try? await Task.sleep(for: .milliseconds(20))
        guardado.acabar(true)
        #expect(await salida.value == false)
        _ = await boton.value
        #expect(f.preguntas == 1)
    }

    @Test("Pedirlo dos veces no pregunta dos veces, y si la herramienta desaparece no se queda esperando")
    func dobles() async {
        let f = Falsa(.nada)
        let primera = Task { await f.control.permiso() }
        await hasta { f.preguntas == 1 }
        #expect(await f.control.permiso() == false)
        #expect(f.preguntas == 1)
        f.control.sale()
        #expect(await primera.value == false)
        #expect(!f.control.hayPendiente)
    }

    @Test("Sin nada pendiente se sale en el momento; con cambios, después de contestar")
    func enElMomento() async {
        var salidas = 0
        Falsa(.cancelar, cambios: 0).control.salir { salidas += 1 }
        #expect(salidas == 1)
        let f = Falsa(.descartar)
        f.control.salir { salidas += 1 }
        #expect(salidas == 1)
        await hasta { salidas == 2 }
    }

    // MARK: Cerrar

    private func ventana(_ control: ControlSalida) -> (NSWindow, DelegadoVentana) {
        let v = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        v.isReleasedWhenClosed = false
        control.ventana = v
        return (v, DelegadoVentana(control, delante: nil))
    }

    @Test("Una ventana con cambios no se cierra hasta que se contesta")
    func cerrar() async {
        let f = Falsa(.cancelar)
        let (v, delegado) = ventana(f.control)
        v.delegate = delegado
        var cerrada = false
        let aviso = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: v, queue: nil) { _ in
            MainActor.assumeIsolated { cerrada = true }
        }
        defer { NotificationCenter.default.removeObserver(aviso) }
        v.performClose(nil)
        await hasta { f.preguntas == 1 }
        #expect(!cerrada)
        f.respuesta = .descartar
        try? await Task.sleep(for: .milliseconds(20))
        v.performClose(nil)
        await hasta { cerrada }
        #expect(f.preguntas == 2)
    }

    // MARK: Salir de la app

    private func app(_ falsas: Falsa...) -> DelegadoApp {
        let d = DelegadoApp()
        falsas.forEach { d.apuntar($0.control) }
        return d
    }

    @Test("Al salir solo se frena si hay algo pendiente, y se pregunta en cada ventana una vez")
    func salir() async {
        let limpia = Falsa(.cancelar, cambios: 0), a = Falsa(.descartar), b = Falsa(.guardar)
        #expect(app(limpia).applicationShouldTerminate(NSApp) == .terminateNow)
        #expect(await app(limpia, a, b).permisoDeTodas())
        #expect(limpia.preguntas == 0 && a.preguntas == 1 && b.preguntas == 1)
    }

    @Test("Si en una ventana se cancela o falla el guardado, no se sale")
    func salirCancelado() async {
        for r in [Falsa.Respuesta.cancelar, .guardarYFallar] {
            let a = Falsa(.descartar), b = Falsa(r), c = Falsa(.descartar)
            let d = app(a, b, c)
            #expect(d.applicationShouldTerminate(NSApp) == .terminateCancel)
            await hasta { b.preguntas == 1 }
            try? await Task.sleep(for: .milliseconds(20))
            #expect(c.preguntas == 0)
            // Al volver a salir, la que se iba a descartar pregunta otra vez.
            #expect(await d.permisoDeTodas() == false)
            #expect(a.preguntas == 2)
        }
    }

    @Test("Lo cambiado en una ventana ya guardada mientras se contesta en otra vuelve a preguntar")
    func cambiarTrasGuardar() async {
        let a = Falsa(.guardar), b = Falsa(.nada)
        let d = app(a, b)
        let salida = Task { await d.permisoDeTodas() }
        await hasta { b.preguntas == 1 }
        a.sesion.cambiar { $0 = 7 }
        a.respuesta = .cancelar
        b.sesion.seHaGuardado(b.sesion.actual)
        b.contestar()
        #expect(await salida.value == false)
        #expect(a.preguntas == 2)
    }
}
