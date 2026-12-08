import Testing
@testable import PDF_Mac

@Test func todasLasHerramientasTienenTextos() {
    for herramienta in Herramienta.allCases {
        #expect(!herramienta.nombre.isEmpty)
        #expect(!herramienta.descripcion.isEmpty)
        #expect((1...3).contains(herramienta.fase))
    }
}

@Test func ghostscriptEstaInstaladoYResponde() async throws {
    let motor = try #require(MotorGhostscript.localizar(), "Falta Ghostscript: brew install ghostscript")
    let version = try await motor.version()
    #expect(version.hasPrefix("10."))
}
