import Testing
@testable import PDF_Mac

/// Deshacer, rehacer y «sin guardar», sin abrir ninguna ventana.
struct PruebasSesionEdicion {
    // MARK: Sin guardar

    @Test("Lo que se cambia mientras se guarda sigue sin guardar")
    func cambiarMientrasSeGuarda() {
        var s = SesionEdicion("a")
        s.cambiar { $0 = "ab" }
        let lista = s.actual
        s.cambiar { $0 = "abc" }
        s.seHaGuardado(lista)
        #expect(s.sinGuardar)
        s.deshacer()
        #expect(s.actual == "ab" && !s.sinGuardar)
    }

    @Test("Seguir escribiendo en el mismo recuadro después de guardar cuenta como sin guardar")
    func escribirTrasGuardar() {
        var s = SesionEdicion("")
        s.cambiar("nombre") { $0 = "Ape" }
        s.seHaGuardado(s.actual)
        #expect(!s.sinGuardar)
        s.cambiar("nombre") { $0 = "Apellidos" }
        #expect(s.sinGuardar)
        // Y deshacer vuelve a lo guardado, no a antes de empezar a escribir.
        s.deshacer()
        #expect(s.actual == "Ape" && !s.sinGuardar)
    }

    @Test("Deshacer después de guardar vuelve a dejar cambios sin guardar; rehacer los quita")
    func deshacerTrasGuardar() {
        var s = SesionEdicion(1)
        s.cambiar { $0 = 2 }
        s.seHaGuardado(2)
        s.deshacer()
        #expect(s.actual == 1 && s.sinGuardar)
        s.rehacer()
        #expect(s.actual == 2 && !s.sinGuardar)
    }

    @Test("Deshacerlo todo sin haber guardado deja el archivo como se abrió")
    func deshacerTodo() {
        var s = SesionEdicion(1)
        s.cambiar { $0 = 2 }
        s.deshacer()
        #expect(!s.sinGuardar)
    }

    @Test("Cada herramienta decide qué cuenta como igual que lo guardado")
    func iguales() {
        // Un texto vacío a medio poner no es un cambio.
        var s = SesionEdicion(["uno"]) { a, b in a.filter { !$0.isEmpty } == b.filter { !$0.isEmpty } }
        s.cambiar { $0.append("") }
        #expect(!s.sinGuardar)
        s.actual[1] = "dos"
        #expect(s.sinGuardar)
    }

    // MARK: Pasos

    @Test("Un arrastre es un solo paso, y si no mueve nada no es ninguno")
    func arrastre() {
        var s = SesionEdicion(0)
        s.apuntar()
        for x in 1...30 { s.actual = x }
        s.deshacer()
        #expect(s.actual == 0 && !s.puedeDeshacer && s.puedeRehacer)
        s.rehacer()
        #expect(s.actual == 30)
        s.apuntar()
        s.actual = 31
        s.actual = 30
        #expect(s.puedeDeshacer)
        s.deshacer()
        #expect(s.actual == 0 && !s.puedeDeshacer)
    }

    @Test("Apuntar sin llegar a cambiar nada no se puede deshacer ni impide rehacer")
    func pasoVacio() {
        var s = SesionEdicion(0)
        s.apuntar()
        s.apuntar()
        #expect(!s.puedeDeshacer)
        s.deshacer()
        #expect(s.actual == 0 && !s.puedeRehacer)
        s.cambiar { $0 = 1 }
        s.deshacer()
        s.apuntar()
        s.cambiar { _ in }
        #expect(s.puedeRehacer)
        s.rehacer()
        #expect(s.actual == 1)
        s.deshacer()
        #expect(s.actual == 0 && !s.puedeDeshacer)
    }

    @Test("Lo escrito seguido es un paso; al cambiar de recuadro o cortar empieza otro")
    func tramos() {
        var s = SesionEdicion("")
        for t in ["a", "ab", "abc"] { s.cambiar("uno") { $0 = t } }
        for t in ["abcd", "abcde"] { s.cambiar("dos") { $0 = t } }
        s.cortar()
        s.cambiar("dos") { $0 = "abcdef" }
        s.deshacer(); #expect(s.actual == "abcde")
        s.deshacer(); #expect(s.actual == "abc")
        s.deshacer(); #expect(s.actual == "")
        #expect(!s.puedeDeshacer)
    }

    @Test("Un cambio nuevo olvida lo que se podía rehacer")
    func rehacerSeOlvida() {
        var s = SesionEdicion(0)
        s.cambiar { $0 = 1 }
        s.deshacer()
        s.cambiar { $0 = 5 }
        #expect(!s.puedeRehacer)
        s.deshacer()
        #expect(s.actual == 0)
    }

    @Test("Volver a un valor anterior también es un paso")
    func idaYVuelta() {
        var s = SesionEdicion("A")
        s.cambiar { $0 = "B" }
        s.cambiar { $0 = "A" }
        #expect(!s.sinGuardar)
        s.deshacer(); #expect(s.actual == "B")
        s.deshacer(); #expect(s.actual == "A")
    }

    @Test("Se recuerdan los últimos 100 pasos")
    func maximo() {
        var s = SesionEdicion(0)
        for i in 1...150 { s.cambiar { $0 = i } }
        var n = 0
        while s.puedeDeshacer { s.deshacer(); n += 1 }
        #expect(n == 100 && s.actual == 50)
        while s.puedeRehacer { s.rehacer() }
        #expect(s.actual == 150)
    }

    // MARK: Guardar antes de salir

    @MainActor
    @Test("Guardar antes de salir: solo se sale si se ha guardado todo")
    func guardarAntes() async {
        #expect(await Salida.guardarAntes({ true }, sinGuardar: { false }) == .seguir)
        #expect(await Salida.guardarAntes({ false }, sinGuardar: { true }) == .quedarse)
        // Falló al guardar algo que ya estaba guardado: tampoco se sale.
        #expect(await Salida.guardarAntes({ false }, sinGuardar: { false }) == .quedarse)

        var s = SesionEdicion(1)
        s.cambiar { $0 = 2 }
        let siguiente = await Salida.guardarAntes({
            let lista = s.actual
            s.cambiar { $0 = 3 }
            s.seHaGuardado(lista)
            return true
        }, sinGuardar: { s.sinGuardar })
        #expect(siguiente == .volverAPreguntar)
    }
}
